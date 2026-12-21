#!/bin/bash
# kernel-vmlinux.sh —— 验证 c6c 能编 Linux 内核，并把 c6c .o 链接进 vmlinux 正常启动。
#
# 两层口径（别读成"c6c 能一键编整个内核"）：
#   * 阶段 A（全量 TU 编译）：从 kbuild 为每个对象留下的 .o.cmd 里取该 TU 真实的
#     -I/-D/-include，用 c6c（开 C6C_KERNEL_DCE=1）把 kbuild 实际编译的每个内核 C
#     TU 编成 .o，只编译不链接；32 位 compat vdso（-m32）不走 x86-64 c6c，单独计数。
#     量的是 CC 角色。默认 SKIP_ALL_TU=1 只跑阶段 B；SKIP_ALL_TU=0 启用阶段 A：
#     本机 6.12 全量实测 PASS=2781 / FAIL=89（失败全部落在 drivers/gpu/drm/i915，
#     来自 _Generic 限定符 / 复合字面量常量语境等前端已知缺口），FAIL>0 如实 exit 1。
#   * 阶段 B（链接 + 启动）：把其中一批"无 inline 符号泄漏"的 .c 用 c6c 重编成
#     ET_REL .o，替换 gcc 的对应 .o，再走 kbuild 正常链接出 vmlinux/bzImage。
#   * 判据：qemu 启动后打印 Linux version、初始化 console 与网络协议栈、走到
#     与 gcc 基线相同的 VFS panic（本环境无 rootfs，这是预期终点）。
#     阶段 B 证明 c6c 的 .o 与内核链接器 / 链接脚本 ABI 兼容、链接出的内核功能正常；
#     它不是"全部内核 TU 都进 vmlinux"——inline/symbol/objtool 限制仍在，见 KNOWN LIMITS。
#
# 前置：
#   * 内核源码在 $K（默认 /tmp/linux-$KERNEL_VERSION，即 /tmp/linux-6.12），已
#     make olddefconfig + 至少构建过一次 gcc 基线 vmlinux/bzImage（需 libelf-dev
#     编 objtool）。$K 不存在时脚本会自动下载并构建基线。
#   * qemu-system-x86_64 + pc-bios rom（默认 /usr/share/qemu 缺 rom 会忽略
#     -kernel 直接走 BIOS；android SDK 那份能用）。CI 会备好 /usr/share/qemu/bios.bin。
#   * $C6C 是 c6c 可执行文件（默认 ./c6c/build/c6c）。
#   * QEMU_TIMEOUT 控制 qemu 启动等待秒数（默认 60；CI 也设 60）。正常负载下内核
#     ~5 s 走到 VFS panic 并由 -no-reboot 自行退出；60 s 给并发/慢机留余量。
#   * KERNEL_JOBS 控制阶段 A 并行 TU 编译与 kbuild 链接并行度（默认 min(nproc,8)）。
#   * KERNEL_NO_DOWNLOAD=1 禁用自动下载；KERNEL_TARBALL= 指定缓存/已有 tarball；
#     KERNEL_SHA256 校验 tarball（6.12 默认带 kernel.org 官方 sha256）；已有 tarball
#     校验通过即复用。KERNEL_URL 失败会试 KERNEL_FALLBACK_URLS（默认 edge/USTC 两个
#     kernel.org 镜像，仅默认 .tar.xz 口径）；境外下载慢时可设
#     KERNEL_PROXY=http://localhost:2334 或 HTTPS_PROXY。
#
# 用法：
#   K=/path/to/linux C6C=/path/to/c6c QEMU_BIOS=/path/to/pc-bios \
#       bash c6c/tests/kernel-vmlinux.sh
#
# KNOWN LIMITS（为什么阶段 B 只替换少数 TU）：
#   c6c 不做内联优化，内核头文件里大量 static/extern inline 会全量发射成全局符号，
#   `native_save_fl` 等与真实定义 multiple definition；文件作用域 static 与 inline
#   符号本地化、函数级 DCE（C6C_KERNEL_DCE=1）已缓解，但链接期 objtool 标注仍有限制。
#   纯数据表 TU（ctype/clz_tab）和简单函数 TU（div64/int_pow/int_sqrt/uuid）不触发，
#   可安全替换。阶段 A 只编不链，因此能覆盖全部 x86-64 TU 而不受这些链接期限制；
#   32 位 compat vdso 用 -m32 构建，c6c 是 x86-64 编译器，不纳入阶段 A 计分。

# 注意：本脚本在 set -e 下运行，且调用方可能导出 SHELLOPTS=pipefail。
# 所有 grep -c / grep|head / grep -q 判据都要显式兜住"零命中退出 1"或
# "上游被 SIGPIPE 杀"的退出码，不能让 set -e 把脚本静默终止（那样连 FAIL 行都不打）。
set -e
KERNEL_VERSION=${KERNEL_VERSION:-6.12}
K=${K:-/tmp/linux-${KERNEL_VERSION}}
C6C=${C6C:-./c6c/build/c6c}
QEMU=${QEMU:-qemu-system-x86_64}
QEMU_BIOS=${QEMU_BIOS:-/persistent/home/winger/sdk/android-sdk/emulator/lib/pc-bios}
QEMU_TIMEOUT=${QEMU_TIMEOUT:-60}
SKIP_ALL_TU=${SKIP_ALL_TU:-1}
# 自动下载：K 不存在时，从 KERNEL_URL 下载并解压到 $K。
# 默认用真实存在的 6.12 稳定版（7.4-rc3 是预置版本，kernel.org 无公开 tarball）。
# 默认取 .tar.xz（比 .tar.gz 小）；设 KERNEL_NO_DOWNLOAD=1 可禁用下载（纯用现成 K）。
KERNEL_URL=${KERNEL_URL:-https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${KERNEL_VERSION}.tar.xz}
case "$KERNEL_URL" in
    *.tar.xz) DEF_FALLBACKS="https://mirrors.edge.kernel.org/pub/linux/kernel/v6.x/linux-${KERNEL_VERSION}.tar.xz https://mirrors.ustc.edu.cn/kernel.org/linux/kernel/v6.x/linux-${KERNEL_VERSION}.tar.xz" ;;
    *) DEF_FALLBACKS="" ;;
esac
KERNEL_FALLBACK_URLS=${KERNEL_FALLBACK_URLS:-$DEF_FALLBACKS}
KERNEL_NO_DOWNLOAD=${KERNEL_NO_DOWNLOAD:-0}
KERNEL_PROXY=${KERNEL_PROXY:-}
KERNEL_DOWNLOAD_TIMEOUT=${KERNEL_DOWNLOAD_TIMEOUT:-900}
if [ -z "${KERNEL_SHA256+x}" ]; then
    case "$KERNEL_VERSION" in
        6.12) KERNEL_SHA256=b1a2562be56e42afb3f8489d4c2a7ac472ac23098f1ef1c1e40da601f54625eb ;;
        *) KERNEL_SHA256="" ;;
    esac
fi
if [ -z "${KERNEL_JOBS:-}" ]; then
    KERNEL_JOBS=$(nproc 2>/dev/null || echo 4)
    [ "$KERNEL_JOBS" -gt 8 ] && KERNEL_JOBS=8
fi
case "$KERNEL_JOBS" in ''|*[!0-9]*|0) KERNEL_JOBS=8 ;; esac

# 外层 make（cmake --build 的 MAKESILENT=-s / jobserver）会把 -s 等通过 MAKEFLAGS
# 传进来；不清理时 kbuild 静默，link.log / restore.log 只剩 warning 甚至 0 字节。
# 这里统一清掉继承的 make flags 再显式传 -j，保证日志可读、不受父 make 影响。
kbuild_make() {
    MAKEFLAGS= MFLAGS= MAKELEVEL= make "$@"
}

skip() { echo "SKIP kernel-vmlinux：$1"; exit 0; }

# 0) 需要时自动下载内核源码
if [ ! -d "$K" ] && [ "$KERNEL_NO_DOWNLOAD" != 1 ]; then
    command -v tar >/dev/null 2>&1 || skip "无 tar，无法解压内核"
    command -v curl >/dev/null 2>&1 || skip "无 curl，无法下载内核（可设 K= 指向现成源码或 KERNEL_NO_DOWNLOAD=1）"
    echo "== 自动下载内核 $KERNEL_VERSION"
    echo "   URL: $KERNEL_URL"
    echo "   目标: $K"
    BASE=$(dirname "$K")
    case "$KERNEL_URL" in
        *.tar.xz) DEF_TAR="$BASE/linux-${KERNEL_VERSION}.tar.xz" ;;
        *.tar.gz|*.tgz) DEF_TAR="$BASE/linux-${KERNEL_VERSION}.tar.gz" ;;
        *) DEF_TAR="$BASE/linux-${KERNEL_VERSION}.tar.xz" ;;
    esac
    TARBALL=${KERNEL_TARBALL:-$DEF_TAR}
    mkdir -p "$BASE" "$(dirname "$TARBALL")"
    if [ -n "$KERNEL_SHA256" ]; then
        command -v sha256sum >/dev/null 2>&1 || skip "无 sha256sum，无法校验 tarball（可设 KERNEL_SHA256= 跳过校验）"
    fi
    NEED_DOWNLOAD=0
    if [ -s "$TARBALL" ]; then
        if [ -n "$KERNEL_SHA256" ]; then
            GOT=$(sha256sum "$TARBALL" | awk '{print $1}')
            if [ "$GOT" != "$KERNEL_SHA256" ]; then
                echo "   缓存 tarball sha256 不符（got=$GOT），删除后重下"
                rm -f "$TARBALL"
                NEED_DOWNLOAD=1
            else
                echo "   复用已有 tarball: $TARBALL（sha256 校验通过）"
            fi
        else
            echo "   复用已有 tarball: $TARBALL"
        fi
    else
        NEED_DOWNLOAD=1
    fi
    if [ "$NEED_DOWNLOAD" = 1 ]; then
        CURL_PROXY=()
        [ -n "$KERNEL_PROXY" ] && CURL_PROXY=(-x "$KERNEL_PROXY")
        PART="$TARBALL.part"
        DL_OK=0
        # 官方源失败/校验不符就换镜像；逐个校验后再落盘到 TARBALL。
        for u in $KERNEL_URL $KERNEL_FALLBACK_URLS; do
            rm -f "$PART"
            echo "   下载: $u（单个超时 ${KERNEL_DOWNLOAD_TIMEOUT}s；HTTPS_PROXY/KERNEL_PROXY 可加速）"
            if ! curl -fsSL --connect-timeout 15 --retry 2 \
                    --max-time "$KERNEL_DOWNLOAD_TIMEOUT" \
                    "${CURL_PROXY[@]}" "$u" -o "$PART"; then
                echo "   失败: $u"
                rm -f "$PART"
                continue
            fi
            if [ ! -s "$PART" ]; then
                echo "   失败: $u（空文件）"
                rm -f "$PART"
                continue
            fi
            if [ -n "$KERNEL_SHA256" ]; then
                GOT=$(sha256sum "$PART" | awk '{print $1}')
                if [ "$GOT" != "$KERNEL_SHA256" ]; then
                    echo "   sha256 不符（got=$GOT want=$KERNEL_SHA256），换下一个源"
                    rm -f "$PART"
                    continue
                fi
                echo "   sha256 校验通过：$KERNEL_SHA256"
            fi
            mv -f "$PART" "$TARBALL"
            DL_OK=1
            break
        done
        [ "$DL_OK" = 1 ] || skip "所有下载源都失败（$KERNEL_URL / $KERNEL_FALLBACK_URLS）；可设 K=/KERNEL_TARBALL= 用现成源码/tarball，KERNEL_PROXY=http://localhost:2334 或 KERNEL_NO_DOWNLOAD=1"
    fi
    case "$TARBALL" in
        *.xz) tar -xJf "$TARBALL" -C "$BASE" || skip "解压失败（$TARBALL；缺 xz-utils？）" ;;
        *.gz|*.tgz) tar -xzf "$TARBALL" -C "$BASE" || skip "解压失败（$TARBALL）" ;;
        *) skip "不认识的 tarball 后缀（$TARBALL）；支持 .tar.xz/.tar.gz" ;;
    esac
    EXTRACTED="$BASE/linux-${KERNEL_VERSION}"
    [ -d "$EXTRACTED" ] || skip "解压后目录不存在：$EXTRACTED"
    if [ "$K" != "$EXTRACTED" ]; then
        mv "$EXTRACTED" "$K" 2>/dev/null || ln -s "$EXTRACTED" "$K"
    fi
    echo "== 内核下载完成：$K"
fi

# 1) 环境探测。依赖不全都 SKIP（退出 0），不让环境问题把门禁搞红；环境齐了
#    就真跑，基线构建/链接/启动失败则按真实失败退出 1（不伪绿）。
[ -d "$K" ] || skip "内核源码树不存在（$K，可用 K= 指定；或去掉 KERNEL_NO_DOWNLOAD 让脚本自动下载）"
command -v make >/dev/null 2>&1 || skip "无 make"
command -v "$QEMU" >/dev/null 2>&1 || skip "qemu 不存在（$QEMU）"
if [ ! -f "$QEMU_BIOS/bios.bin" ]; then
    FOUND_BIOS=""
    for d in /usr/share/qemu /usr/share/seabios \
             /persistent/home/winger/sdk/android-sdk/emulator/lib/pc-bios; do
        if [ -f "$d/bios.bin" ]; then FOUND_BIOS=$d; break; fi
    done
    if [ -n "$FOUND_BIOS" ]; then
        QEMU_BIOS=$FOUND_BIOS
    else
        skip "pc-bios rom 不存在（$QEMU_BIOS，可用 QEMU_BIOS= 指定）"
    fi
fi
case "$C6C" in /*) ;; *) C6C="$(pwd)/$C6C" ;; esac
[ -x "$C6C" ] || skip "c6c 不存在（$C6C）"

TAG=$$
BACKUP=/tmp/c6c-vmlinux-backup.$TAG
mkdir -p "$BACKUP"

if [ ! -f "$K/vmlinux" ]; then
    # 只在新下载的内核上自动构建基线（避免动用户现成树）——需要 host 工具链
    command -v gcc >/dev/null 2>&1 || skip "无 gcc，无法构建基线 vmlinux"
    for t in flex bison bc; do
        command -v "$t" >/dev/null 2>&1 || skip "无 $t，无法构建基线 vmlinux"
    done
    if [ ! -f /usr/include/libelf.h ] \
       && ! { command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libelf 2>/dev/null; }; then
        skip "缺 libelf-dev（/usr/include/libelf.h 与 pkg-config libelf 都没有），无法构建基线 vmlinux（objtool）"
    fi
    echo "== 构建基线 vmlinux（$K）"
    # 配置必须确定地来自树内 defconfig，不能依赖 kconfig 的宿主配置回退：Linux 6.12 的
    # conf_read_simple 在 .config 不存在时会按 KCONFIG_DEFCONFIG_LIST 依次读
    # /lib/modules/$(uname -r)/.config、/etc/kernel-config、/boot/config-$(uname -r)，
    # 最后才轮到 arch/x86/configs/x86_64_defconfig。CI runner 上有宿主内核配置，里面带
    # CONFIG_SYSTEM_TRUSTED_KEYS="debian/canonical-certs.pem"（或 revocation keys），
    # olddefconfig 会把它抄进 .config，随后 make vmlinux 在 certs/ 报
    # “没有规则可制作目标 debian/canonical-certs.pem”（certs/Makefile.build:478 Error 2）。
    # `make defconfig` 显式走 --defconfig=arch/x86/configs/x86_64_defconfig（本脚本只支持
    # x86-64），并覆盖已有的脏 .config；再在命令行清空 KCONFIG_DEFCONFIG_LIST（覆盖
    # scripts/kconfig/Makefile 的 export 默认值）跑 olddefconfig 补齐新符号默认值。
    if ! ( cd "$K" \
           && kbuild_make KCONFIG_DEFCONFIG_LIST= defconfig > "$BACKUP/olddefconfig.log" 2>&1 \
           && kbuild_make KCONFIG_DEFCONFIG_LIST= olddefconfig >> "$BACKUP/olddefconfig.log" 2>&1 ); then
        echo "基线 defconfig/olddefconfig 失败，日志尾部（完整日志 $BACKUP/olddefconfig.log）："
        tail -15 "$BACKUP/olddefconfig.log"
        exit 1
    fi
    # 防御性检查：若 .config 的 SYSTEM_TRUSTED_KEYS / SYSTEM_REVOCATION_KEYS 仍指向
    # 不存在的文件，certs/ 阶段必然失败；这里提前给出明确诊断（正常情况下 defconfig
    # 产物为空串，不会命中）。
    for key in CONFIG_SYSTEM_TRUSTED_KEYS CONFIG_SYSTEM_REVOCATION_KEYS; do
        val=$(sed -n "s/^$key=\"\\(.*\\)\"/\\1/p" "$K/.config" 2>/dev/null | head -1 || true)
        [ -n "$val" ] || continue
        case "$val" in /*) kp=$val ;; *) kp="$K/$val" ;; esac
        if [ ! -e "$kp" ]; then
            echo "基线配置异常：$K/.config 的 $key=\"$val\" 指向不存在的文件（宿主配置回退/污染？）；删除 $K/.config 后重跑"
            exit 1
        fi
    done
    if ! ( cd "$K" && kbuild_make -j"$(nproc 2>/dev/null || echo 4)" vmlinux > "$BACKUP/baseline.log" 2>&1 ); then
        echo "基线 vmlinux 构建失败（host 工具链齐全，按真实失败处理）；完整日志 $BACKUP/baseline.log"
        echo "关键错误行："
        grep -n -E 'Error|error:|错误|没有规则|停止|No rule to make target|undefined reference|No such file|Killed|fatal:|Not found' "$BACKUP/baseline.log" 2>/dev/null | tail -30 || true
        echo "日志尾部（最后 20 行）："
        tail -20 "$BACKUP/baseline.log" || true
        exit 1
    fi
fi
[ -f "$K/vmlinux" ] || skip "内核未构建过 vmlinux（$K）"

# 1.5) 阶段 A：全量 TU 编译（只编不链，量 CC 角色）
# 从 kbuild 给每个对象留下的 .o.cmd 里取该 TU 自己的 -I/-D/-include，避免手抄漏项，
# 也避免把不同 TU 的 -D 混在一起。不用 `make -n -B vmlinux`：kbuild 的 `.config:`
# 目标在 -B 下也会被重放，直接报 "Configuration file .config not found"，harvest 不到
# 任何 TU（6.12 实测）。只带 c6c 支持的 -I/-D/-include/-nostdinc，不带 gcc 专有选项。
if [ "$SKIP_ALL_TU" != 1 ]; then
    echo "== 阶段 A：c6c 全量编译内核 TU（DCE 开，KERNEL_JOBS=$KERNEL_JOBS）"
    TASKS="$BACKUP/tasks.txt"
    TU_DIR="$BACKUP/tu"
    mkdir -p "$TU_DIR/ok" "$TU_DIR/fail" "$TU_DIR/err"
    : > "$TASKS"
    : > "$BACKUP/tu-map.txt"
    TU_N=0
    SKIP32=0
    NOSRC=0
    DUP=0
    HOSTSKIP=0
    declare -A SEEN_SRC
    while IFS= read -r cmdf; do
        IFS= read -r line < "$cmdf" || continue
        case "$line" in *':= gcc '*) ;; *) continue ;; esac
        case "$line" in *' -c -o '*) ;; *) continue ;; esac
        cmd=${line#*:= }
        # .cmd 的 savedcmd 是 kbuild 存的 shell 命令文本；eval set -- 还原出参数数组。
        eval "set -- $cmd"
        incs=(); defs=(); exias=(); src=""
        while [ $# -gt 0 ]; do
            a=$1; shift
            case "$a" in
                -I)
                    if [ $# -gt 0 ]; then incs+=("-I" "$1"); shift; fi ;;
                -I*) incs+=("$a") ;;
                -D)
                    if [ $# -gt 0 ]; then defs+=("-D" "$1"); shift; fi ;;
                -D*) defs+=("$a") ;;
                -include)
                    if [ $# -gt 0 ]; then exias+=("-include" "$1"); shift; fi ;;
                *.c) src="$a" ;;
            esac
        done
        [ -n "$src" ] || continue
        # 只算真正的内核 C TU：kbuild 的 host 工具（如 arch/x86/tools/relocs_*.c）不带
        # -D__KERNEL__，用系统 libc 头，不在内核 CC 角色内。
        case " $cmd " in *' -D__KERNEL__ '*) ;; *) HOSTSKIP=$((HOSTSKIP+1)); continue ;; esac
        [ -f "$K/$src" ] || { NOSRC=$((NOSRC+1)); continue; }
        # 32 位 compat vdso 用 -m32 构建，c6c 只出 x86-64 机器码；如实另计，不算通过。
        case " $cmd " in *" -m32 "*) SKIP32=$((SKIP32+1)); continue ;; esac
        if [ -n "${SEEN_SRC[$src]:-}" ]; then DUP=$((DUP+1)); continue; fi
        SEEN_SRC[$src]=1
        TU_N=$((TU_N+1))
        id=$(printf '%s' "$src" | tr '/' '_')
        out="$TU_DIR/ok/$id.o"
        err="$TU_DIR/err/$id.err"
        ok="$TU_DIR/ok/$id.done"
        fail="$TU_DIR/fail/$id.src"
        printf '%s\t%s\n' "$id" "$src" >> "$BACKUP/tu-map.txt"
        {
            printf 'if ( cd %q && C6C_KERNEL_DCE=1 %q -c -ffreestanding-kernel -nostdinc' "$K" "$C6C"
            for a in "${defs[@]}" "${incs[@]}" "${exias[@]}" "$src"; do printf ' %q' "$a"; done
            printf ' -o %q ) >/dev/null 2>%q; then : > %q; else printf "%%s\\n" %q > %q; fi\n' \
                "$out" "$err" "$ok" "$src" "$fail"
        } >> "$TASKS"
    done < <(find "$K" -name '.*.o.cmd' \
        -not -path "$K/scripts/*" -not -path "$K/tools/*" \
        -not -path "$K/Documentation/*" -not -path "$K/samples/*" \
        -not -path "$K/usr/*" | sort)
    [ "$TU_N" -gt 0 ] || skip "没有找到内核 TU 的 .o.cmd 记录（$K）；先让 kbuild 完整构建过基线"
    if command -v xargs >/dev/null 2>&1; then
        xargs -P "$KERNEL_JOBS" -d '\n' -n 1 bash -c 'eval "$1"' _ < "$TASKS" || true
    else
        while IFS= read -r t; do eval "$t"; done < "$TASKS"
    fi
    PASS=$(find "$TU_DIR/ok" -name '*.done' | wc -l | tr -d ' ')
    FAIL=$(find "$TU_DIR/fail" -name '*.src' | wc -l | tr -d ' ')
    echo "== 阶段 A：PASS=$PASS FAIL=$FAIL SKIP32=$SKIP32（32 位 compat vdso 不计入 x86-64 口径；HOSTSKIP=$HOSTSKIP NOSRC=$NOSRC DUP=$DUP）"
    if [ $((PASS + FAIL)) -ne "$TU_N" ]; then
        echo "FAIL: 阶段 A 统计不一致（PASS+FAIL=$((PASS + FAIL)) != TU=$TU_N）"
        exit 1
    fi
    if [ "$FAIL" -gt 0 ]; then
        echo "FAIL: $FAIL 个内核 TU 用 c6c 编不过（前 10 个）："
        n=0
        while IFS= read -r ff; do
            n=$((n+1)); [ "$n" -gt 10 ] && break
            id=$(basename "$ff" .src)
            echo "-- $(cat "$ff")"
            sed -n '1,3p' "$TU_DIR/err/$id.err" 2>/dev/null || true
        done < <(find "$TU_DIR/fail" -name '*.src' | sort)
        exit 1
    fi
else
    echo "== 阶段 A 跳过（SKIP_ALL_TU=$SKIP_ALL_TU，只跑阶段 B；全量 TU 诊断用 SKIP_ALL_TU=0）"
fi

echo "== kernel: $K"
echo "== c6c:    $C6C"
cd "$K"
cp .config "$BACKUP/.config"

# 2) 阶段 B：备份 gcc .o，逐个用 c6c 重编替换（跳过会泄漏冲突符号的）
SAFE_TUS="lib/ctype.c lib/clz_tab.c lib/math/div64.c lib/math/int_pow.c lib/math/int_sqrt.c lib/uuid.c"
FLAGS='-c -ffreestanding-kernel -nostdinc -DKBUILD_MODNAME="x" -DKBUILD_MODFILE="x" -include include/linux/kconfig.h -include include/generated/autoconf.h -D__KERNEL__ -DCONFIG_X86_64=1 -Iarch/x86/include -Iarch/x86/include/generated -Iinclude -Iarch/x86/include/uapi -Iarch/x86/include/generated/uapi -Iinclude/uapi -Iinclude/generated -Iinclude/generated/uapi'

RESTORE_NEEDED=0
restore_gcc() {
    [ "$RESTORE_NEEDED" = 1 ] || return 0
    local had_e=0
    case "$-" in *e*) had_e=1 ;; esac
    local rc=0 make_rc=0
    echo "== 恢复 gcc .o 并重链基线"
    # 恢复阶段不能被 set -e 中途打断：任何一个 cp/make 失败都要继续尝试其余项、
    # 留下可读日志并返回明确状态（0=完整恢复，1=恢复有问题），由调用方决定退出码。
    set +e
    {
        printf '== restore_gcc: 恢复 gcc .o 并重链基线（backup=%s）\n' "$BACKUP"
        printf '== restore_gcc: KERNEL_JOBS=%s QEMU_TIMEOUT=%s\n' "$KERNEL_JOBS" "$QEMU_TIMEOUT"
    } > "$BACKUP/restore.log"
    for f in $SAFE_TUS; do
        o="${f%.c}.o"
        if [ -f "$BACKUP/$o" ]; then
            if cp -f "$BACKUP/$o" "$o"; then
                printf 'restore: %s <- %s\n' "$o" "$BACKUP/$o" >> "$BACKUP/restore.log"
            else
                printf 'FAIL: 无法恢复 %s（备份存在但 cp 到内核树失败）\n' "$o" >> "$BACKUP/restore.log"
                rc=1
            fi
        else
            printf 'FAIL: 缺少 gcc 备份 %s（无法恢复；备份目录 %s）\n' "$o" "$BACKUP" >> "$BACKUP/restore.log"
            rc=1
        fi
    done
    touch lib/built-in.a lib/math/built-in.a 2>/dev/null || true
    if [ -f "$BACKUP/.config" ]; then
        cp -f "$BACKUP/.config" .config || { printf 'FAIL: 无法恢复 .config\n' >> "$BACKUP/restore.log"; rc=1; }
    else
        printf 'FAIL: 缺少 .config 备份（%s）\n' "$BACKUP/.config" >> "$BACKUP/restore.log"
        rc=1
    fi
    printf '== restore_gcc: make -j%s vmlinux bzImage（输出续下）\n' "$KERNEL_JOBS" >> "$BACKUP/restore.log"
    kbuild_make -j"$KERNEL_JOBS" vmlinux bzImage >> "$BACKUP/restore.log" 2>&1
    make_rc=$?
    printf '== restore_gcc: make rc=%s\n' "$make_rc" >> "$BACKUP/restore.log"
    if [ "$make_rc" -ne 0 ]; then
        echo "FAIL: 恢复 gcc .o 后重链基线失败（make rc=$make_rc），日志尾部（完整日志 $BACKUP/restore.log）："
        tail -20 "$BACKUP/restore.log"
        rc=1
    fi
    RESTORE_NEEDED=0
    if [ "$rc" -ne 0 ]; then
        echo "FAIL: gcc 基线恢复不完整（详见 $BACKUP/restore.log）"
    else
        echo "== gcc 基线已恢复并重链（日志 $BACKUP/restore.log）"
    fi
    [ "$had_e" = 1 ] && set -e
    return "$rc"
}
# EXIT trap 单独保存原退出码：中途失败（含 set -e 触发）也先恢复 gcc 基线、再按
# 原状态退出；若原本成功而恢复失败则改判 1，不丢诊断、不让退出码被 trap 错乱。
cleanup_on_exit() {
    local rc=$?
    set +e
    restore_gcc
    local rr=$?
    if [ "$rc" -eq 0 ] && [ "$rr" -ne 0 ]; then rc=1; fi
    exit "$rc"
}
# 任何中途退出（链接失败等）都恢复 gcc 基线，避免把内核树留成 c6c .o 的脏状态。
trap cleanup_on_exit EXIT
RESTORE_NEEDED=1

REPLACED=0
for f in $SAFE_TUS; do
    o="${f%.c}.o"
    [ -f "$o" ] || { echo "缺少 $o，跳过"; continue; }
    mkdir -p "$BACKUP/$(dirname "$o")"
    cp -f "$o" "$BACKUP/$o"
    ( eval "$C6C $FLAGS $f -o $BACKUP/new.o" ) > /dev/null 2> "$BACKUP/replace.err" \
        || { echo "-- 跳过 $f（c6c 编译失败）"; sed -n '1,3p' "$BACKUP/replace.err"; cp -f "$BACKUP/$o" "$o"; continue; }
    # 不用 `nm | grep -q`：pipefail 下 grep -q 命中即退出会让 nm 吃 SIGPIPE(141)，
    # 把"命中"误判成未命中。先落 nm.txt 再 grep 文件。
    nm -g --defined-only "$BACKUP/new.o" > "$BACKUP/nm.txt" 2>/dev/null || true
    if grep -q ' native_save_fl$' "$BACKUP/nm.txt" 2>/dev/null; then
        echo "-- 跳过 $f（泄漏 native_save_fl，会 multiple definition）"
        cp -f "$BACKUP/$o" "$o"
        continue
    fi
    cp -f "$BACKUP/new.o" "$o"
    echo "-- 已替换 $o（c6c）"
    REPLACED=$((REPLACED+1))
done
touch lib/built-in.a lib/math/built-in.a 2>/dev/null || true
echo "== 替换了 $REPLACED 个 TU"
[ "$REPLACED" -gt 0 ] || { echo "FAIL: 没有替换任何 c6c TU（SAFE_TUS 都不存在或都跳过）"; exit 1; }

# 3) 只重链接（不换 config，不触发全量重建）
echo "== 链接 vmlinux / bzImage"
if ! kbuild_make -j"$KERNEL_JOBS" vmlinux bzImage > "$BACKUP/link.log" 2>&1; then
    echo "链接失败；完整日志 $BACKUP/link.log"
    echo "关键错误行："
    grep -n -E 'Error|error:|错误|没有规则|停止|No rule to make target|undefined reference|No such file|Killed|fatal:|Not found' "$BACKUP/link.log" 2>/dev/null | tail -30 || true
    echo "最后 20 行："; tail -20 "$BACKUP/link.log" || true
    exit 1
fi

# 4) qemu 启动验证
echo "== qemu 启动（QEMU_TIMEOUT=${QEMU_TIMEOUT}s）"
# 必须把 stdin 重定向到 /dev/null：GNU timeout 会把子进程放进独立进程组；若脚本
# 从交互终端运行（make check-c6c / ctest 的常见场景），stdin 是 tty，qemu
# -nographic 的 stdio chardev 会对其 tcsetattr，后台进程组触发 SIGTTOU 被停住，
# 于是 qemu.log 0 字节、timeout 返回 124 造成假红；非 tty 环境则正常。
QEMU_RC=0
timeout "$QEMU_TIMEOUT" "$QEMU" -L "$QEMU_BIOS" -kernel arch/x86/boot/bzImage \
    -m 512M -nographic -no-reboot -append "console=ttyS0 panic=-1" \
    < /dev/null > "$BACKUP/qemu.log" 2>&1 || QEMU_RC=$?
CLEAN=$(sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\x1bc//g' "$BACKUP/qemu.log" 2>/dev/null || true)
# set -e + 可能继承的 pipefail：grep 零命中是 1、grep|head 提前关管会给上游 141；
# 这里都显式兜住，保证一定走到下面的计数/FAIL 诊断，而不是静默退出。
{
    printf '%s\n' "$CLEAN" | grep -E 'Linux version|Console:|NET: Registered|Kernel panic|VFS: Unable' || true
} | head -12 || true
LINUX=$(printf '%s\n' "$CLEAN" | grep -c 'Linux version' || true)
CONSOLE=$(printf '%s\n' "$CLEAN" | grep -c 'Console:' || true)
NET=$(printf '%s\n' "$CLEAN" | grep -c 'NET: Registered' || true)
VFS=$(printf '%s\n' "$CLEAN" | grep -c 'VFS: Unable to mount root fs' || true)
LINUX=${LINUX:-0}; CONSOLE=${CONSOLE:-0}; NET=${NET:-0}; VFS=${VFS:-0}
QEMU_BYTES=$(wc -c < "$BACKUP/qemu.log" 2>/dev/null | tr -d ' ' || true)
QEMU_BYTES=${QEMU_BYTES:-0}
echo "== qemu 结束：rc=$QEMU_RC qemu.log=$QEMU_BYTES 字节；判据 Linux=$LINUX Console=$CONSOLE NET=$NET VFS=$VFS"
if [ "$LINUX" -ge 1 ] && [ "$CONSOLE" -ge 1 ] && [ "$NET" -ge 3 ] && [ "$VFS" -ge 1 ]; then
    echo "PASS: $REPLACED 个 c6c .o 链接的 vmlinux 正常启动（Linux version + Console + NET≥3 + 与 gcc 基线相同的 VFS 无根文件系统 panic）"
    RC=0
else
    echo "FAIL: 内核未正常启动（Linux=$LINUX Console=$CONSOLE NET=$NET VFS=$VFS；QEMU_RC=$QEMU_RC qemu.log=$QEMU_BYTES 字节 QEMU_TIMEOUT=${QEMU_TIMEOUT}s）"
    if [ "$QEMU_RC" -eq 124 ]; then
        echo "  诊断：qemu 在 ${QEMU_TIMEOUT}s 内被 timeout 终止（启动过慢、被并发负载饿死，或 qemu.log 输出仍在缓冲未落盘）"
    elif [ "$QEMU_RC" -ne 0 ]; then
        echo "  诊断：qemu 自身退出码 $QEMU_RC"
    fi
    if [ "$QEMU_BYTES" -gt 0 ]; then
        echo "  qemu.log 尾部（最后 20 行；完整日志 $BACKUP/qemu.log）："
        tail -20 "$BACKUP/qemu.log" || true
    else
        echo "  qemu.log 为空（0 字节，无任何串口输出）：$BACKUP/qemu.log"
        echo "  提示：调大 QEMU_TIMEOUT（默认 60）或确认没有与 c6c-check-all / c6c-build 并发（CTest 用 RESOURCE_LOCK c6c-builddir 串行）"
    fi
    RC=1
fi

# 5) 恢复 gcc 基线（保证内核树干净）
if ! restore_gcc; then
    RC=1
fi
echo "== 验证日志留在 $BACKUP（qemu.log / link.log / restore.log / baseline.log / tu）"

exit "$RC"
