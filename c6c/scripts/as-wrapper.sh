#!/bin/bash
# as-wrapper —— 让 kbuild 的 AS 步骤在"纯数据 .S"上走 c6c，其余仍交给 GNU as。
#
#   as-wrapper <cc> <a_flags...> -c -o <out> <in>
#
# 判据：文件名属于 C6C_AS_LIST（默认覆盖
#   arch/x86/realmode/rmpiggy.S
#   arch/x86/boot/compressed/piggy.S
# 这两个文件只含 .section/.incbin/.balign/.long/标签，c6c 的 src/asms.c6
# 能完整汇编，产物与 GNU as 的符号表一致。其它 .S（含真实指令）继续用
# 原来的 $(CC) 路径，行为不变。
#
# 环境变量：
#   C6C           c6c 可执行文件（必须）
#   C6C_AS_LIST   空格分隔的文件名后缀列表，默认上面那两个
#   C6C_AS_FORCE  1 = 所有 .S 都走 c6c（调试用）

set -u

C6C="${C6C:-}"
C6C_AS_LIST="${C6C_AS_LIST-arch/x86/realmode/rmpiggy.S arch/x86/boot/compressed/piggy.S}"
# 差分校验脚本（本目录的 as-verify.sh）。可用 C6C_AS_VERIFY 覆盖；
# 设 C6C_AS_VERIFY=off 可关掉安全阀（只用于调试，正常构建别关）。
VERIFY="${C6C_AS_VERIFY-$(cd "$(dirname "$0")" 2>/dev/null && pwd)/as-verify.sh}"

# 先解析出 in / out
out=""
in=""
cc=""
args=("$@")
i=0
while [ $i -lt ${#args[@]} ]; do
    a="${args[$i]}"
    case "$a" in
        -o) i=$((i+1)); out="${args[$i]:-}" ;;
        -o*) out="${a#-o}" ;;
        -c) ;;
        -include|-imacros|-MF|-MT|-MQ|-idirafter|-isystem)
            # 两段式选项：下一段是它的参数，不是输入文件
            i=$((i+1));;
        -*)
            # 选项（-Wp,-MMD,... / -Wa,... / -I... 等）不是输入文件。
            # 以前把它们当 in 传给预处理，直接 "gcc: fatal error: no input files"。
            ;;
        *)
            if [ -z "$cc" ]; then
                cc="$a"
            elif [ -z "$in" ]; then
                in="$a"
            fi
            ;;
    esac
    i=$((i+1))
done

use_c6c=0
if [ -n "$C6C" ] && [ -x "$C6C" ] && [ -n "$in" ] && [ -n "$out" ]; then
    if [ "${C6C_AS_FORCE:-0}" = "1" ]; then
        use_c6c=1
    else
        for pat in $C6C_AS_LIST; do
            case "$in" in
                *"$pat") use_c6c=1; break ;;
            esac
        done
    fi
fi

# 32/16 位（vdso32、realmode）不能用 c6c：它只产 ELF64 目标文件。
# 以前 vdso32 的 note.o 被 c6c 编成 ELF64，32 位链接直接报
# `i386:x86-64 architecture of input file ... is incompatible with i386 output`。
if [ "$use_c6c" = "1" ]; then
    for a in "${args[@]}"; do
        case "$a" in
            -m32|-m16|-mx32) use_c6c=0 ;;
        esac
    done
fi

if [ "$use_c6c" = "1" ]; then
    # c6c 的 .S 汇编器不做预处理，需要先展开宏/条件编译。
    # 用同一个 $(CC) 的 -E（预处理不涉及汇编器），输出 .i 再交给 c6c。
    tmp="${out}.i"
    # 过滤掉 -c/-o/-Wa,/--Wp,/-m* 之类不该进预处理的参数，只保留 -I/-D/-U/-include
    pp=()
    i=0
    while [ $i -lt ${#args[@]} ]; do
        a="${args[$i]}"
        case "$a" in
            -I*|-D*|-U*|-include|-nostdinc*|-Wp,-MMD,*|-Wp,-MD,*)
                pp+=("$a")
                if [ "$a" = "-include" ]; then
                    i=$((i+1)); pp+=("${args[$i]:-}")
                fi
                ;;
            -c|-o|-Wa,*|-m*)
                if [ "$a" = "-o" ]; then i=$((i+1)); fi
                ;;
        esac
        i=$((i+1))
    done
    if ! "$cc" -E -P "${pp[@]}" "$in" -o "$tmp"; then
        rm -f "$tmp"
        echo "as-wrapper: preprocess failed for $in" >&2
        exit 1
    fi
    if [ "${C6C_DUMP:-0}" = "1" ]; then cp "$tmp" "/tmp/c6c_dump_$(basename "$in").i" 2>/dev/null; fi
    # 调试用：C6C_AS_SKIP="head_64.S entry_64.S …"（空格分隔的**文件名**）
    # 里的文件强制回退给 GNU as。用来二分定位"某个 .S 被 c6c 汇编后行为异常"，
    # 不参与正常构建。
    # **白名单**（C6C_AS_GOODLIST 指向一个文件，每行一个 `.S` 名干）：
    # 只允许这些文件走 c6c。round 19-21 的经验：差分闸门能证明"字节+重定位
    # 类型一致"，但**证明不了 addend / 目标选择正确**，所以 c6c 的接受集合
    # 必须是一份**实测能启动**的清单（scripts/ss-goodlist.txt）。
    # 新文件想进清单，先跑差分、再跑启动验证。
    if [ -n "${C6C_AS_GOODLIST:-}" ] && [ -f "${C6C_AS_GOODLIST}" ]; then
        _base=$(basename "$in")
        _stem=${_base%.*}
        if ! grep -qx "$_stem" "${C6C_AS_GOODLIST}" 2>/dev/null; then
            rm -f "$tmp"
            echo "as-wrapper: $in 不在 ss-goodlist.txt 里，回退" >&2
            exec "$@"
        fi
    fi

    # `.code16`/`.code32`/`.code16gcc`：c6c 现在对**部分**文件能编对了
    # （boot stub 那几份实测与 gas 逐段一致），但历史上出过"16 位代码被
    # 当 64 位编码"的静默错误（round 19 启动挂死）。所以这里**不再一刀切
    # 回退**，而是交给下面的差分校验（as-verify.sh）判定：字节/重定位
    # 有任何不同就自动回退 gas —— 这比"按文件名/按指令猜"可靠。

    skipit=0
    for s in ${C6C_AS_SKIP:-}; do
        case "$in" in
        */"$s"|"$s") skipit=1 ;;
        esac
    done
    if [ "$skipit" = "0" ] && "$C6C" -c "$tmp" -o "$out"; then
        # **安全阀**：c6c"不报错"不等于"字节正确"。
        # 本会话就撞到过 c6c 编出的对象少了 24 条 `pushq $0`（head_64.S）、
        # memcpy_64.S 短 28 字节 —— 构建照常通过、objtool 甚至能过，
        # 内核却静默挂死在第一条 printk 之前。没有差分校验就只能靠人肉
        # 二分，一轮要好几分钟。
        #
        # 做法：用同一个 $(CC) 把同一份 `.S` 再编一遍当参照（预处理它会自己
        # 重做，`-D/-I` 都在 args 里），然后用 as-verify 逐段比对。
        # 一致才用 c6c 的产物；不一致就换成 gas 的，并打一行说明。
        gargs=()
        gi=0
        gn=${#args[@]}
        while [ $gi -lt $gn ]; do
            case "${args[$gi]}" in
            -o) gargs+=("-o" "$out.gas"); gi=$((gi + 2)); continue ;;
            -o*) gargs+=("-o$out.gas") ;;
            *) gargs+=("${args[$gi]}") ;;
            esac
            gi=$((gi + 1))
        done
        if "${gargs[@]}" 2>/dev/null && "$VERIFY" "$out" "$out.gas"; then
            rm -f "$tmp" "$out.gas"
            exit 0
        fi
        if [ -f "$out.gas" ]; then
            mv -f "$out.gas" "$out"
            rm -f "$tmp"
            echo "as-wrapper: c6c 产物与 GNU as 不一致，回退 gas（$in）" >&2
            exit 0
        fi
        # gas 自己都编不出来（不该发生）：保留 c6c 的产物，别把构建搞挂。
        rm -f "$tmp"
        exit 0
    fi
    rm -f "$tmp"
    echo "as-wrapper: c6c failed on $in, falling back to $cc" >&2
fi

exec "$@"
