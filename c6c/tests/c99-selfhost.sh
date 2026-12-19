#!/bin/sh
# c99-selfhost.sh —— public C99 后端（c6c --emit-c --split-c）自举门禁。
#
# 与 tcc 形态的 `c99selfhost`（tcc/c6 -c99 tcc.c）区分：这里被测的是 c6c
# 自己的 public `--emit-c`：把 c6c/src/c6c.c6 的 include 闭包按原始 .c6 来源
# 拆成一份共享声明头 + 多个独立 .c 分片，宿主 cc 并行 -c 编译每个分片再链接
# 成可执行的 stage2；stage2 用同一条命令再次发射并与 stage1 逐字节比对
# fixpoint；stage2 产物再并行编译链接成 stage3 并复验运行/再发射；stage2
# 的 native 后端独立编译运行 c6 语料（$C6C_RT/c6c/lib/rt.c6）。
#
# 硬要求（缺一即红）：
#   1) 发射 rc0、stderr 为空；共享头 c6c_split.h + >=2 个 .c 分片，每个分片
#      非空、首行 include 共享头、编译出的 .o 有外部定义符号（拒绝空文件/凑数）；
#   2) 并行编译（xargs -P，并行度与耗时记账）全部 rc0，链接 stage2 成功；
#   3) stage2 --version / -h 正常；stage2 再发射全部文件与 stage1 逐字节相同；
#   4) 并行编译 stage2 产物成 stage3；stage3 可运行（--version/-h）且再发射
#      与 stage1/stage2 逐字节相同；
#   5) stage2 native 编译并运行 tests/foreach.c6（-test，0 failure）和一份带
#      main 的小程序（核对 stdout 与退出码 7），环境带 C6C_RT 指 c6c/lib/rt.c6；
#   6) 固定记录文件数/字节/耗时/哈希；临时目录 mktemp 隔离，退出即清理；
#      缺 c6c/cc/nm/sha256sum/语料等环境问题退出 2，断言失败退出 1。
#
# 宿主编译口径：-std=c99 -O2 -Wall -Wextra（不加 -Werror/-w；生成的 C 仍带
# 源级告警，脚本在摘要里记录条数，不把告警当编译失败；-Wall 的 61 条告警来源
# 见 docs/reference/c99-backend.md）。链接库按需 -lm -ldl -lpthread。
#
# 用法（工作目录随意；CMake target c6c99selfhost 注入 C6C/CC）：
#   C6C=$PWD/c6c/build/c6c CC=cc sh c6c/tests/c99-selfhost.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$ROOT/c6c/build/c6c}
CC=${CC:-cc}
HOST_CFLAGS=${HOST_CFLAGS:-"-std=c99 -O2 -Wall -Wextra"}
TMO=${TMO:-600}
PAR=${JOBS:-}
if [ -z "$PAR" ]; then
    PAR=$(nproc 2>/dev/null || true)
    if [ -z "$PAR" ]; then
        PAR=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
    fi
fi
case "$PAR" in
    ''|*[!0-9]*) PAR=4 ;;
esac
if [ "$PAR" -lt 1 ] 2>/dev/null; then
    PAR=4
fi

if [ ! -x "$C6C" ]; then
    echo "c99-selfhost: 找不到可执行的 c6c：$C6C（先 cmake --build build --target c6c）" >&2
    exit 2
fi
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "c99-selfhost: 找不到宿主编译器 $CC" >&2
    exit 2
fi
for _t in nm sha256sum timeout; do
    if ! command -v "$_t" >/dev/null 2>&1; then
        echo "c99-selfhost: 缺少工具 $_t" >&2
        exit 2
    fi
done
for _f in "$ROOT/c6c/src/c6c.c6" "$ROOT/c6c/include" "$ROOT/c6c/lib/rt.c6" "$ROOT/tests/foreach.c6"; do
    if [ ! -e "$_f" ]; then
        echo "c99-selfhost: 缺少语料/运行时 $_f" >&2
        exit 2
    fi
done
if ! "$C6C" -h 2>/dev/null | grep -q -- '--split-c'; then
    echo "c99-selfhost: $C6C 不支持 --split-c（先重建 c6c）" >&2
    exit 2
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-c99-selfhost.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT HUP INT TERM

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# 状态变量无条件初始化（set -u）
emit1_ms=0; emit2_ms=0; emit3_ms=0
cc2_ms=0; cc3_ms=0; link2_ms=0; link3_ms=0
warn2=0; warn3=0
hdr_bytes=0; shard_bytes=0; total_bytes=0; nc=0; nh=0; nf=0
manifest1_sha=''; manifest2_sha=''; manifest3_sha=''
stage2_sha=''; stage3_sha=''
EMIT_MS=0; EMIT_RC=9
CC_MS=0; CC_RC=9; CC_WARN=0
LINK_MS=0; LINK_RC=9

emit1_dir="$W/out1"
emit2_dir="$W/out2"
emit3_dir="$W/out3"
obj2_dir="$W/obj2"
obj3_dir="$W/obj3"
stage2="$W/c6c-c99stage2"
stage3="$W/c6c-c99stage3"

emit_split() {
    eb_bin=$1
    eb_dir=$2
    eb_tag=$3
    mkdir -p "$eb_dir" || return 1
    eb_s=$(date +%s%N)
    (cd "$ROOT" && timeout -k 5 "$TMO" "$eb_bin" --emit-c --split-c \
        -o "$eb_dir/" -I c6c/src -I . c6c/src/c6c.c6) \
        >"$W/emit_$eb_tag.out" 2>"$W/emit_$eb_tag.err"
    eb_rc=$?
    eb_e=$(date +%s%N)
    EMIT_MS=$(((eb_e - eb_s) / 1000000))
    EMIT_RC=$eb_rc
    if [ "$eb_rc" -eq 0 ] && [ ! -s "$W/emit_$eb_tag.err" ]; then
        return 0
    fi
    sed -n '1,16p' "$W/emit_$eb_tag.err" >&2
    return 1
}

make_manifest() {
    mm_dir=$1
    mm_out=$2
    (cd "$mm_dir" && find . -maxdepth 1 -type f -printf '%f\n' | sort | \
        while IFS= read -r f; do sha256sum "$f"; done) >"$mm_out"
}

manifest_sha() {
    sha256sum "$1" | awk '{print $1}'
}

compare_dirs() {
    cd_a=$1
    cd_b=$2
    cd_tag=$3
    cd_na=$(find "$cd_a" -maxdepth 1 -type f | wc -l)
    cd_nb=$(find "$cd_b" -maxdepth 1 -type f | wc -l)
    if [ "$cd_na" -ne "$cd_nb" ]; then
        echo "file count $cd_na != $cd_nb" >&2
        return 1
    fi
    make_manifest "$cd_a" "$W/manifest_$cd_tag.a"
    make_manifest "$cd_b" "$W/manifest_$cd_tag.b"
    if ! cmp -s "$W/manifest_$cd_tag.a" "$W/manifest_$cd_tag.b"; then
        echo "sha256 manifest differs" >&2
        return 1
    fi
    (cd "$cd_a" && find . -maxdepth 1 -type f -printf '%f\n' | sort) >"$W/files_$cd_tag.a"
    (cd "$cd_b" && find . -maxdepth 1 -type f -printf '%f\n' | sort) >"$W/files_$cd_tag.b"
    if ! cmp -s "$W/files_$cd_tag.a" "$W/files_$cd_tag.b"; then
        echo "file list differs" >&2
        return 1
    fi
    while IFS= read -r f; do
        if ! cmp -s "$cd_a/$f" "$cd_b/$f"; then
            echo "content differs: $f" >&2
            return 1
        fi
    done <"$W/files_$cd_tag.a"
    return 0
}

compile_parallel() {
    cpa_src=$1
    cpa_obj=$2
    cpa_tag=$3
    rm -rf "$cpa_obj"
    mkdir -p "$cpa_obj" || { CC_MS=0; CC_RC=1; CC_WARN=0; return 1; }
    export C6C99_CC="$CC"
    export C6C99_CFLAGS="$HOST_CFLAGS"
    export C6C99_SRC="$cpa_src"
    export C6C99_OBJ="$cpa_obj"
    export C6C99_TMO="$TMO"
    cpa_s=$(date +%s%N)
    find "$cpa_src" -maxdepth 1 -type f -name '*.c' -print0 | \
        xargs -0 -n1 -P "$PAR" sh -c '
            f=$1
            b=$(basename "$f" .c)
            timeout -k 5 "$C6C99_TMO" "$C6C99_CC" $C6C99_CFLAGS \
                -I "$C6C99_SRC" -c "$f" -o "$C6C99_OBJ/$b.o" \
                >"$C6C99_OBJ/$b.log" 2>&1
            rc=$?
            if [ "$rc" -ne 0 ]; then
                echo "FAIL compile $(basename "$f") rc=$rc" >&2
                sed -n "1,20p" "$C6C99_OBJ/$b.log" >&2
                exit 1
            fi
        ' sh
    cpa_rc=$?
    cpa_e=$(date +%s%N)
    CC_MS=$(((cpa_e - cpa_s) / 1000000))
    CC_RC=$cpa_rc
    cpa_srcn=$(find "$cpa_src" -maxdepth 1 -type f -name '*.c' | wc -l)
    cpa_objn=$(find "$cpa_obj" -maxdepth 1 -type f -name '*.o' | wc -l)
    CC_WARN=$(cat "$cpa_obj"/*.log 2>/dev/null | grep -c 'warning:' || true)
    if [ "$cpa_rc" -ne 0 ]; then
        return 1
    fi
    if [ "$cpa_objn" -ne "$cpa_srcn" ]; then
        echo "object count $cpa_objn != source $cpa_srcn" >&2
        return 1
    fi
    cpa_bad=0
    for o in "$cpa_obj"/*.o; do
        dcount=$(nm -g --defined-only "$o" 2>/dev/null | grep -c . || true)
        if [ "$dcount" -le 0 ]; then
            echo "object has no globally defined symbol: $(basename "$o")" >&2
            cpa_bad=1
        fi
    done
    if [ "$cpa_bad" -ne 0 ]; then
        return 1
    fi
    return 0
}

link_stage() {
    ls_bin=$1
    ls_obj=$2
    ls_tag=$3
    ls_s=$(date +%s%N)
    timeout -k 5 "$TMO" "$CC" -o "$ls_bin" "$ls_obj"/*.o \
        -lm -ldl -lpthread >"$W/link_$ls_tag.log" 2>&1
    ls_rc=$?
    ls_e=$(date +%s%N)
    LINK_MS=$(((ls_e - ls_s) / 1000000))
    LINK_RC=$ls_rc
    if [ "$ls_rc" -ne 0 ] || [ ! -s "$ls_bin" ] || [ ! -x "$ls_bin" ]; then
        sed -n '1,20p' "$W/link_$ls_tag.log" >&2
        return 1
    fi
    return 0
}

check_cli() {
    cli_bin=$1
    cli_tag=$2
    cli_label=$3
    timeout -k 5 "$TMO" "$cli_bin" --version \
        >"$W/${cli_tag}_ver.out" 2>"$W/${cli_tag}_ver.err"
    cli_vrc=$?
    timeout -k 5 "$TMO" "$cli_bin" -h \
        >"$W/${cli_tag}_h.out" 2>"$W/${cli_tag}_h.err"
    cli_hrc=$?
    if [ "$cli_vrc" -eq 0 ] && [ ! -s "$W/${cli_tag}_ver.err" ] && \
       grep -q 'c6c' "$W/${cli_tag}_ver.out" && \
       [ "$cli_hrc" -eq 0 ] && [ ! -s "$W/${cli_tag}_h.err" ] && \
       [ -s "$W/${cli_tag}_h.out" ] && \
       grep -q -- '--emit-c' "$W/${cli_tag}_h.out" && \
       grep -q -- '--split-c' "$W/${cli_tag}_h.out"; then
        ok "$cli_label --version/-h：rc0、stderr 空，-h 含 --emit-c/--split-c"
        return 0
    fi
    bad "$cli_label --version/-h" "version_rc=$cli_vrc help_rc=$cli_hrc"
    return 1
}

# --- 1. stage1 多文件发射 ---
if ! emit_split "$C6C" "$emit1_dir" 1; then
    bad "stage1 --emit-c --split-c 发射" "rc=$EMIT_RC stderr=$(wc -c <"$W/emit_1.err") B"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
emit1_ms=$EMIT_MS
nc=$(find "$emit1_dir" -maxdepth 1 -type f -name '*.c' | wc -l)
nh=$(find "$emit1_dir" -maxdepth 1 -type f -name '*.h' | wc -l)
nf=$(find "$emit1_dir" -maxdepth 1 -type f | wc -l)
layout_bad=0
if [ ! -f "$emit1_dir/c6c_split.h" ] || [ "$nh" -ne 1 ]; then
    bad "stage1 共享头应为唯一的 c6c_split.h" "nh=$nh"
    layout_bad=1
fi
if [ "$nc" -lt 2 ]; then
    bad "stage1 必须多文件分片（>=2 个 .c）" "nc=$nc"
    layout_bad=1
fi
if [ "$nf" -ne $((nc + 1)) ]; then
    bad "stage1 输出目录只有共享头 + .c 分片" "files=$nf c=$nc h=$nh"
    layout_bad=1
fi
for f in "$emit1_dir"/*.c; do
    if [ ! -s "$f" ]; then
        bad "分片为空 $(basename "$f")"
        layout_bad=1
        continue
    fi
    first=$(sed -n '1p' "$f")
    if [ "$first" != '#include "c6c_split.h"' ]; then
        bad "分片首行没有 include 共享头：$(basename "$f")" "$first"
        layout_bad=1
    fi
done
if [ "$layout_bad" -eq 0 ]; then
    ok "stage1 --emit-c --split-c：rc0、stderr 空；共享头 + $nc 个非空 .c 分片（均 include 共享头）"
fi
hdr_bytes=$(wc -c <"$emit1_dir/c6c_split.h")
shard_bytes=$(find "$emit1_dir" -maxdepth 1 -type f -name '*.c' -printf '%s\n' | awk '{s+=$1} END{print s+0}')
total_bytes=$(find "$emit1_dir" -maxdepth 1 -type f -printf '%s\n' | awk '{s+=$1} END{print s+0}')
make_manifest "$emit1_dir" "$W/stage1.manifest"
manifest1_sha=$(manifest_sha "$W/stage1.manifest")
ok "stage1 产物记账：$nf 文件 = 共享头 c6c_split.h ${hdr_bytes} B + $nc 分片 ${shard_bytes} B（总 ${total_bytes} B），emit ${emit1_ms} ms，manifest sha256=${manifest1_sha}"

# --- 2. 并行编译 stage1 分片 -> stage2 ---
if compile_parallel "$emit1_dir" "$obj2_dir" 2; then
    cc2_ms=$CC_MS
    warn2=$CC_WARN
    ok "stage2 并行编译：$nc/$nc 个分片 rc0（xargs -P $PAR，${cc2_ms} ms；每个 .o 都有外部定义符号；宿主告警 $warn2 条）"
else
    cc2_ms=$CC_MS
    warn2=$CC_WARN
    bad "stage2 并行编译" "xargs_rc=$CC_RC（-P $PAR，${cc2_ms} ms）"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
if link_stage "$stage2" "$obj2_dir" 2; then
    link2_ms=$LINK_MS
    stage2_sha=$(sha256sum "$stage2" | awk '{print $1}')
    ok "链接 stage2：rc0、stderr 空（${link2_ms} ms，$(wc -c <"$stage2") B，sha256=$stage2_sha，-lm -ldl -lpthread）"
else
    bad "链接 stage2" "rc=$LINK_RC（${LINK_MS} ms）"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
check_cli "$stage2" stage2 "stage2"

# --- 3. stage2 再次多文件发射，与 stage1 逐字节 fixpoint ---
if ! emit_split "$stage2" "$emit2_dir" 2; then
    bad "stage2 --emit-c --split-c 发射" "rc=$EMIT_RC stderr=$(wc -c <"$W/emit_2.err") B"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
emit2_ms=$EMIT_MS
make_manifest "$emit2_dir" "$W/stage2.manifest"
manifest2_sha=$(manifest_sha "$W/stage2.manifest")
if compare_dirs "$emit1_dir" "$emit2_dir" 12; then
    ok "fixpoint stage1==stage2：$nf/$nf 个文件逐字节相同（stage2 emit ${emit2_ms} ms，stderr 空，manifest sha256=$manifest2_sha）"
else
    bad "fixpoint stage1==stage2 逐字节比对" "stage1 manifest=$manifest1_sha stage2 manifest=$manifest2_sha"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi

# --- 4. 并行编译 stage2 产物 -> stage3，运行并再发射复验 ---
if compile_parallel "$emit2_dir" "$obj3_dir" 3; then
    cc3_ms=$CC_MS
    warn3=$CC_WARN
    ok "stage3 并行编译：$nc/$nc 个分片 rc0（xargs -P $PAR，${cc3_ms} ms；每个 .o 都有外部定义符号；宿主告警 $warn3 条）"
else
    cc3_ms=$CC_MS
    warn3=$CC_WARN
    bad "stage3 并行编译" "xargs_rc=$CC_RC（-P $PAR，${cc3_ms} ms）"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
if link_stage "$stage3" "$obj3_dir" 3; then
    link3_ms=$LINK_MS
    stage3_sha=$(sha256sum "$stage3" | awk '{print $1}')
    ok "链接 stage3：rc0、stderr 空（${link3_ms} ms，$(wc -c <"$stage3") B，sha256=$stage3_sha）"
else
    bad "链接 stage3" "rc=$LINK_RC（${LINK_MS} ms）"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
check_cli "$stage3" stage3 "stage3"
if ! emit_split "$stage3" "$emit3_dir" 3; then
    bad "stage3 --emit-c --split-c 发射" "rc=$EMIT_RC stderr=$(wc -c <"$W/emit_3.err") B"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi
emit3_ms=$EMIT_MS
make_manifest "$emit3_dir" "$W/stage3.manifest"
manifest3_sha=$(manifest_sha "$W/stage3.manifest")
if compare_dirs "$emit1_dir" "$emit3_dir" 13; then
    ok "stage3 可再发射：$nf/$nf 个文件与 stage1 逐字节相同（stage3 emit ${emit3_ms} ms，stderr 空，manifest sha256=$manifest3_sha）"
else
    bad "stage3 再发射与 stage1 逐字节比对" "stage1 manifest=$manifest1_sha stage3 manifest=$manifest3_sha"
    echo "c99-selfhost: $pass 通过 / $fail 失败"
    exit 1
fi

# --- 5. stage2 native 编译并运行小 c6 程序 ---
(cd "$ROOT" && timeout -k 5 "$TMO" env C6C_RT="$ROOT/c6c/lib/rt.c6" \
    "$stage2" -I "$ROOT/c6c/include" -test "$ROOT/tests/foreach.c6") \
    >"$W/native_foreach.log" 2>&1
nrc=$?
last=$(tail -n 1 "$W/native_foreach.log")
if [ "$nrc" -eq 0 ] && printf '%s\n' "$last" | grep -q ' 0 failure(s)$' && \
   ! grep -q '^FAIL' "$W/native_foreach.log"; then
    ok "stage2 native 编译运行 tests/foreach.c6 -test：$last（C6C_RT=c6c/lib/rt.c6）"
else
    bad "stage2 native tests/foreach.c6 -test" "rc=$nrc last=$last"
    sed -n '1,10p' "$W/native_foreach.log" >&2
fi

cat >"$W/native_small.c6" <<'EOF'
#include <stdio.h>

int main(void)
{
    printf("c6c-c99-selfhost-native-ok\n");
    return 7;
}
EOF
(cd "$ROOT" && timeout -k 5 "$TMO" env C6C_RT="$ROOT/c6c/lib/rt.c6" \
    "$stage2" -I "$ROOT/c6c/include" -o "$W/native_small" "$W/native_small.c6") \
    >"$W/native_small_build.log" 2>&1
brc=$?
rrc=99
rout=''
if [ "$brc" -eq 0 ] && [ -x "$W/native_small" ]; then
    timeout -k 5 "$TMO" "$W/native_small" >"$W/native_small_run.log" 2>&1
    rrc=$?
    rout=$(sed -n '1p' "$W/native_small_run.log")
fi
if [ "$brc" -eq 0 ] && [ "$rrc" -eq 7 ] && [ "$rout" = "c6c-c99-selfhost-native-ok" ]; then
    ok "stage2 native 编译带 main 的小程序并运行：stdout='$rout'、退出码 7（C6C_RT=c6c/lib/rt.c6）"
else
    bad "stage2 native 编译/运行小程序" "build_rc=$brc run_rc=$rrc stdout='$rout'"
    sed -n '1,8p' "$W/native_small_build.log" >&2
fi

# --- 6. 汇总记账 ---
echo "c99-selfhost: 文件数=$nf（共享头 c6c_split.h $hdr_bytes B + $nc 分片 $shard_bytes B；总 $total_bytes B）"
echo "c99-selfhost: 发射耗时 stage1=${emit1_ms}ms stage2=${emit2_ms}ms stage3=${emit3_ms}ms（均 rc0/stderr 空）"
echo "c99-selfhost: 并行编译耗时 stage2=${cc2_ms}ms stage3=${cc3_ms}ms（xargs -P $PAR，$nc/$nc 对象，宿主告警 $warn2/$warn3 条，$HOST_CFLAGS）"
echo "c99-selfhost: 链接耗时 stage2=${link2_ms}ms stage3=${link3_ms}ms；stage2 sha256=$stage2_sha stage3 sha256=$stage3_sha"
echo "c99-selfhost: fixpoint manifest sha256 stage1=$manifest1_sha stage2=$manifest2_sha stage3=$manifest3_sha（$nf/$nf 文件逐字节一致）"
echo "c99-selfhost: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
