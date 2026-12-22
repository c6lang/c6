#!/bin/sh
# TAGNAME 反查表动态扩容回归：>512 个 struct/tag + 同名方法。
#
# 背景：c6c 的 TAGNAME_TY/TAGNAME_NM 曾是固定 512 槽，多 TU 导入闭包标签
# 累积超过 512 后 sym_tag_disp 静默丢弃，sym_tag_name 返回 NULL，方法符号
# 从 `<Struct>_<method>` 退化成裸 `method`，出现同名碰撞/未定义符号。
#
# 本脚本生成 N=1100 个 struct（跨过 512 与 1024 两次扩容），每个都定义同名
# 方法 m；编译并运行，断言每个方法返回自己的值；再编 -c 用 nm 核对
# T512_m/T513_m/T1099_m 等真符号都在，且不同方法不是同一个裸 m 地址。
set -u

C6C=${C6C:-./build/c6c}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

N=${TAGNAME_TEST_N:-1100}
SRC="$WORK/many.c6"
BIN="$WORK/many"
OBJ="$WORK/many.o"

# 生成源码：N 个 struct T0..T{N-1}，每个都有一个同名方法 m。
i=0
: >"$SRC"
while [ "$i" -lt "$N" ]; do
    printf 'struct T%s { int v; };\n' "$i" >>"$SRC"
    printf 'int m(struct T%s *s) { return s->v + %s; }\n' "$i" "$i" >>"$SRC"
    i=$((i + 1))
done
printf 'int main(void)\n{\n' >>"$SRC"
i=0
while [ "$i" -lt "$N" ]; do
    printf '    struct T%s a%s = { %s };\n' "$i" "$i" "$i" >>"$SRC"
    i=$((i + 1))
done
printf '    long sum = 0;\n' >>"$SRC"
i=0
while [ "$i" -lt "$N" ]; do
    printf '    sum += (&a%s)->m();\n' "$i" >>"$SRC"
    i=$((i + 1))
done
# sum = sum_i (i + i) = N*(N-1)
printf '    return sum == %s ? 0 : 1;\n}\n' "$((N * (N - 1)))" >>"$SRC"

fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1${2:+：$2}"; fail=$((fail + 1)); }

if "$C6C" -o "$BIN" "$SRC" >"$WORK/compile.log" 2>&1; then
    if "$BIN"; then
        ok ">512 标签/同名方法编译并运行（N=$N）"
    else
        bad ">512 标签/同名方法运行结果" "退出码 $?"
    fi
else
    bad ">512 标签/同名方法编译" "$(sed -n '1,3p' "$WORK/compile.log")"
fi

if "$C6C" -c -o "$OBJ" "$SRC" >"$WORK/obj.log" 2>&1; then
    if command -v nm >/dev/null 2>&1; then
        missing=""
        for sym in T0_m T511_m T512_m T513_m T1023_m T1024_m "T$((N - 1))_m"; do
            if ! nm "$OBJ" 2>/dev/null | grep -q " T ${sym}\$"; then
                missing="$missing $sym"
            fi
        done
        if [ -z "$missing" ]; then
            ok "方法真符号 T*_m 跨 512/1024 扩容后仍在（nm）"
        else
            bad "方法真符号缺失" "$missing"
        fi
        # 裸 m 只能是最多一个别名/入口，不能所有方法都挤在它上面：
        # T513_m 与 T1099_m 必须是不同地址的独立符号。
        a=$(nm "$OBJ" 2>/dev/null | awk '$3=="T513_m"{print $1}' | head -1)
        b=$(nm "$OBJ" 2>/dev/null | awk '$3=="T1099_m"{print $1}' | head -1)
        if [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ]; then
            ok "T513_m 与 T1099_m 地址不同（未退化为同一个裸 m）"
        else
            bad "T513_m/T1099_m 地址" "a=$a b=$b"
        fi
    else
        echo "skip nm 符号核对（没有 nm）"
    fi
else
    bad ">512 标签/同名方法 -c 编译" "$(sed -n '1,3p' "$WORK/obj.log")"
fi

echo "tagname 回归：失败 $fail"
[ "$fail" -eq 0 ]
