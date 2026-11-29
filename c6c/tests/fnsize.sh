#!/bin/sh
# 函数符号 st_size 回归：objtool 靠 st_size 界定"这个函数体从哪到哪"，
# 拿 extable 里的地址反查指令时第一步用的就是它。
#
# 口径（见 src/x64.c6 的 x64_compile / x64_func_begin）：
#   1. st_value 指向序言第一字节（push rbp），但序言本身也是函数体，
#      所以 size 的量起点必须在 `x64_func_begin()` **之前**；从它之后量
#      会整整漏掉 21 字节的序言（push rbp / mov rbp,rsp / sub rsp,imm32 /
#      6 条 push）；
#   2. 尾声（pop…/add rsp/leave/ret）也要算进 size：它由 IR_RET 发在函数
#      体里，必须盖到最后一条 ret 为止；
#   3. c6c 目前不在函数之间发对齐填充，所以理想情况下相邻两个 FUNC 符号
#      首尾相接：value + size == 下一个 FUNC 的 value，最后一个函数的
#      value + size == .text 段大小。大了会盖住下一个函数（objtool 顺着
#      size 反汇编会读进下一个函数的序言），小了会留下"不属于任何函数"
#      的字节（objtool: not in any function）。
#
# 这个用例不能塞进 run.sh 的"编成可执行再比退出码"模板里——它要用
# readelf 看符号表，所以单独一个脚本，由 run.sh 兜底调用。
set -u

C6C=${C6C:-./build/c6c}
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

if ! command -v readelf >/dev/null 2>&1 || ! command -v od >/dev/null 2>&1; then
    echo "SKIP fnsize（没有 readelf/od）"
    exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# 最小样例：两个普通函数 + 一个只有一条 return 的函数。
# `int a(int x){return x+1+2+3;}` 的机器码里有两段尾声（显式 return 一段、
# 前端补的隐式 return 一段），正好钉住"size 要盖到最后一字节"。
cat >"$WORK/sz.c" <<'EOF'
int a(int x){return x+1+2+3;}
int b(int x){int y=x*3; return y;}
int c(int x){return x-1;}
EOF

if ! "$C6C" -c "$WORK/sz.c" -o "$WORK/sz.o" >"$WORK/cc.log" 2>&1; then
    bad "最小样例编译" "$(sed -n '1,3p' "$WORK/cc.log" | tr '\n' ' ')"
    echo "函数 st_size 回归：通过 $pass / 失败 $fail"
    exit 1
fi
ok "最小样例编译"

# .text 的段号 / 段大小 / 文件内偏移。readelf -SW 的表项形如
#   [ 1] .text  PROGBITS  0000000000000000 000040 000157 00  AX  0  0  16
# awk 切出来是 $2="1]" $3=".text" $6=off $7=size。
SEC=$(LC_ALL=C readelf -SW "$WORK/sz.o" |
      awk '$3==".text" && $4=="PROGBITS" {v=$2; gsub(/[\[\]]/,"",v); print v, $6, $7}')
if [ -z "$SEC" ]; then
    bad "找到 .text 段"
    echo "函数 st_size 回归：通过 $pass / 失败 $fail"
    exit 1
fi
TEXT_IDX=${SEC%% *}
REST=${SEC#* }
# 注意：readelf 的字段是**不带 0x 的十六进制**，而 shell 的算术把前导 0
# 当八进制（000040 会被算成 32），所以这里一律显式转成十进制再参与加法。
TEXT_OFF=$((0x$(echo "$REST" | cut -d' ' -f1)))
TEXT_SIZE=$((0x$(echo "$REST" | cut -d' ' -f2)))
ok ".text 段 idx=$TEXT_IDX size=$TEXT_SIZE"

# 该段里的 FUNC 符号：value(hex) / size(dec) / name，按 value 升序。
LC_ALL=C readelf -sW "$WORK/sz.o" |
    awk -v idx="$TEXT_IDX" '$4=="FUNC" && $7==idx {print $2, $3, $8}' |
    while read -r v s n; do
        echo "$((0x$v)) $s $n"
    done | sort -n >"$WORK/syms"
NSYM=$(wc -l <"$WORK/syms" | tr -d ' ')
if [ "$NSYM" != "3" ]; then
    bad "FUNC 符号 3 个" "实际 $NSYM 个：$(tr '\n' ';' <"$WORK/syms")"
else
    ok "FUNC 符号 3 个"
fi

# 逐函数核对：起点的是序言字节、终点落在 ret 上、与下一个符号首尾相接。
prev_v=""
prev_s=""
prev_n=""
while read -r v s n; do
    if [ "$s" -le 0 ]; then
        bad "$n 的 st_size" "是 0（没有写 st_size，objtool 无法界定函数范围）"
    fi
    # 覆盖的最后一字节必须是 ret：尾声在 size 里，不能停在函数中间。
    last=$((TEXT_OFF + v + s - 1))
    b=$(od -An -tx1 -j "$last" -N1 "$WORK/sz.o" | tr -d ' \n')
    if [ "$b" != "c3" ]; then
        bad "$n 的末字节是 ret" "0x$b（size=$s 没盖到函数最后一条 ret）"
    elif [ "$s" -gt 0 ]; then
        ok "$n 的末字节是 ret（size=$s）"
    fi
    # 起点必须是序言第一条指令：顺带钉住 value 与 size 的配合。
    first=$((TEXT_OFF + v))
    fb=$(od -An -tx1 -j "$first" -N1 "$WORK/sz.o" | tr -d ' \n')
    if [ "$fb" != "55" ]; then
        bad "$n 的起点是序言" "0x$fb（不是 push rbp）"
    fi
    if [ -n "$prev_n" ]; then
        end=$((prev_v + prev_s))
        if [ "$end" -gt "$v" ]; then
            bad "$prev_n → $n 不重叠" \
                "$prev_n 的 size=$prev_s，结束于 $end，但 $n 起于 $v（盖住了 $((end - v)) 字节）"
        elif [ "$end" -lt "$v" ]; then
            bad "$prev_n → $n 无空隙" \
                "$prev_n 的 size=$prev_s，结束于 $end，但 $n 起于 $v（$((v - end)) 字节不属于任何函数）"
        else
            ok "$prev_n → $n 首尾相接（$end）"
        fi
    fi
    prev_v=$v
    prev_s=$s
    prev_n=$n
done <"$WORK/syms"

# 最后一个函数盖到 .text 段尾。
if [ -n "$prev_n" ]; then
    end=$((prev_v + prev_s))
    if [ "$end" -gt "$TEXT_SIZE" ]; then
        bad "$prev_n 不越过 .text 段尾" "结束于 $end，段大小 $TEXT_SIZE"
    elif [ "$end" -lt "$TEXT_SIZE" ]; then
        bad "$prev_n 盖到 .text 段尾" \
            "结束于 $end，段大小 $TEXT_SIZE（$((TEXT_SIZE - end)) 字节不属于任何函数）"
    else
        ok "$prev_n 盖到 .text 段尾（$end）"
    fi
fi

echo "函数 st_size 回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
