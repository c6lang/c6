#!/bin/sh
# as-verify —— 比较 c6c 与 GNU as 对**同一份**预处理输入产出的两个 ELF 目标文件，
# 判断能否用 c6c 的产物替换 gas 的产物。
#
#   as-verify <c6c.o> <gas.o>
#
# 退出码：0 = 等价（可以放心用 c6c 的），1 = 有实质差异（应回退 gas）。
#
# 判据（和 tests/sasmdiff.sh 一致，但作用在**对象**而不是源文件上）：
#   1. 每个段的长度一致（段集合按 gas 的 PROGBITS/NOBITS 列表）；
#   2. 每个段的字节一致 —— **跳过被重定位覆盖的字段**：GAS 会往
#      `call`/`jmp`/`mov $sym` 的字段里填当前估计值，c6c 填 0 并把值放进
#      addend，链接结果相同；
#   3. 每个段的重定位条数一致。
#
# 这个脚本是 as-wrapper 的**安全阀**：c6c 只要编出"不报错但字节不对"的对象
# （本会话就撞到过：head_64.S 掉 24 条 `pushq $0`、memcpy_64.S 短 28 字节），
# 内核会静默挂死，靠人肉二分极难定位。宁可当场回退，也不要产出坏内核。
set -u

[ $# -eq 2 ] || { echo "用法：$0 <c6c.o> <gas.o>" >&2; exit 2; }
A="$1"
B="$2"
[ -f "$A" ] && [ -f "$B" ] || exit 1

# readelf 的段表在序号 <10 时是 `[ 1] .text`（拆成两列），>=10 是 `[10] .text`。
# 不先规范化，`awk '$2 ~ /^\./'` 会漏掉前 9 个段 —— `.text` 正好在里面。
rds() {
    LC_ALL=C readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /'
}

skip_sec() {
    case "$1" in
    .note* | .comment | .debug* | .rela.debug* | .symtab | .strtab | .shstrtab)
        return 0
        ;;
    esac
    return 1
}

sect_names() {
    rds "$1" | awk '$2 ~ /^\./ && $3 ~ /PROGBITS|NOBITS/ {print $2}' | sort -u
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

# 该段里被重定位覆盖的字节区间（"off:len"）。字段宽度按重定位类型定。
rel_mask() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        function hx(s,   i, v) {
            v = 0
            for (i = 1; i <= length(s); i++)
                v = v * 16 + index("0123456789abcdef", substr(tolower(s), i, 1)) - 1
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

# 该段各重定位类型的条数，形如 "R_X86_64_PC32=3 R_X86_64_PLT32=1"
rel_types() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        /^Relocation section/ { cur = $3; gsub(/\047/, "", cur); next }
        cur == want && $3 ~ /^R_X86_64_/ { t[$3]++ }
        END { for (k in t) printf "%s=%d ", k, t[k] }'
}

rel_count_in() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want=".rela$2" '
        /^Relocation section/ { cur = $3; gsub(/\047/, "", cur); next }
        cur == want && $3 ~ /^R_X86_64_/ { c++ }
        END { print c + 0 }'
}

# ---- 1. 段长度 ----
for sec in $(sect_names "$B"); do
    skip_sec "$sec" && continue
    sa=$(rds "$A" | awk -v s="$sec" '$2 == s { print $6 }' | head -1)
    sb=$(rds "$B" | awk -v s="$sec" '$2 == s { print $6 }' | head -1)
    [ -z "$sa" ] && sa=0
    [ -z "$sb" ] && sb=0
    if [ $((0x$sa)) -ne $((0x$sb)) ]; then
        echo "verify: 段 $sec 长度 0x$sa != 0x$sb" >&2
        exit 1
    fi
done

# ---- 2. 段字节（跳过重定位字段）----
for sec in $(sect_names "$B"); do
    skip_sec "$sec" && continue
    a=$(sect_bytes "$A" "$sec")
    b=$(sect_bytes "$B" "$sec")
    [ "$a" = "$b" ] && continue
    awk -v g="$b" -v c="$a" \
        -v mg="$(rel_mask "$B" "$sec")" \
        -v mc="$(rel_mask "$A" "$sec")" -v sn="$sec" 'BEGIN{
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
                if (G[i] != C[i]) {
                    printf "verify: 段 %s 起始 %d 字节不同（gas %s vs c6c %s）\n",
                           sn, i - 1, G[i], C[i] > "/dev/stderr"
                    exit 1
                }
            }
        }' || exit 1
done

# ---- 3. 重定位条数 ----
for sec in $(sect_names "$B"); do
    skip_sec "$sec" && continue
    a=$(rel_count_in "$A" "$sec")
    b=$(rel_count_in "$B" "$sec")
    if [ "$a" != "$b" ]; then
        echo "verify: 段 $sec 重定位 $a != $b" >&2
        exit 1
    fi
    # 条数一样但**类型分布**不同也不行：字节比较会跳过重定位覆盖的字段，
    # 类型错了（PC32 vs PLT32、32S vs 64）链接语义就不同 —— objtool 的
    # `can't find jump dest instruction` 就是这么漏过去的。
    a=$(rel_types "$A" "$sec")
    b=$(rel_types "$B" "$sec")
    if [ "$a" != "$b" ]; then
        echo "verify: 段 $sec 重定位类型分布不同（gas=[$b] c6c=[$a]）" >&2
        exit 1
    fi
done

# ---- 4. 重定位目标（含 addend）----
# 条数和类型都对还不够：**addend 差一字节**链接出来的地址就偏
#（head_64.S 的 `cmpl $0,x2apic_mode(%rip)` GAS 给 A=-5、c6c 曾给 -4，
# 启动在第一次 syscall 处 GPF，docs 495）。目标按语义归一：本地标签
#（.L/LNL/Lhere_/纯数字）用符号表把"符号值+addend"算成 段名|偏移，
# 全局符号用 名字|addend。
rel_norm() {
    _sf=$(mktemp 2>/dev/null) || return 1
    _cf=$(mktemp 2>/dev/null) || return 1
    LC_ALL=C readelf -sW "$1" 2>/dev/null >"$_sf"
    LC_ALL=C readelf -SW "$1" 2>/dev/null >"$_cf"
    LC_ALL=C readelf -rW "$1" 2>/dev/null |
        awk -v want=".rela$2" -v sf="$_sf" -v cf="$_cf" '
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
    rm -f "$_sf" "$_cf"
}

for sec in $(sect_names "$B"); do
    skip_sec "$sec" && continue
    a=$(rel_norm "$A" "$sec" | sort)
    b=$(rel_norm "$B" "$sec" | sort)
    if [ "$a" != "$b" ]; then
        _ga=$(mktemp 2>/dev/null); _ca=$(mktemp 2>/dev/null)
        printf '%s\n' "$b" >"$_ga"; printf '%s\n' "$a" >"$_ca"
        _d=$(diff "$_ga" "$_ca" 2>/dev/null | grep '^[<>]' | head -2 | tr '\n' ' ')
        rm -f "$_ga" "$_ca"
        echo "verify: 段 $sec 重定位目标不同：$_d" >&2
        exit 1
    fi
done

exit 0