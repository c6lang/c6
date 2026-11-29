#!/bin/sh
# c6c-ld.sh —— 把 `LD` 指到 c6c，但**只**接 x86-64 的静态链接。
#
# c6c 现在会做：
#   * `-r`（vmlinux.o / modules/*.ko，部分链接）
#   * `-T <script>`（主线 vmlinux.lds，ELF64 可执行）
# 还不会的（显式交给系统 ld，并且**每次都会打一行说明**，不静默）：
#   * 32 位 ELF（`-m elf_i386`：realmode、部分 compressed 阶段）
#   * 共享库/版本脚本（vdso 的 .so.dbg）
#
# 用法：make LD=<这个脚本>
set -u
C6C=${C6C_BIN:-$(dirname "$0")/../build/c6c}
prev=""
for a in "$@"; do
    if [ "$prev" = "-m" ]; then
        case "$a" in
            elf_x86_64|elf64-x86-64) : ;;
            *)
                echo "c6c-ld: 32 位/非 x86-64 链接（-m $a）交给系统 ld" >&2
                # setup.elf 的 LOAD 段是 RWX，binutils 2.39+ 会告警，
                # kbuild 又带 --fatal-warnings，告警就变成失败。
                exec ld --no-warn-rwx-segments "$@"
                ;;
        esac
    fi
    case "$a" in
        -shared|--shared|-m32|--version-script|--version-script=*|-soname|-rpath*)
            echo "c6c-ld: 共享库/32 位开关（$a）交给系统 ld" >&2
            exec ld "$@"
            ;;
    esac
    prev="$a"
done
# 调试：C6C_LD_LOG=<file> 时把转发给 c6c 的命令行记下来
if [ -n "${C6C_LD_LOG:-}" ]; then
    echo "c6c-ld: c6c $*" >> "$C6C_LD_LOG"
fi
exec "$C6C" "$@"
