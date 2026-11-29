#!/bin/sh
# 64 位交给 c6c（-ffreestanding-kernel 由本脚本补上，这样 kconfig 的
# `cc-version.sh` 探针也能看到 __GNUC__）；16/32 位暂时回落 gcc。
# 用法：make CC="$PWD/scripts/cc-dispatch.sh" C6C_BIN=$PWD/build/c6c
C6C=${C6C_BIN:-$(dirname "$0")/../build/c6c}
m32=0
probe=0
for a in "$@"; do
    case "$a" in
    -m32|-m16|-mx32) m32=1 ;;
    # Kbuild 的 cc-option/as-instr 探针：`$(CC) -Werror … -c -x c /dev/null -o $TMP`。
    # c6c 在内核模式下会吞掉不认识的 -f/-m 开关，拿它做探针会把
    # `-fstrict-flex-arrays=3`、`-fms-anonymous-structs` 这类 gcc 不支持的
    # 开关误判成"支持"，随后交给 gcc 的 16/32 位目标就炸。探针一律问 gcc。
    # 只认 /dev/null：cc-option 探针的输入；内核正常编译也带 -Werror，
    # 用 -Werror 当判据会把**所有**编译都推给 gcc。
    /dev/null) probe=1 ;;
    esac
done
[ "$probe" = 1 ] && m32=1
# arch/x86/boot/**（启动引导 + 解压器）暂时回落 gcc：c6c 编出的
# pgtable_64.o 在 configure_5level_paging() 里会调 32 位 trampoline，
# 目标代码没拷进去就跳（见 docs 577）。这一阶段是宿主侧引导代码，
# 先保证能启动，c6c 的代码生成 bug 另行定位。
for a in "$@"; do
    case "$a" in
    *arch/x86/boot/*) m32=1 ;;
    esac
done
# .S 输入：kbuild 用 $(CC) 编汇编，这里转给 as-wrapper（gcc 预处理 + c6c 汇编，
# 差分不一致再回退 gas）。32 位的 .S 仍然整体交给 gcc。
for a in "$@"; do
    case "$a" in
    *.S)
        [ "$m32" = 1 ] && break
        C6C="$C6C" exec "$(dirname "$0")/as-wrapper.sh" gcc "$@"
        ;;
    esac
done
if [ "$m32" = 1 ]; then
    # 去掉 c6c 专属开关再交给 gcc（POSIX sh 没有数组，用 eval 重建参数表）
    args=
    for a in "$@"; do
        [ "$a" = "-ffreestanding-kernel" ] && continue
        args="$args '$(printf '%s' "$a" | sed "s/'/'\\\\''/g")'"
    done
    eval exec gcc $args
fi
# arch/x86/boot/startup/*.c：16 位早期引导代码，objtool 对 c6c 的产出会 SIGSEGV
# （"objtool crash!"），暂时回落 gcc（已记录，待 objtool 兼容后移除）。
for a in "$@"; do
    case "$a" in
        *boot/startup/*) exec gcc "$@" ;;
    esac
done
exec "$C6C" -ffreestanding-kernel "$@"
