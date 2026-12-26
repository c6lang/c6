#!/bin/sh
# stdlib-archive.sh —— 预编译标准库（libc6std.a / iface / abi.key）端到端回归。
#
# 口径（docs/reference/cli.md、docs/reference/c99-backend.md）：
#   * --emit-stdlib=<libdir> --stdlib-src=<root> --jobs=N 产出的库必须自包含：
#     abi.key（c6std-abi 1 <backend> <version> <hex>）、order.txt（依赖优先、
#     同层按字典序）、iface/std/.../*.c6i、libc6std.a（成员名/顺序同 order.txt，
#     带 GNU ar 长名表与符号索引）。
#   * .c6i 保留泛型模板（泛型函数体、泛型结构体体），普通函数体/test/static/
#     全局初始化器全部剥离；消费者仅凭 <libdir>/iface 解析，不读 std 源码。
#   * 删/改名 std 源码根后，-native 直出 / -run / -c + 链接 / `c6c build` 项目
#     都只靠 <libdir> 工作；泛型 struct + 泛型函数模板从 iface 实例化可跑。
#   * abi.key 是唯一后端/编译器对账口：坏哈希、缺键、native 库给 C99 路径
#     都必须 rc2 且给诊断。
#   * 归档按未定义符号固定点按需选成员：未被引用的 std 模块不得进最终二进制
#     （-g 二进制里它的字符串标记缺席），选中成员按 order.txt 顺序追加在
#     runtime、用户对象之后；归档成员顺序与 order.txt 逐一对应。
#   * C99 公共 CLI（--emit-c --split-c --use-stdlib=<c99lib>）只发 app 分片 +
#     共享头，不发任何 std 分片；共享头含（含嵌套 iface import 的）std 声明/
#     原型；严格 cc -std=c99 -pedantic -Wall -Wextra -Werror -pthread 编 app
#     分片，与预编译好的 C99 std 对象链接后输出/退出码正确；--single-c 还能
#     从 iface 解析泛型模板体。
#
# 自包含：mktemp -d + trap；不写工作树。环境变量：C6C、CC。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$HERE/../build/c6c}
CC=${CC:-cc}

if [ ! -x "$C6C" ]; then
    echo "stdlib-archive: 找不到可执行的 c6c：$C6C" >&2
    exit 2
fi
case "$C6C" in
/*) ;;
*) C6C="$(cd "$(dirname "$C6C")" && pwd)/$(basename "$C6C")" ;;
esac
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "stdlib-archive: 找不到宿主 C 编译器 $CC" >&2
    exit 2
fi
for tool in ar nm strings; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "stdlib-archive: 需要 $tool" >&2
        exit 2
    fi
done

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-stdlib.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT INT TERM HUP

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() {
    fail=$((fail + 1))
    if [ $# -gt 1 ]; then
        echo "FAIL $1：$2"
    else
        echo "FAIL $1"
    fi
}

strict_cc_exe() { # <out> <args...>
    out=$1
    shift
    "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -pthread \
        -o "$out" "$@" >"$W/cc.out" 2>"$W/cc.err"
}
strict_cc_obj() { # <obj> <args...>
    out=$1
    shift
    "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -pthread \
        -c -o "$out" "$@" >"$W/cc.out" 2>"$W/cc.err"
}

# ---- 1. 极小的伪 std 源码树（4 个模块，覆盖泛型/全局/test/static/嵌套 import）----
FAKE="$W/fakeroot"
mkdir -p "$FAKE/std/core" "$FAKE/std/demo"

cat >"$FAKE/std/core/types.c6" <<'C6'
module std.core.types;

typedef signed long long i64;
typedef unsigned char byte;
typedef int bool;
C6

cat >"$FAKE/std/demo/util.c6" <<'C6'
module std.demo.util;
import std.core.types;

struct Box@(T) {
    T v;
    int n;
};

|T| T gid(T x)
{
    /* GID_BODY_MARKER */
    return x;
}

i64 add64(i64 a, i64 b) { /* ADD_BODY_SHOULD_STRIP */ return a + b; }
i64 gcounter = 41;

static int hidden(int x) { return x + 1; }

test "util internal" {
    if (add64(1, 2) != 3)
        return err(1, "UTIL_TEST_SHOULD_STRIP");
}
C6

cat >"$FAKE/std/demo/user.c6" <<'C6'
module std.demo.user;
import std.demo.util;

i64 twice(i64 x) { return add64(x, x); }
C6

cat >"$FAKE/std/demo/unused.c6" <<'C6'
module std.demo.unused;
import std.core.types;

i64 unused_fn(i64 x)
{
    char[:] s = "UNUSED_SYMBOL_SHOULD_NOT_LINK";
    return x + s.len;
}

i64 unused_g = 31337;
C6

LIB="$W/lib"
"$C6C" --emit-stdlib="$LIB" --stdlib-src="$FAKE" --jobs=4 \
    >"$W/emit.out" 2>"$W/emit.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$LIB/libc6std.a" ] && [ -f "$LIB/order.txt" ] \
   && [ -f "$LIB/abi.key" ]; then
    ok "emit-stdlib 产出 abi.key / order.txt / libc6std.a"
else
    bad "emit-stdlib 产出" "rc=$rc $(head -2 "$W/emit.err")"
fi

# ---- 2. abi.key 格式 + --print-stdlib-abi-key 对平 ----
natkey=$("$C6C" --print-stdlib-abi-key=native 2>"$W/pk.err")
rc=$?
c99key=$("$C6C" --print-stdlib-abi-key=c99 2>>"$W/pk.err")
rc2=$?
if [ "$rc" = 0 ] && [ "$rc2" = 0 ] \
   && [ "$natkey" = "$(cat "$LIB/abi.key" 2>/dev/null)" ] \
   && printf '%s\n' "$natkey" | grep -Eq '^c6std-abi 1 native [^ ]+ [0-9a-f]+$' \
   && printf '%s\n' "$c99key" | grep -Eq '^c6std-abi 1 c99 [^ ]+ [0-9a-f]+$' \
   && [ "$natkey" != "$c99key" ]; then
    ok "abi.key 行格式正确且与 --print-stdlib-abi-key 逐字一致（native/c99 异后端不同键）"
else
    bad "abi.key 格式/打印" "rc=$rc/$rc2 nat=[$natkey] c99=[$c99key]"
fi
"$C6C" --print-stdlib-abi-key=bogus >"$W/pk.out" 2>"$W/pk.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "--print-stdlib-abi-key 非法后端退出 2"
else
    bad "--print-stdlib-abi-key 非法后端退出 2" "rc=$rc"
fi

# ---- 3. order.txt / 归档成员顺序 / 符号 ----
want_order="std.core.types
std.demo.unused
std.demo.util
std.demo.user"
got_order=$(cat "$LIB/order.txt" 2>/dev/null)
if [ "$got_order" = "$want_order" ]; then
    ok "order.txt 依赖优先且同层字典序（4 模块）"
else
    bad "order.txt" "got=[$got_order]"
fi

awk '{ gsub(/\./, "/"); print $0 ".o" }' "$LIB/order.txt" \
    >"$W/want_ar" 2>/dev/null
ar t "$LIB/libc6std.a" >"$W/got_ar" 2>"$W/ar.err"
rc=$?
if [ "$rc" = 0 ] && cmp -s "$W/want_ar" "$W/got_ar"; then
    ok "ar t 成员名/顺序与 order.txt 一一对应"
else
    bad "ar t 成员顺序" "rc=$rc $(head -2 "$W/ar.err")"
fi

nm -s "$LIB/libc6std.a" >"$W/nm_s.txt" 2>"$W/nm.err"
rc=$?
if [ "$rc" = 0 ] \
   && grep -q 'std__demo__util__add64' "$W/nm_s.txt" \
   && grep -q 'std__demo__util__gcounter' "$W/nm_s.txt" \
   && grep -q 'std__demo__user__twice' "$W/nm_s.txt" \
   && grep -q 'std__demo__unused__unused_fn' "$W/nm_s.txt" \
   && nm "$LIB/libc6std.a" 2>/dev/null | grep -q ' T std__demo__util__add64'; then
    ok "nm -s 归档索引与 nm 定义符号（模块前缀）齐全"
else
    bad "nm -s 符号" "rc=$rc $(head -2 "$W/nm.err")"
fi

# ---- 4. .c6i：保留泛型模板体，剥离普通体/test/static/初始化器 ----
UI="$LIB/iface/std/demo/util.c6i"
UI2="$LIB/iface/std/demo/user.c6i"
if [ -f "$UI" ] && [ -f "$UI2" ] \
   && [ -f "$LIB/iface/std/core/types.c6i" ] \
   && [ -f "$LIB/iface/std/demo/unused.c6i" ]; then
    ok "iface/std/.../*.c6i 四个模块齐全"
else
    bad "iface 文件齐全"
fi
if grep -q 'GID_BODY_MARKER' "$UI" \
   && grep -q '|T| T gid(T x)' "$UI" \
   && grep -q 'struct Box@(T)' "$UI" \
   && grep -q 'T v;' "$UI" \
   && grep -q 'i64 add64(i64 a, i64 b)' "$UI" \
   && grep -q 'extern i64 gcounter;' "$UI" \
   && ! grep -q 'ADD_BODY_SHOULD_STRIP' "$UI" \
   && ! grep -q 'UTIL_TEST_SHOULD_STRIP' "$UI" \
   && ! grep -q 'hidden' "$UI" \
   && ! grep -q '= 41' "$UI" \
   && ! grep -q '^test ' "$UI"; then
    ok "c6i 保留泛型函数体/泛型结构体体，普通函数体/test/static/初始化器已剥离"
else
    bad "c6i 剥离规则" "$(grep -n 'MARKER\|hidden\|test\|41' "$UI" | head -4)"
fi
if grep -q '@c6import/std/demo/util' "$UI2" \
   && grep -q '@c6import/std/core/types' "$UI"; then
    ok "c6i 保留嵌套 import 标记"
else
    bad "c6i 嵌套 import 标记"
fi

# ---- 5. 先备好 C99 库与 C99 std 对象（std 源还在，显式给 .c6 路径）----
C99LIB="$W/c99lib"
mkdir -p "$C99LIB/iface" "$W/c99src/util" "$W/c99obj" "$W/c99app"
cp -R "$LIB/iface/." "$C99LIB/iface/"
cp "$LIB/order.txt" "$C99LIB/order.txt"
"$C6C" --print-stdlib-abi-key=c99 >"$C99LIB/abi.key" 2>"$W/c99key.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '^c6std-abi 1 c99 ' "$C99LIB/abi.key"; then
    ok "生成 c99 libdir（iface + order.txt + c99 abi.key）"
else
    bad "生成 c99 libdir" "rc=$rc $(head -2 "$W/c99key.err")"
fi

# util 有 test 块：--single-c 会合成静默 test runner 的 main，故用 --emit-c --split-c
# 发它的分片（仍是 --emit-c 公共路径）；user 无 test，用 --emit-c --single-c。
"$C6C" --emit-c --split-c --use-stdlib="$C99LIB" -o "$W/c99src/util" \
    "$FAKE/std/demo/util.c6" >"$W/c99util.emit" 2>&1
rc=$?
UTIL_C=$(find "$W/c99src/util" -name '*.c' ! -name 'c6rt.c' | head -n 1)
if [ "$rc" = 0 ] && [ -n "$UTIL_C" ]; then
    ok "C99：util 源模块发出 C 分片（--emit-c --split-c）"
else
    bad "C99 util 发射" "rc=$rc $(head -2 "$W/c99util.emit")"
fi
if [ -n "$UTIL_C" ] && strict_cc_obj "$W/c99obj/util.o" \
        -I "$W/c99src/util" "$UTIL_C"; then
    ok "C99：util 分片通过严格 cc -std=c99 -pedantic -Wall -Wextra -Werror -pthread -c"
else
    bad "C99 util 严格编译" "$(head -2 "$W/cc.err")"
fi

"$C6C" --emit-c --single-c --use-stdlib="$C99LIB" -o "$W/c99src/user.c" \
    "$FAKE/std/demo/user.c6" >"$W/c99user.emit" 2>&1
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/c99src/user.c" ]; then
    ok "C99：user 源模块发出单文件 C（--emit-c --single-c）"
else
    bad "C99 user 发射" "rc=$rc $(head -2 "$W/c99user.emit")"
fi
if [ -f "$W/c99src/user.c" ] && strict_cc_obj "$W/c99obj/user.o" \
        "$W/c99src/user.c"; then
    ok "C99：user 单文件通过严格 cc -c"
else
    bad "C99 user 严格编译" "$(head -2 "$W/cc.err")"
fi

# ---- 6. 改名隐藏伪 std 源码根：下面所有消费者只能用 libdir ----
mv "$FAKE" "$FAKE.hidden"

cat >"$W/client.c6" <<'C6'
import std.demo.util;
import std.demo.user;

int printf(const char *fmt, ...);

int main(void)
{
    i64 x = twice(add64(3, 4));
    Box@int b = { 7, 1 };
    int y = gid@int(b.v);
    printf("%d %d %d\n", (int)x, y, (int)gcounter);
    return (x == 14 && y == 7 && gcounter == 41) ? 0 : 1;
}
C6

"$C6C" --use-stdlib="$LIB" "$W/client.c6" -o "$W/client" \
    >"$W/nat.out" 2>"$W/nat.err"
rc=$?
if [ "$rc" = 0 ] && [ -x "$W/client" ]; then
    ok "native 直出（--use-stdlib，无 std 源根）"
else
    bad "native 直出" "rc=$rc $(head -2 "$W/nat.err")"
fi
out=$("$W/client" 2>/dev/null)
rc=$?
if [ "$rc" = 0 ] && [ "$out" = "14 7 41" ]; then
    ok "native 直出运行输出/退出码正确（14 7 41）"
else
    bad "native 直出运行" "rc=$rc out=[$out]"
fi

out=$("$C6C" --use-stdlib="$LIB" -run "$W/client.c6" 2>/dev/null)
rc=$?
last=$(printf '%s\n' "$out" | tail -n 1)
if [ "$rc" = 0 ] && [ "$last" = "14 7 41" ]; then
    ok "native -run 只凭 libdir 运行正确"
else
    bad "native -run" "rc=$rc out=[$out]"
fi

out=$(C6_STDLIB="$LIB" "$C6C" -run "$W/client.c6" 2>/dev/null)
rc=$?
last=$(printf '%s\n' "$out" | tail -n 1)
if [ "$rc" = 0 ] && [ "$last" = "14 7 41" ]; then
    ok "C6_STDLIB 环境变量等效 --use-stdlib"
else
    bad "C6_STDLIB 环境变量" "rc=$rc out=[$out]"
fi

"$C6C" -c --use-stdlib="$LIB" "$W/client.c6" -o "$W/client.o" \
    >"$W/obj.out" 2>"$W/obj.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/client.o" ]; then
    "$C6C" --use-stdlib="$LIB" "$W/client.o" -o "$W/client_link" \
        >"$W/link.out" 2>"$W/link.err"
    lrc=$?
    if [ "$lrc" = 0 ] && [ -x "$W/client_link" ]; then
        out=$("$W/client_link" 2>/dev/null)
        rrc=$?
        if [ "$rrc" = 0 ] && [ "$out" = "14 7 41" ]; then
            ok "native -c 分开编译 + --use-stdlib 链接运行正确"
        else
            bad "-c 链接后运行" "rc=$rrc out=[$out]"
        fi
    else
        bad "-c 后链接" "rc=$lrc $(head -2 "$W/link.err")"
    fi
else
    bad "-c --use-stdlib" "rc=$rc $(head -2 "$W/obj.err")"
fi

# c6c build 项目路径（--use-stdlib 与 C6_STDLIB 两种）
mkdir -p "$W/proj"
cat >"$W/proj/c6c.yaml" <<'YAML'
name: demo
version: 0.1.0
kind: app
out: build/demo
sources:
  - main.c6
include:
  - .
YAML
cp "$W/client.c6" "$W/proj/main.c6"
(cd "$W/proj" && "$C6C" build --use-stdlib="$LIB") \
    >"$W/proj.out" 2>"$W/proj.err"
rc=$?
if [ "$rc" = 0 ] && [ -x "$W/proj/build/demo" ]; then
    out=$("$W/proj/build/demo" 2>/dev/null)
    rrc=$?
    if [ "$rrc" = 0 ] && [ "$out" = "14 7 41" ]; then
        ok "c6c build --use-stdlib 项目构建并运行正确"
    else
        bad "c6c build 运行" "rc=$rrc out=[$out]"
    fi
else
    bad "c6c build --use-stdlib" "rc=$rc $(head -2 "$W/proj.err")"
fi
rm -rf "$W/proj/build"
(cd "$W/proj" && C6_STDLIB="$LIB" "$C6C" build) \
    >"$W/proj_env.out" 2>"$W/proj_env.err"
rc=$?
if [ "$rc" = 0 ] && [ -x "$W/proj/build/demo" ]; then
    out=$("$W/proj/build/demo" 2>/dev/null)
    if [ "$out" = "14 7 41" ]; then
        ok "c6c build 经 C6_STDLIB 项目构建并运行正确"
    else
        bad "c6c build C6_STDLIB 运行" "out=[$out]"
    fi
else
    bad "c6c build C6_STDLIB" "rc=$rc $(head -2 "$W/proj_env.err")"
fi

# ---- 7. ABI 对账失败路径 ----
cp "$LIB/abi.key" "$W/abi.saved"
printf 'c6std-abi 1 native 0.9.1 0000000000000000\n' >"$LIB/abi.key"
"$C6C" --use-stdlib="$LIB" "$W/client.c6" -o "$W/abibad" \
    >"$W/abibad.out" 2>"$W/abibad.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'ABI 键不匹配' "$W/abibad.err"; then
    ok "abi.key 坏哈希被拒（rc=2 + 诊断）"
else
    bad "abi.key 坏哈希" "rc=$rc $(head -2 "$W/abibad.err")"
fi
cp "$W/abi.saved" "$LIB/abi.key"

rm -f "$LIB/abi.key"
"$C6C" --use-stdlib="$LIB" "$W/client.c6" -o "$W/abimiss" \
    >"$W/abimiss.out" 2>"$W/abimiss.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '找不到 ABI 键' "$W/abimiss.err"; then
    ok "缺 abi.key 被拒（rc=2 + 诊断）"
else
    bad "缺 abi.key" "rc=$rc $(head -2 "$W/abimiss.err")"
fi
cp "$W/abi.saved" "$LIB/abi.key"

"$C6C" --emit-c --split-c --use-stdlib="$LIB" -o "$W/c99app" "$W/client.c6" \
    >"$W/wrongbe.out" 2>"$W/wrongbe.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'ABI 键不匹配' "$W/wrongbe.err" \
   && grep -q 'c99' "$W/wrongbe.err"; then
    ok "native 库 key 用在 public C99 路径被拒（rc=2 + 后端诊断）"
else
    bad "native key 用于 C99 路径" "rc=$rc $(head -2 "$W/wrongbe.err")"
fi

"$C6C" --use-stdlib="$C99LIB" "$W/client.c6" -o "$W/revbe" \
    >"$W/revbe.out" 2>"$W/revbe.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'ABI 键不匹配' "$W/revbe.err"; then
    ok "c99 库 key 用在 native 路径被拒（rc=2）"
else
    bad "c99 key 用于 native 路径" "rc=$rc $(head -2 "$W/revbe.err")"
fi

# ---- 8. 按需选成员：未引用的 std 模块不得进二进制；选中成员在 runtime/user 之后 ----
"$C6C" -g --use-stdlib="$LIB" "$W/client.c6" -o "$W/client_g" \
    >"$W/cg.out" 2>"$W/cg.err"
rc=$?
if [ "$rc" = 0 ] && strings "$W/client_g" | grep -q 'UTIL_TEST_SHOULD_STRIP' \
   && ! strings "$W/client_g" | grep -q 'UNUSED_SYMBOL_SHOULD_NOT_LINK'; then
    ok "按需选成员：被引用模块标记在、未引用 std 模块（unused）标记缺席"
else
    bad "按需选成员" "rc=$rc"
fi

# 反向自证：真调用 unused_fn 时标记必须出现（证明上面的缺席不是标记本身不生效）
cat >"$W/client_unused.c6" <<'C6'
import std.demo.unused;

int main(void) { return unused_fn(1) == 1 ? 0 : 1; }
C6
"$C6C" -g --use-stdlib="$LIB" "$W/client_unused.c6" -o "$W/cu" \
    >"$W/cu.out" 2>"$W/cu.err"
rc=$?
if [ "$rc" = 0 ] && strings "$W/cu" | grep -q 'UNUSED_SYMBOL_SHOULD_NOT_LINK'; then
    ok "反向自证：引用 unused_fn 时其标记确实进入二进制"
else
    bad "反向自证 unused" "rc=$rc"
fi
# 归档本身仍含 unused 成员与符号（不是发射阶段丢的，是链接选择丢弃的）
if [ -f "$LIB/libc6std.a" ] \
   && nm "$LIB/libc6std.a" 2>/dev/null | grep -q 'std__demo__unused__unused_fn' \
   && [ -f "$LIB/obj/std/demo/unused.o" ]; then
    ok "unused 成员仍在 libc6std.a 中（链接阶段按需丢弃）"
else
    bad "unused 成员归档检查"
fi

# ---- 9. C99 public CLI：--emit-c --split-c --use-stdlib=<c99lib> ----
cat >"$W/app.c6" <<'C6'
import std.demo.user;

int printf(const char *fmt, ...);

int main(void)
{
    i64 x = twice(7);
    printf("%d\n", (int)x);
    return x == 14 ? 0 : 1;
}
C6
rm -rf "$W/c99app"
mkdir -p "$W/c99app"
"$C6C" --emit-c --split-c --use-stdlib="$C99LIB" -o "$W/c99app" "$W/app.c6" \
    >"$W/c99app.emit" 2>"$W/c99app.err"
rc=$?
APP_C=$(find "$W/c99app" -maxdepth 1 -name '*.c' ! -name 'c6rt.c' | head -n 1)
APP_H=$(find "$W/c99app" -maxdepth 1 -name '*.h' | head -n 1)
NSTD=$(find "$W/c99app" -type f \( -name '*util*' -o -name '*user*' -o -name '*types*' \) | wc -l | tr -d ' ')
if [ "$rc" = 0 ] && [ -n "$APP_C" ] && [ -n "$APP_H" ] && [ "$NSTD" = 0 ]; then
    ok "C99 public split-c：只出 app 分片 + 共享头，无 std 分片"
else
    bad "C99 public split-c 输出" "rc=$rc app=[$APP_C] h=[$APP_H] nstd=$NSTD $(head -2 "$W/c99app.err")"
fi
if [ -n "$APP_H" ] \
   && grep -q 'std__demo__user__twice' "$APP_H" \
   && grep -q 'std__demo__util__add64' "$APP_H" \
   && grep -q 'std__core__types__i64' "$APP_H"; then
    ok "C99 共享头含嵌套 iface 的 std 声明/原型/类型"
else
    bad "C99 共享头声明" "$(head -3 "$APP_H" 2>/dev/null)"
fi
if [ -n "$APP_C" ] && strict_cc_obj "$W/c99obj/app.o" -I "$W/c99app" "$APP_C"; then
    ok "C99 app 分片严格 cc 编译通过"
else
    bad "C99 app 分片严格编译" "$(head -2 "$W/cc.err")"
fi
# 若发射了共享 c6rt.c 就一并编译（当前 runtime 也可能 inline 进分片）
EXTRA_OBJ=""
if [ -f "$W/c99app/c6rt.c" ]; then
    if strict_cc_obj "$W/c99obj/c6rt.o" -I "$W/c99app" "$W/c99app/c6rt.c"; then
        EXTRA_OBJ="$W/c99obj/c6rt.o"
    fi
fi
if [ -f "$W/c99obj/app.o" ] && [ -f "$W/c99obj/util.o" ] && [ -f "$W/c99obj/user.o" ]; then
    if strict_cc_exe "$W/c99obj/app" "$W/c99obj/app.o" "$W/c99obj/util.o" \
            "$W/c99obj/user.o" $EXTRA_OBJ; then
        out=$("$W/c99obj/app" 2>/dev/null)
        rrc=$?
        if [ "$rrc" = 0 ] && [ "$out" = "14" ]; then
            ok "C99 app 与预编译 std 对象链接后运行输出/退出码正确（14）"
        else
            bad "C99 链接产物运行" "rc=$rrc out=[$out]"
        fi
    else
        bad "C99 链接 app + std 对象" "$(head -2 "$W/cc.err")"
    fi
else
    bad "C99 链接前提（对象缺失）"
fi

# ---- 10. C99 --single-c 从 .c6i 解析泛型模板体 ----
cat >"$W/app_gen.c6" <<'C6'
import std.demo.util;

int printf(const char *fmt, ...);

int main(void)
{
    Box@int b = { 5, 1 };
    int y = gid@int(b.v);
    printf("%d\n", y);
    return y == 5 ? 0 : 1;
}
C6
"$C6C" --emit-c --single-c --use-stdlib="$C99LIB" -o "$W/c99src/gen.c" \
    "$W/app_gen.c6" >"$W/c99gen.emit" 2>"$W/c99gen.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/c99src/gen.c" ] \
   && grep -q 'c6_gi_std__demo__util__gid_int' "$W/c99src/gen.c" \
   && grep -q 'struct std__demo__util__Box_int' "$W/c99src/gen.c"; then
    ok "C99 --single-c 从 iface 解析泛型函数模板体 + 泛型结构体"
else
    bad "C99 泛型模板 iff" "rc=$rc $(head -2 "$W/c99gen.err")"
fi
if [ -f "$W/c99src/gen.c" ] && strict_cc_obj "$W/c99obj/gen.o" "$W/c99src/gen.c"; then
    if strict_cc_exe "$W/c99obj/gen" "$W/c99obj/gen.o" "$W/c99obj/util.o" "$W/c99obj/user.o"; then
        out=$("$W/c99obj/gen" 2>/dev/null)
        rrc=$?
        if [ "$rrc" = 0 ] && [ "$out" = "5" ]; then
            ok "C99 泛型单文件产物严格编译/链接/运行正确（5）"
        else
            bad "C99 泛型运行" "rc=$rrc out=[$out]"
        fi
    else
        bad "C99 泛型链接" "$(head -2 "$W/cc.err")"
    fi
else
    bad "C99 泛型严格编译" "$(head -2 "$W/cc.err")"
fi

echo "c6c stdlib-archive 回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
