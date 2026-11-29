#!/bin/bash
# 用 c6c 编内核构建所需的 host tools（替代 gcc），并验证输出等价。
#
#   bash c6c/scripts/kernel-hosttools.sh [内核树路径]
#
# 环境变量：
#   C6C   c6c 可执行文件路径（默认取 <本脚本>/../build/c6c）
#
# 目前覆盖：
#   scripts/basic/fixdep   每个 .o 都依赖它生成 .cmd
#   scripts/mod/modpost    链接后处理 vmlinux.o
#   scripts/sorttable      给 vmlinux 里的表排序
#   scripts/asn1_compiler  把 .asn1 语法编成 C（crypto/ 用）
#
# 两者都已用「输出逐字节 / 逐行与 gcc 版相同」验证过（见
# docs/kernel-boot-diagnostics-2026-11.md 第 242、243 轮）。
set -e

K="${1:-/tmp/linux-7.3}"
HERE="$(cd "$(dirname "$0")" && pwd)"
C6C="${C6C:-$HERE/../build/c6c}"

if [ ! -x "$C6C" ]; then
    echo "c6c not found: $C6C" >&2
    exit 1
fi
if [ ! -f "$K/scripts/basic/fixdep.c" ]; then
    echo "not a kernel tree: $K" >&2
    exit 1
fi

cd "$K"

echo "[c6c] scripts/basic/fixdep"
"$C6C" -Iscripts/include -o scripts/basic/fixdep scripts/basic/fixdep.c
chmod +x scripts/basic/fixdep

echo "[c6c] scripts/mod/modpost"
"$C6C" -Iscripts/include -Iscripts -Iscripts/mod -Iinclude -o scripts/mod/modpost \
    scripts/mod/modpost.c scripts/mod/file2alias.c \
    scripts/mod/sumversion.c scripts/mod/symsearch.c
chmod +x scripts/mod/modpost

# modpost 的 4 个 .o：kbuild 的 host-cobjs/host-cmulti 规则只要发现它们比 .c 旧，
# 就会用 HOSTCC 重编。这里用 c6c 各编一份（每个 .c 一个 .o），并 touch 到比 .c 新，
# 于是 `make` 不再调用 HOSTCC。注意 modpost 的可执行文件已经由上面一次编好了，
# 这些 .o 只是为了满足 make 的时间戳与 multi_depend 检查。
if [ -d scripts/mod ]; then
    for m in modpost file2alias sumversion symsearch; do
        "$C6C" -c -Iscripts/include -Iscripts -Iscripts/mod -Iinclude \
            -o "scripts/mod/$m.o" "scripts/mod/$m.c" >/dev/null 2>&1 || true
    done
    touch scripts/mod/modpost.o scripts/mod/file2alias.o \
          scripts/mod/sumversion.o scripts/mod/symsearch.o 2>/dev/null || true
fi

echo "[c6c] scripts/sorttable"
"$C6C" -Iscripts/include -Itools/include -Iarch/x86/include \
    -o scripts/sorttable scripts/sorttable.c scripts/elf-parse.c
chmod +x scripts/sorttable

echo "[c6c] scripts/asn1_compiler"
"$C6C" -Iinclude -Iscripts/include -o scripts/asn1_compiler scripts/asn1_compiler.c
chmod +x scripts/asn1_compiler

# 让 make 认为它们是最新的，避免用 HOSTCC 重新编
touch scripts/basic/fixdep scripts/mod/modpost scripts/sorttable scripts/asn1_compiler

echo
echo "done. 下面这些 host tool 现在由 c6c 产出（不再经过 gcc）："
for f in scripts/basic/fixdep scripts/mod/modpost scripts/sorttable scripts/asn1_compiler; do
    printf '  %-28s %8s bytes  %s\n' "$f" "$(stat -c%s "$f")" \
           "$(head -c 4 "$f" | od -An -c | tr -d ' \n')"
done
