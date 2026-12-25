#!/usr/bin/env python3
"""public c6c --emit-c（c6 -> std AST -> 可读 C99）性能门禁。

用法（仓库根目录）：
    python3 c6c/bench/c99perf.py --assert
    python3 c6c/bench/c99perf.py --c6c c6c/build/c6c --assert
    python3 c6c/bench/c99perf.py --json c6c/bench/c99-last.json --assert
    python3 c6c/bench/c99perf.py --mode per-file --filter arith

口径（与 c6c/bench/bench.py 对齐，并针对 public AST C99 后端补充）：
- 每个 bench 先跑一次 warmup（不计时），再跑 --runs 次取最快（best-of-N）；
- 峰值 RSS 用 os.wait4 的 ru_maxrss，每个子进程独立；
- 原生基线：同一个 c6c 编同一份 .c6 成可执行文件，测 native_build_ms / native_run_ms；
- public 单文件：c6c --emit-c --single-c -o out.c，测 emit_ms/emit_rss_mb；
  扫描生成 C 的可读性禁忌、字节数/行数、size_ratio；宿主 cc 以
  `-std=c99 -O2 -pedantic -Wall -Wextra -Werror` 编译+链接并测 cc_ms；
  运行生成的可执行文件 N 次取 best 得 c99_run_ms，与原生比较退出码/stdout；
- public 真实逐文件：c6c --emit-c -o outdir/（绝不追加 --single-c），检查 .c 存在、
  总字节数、可读性禁忌，并逐个严格编译（-c）一次（不计时；单文件模式已测 cc_ms）；
- run_ratio = c99_run_ms / max(native_run_ms, 1)；native_run_ms < min_abs_ms
  时改用绝对差保护，避免毫秒级噪声放大比值。

阈值在 c6c/bench/c99-thresholds.json；--assert 任一门槛超限退出 1；
工具（c6c/cc）缺失退出 2。
"""

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
DEF_ROOT = os.path.dirname(os.path.dirname(HERE))          # c6c/bench -> repo root
BENCH_DIR = os.path.join(HERE, "c99")
DEF_THRESHOLDS = os.path.join(HERE, "c99-thresholds.json")
DEVNULL = subprocess.DEVNULL

# 可读性禁忌（设计文档 §4.2 R1 + 旧 --emit-c 的典型特征）。纯 C 子集应 0 命中。
FORBIDDEN = [
    ("R()", re.compile(r"\bR\(")),
    ("FR[]", re.compile(r"\bFR\[")),
    ("__c99_", re.compile(r"__c99_")),
    ("__asm__", re.compile(r"__asm__")),
    ("D[]", re.compile(r"\bD\[")),
    ("c6_ld/c6_st", re.compile(r"\bc6_(?:ld|st)[0-9A-Za-z_]*\b")),
    ("c6c_init_data", re.compile(r"\bc6c_init_data\b")),
    ("__c6_co_", re.compile(r"\b__c6_co_[0-9A-Za-z_]*\b")),
]

DEFAULT_THRESHOLDS = {
    "run_ratio_max": 1.5,
    "min_abs_ms": 5.0,
    "cc_ms_max": 2000.0,
    "emit_ms_max": 1000.0,
    "emit_rss_mb_max": 256.0,
    "size_ratio_max": 8.0,
    "perfile_size_ratio_max": 8.0,
    "forbidden_hits_max": 0,
    "strict_warnings_max": 0,
}


def _read_bytes(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def _read_text(path):
    return _read_bytes(path).decode("utf-8", "replace")


def _first_line(text):
    for line in (text or "").splitlines():
        line = line.strip()
        if line:
            return line[:240]
    return ""


def _run_wait4(cmd, cwd, out_path, err_path):
    """执行一次命令，返回 (elapsed_ms, maxrss_mb, exit_code)。"""
    t0 = time.monotonic()
    with open(out_path, "wb") as of, open(err_path, "wb") as ef:
        p = subprocess.Popen(cmd, cwd=cwd, stdout=of, stderr=ef)
        _, status, ru = os.wait4(p.pid, 0)
        p.returncode = 0  # 已由 wait4 回收，阻止 Popen 再等一次
    dt = (time.monotonic() - t0) * 1000.0
    if hasattr(os, "waitstatus_to_exitcode"):
        rc = os.waitstatus_to_exitcode(status)
    else:
        rc = 0
    return dt, ru.ru_maxrss / 1024.0, rc


def measure_tool(cmd, cwd, runs, tmpdir, label, warmup=1, verbose=False):
    """测工具命令（期望退出码 0）：返回 ms/rss_mb/rc/stderr。"""
    out_path = os.path.join(tmpdir, label + ".out")
    err_path = os.path.join(tmpdir, label + ".err")
    if verbose:
        print("c99perf: [%s] cd %s && %s" % (label, cwd, " ".join(cmd)))
    try:
        for _ in range(max(0, warmup)):
            _, _, rc = _run_wait4(cmd, cwd, out_path, err_path)
            if rc != 0:
                return {"ms": None, "rss_mb": None, "rc": rc,
                        "stderr": _read_text(err_path)}
        best_ms = None
        best_rss = None
        last_stderr = ""
        for _ in range(max(1, runs)):
            dt, rss, rc = _run_wait4(cmd, cwd, out_path, err_path)
            last_stderr = _read_text(err_path)
            if rc != 0:
                return {"ms": None, "rss_mb": None, "rc": rc,
                        "stderr": last_stderr}
            if best_ms is None or dt < best_ms:
                best_ms = dt
                best_rss = rss
        return {"ms": best_ms, "rss_mb": best_rss, "rc": 0,
                "stderr": last_stderr}
    except OSError as e:
        return {"ms": None, "rss_mb": None, "rc": -1, "stderr": str(e)}


def measure_run(binary, cwd, runs, tmpdir, label, warmup=1, verbose=False):
    """测可执行文件（退出码是程序校验和，不要求为 0）：返回 best ms/rc/stdout。"""
    out_path = os.path.join(tmpdir, label + ".out")
    err_path = os.path.join(tmpdir, label + ".err")
    if verbose:
        print("c99perf: [%s] cd %s && %s" % (label, cwd, binary))
    try:
        for _ in range(max(0, warmup)):
            _run_wait4([binary], cwd, out_path, err_path)
        best_ms = None
        best_rss = 0.0
        rc_last = None
        rcs = set()
        for _ in range(max(1, runs)):
            dt, rss, rc = _run_wait4([binary], cwd, out_path, err_path)
            rcs.add(rc)
            rc_last = rc
            if best_ms is None or dt < best_ms:
                best_ms = dt
                best_rss = rss
        return {
            "ms": best_ms,
            "rss_mb": best_rss,
            "rc": rc_last,
            "rc_stable": len(rcs) == 1,
            "stdout": _read_bytes(out_path),
            "stderr": _read_text(err_path),
        }
    except OSError as e:
        return {"ms": None, "rss_mb": None, "rc": -1, "rc_stable": False,
                "stdout": b"", "stderr": str(e)}


def scan_forbidden(data):
    text = data.decode("utf-8", "replace")
    detail = {}
    total = 0
    for label, rx in FORBIDDEN:
        n = len(rx.findall(text))
        if n:
            detail[label] = n
            total += n
    return total, detail


def count_warnings(stderr_text):
    n = 0
    for line in (stderr_text or "").splitlines():
        if "warning:" in line or "[-Werror=" in line:
            n += 1
    return n


def resolve_path(path, root):
    if os.path.isabs(path):
        return os.path.normpath(path)
    if os.path.exists(path):
        return os.path.abspath(path)
    return os.path.normpath(os.path.join(root, path))


def resolve_tool(path, root, what):
    if "/" in path or os.sep in path:
        p = resolve_path(path, root)
    else:
        p = shutil.which(path) or path
    if not (os.path.isfile(p) and os.access(p, os.X_OK)):
        print("c99perf: 找不到可执行的 %s：%s" % (what, p), file=sys.stderr)
        return None
    return p


def fmt_num(v, spec="%.1f"):
    if v is None:
        return "n/a"
    return spec % v


def check_thresholds(b, th, do_single, do_perfile):
    v = []
    if do_single:
        s = b.get("single") or {}
        if s.get("emit_ms") is not None and s["emit_ms"] > th["emit_ms_max"]:
            v.append("emit_ms %.1f > %.1f" % (s["emit_ms"], th["emit_ms_max"]))
        if (s.get("emit_rss_mb") is not None
                and s["emit_rss_mb"] > th["emit_rss_mb_max"]):
            v.append("emit_rss_mb %.1f > %.1f" %
                     (s["emit_rss_mb"], th["emit_rss_mb_max"]))
        if (s.get("size_ratio") is not None
                and s["size_ratio"] > th["size_ratio_max"]):
            v.append("size_ratio %.2f > %.2f" %
                     (s["size_ratio"], th["size_ratio_max"]))
        if s.get("forbidden_hits", 0) > th["forbidden_hits_max"]:
            v.append("forbidden_hits %d > %d %s" %
                     (s.get("forbidden_hits", 0), th["forbidden_hits_max"],
                      s.get("forbidden_detail", {})))
        if s.get("cc_ms") is not None and s["cc_ms"] > th["cc_ms_max"]:
            v.append("cc_ms %.1f > %.1f" % (s["cc_ms"], th["cc_ms_max"]))
        if s.get("warnings", 0) > th["strict_warnings_max"]:
            v.append("strict_warnings %d > %d" %
                     (s.get("warnings", 0), th["strict_warnings_max"]))
        if s.get("run_ms") is not None and b.get("native_run_ms") is not None:
            nr = b["native_run_ms"]
            if nr < th["min_abs_ms"]:
                # 绝对差保护：native 极快时比值会被毫秒噪声放大。
                if s["run_ms"] > nr + th["min_abs_ms"]:
                    v.append("c99_run_ms %.2f > native %.2f + min_abs_ms %.2f" %
                             (s["run_ms"], nr, th["min_abs_ms"]))
            elif (s.get("run_ratio") is not None
                  and s["run_ratio"] > th["run_ratio_max"]):
                v.append("run_ratio %.2f > %.2f (native %.1f ms, c99 %.1f ms)" %
                         (s["run_ratio"], th["run_ratio_max"],
                          nr, s["run_ms"]))
    if do_perfile:
        pf = b.get("perfile") or {}
        if pf.get("emit_ms") is not None and pf["emit_ms"] > th["emit_ms_max"]:
            v.append("perfile emit_ms %.1f > %.1f" %
                     (pf["emit_ms"], th["emit_ms_max"]))
        if (pf.get("emit_rss_mb") is not None
                and pf["emit_rss_mb"] > th["emit_rss_mb_max"]):
            v.append("perfile emit_rss_mb %.1f > %.1f" %
                     (pf["emit_rss_mb"], th["emit_rss_mb_max"]))
        if (pf.get("size_ratio") is not None
                and pf["size_ratio"] > th["perfile_size_ratio_max"]):
            v.append("perfile size_ratio %.2f > %.2f" %
                     (pf["size_ratio"], th["perfile_size_ratio_max"]))
        if pf.get("forbidden_hits", 0) > th["forbidden_hits_max"]:
            v.append("perfile forbidden_hits %d > %d %s" %
                     (pf.get("forbidden_hits", 0), th["forbidden_hits_max"],
                      pf.get("forbidden_detail", {})))
        if pf.get("warnings", 0) > th["strict_warnings_max"]:
            v.append("perfile strict_warnings %d > %d" %
                     (pf.get("warnings", 0), th["strict_warnings_max"]))
    return v


def main():
    ap = argparse.ArgumentParser(description="public c6c --emit-c（std AST -> C99）性能门禁")
    ap.add_argument("--root", default=DEF_ROOT, help="仓库根（默认按脚本位置推断）")
    ap.add_argument("--c6c", default=None,
                    help="public c6c，兼作 native 基线（默认 $C6C 或 c6c/build/c6c）")
    ap.add_argument("--cc", default="cc", help="宿主 C 编译器（默认 cc）")
    ap.add_argument("--runs", type=int, default=5, help="每个测量点跑几次取最快（默认 5）")
    ap.add_argument("--thresholds", default=DEF_THRESHOLDS,
                    help="阈值 JSON（默认 c6c/bench/c99-thresholds.json）")
    ap.add_argument("--assert", dest="do_assert", action="store_true",
                    help="按阈值断言；任一门槛超限退出 1")
    ap.add_argument("--json", default=None, help="把结构化结果写成 JSON")
    ap.add_argument("--mode", choices=("single", "per-file", "both"), default="both",
                    help="测单文件、逐文件或两者（默认 both）")
    ap.add_argument("--filter", default=None,
                    help="只跑指定 bench（逗号分隔，名字不含 .c6）")
    ap.add_argument("--allow-warnings", action="store_true",
                    help="宿主 cc 不加 -Werror（仅自测用；告警仍计数）")
    ap.add_argument("--verbose", action="store_true", help="打印执行的命令")
    args = ap.parse_args()

    if args.runs < 1:
        print("c99perf: --runs 必须 >= 1", file=sys.stderr)
        return 2

    root = os.path.abspath(args.root)
    if not os.path.isdir(root):
        print("c99perf: 仓库根不存在：%s" % root, file=sys.stderr)
        return 2

    c6c_arg = args.c6c or os.environ.get("C6C") or os.path.join("c6c", "build", "c6c")
    c6c_path = resolve_tool(c6c_arg, root, "c6c")
    if c6c_path is None:
        print("c99perf: public c6c 缺失；可用 --c6c PATH 或环境变量 C6C 指定",
              file=sys.stderr)
        return 2
    if "/" in args.cc or os.sep in args.cc:
        cc_path = resolve_path(args.cc, root)
    else:
        cc_path = shutil.which(args.cc) or args.cc
    if not (os.path.isfile(cc_path) and os.access(cc_path, os.X_OK)):
        print("c99perf: 找不到可执行的宿主 cc：%s" % cc_path, file=sys.stderr)
        return 2

    th_path = resolve_path(args.thresholds, root)
    th = dict(DEFAULT_THRESHOLDS)
    if os.path.exists(th_path):
        try:
            with open(th_path, "r", encoding="utf-8") as f:
                user_th = json.load(f)
        except (OSError, ValueError) as e:
            print("c99perf: 读阈值文件失败 %s：%s" % (th_path, e), file=sys.stderr)
            return 2
        for k in DEFAULT_THRESHOLDS:
            if k in user_th:
                th[k] = user_th[k]
    elif args.do_assert:
        print("c99perf: 缺阈值文件：%s" % th_path, file=sys.stderr)
        return 2

    if not os.path.isdir(BENCH_DIR):
        print("c99perf: 缺基准语料目录：%s" % BENCH_DIR, file=sys.stderr)
        return 2
    all_names = sorted(f[:-3] for f in os.listdir(BENCH_DIR) if f.endswith(".c6"))
    if not all_names:
        print("c99perf: %s 下没有 .c6 语料" % BENCH_DIR, file=sys.stderr)
        return 2
    if args.filter:
        want = [x.strip() for x in args.filter.split(",") if x.strip()]
        unknown = [x for x in want if x not in all_names]
        if unknown:
            print("c99perf: --filter 未知 bench：%s（可用：%s）" %
                  (", ".join(unknown), ", ".join(all_names)), file=sys.stderr)
            return 2
        names = [n for n in all_names if n in want]
    else:
        names = all_names

    do_single = args.mode in ("single", "both")
    do_perfile = args.mode in ("per-file", "both")

    print("c99perf: root=%s c6c=%s（native + public --emit-c）cc=%s runs=%d mode=%s" %
          (root, c6c_path, cc_path, args.runs, args.mode))
    if args.do_assert:
        print("c99perf: thresholds=%s" % th_path)

    tmp_root = tempfile.mkdtemp(prefix="c99perf-")
    benches = []
    try:
        for name in names:
            src = os.path.join(BENCH_DIR, name + ".c6")
            src_data = _read_bytes(src)
            src_bytes = len(src_data)
            b = {
                "name": name,
                "source": os.path.relpath(src, root),
                "source_bytes": src_bytes,
                "source_lines": src_data.count(b"\n"),
                "notes": [],
                "violations": [],
            }
            btmp = os.path.join(tmp_root, name)
            os.makedirs(btmp, exist_ok=True)

            # a. 原生基线：c6c 编译同一份 bench
            #    -I BENCH_DIR：语料可用 import 模块（如 wideclosure.c6 的
            #    wide/m*.c6）；现有单文件语料没有 import，不受影响。
            native_bin = os.path.join(btmp, "native")
            nb = measure_tool([c6c_path, "-I", BENCH_DIR,
                               "-o", native_bin, src], btmp,
                              args.runs, btmp, "native-build", warmup=1,
                              verbose=args.verbose)
            b["native_build_ms"] = nb["ms"]
            native_ok = nb["ms"] is not None
            if not native_ok:
                b["violations"].append(
                    "native c6c 编译失败（rc=%s）：%s" %
                    (nb["rc"], _first_line(nb["stderr"])))
            else:
                b["native_bin_bytes"] = os.path.getsize(native_bin)

            native_run_ms = None
            native_rc = None
            native_out = b""
            if native_ok and do_single:
                nr = measure_run(native_bin, btmp, args.runs, btmp,
                                 "native-run", warmup=1, verbose=args.verbose)
                native_run_ms = nr["ms"]
                native_rc = nr["rc"]
                native_out = nr["stdout"]
                b["native_run_ms"] = native_run_ms
                b["native_rc"] = native_rc
                b["native_stdout"] = native_out.decode("utf-8", "replace")
                if native_run_ms is not None and native_run_ms < 10.0:
                    b["notes"].append(
                        "native_run_ms=%.2f < 10ms，比值受毫秒级噪声影响" %
                        native_run_ms)
                if not nr["rc_stable"]:
                    b["notes"].append("native 运行退出码不稳定")

            # b. public AST 后端：单文件模式
            if do_single:
                s = {}
                b["single"] = s
                out_c = os.path.join(btmp, "single.c")
                em = measure_tool([c6c_path, "--emit-c", "--single-c",
                                   "-I", BENCH_DIR,
                                   "-o", out_c, src], btmp, args.runs, btmp,
                                  "emit-single", warmup=1,
                                  verbose=args.verbose)
                s["emit_ms"] = em["ms"]
                s["emit_rss_mb"] = em["rss_mb"]
                if em["ms"] is None:
                    b["violations"].append(
                        "单文件发射失败（rc=%s）：%s" %
                        (em["rc"], _first_line(em["stderr"])))
                elif not os.path.exists(out_c):
                    b["violations"].append("单文件发射退出 0 但没写 %s" % out_c)
                else:
                    c_data = _read_bytes(out_c)
                    c_bytes = len(c_data)
                    s["c_bytes"] = c_bytes
                    s["c_lines"] = c_data.count(b"\n")
                    s["size_ratio"] = c_bytes / max(src_bytes, 1)
                    hits, detail = scan_forbidden(c_data)
                    s["forbidden_hits"] = hits
                    s["forbidden_detail"] = detail

                    c99_bin = os.path.join(btmp, "c99")
                    cc_cmd = [cc_path, "-std=c99", "-O2", "-pedantic",
                              "-Wall", "-Wextra"]
                    if not args.allow_warnings:
                        cc_cmd.append("-Werror")
                    cc_cmd += ["-o", c99_bin, out_c]
                    cc = measure_tool(cc_cmd, btmp, args.runs, btmp,
                                      "cc-single", warmup=1,
                                      verbose=args.verbose)
                    s["cc_ms"] = cc["ms"]
                    s["cc_ok"] = cc["ms"] is not None
                    s["warnings"] = count_warnings(cc["stderr"])
                    if not s["cc_ok"]:
                        b["violations"].append(
                            "宿主 cc 严格编译失败（rc=%s）：%s" %
                            (cc["rc"], _first_line(cc["stderr"])))
                    else:
                        s["bin_bytes"] = os.path.getsize(c99_bin)
                        cr = measure_run(c99_bin, btmp, args.runs, btmp,
                                         "c99-run", warmup=1,
                                         verbose=args.verbose)
                        s["run_ms"] = cr["ms"]
                        s["run_rss_mb"] = cr["rss_mb"]
                        s["rc"] = cr["rc"]
                        s["stdout"] = cr["stdout"].decode("utf-8", "replace")
                        if cr["ms"] is None:
                            b["violations"].append(
                                "c99 生成的可执行文件运行失败（rc=%s）" % cr["rc"])
                        if not cr["rc_stable"]:
                            b["violations"].append("c99 运行退出码不稳定")
                        if native_ok and native_run_ms is not None:
                            s["rc_match"] = (cr["rc"] == native_rc)
                            s["stdout_match"] = (cr["stdout"] == native_out)
                            if not s["rc_match"]:
                                b["violations"].append(
                                    "退出码不一致：native=%s c99=%s" %
                                    (native_rc, cr["rc"]))
                            if not s["stdout_match"]:
                                b["violations"].append("stdout 不一致")
                        else:
                            s["rc_match"] = None
                            s["stdout_match"] = None
                        if (native_ok and native_run_ms is not None
                                and cr["ms"] is not None):
                            s["run_ratio"] = cr["ms"] / max(native_run_ms, 1.0)
                            s["total_ms"] = ((em["ms"] or 0.0)
                                             + (cc["ms"] or 0.0) + cr["ms"])
                        else:
                            s["run_ratio"] = None
                            s["total_ms"] = None

            # c. public AST 后端：逐文件模式
            if do_perfile:
                pf = {}
                b["perfile"] = pf
                pf_dir = os.path.join(btmp, "perfile")
                os.makedirs(pf_dir, exist_ok=True)
                em = measure_tool([c6c_path, "--emit-c", "-I", BENCH_DIR,
                                   "-o", pf_dir + os.sep, src], btmp,
                                  args.runs, btmp, "emit-perfile", warmup=1,
                                  verbose=args.verbose)
                pf["emit_ms"] = em["ms"]
                pf["emit_rss_mb"] = em["rss_mb"]
                if em["ms"] is None:
                    b["violations"].append(
                        "逐文件发射失败（rc=%s）：%s" %
                        (em["rc"], _first_line(em["stderr"])))
                else:
                    cfiles = []
                    for dirpath, dirnames, filenames in os.walk(pf_dir):
                        dirnames.sort()
                        for fn in sorted(filenames):
                            if fn.endswith(".c"):
                                cfiles.append(os.path.join(dirpath, fn))
                    cfiles.sort()
                    pf["files"] = [os.path.relpath(p, pf_dir) for p in cfiles]
                    pf["file_count"] = len(cfiles)
                    if not cfiles:
                        b["violations"].append(
                            "逐文件发射退出 0 但没有生成任何 .c（%s）" % pf_dir)
                    total_bytes = 0
                    hits_total = 0
                    hits_detail = {}
                    warnings_total = 0
                    all_ok = True
                    for cf in cfiles:
                        data = _read_bytes(cf)
                        total_bytes += len(data)
                        h, d = scan_forbidden(data)
                        hits_total += h
                        for k, v in d.items():
                            hits_detail[k] = hits_detail.get(k, 0) + v
                        obj = cf + ".o"
                        cc_cmd = [cc_path, "-std=c99", "-O2", "-pedantic",
                                  "-Wall", "-Wextra"]
                        if not args.allow_warnings:
                            cc_cmd.append("-Werror")
                        cc_cmd += ["-I", os.path.dirname(cf), "-I", pf_dir,
                                   "-c", cf, "-o", obj]
                        if args.verbose:
                            print("c99perf: [cc-perfile] " + " ".join(cc_cmd))
                        p = subprocess.run(cc_cmd, cwd=btmp,
                                           stdout=subprocess.PIPE,
                                           stderr=subprocess.PIPE)
                        err = p.stderr.decode("utf-8", "replace")
                        warnings_total += count_warnings(err)
                        if p.returncode != 0:
                            all_ok = False
                            b["violations"].append(
                                "逐文件 C 严格编译失败：%s（%s）" %
                                (os.path.relpath(cf, pf_dir),
                                 _first_line(err)))
                    pf["c_bytes"] = total_bytes
                    pf["size_ratio"] = total_bytes / max(src_bytes, 1)
                    pf["forbidden_hits"] = hits_total
                    pf["forbidden_detail"] = hits_detail
                    pf["cc_ok"] = all_ok
                    pf["warnings"] = warnings_total

            if args.do_assert:
                b["violations"].extend(check_thresholds(b, th, do_single, do_perfile))
            b["result"] = "PASS" if not b["violations"] else "FAIL"
            benches.append(b)
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)

    # 人类可读汇总表
    if do_single:
        print("c99perf: 单文件模式（生成 C -> 宿主 cc -std=c99 -O2 严格编译 -> 运行）")
        print("c99perf: %-8s %9s %9s %6s %8s %8s %8s %10s %5s %6s %8s %s" %
              ("bench", "native_ms", "c99_ms", "ratio", "emit_ms", "emit_MB",
               "cc_ms", "size_ratio", "warn", "forbid", "total_ms", "result"))
        for b in benches:
            s = b.get("single") or {}
            print("c99perf: %-8s %9s %9s %6s %8s %8s %8s %10s %5s %6s %8s %s" %
                  (b["name"],
                   fmt_num(b.get("native_run_ms")),
                   fmt_num(s.get("run_ms")),
                   fmt_num(s.get("run_ratio"), "%.2f"),
                   fmt_num(s.get("emit_ms")),
                   fmt_num(s.get("emit_rss_mb"), "%.0f"),
                   fmt_num(s.get("cc_ms")),
                   fmt_num(s.get("size_ratio"), "%.2f"),
                   str(s.get("warnings", "n/a")),
                   str(s.get("forbidden_hits", "n/a")),
                   fmt_num(s.get("total_ms")),
                   b["result"]))
    if do_perfile:
        print("c99perf: 逐文件模式（生成 .c 逐个严格编译一次；不计时）")
        print("c99perf: %-8s %5s %9s %6s %8s %5s %6s %s" %
              ("bench", "files", "bytes", "ratio", "emit_ms", "warn",
               "forbid", "compile"))
        for b in benches:
            pf = b.get("perfile") or {}
            print("c99perf: %-8s %5s %9s %6s %8s %5s %6s %s" %
                  (b["name"],
                   str(pf.get("file_count", "n/a")),
                   str(pf.get("c_bytes", "n/a")),
                   fmt_num(pf.get("size_ratio"), "%.2f"),
                   fmt_num(pf.get("emit_ms")),
                   str(pf.get("warnings", "n/a")),
                   str(pf.get("forbidden_hits", "n/a")),
                   "ok" if pf.get("cc_ok") else "FAIL"))

    violations = []
    for b in benches:
        for v in b["violations"]:
            violations.append("%s: %s" % (b["name"], v))
        for n in b["notes"]:
            print("c99perf: 注意 %s: %s" % (b["name"], n))

    report = {
        "tool": "c99perf",
        "root": root,
        "c6c": c6c_path,
        "emit_commands": {
            "single": [c6c_path, "--emit-c", "--single-c", "-I", BENCH_DIR],
            "per-file": [c6c_path, "--emit-c", "-I", BENCH_DIR],
        },
        "cc": cc_path,
        "runs": args.runs,
        "mode": args.mode,
        "allow_warnings": args.allow_warnings,
        "thresholds_path": th_path if os.path.exists(th_path) else None,
        "thresholds": th if args.do_assert else None,
        "machine": {
            "cpu": platform.processor() or platform.machine(),
            "cores": os.cpu_count(),
            "python": platform.python_version(),
        },
        "benches": benches,
        "violations": violations,
        "passed": len(violations) == 0,
    }
    if args.json:
        out_dir = os.path.dirname(os.path.abspath(args.json))
        if out_dir:
            os.makedirs(out_dir, exist_ok=True)
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(report, f, indent=2, ensure_ascii=False)
        print("c99perf: 写入 %s" % args.json)

    if violations:
        print("c99perf: 失败项：", file=sys.stderr)
        for v in violations:
            print("  - " + v, file=sys.stderr)
    passed_count = sum(1 for b in benches if b["result"] == "PASS")
    ran_modes = []
    if do_single:
        ran_modes.append("public --emit-c --single-c")
    if do_perfile:
        ran_modes.append("public --emit-c 真实 per-file")
    print("c99perf: %d/%d PASS（%s均真跑）" %
          (passed_count, len(benches), " + ".join(ran_modes)))
    if args.do_assert:
        if violations:
            print("c99perf: 断言失败", file=sys.stderr)
            return 1
        print("c99perf: 断言通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
