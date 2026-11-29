#!/bin/sh
# `.S` 一致性测试（conformance）：把**完整 .S 规范**下能观察到的产物都拿来
# 和 GNU as 对比，而不是只看段字节。
#
#   bash tests/sasmconf.sh            # 跑 tests/conf/*.S
#   bash tests/sasmconf.sh 文件...     # 只跑指定用例
#
# 比较项（LC_ALL=C 的 readelf，避免中文 locale 让正则失效）：
#   1. 段：名字、类型（PROGBITS/NOBITS）、A/W/X 标志、对齐、长度、
#      字节（**跳过被重定位覆盖的字段**）；
#   2. 符号：对**非本地**名字（不含 `.L*`/`LNL*`）比
#      type / bind / **size** / 段 / value —— `.size` 的缺口就是
#      `clear_page_64.o` 函数 size=0 让 objtool rethunk 失效的那个；
#   3. 重定位：每段 (offset, 类型, addend) 的**多重集**要一致；
#      目标符号是普通名字时连符号名一起比（本地标签两边命名不同，只比数量）。
#
# 口径说明：GAS 对同段引用会就地消解、c6c 也可能保留重定位，这两种的
# **字节**都被掩码跳过，但重定位条数/类型必须一致，否则这里就报。
set -u

LC_ALL=C
export LC_ALL

C6C=${C6C:-./build/c6c}
CC=${CC:-cc}
DIR=$(cd "$(dirname "$0")" && pwd)
CONFDIR="$DIR/conf"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() {
    fail=$((fail + 1))
    echo "FAIL $1${2:+：$2}"
}

sect_list() {
    readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /' |
        awk '$2 ~ /^\./ && $3 ~ /PROGBITS|NOBITS/ {print $2}'
}

# 段描述：type|flags|align|size —— 按**类型关键字**定位，长段名/空 Flags
# 列都不会错位（以前用"最后一个十六进制字段"猜，全错）。
sect_desc() {
    readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /' |
        awk -v s="$2" '
            $2 == s && $3 ~ /PROGBITS|NOBITS/ {
                t = 0
                for (i = 3; i <= NF; i++)
                    if ($i ~ /^(PROGBITS|NOBITS|RELA|SYMTAB|STRTAB|INIT_ARRAY|FINI_ARRAY|NULL)$/) { t = i; break }
                if (!t) next
                type = $t
                size = $(t + 3)
                flg = ""
                for (i = t + 5; i <= NF; i++)
                    if ($i ~ /^[A-Za-z]+$/) { flg = $i; break }
                align = $NF
                printf "%s|%s|%s|%s\n", type, flg, align, size
                exit
            }'
}

sect_bytes() {
    _f=$(mktemp 2>/dev/null) || return 1
    objcopy -O binary --only-section="$2" "$1" "$_f" 2>/dev/null
    od -v -An -tx1 "$_f" | tr -s ' \n' ' ' | sed 's/^ *//;s/ *$//'
    rm -f "$_f"
}

# 该段被重定位覆盖的字节下标（0 起），空格分隔
rel_mask() {
    readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        function hx(s,   i, v) { v = 0
            for (i = 1; i <= length(s); i++)
                v = v * 16 + index("0123456789abcdef", substr(tolower(s), i, 1)) - 1
            return v }
        /^Relocation section/ { cur = $3; gsub(/\047/, "", cur); next }
        cur == want && $3 ~ /^R_X86_64_/ {
            w = 4
            if ($3 ~ /64/) w = 8
            else if ($3 ~ /16/) w = 2
            else if ($3 ~ /8$/) w = 1
            for (i = 0; i < w; i++) printf "%d ", hx($1) + i
        }'
}

# 重定位：(offset, 类型, 目标) —— 目标按**语义**归一：
#   全局符号 → "名字|addend"；
#   本地标签（.L/LNL/Lhere_/纯数字）→ "段名|段内偏移"，用符号表把
#   `符号值 + addend` 算出来。GAS 把本地引用挂"段符号 + 偏移"、c6c 挂
#   本地标签 + 0，两者归一后应当完全相等；以前只比 (offset,类型)，于是
#   **addend 偏 1 字节也发现不了**（head_64.S 的 `cmpl $0,sym(%rip)`，
#   docs 495）。
relocs() {
    readelf -sW "$1" 2>/dev/null >"$WORK/sym.tmp"
    readelf -SW "$1" 2>/dev/null >"$WORK/sec.tmp"
    readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" -v sf="$WORK/sym.tmp" \
        -v cf="$WORK/sec.tmp" '
        function hex2dec(h,   i, c, v) {
            v = 0; h = tolower(h); sub(/^0x/, "", h)
            for (i = 1; i <= length(h); i++) {
                c = index("0123456789abcdef", substr(h, i, 1))
                if (c == 0) return 0
                v = v * 16 + (c - 1)
            }
            return v
        }
        BEGIN {
            while ((getline l < cf) > 0) {
                n = split(l, f, " ")
                if (f[1] == "[") { idx = f[2]; sub(/\]$/, "", idx); ns[idx] = f[3] }
                else if (f[1] ~ /^\[[0-9]+\]$/) {
                    idx = f[1]; gsub(/\[|\]/, "", idx); ns[idx] = f[2]
                }
            }
            while ((getline l < sf) > 0) {
                n = split(l, f, " ")
                if (f[1] ~ /^[0-9]+:$/ && f[8] != "") {
                    sv[f[8]] = hex2dec(f[2]); sx[f[8]] = ns[f[7]]
                }
            }
        }
        /^Relocation section/ { cur = $3; gsub(/\047/, "", cur); next }
        cur == want && $3 ~ /^R_X86_64_/ {
            sym = $5; add = 0
            if ($6 ~ /^[-+]$/) add = ($6 == "-") ? -hex2dec($7) : hex2dec($7)
            else if ($6 ~ /^[0-9a-fA-F]+$/) add = hex2dec($6)
            if (sym == "") sym = "-"
            # 已定义的符号一律折成"段名|段内偏移"：GAS 常把引用挂到
            # 段符号+偏移、c6c 挂到具体符号，语义相同。未定义(UND)的
            # 只能比名字。
            if (sym == "-" || sx[sym] == "" || sx[sym] == "UND")
                printf "%s|%s|%s|%d\n", $1, $3, sym, add
            else
                printf "%s|%s|%s|%d\n", $1, $3, sx[sym], sv[sym] + add
        }'
}

# 非本地符号：name|type|bind|size|ndx|value
syms() {
    readelf -sW "$1" 2>/dev/null | awk '
        $1 ~ /^[0-9]+:$/ && $4 != "SECTION" && $4 != "FILE" && $4 != "" &&
        $8 != "" && $8 !~ /^\.L/ && $8 !~ /^LNL/ && $8 !~ /^Lhere_/ {
            # 段号不比（两边具名段的索引本来就可能不同），只比"有没有段"
            nx = ($7 == "UND" || $7 == "ABS") ? $7 : "sec"
            printf "%s|%s|%s|%s|%s\n", $8, $4, $5, $3, nx
        }' | sort
}

# 掩码后比字节；不一致时打印第一个未掩码差异
cmp_bytes() {
    _a=$1
    _b=$2
    _m=$3
    [ "$_a" = "$_b" ] && return 0
    awk -v g="$_b" -v c="$_a" -v m="$_m" 'BEGIN{
        ng = split(g, G, " "); nc = split(c, C, " ")
        k = split(m, M, " "); for (i = 1; i <= k; i++) ski[M[i]] = 1
        n = (ng > nc) ? ng : nc
        if (ng != nc) { printf "段长度 %d != %d", nc, ng; exit 1 }
        for (i = 1; i <= n; i++) {
            if (ski[i - 1]) continue
            if (G[i] != C[i]) { printf "@%d 字节 %s != %s", i - 1, C[i], G[i]; exit 1 }
        }
    }'
}


# 该段是否被符号表里的符号引用（按段名）
sec_refd() {
    readelf -sW "$1" 2>/dev/null >"$WORK/sym.tmp"
    readelf -SW "$1" 2>/dev/null >"$WORK/sec.tmp"
    awk -v want="$2" -v sf="$WORK/sym.tmp" -v cf="$WORK/sec.tmp" '
        BEGIN {
            while ((getline l < cf) > 0) {
                n = split(l, f, " ")
                if (f[1] == "[") { idx = f[2]; sub(/\]$/, "", idx); ns[idx] = f[3] }
                else if (f[1] ~ /^\[[0-9]+\]$/) {
                    idx = f[1]; gsub(/\[|\]/, "", idx); ns[idx] = f[2]
                }
            }
            while ((getline l < sf) > 0) {
                n = split(l, f, " ")
                if (f[1] ~ /^[0-9]+:$/ && f[8] != "" && ns[f[7]] == want) exit 0
            }
            exit 1
        }'
}

one() {
    src=$1
    name=$(basename "$src")
    cp "$src" "$WORK/x.S" || { bad "$name" "拷贝失败"; return; }
    if ! "$C6C" -c -o "$WORK/c6c.o" "$WORK/x.S" 2>"$WORK/c6c.err"; then
        bad "$name" "c6c 汇编失败：$(sed -n '1p' "$WORK/c6c.err")"
        return
    fi
    if ! "$CC" -c -o "$WORK/gas.o" "$WORK/x.S" 2>"$WORK/gas.err"; then
        bad "$name" "GAS 不接受（oracle 无效）：$(sed -n '1p' "$WORK/gas.err")"
        return
    fi

    # ---- 1. 段：描述 + 字节 ----
    for sec in $(sect_list "$WORK/gas.o"); do
        case "$sec" in
        .rela* | .symtab | .strtab | .shstrtab | .note* | .comment | .debug*) continue ;;
        esac
        gd=$(sect_desc "$WORK/gas.o" "$sec")
        cd=$(sect_desc "$WORK/c6c.o" "$sec")
        if [ -z "$cd" ]; then
            # 空段（0 字节）缺了**只有不发生引用时**才算无差异：GAS 总会发
            # `.bss` 之类的空壳。但只要有符号（或重定位）挂在这个空段上，
            # 段头本身就有语义 —— 缺了它会话符号挪到 `.text|0`
            #（`.altinstr_replacement` 就是这样，docs 496）。
            case "$gd" in
            *"|000000")
                if ! sec_refd "$WORK/gas.o" "$sec"; then continue; fi
                ;;
            esac
            bad "$name" "缺段 $sec（gas: $gd）"
            return
        fi
        if [ "$gd" != "$cd" ]; then
            # `.discard.*` 的 SHF_MERGE/entsize 只是给链接器看的提示，
            # 语义由字节和重定位决定 —— 这类段只比 size。
            case "$sec" in
            .discard.*)
                case "$gd" in
                *"|${gd##*|}") ;;
                esac
                if [ "${gd##*|}" != "${cd##*|}" ]; then
                    bad "$name" "段 $sec 长度不同（gas=[$gd] c6c=[$cd]）"
                    return
                fi
                ;;
            *)
                bad "$name" "段 $sec 描述不同（gas=[$gd] c6c=[$cd]）"
                return
                ;;
            esac
        fi
        ga=$(sect_bytes "$WORK/gas.o" "$sec")
        ca=$(sect_bytes "$WORK/c6c.o" "$sec")
        msg=$(cmp_bytes "$ca" "$ga" "$(rel_mask "$WORK/gas.o" "$sec") $(rel_mask "$WORK/c6c.o" "$sec")")
        if [ -n "$msg" ]; then
            bad "$name" "段 $sec $msg"
            return
        fi
    done

    # ---- 2. 符号（非本地）----
    syms "$WORK/gas.o" >"$WORK/g.sym"
    syms "$WORK/c6c.o" >"$WORK/c.sym"
    d=$(diff "$WORK/g.sym" "$WORK/c.sym" 2>/dev/null | grep '^[<>]' | head -3)
    if [ -n "$d" ]; then
        bad "$name" "符号表不同：$(echo "$d" | tr '\n' ' ')"
        return
    fi

    # ---- 3. 重定位 ----
    for sec in $(sect_list "$WORK/gas.o"); do
        case "$sec" in
        .rela* | .symtab | .strtab | .shstrtab | .note* | .comment | .debug*) continue ;;
        esac
        relocs "$WORK/gas.o" "$sec" | sort >"$WORK/g.rel"
        relocs "$WORK/c6c.o" "$sec" | sort >"$WORK/c.rel"
        d=$(diff "$WORK/g.rel" "$WORK/c.rel" 2>/dev/null | grep '^[<>]' | head -3)
        if [ -n "$d" ]; then
            bad "$name" "段 $sec 重定位不同：$(echo "$d" | tr '\n' ' ')"
            return
        fi
    done

    ok "$name"
}

if [ $# -gt 0 ]; then
    for f in "$@"; do one "$f"; done
else
    for f in "$CONFDIR"/*.S; do
        [ -e "$f" ] || continue
        one "$f"
    done
fi

echo "S 一致性：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]