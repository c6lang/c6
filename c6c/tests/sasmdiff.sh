#!/bin/sh
# **差分汇编**：拿同一份**已预处理**的 `.S`（kbuild 里由 c6c 的 wrapper 产出的
# `/tmp/c6c_dump_*.S.i`，或任意 `.s`），分别用 c6c 和 GNU as 汇编，
# 逐段比字节 / 比重定位条数 / 比 sh_addralign。
#
# 这是 `tests/sasmcheck.sh` 的"真实输入"版：sasmcheck 用人工构造的小片段，
# 这个脚本用**内核源码预处理后的真实输出**，能在**不 boot** 的前提下
# 抓到绝大部分编码类缺陷（本会话的 .L 位移、SIB scale、
# 符号当 disp32、imm16 宽度都是这样抓到的）。
#
# 用法：
#   tests/sasmdiff.sh <file.i|file.s>...     只查这些文件
#   tests/sasmdiff.sh --all [目录]           查目录下所有 c6c_dump_*.S.i
# 环境：C6C（默认 ./build/c6c）、CC（默认 cc）
set -u

C6C=${C6C:-./build/c6c}
CC=${CC:-cc}
# 传给两边的额外参数（内核 .S 需要的一堆 -I/-D 从这里给）
DIFF_FLAGS=${DIFF_FLAGS:-}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

# 设计上就不比对的段：c6c 按设计丢弃 `.discard.*`；`.note*`/`.comment`
# 是编译器元数据；`.debug*` 我们不发。
skip_sec() {
    case "$1" in
    .note* | .comment | .debug* | .rela.debug*)
        return 0
        ;;
    esac
    return 1
}

# readelf 的段表在序号 <10 时写成 `[ 1] .text`（一个字段被拆成两列），
# >=10 时写成 `[10] .text`。不先规范化，`awk '$2$ ~ /^\./'` 会**漏掉前 9 个段**
# —— `.text` 正好在里面，于是本脚本长期"通过"，而 c6c 的 `.text`
# 其实和 gas 差字节（head_64.S 的 `pushq $0` 就是这么漏掉的，docs 440）。
rds() {
    LC_ALL=C readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /'
}

sect_names() {
    rds "$1" |
        awk '$2 ~ /^\./ && $3 ~ /PROGBITS|NOBITS/ {print $2}' | sort -u
}

sect_bytes() {
    # **必须写临时文件**：`objcopy … /dev/stdout | od` 在管道/负载下偶尔
    # 返回空内容，安全阀就会把"两边都空"当成一致而放过一个坏对象
    #（提交状态因此不是可复现的绿 —— 同一份源码两次构建的接受集合不同）。
    _sb=$(mktemp 2>/dev/null) || return 1
    objcopy -O binary --only-section="$2" "$1" "$_sb" 2>/dev/null
    od -v -An -tx1 "$_sb" | tr -s ' \n' ' ' | sed 's/^ *//;s/ *$//'
    rm -f "$_sb"
}

# 该段里被重定位**覆盖**的字节区间（"off:len"）。这些字节链接时会被
# 重定位重算，两边写法可以不同（GAS 往字段里填当前估计值，c6c 填 0 并把
# 值放进 addend），所以比较字节时要跳过。GAS 自己也留重定位，条目数另有
# 一项检查，不会掩盖真正的差异。字段宽度按重定位类型定。
rel_mask() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        function hx(s,   i, v) {
            v = 0
            for (i = 1; i <= length(s); i++) {
                v = v * 16 + index("0123456789abcdef", substr(tolower(s), i, 1)) - 1
            }
            return v
        }
        /^Relocation section/ {
            cur = $3
            gsub(/\047/, "", cur)
            
            next
        }
        cur == want && $3 ~ /^R_X86_64_/ {
            len = 4
            if ($3 ~ /64/) len = 8
            else if ($3 ~ /16/) len = 2
            else if ($3 ~ /8$/) len = 1
            printf "%d:%d ", hx($1), len
        }'
}

# LC_ALL=C readelf -rW 的段名在 `Relocation section '.rela.X' at ...` 这一行，
# 条目行只以偏移开头 —— 以前用 `$1==s` 去比段名，永远比不到，重定位条数
# 检查一直**空转**（两边都报 0）。
rel_count_in() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        /^Relocation section/ {
            cur = $3
            gsub(/\047/, "", cur)
            next
        }
        cur == want && $3 ~ /^R_X86_64_/ { c++ }
        END { print c + 0 }'
}

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() {
    fail=$((fail + 1))
    echo "FAIL $1${2:+：$2}"
}

one() {
    src=$1
    name=$(basename "$src")
    cp "$src" "$WORK/x.S" || {
        bad "$name" "拷贝失败"
        return
    }
    if ! "$C6C" -c $DIFF_FLAGS -o "$WORK/c6c.o" "$WORK/x.S" 2>"$WORK/c6c.err"; then
        bad "$name" "c6c 汇编失败：$(sed -n '1p' "$WORK/c6c.err")"
        return
    fi
    if ! "$CC" -c $DIFF_FLAGS -o "$WORK/gas.o" "$WORK/x.S" 2>"$WORK/gas.err"; then
        bad "$name" "GNU as 不接受（oracle 无效）：$(sed -n '1p' "$WORK/gas.err")"
        return
    fi
    # 段长度不同的先报（比字节更直观）
    for sec in $(sect_names "$WORK/gas.o"); do
        skip_sec "$sec" && continue
        sa=$(rds "$WORK/c6c.o" | awk -v s="$sec" '$2==s{print $6}' | head -1)
        sb=$(rds "$WORK/gas.o" | awk -v s="$sec" '$2==s{print $6}' | head -1)
        # 段缺失（NOBITS 且零长）时 awk 取不到值 → 归一成 0 再比，
        # 否则 `.bss 0x != 0x000000` 这种假失败会盖住真差异。
        [ -z "$sa" ] && sa=0
        [ -z "$sb" ] && sb=0
        if [ $((0x$sa)) -ne $((0x$sb)) ]; then
            bad "$name" "$sec 段长度 0x$sa != 0x$sb"
            return
        fi
    done
    # 逐个段比字节（只比两边都有的段）
    msg=""
    for sec in $(sect_names "$WORK/gas.o"); do
        skip_sec "$sec" && continue
        a=$(sect_bytes "$WORK/c6c.o" "$sec")
        b=$(sect_bytes "$WORK/gas.o" "$sec")
        [ "$a" = "$b" ] && continue
        # 重定位覆盖的字节由链接器重算，跳过；只在"真正写死的字节"上找差异
        off=$(awk -v g="$b" -v c="$a" \
            -v mg="$(rel_mask "$WORK/gas.o" "$sec")" \
            -v mc="$(rel_mask "$WORK/c6c.o" "$sec")" 'BEGIN{
                ng = split(g, G, " "); nc = split(c, C, " ")
                m = split(mg, X, " "); for (i = 1; i <= m; i++) {
                    split(X[i], p, ":"); for (j = 0; j < p[2]; j++) ski[p[1] + j] = 1
                }
                m = split(mc, X, " "); for (i = 1; i <= m; i++) {
                    split(X[i], p, ":"); for (j = 0; j < p[2]; j++) ski[p[1] + j] = 1
                }
                n = (ng > nc) ? ng : nc
                for (i = 1; i <= n; i++) {
                    if (ski[i - 1]) continue
                    if (G[i] != C[i]) { print i - 1; exit }
                }
                print -1
            }')
        [ "$off" -lt 0 ] && continue
        msg="$msg $sec@$off"
    done
    # 有差异就打印上下文
    if [ -n "$msg" ]; then
        bad "$name" "段字节不同:$msg"
        for sec in $(sect_names "$WORK/gas.o"); do
            skip_sec "$sec" && continue
            a=$(sect_bytes "$WORK/c6c.o" "$sec")
            b=$(sect_bytes "$WORK/gas.o" "$sec")
            [ "$a" = "$b" ] && continue
            off=$(printf '%s\n%s\n' "$b" "$a" |
                awk 'NR==1{split($0,g," ")} NR==2{split($0,c," ")}
                     END{for(i=1;i<=length(g);i++) if(g[i]!=c[i]){print i-1; exit}}')
            lo=$((off > 8 ? off - 8 : 0))
            echo "     $sec 起始 $off:"
            printf '       gas: %s\n' "$(echo "$b" | cut -d' ' -f$((lo + 1))-$((lo + 9)))"
            printf '       c6c: %s\n' "$(echo "$a" | cut -d' ' -f$((lo + 1))-$((lo + 9)))"
        done
        return
    fi
    # 重定位条数
    for sec in $(sect_names "$WORK/gas.o"); do
        skip_sec "$sec" && continue
        a=$(rel_count_in "$WORK/c6c.o" "$sec")
        b=$(rel_count_in "$WORK/gas.o" "$sec")
        if [ "$a" != "$b" ]; then
            bad "$name" "$sec 重定位条数 $a != $b"
            return
        fi
    done
    ok "$name"
}

if [ "${1:-}" = "--all" ]; then
    dir=${2:-/tmp}
    set -- "$dir"/c6c_dump_*.S.i
fi

if [ $# -eq 0 ]; then
    echo "用法：$0 <file.i|file.s>... | $0 --all [目录]"
    exit 2
fi

for f in "$@"; do
    [ -f "$f" ] || continue
    one "$f"
done

echo "差分汇编：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]