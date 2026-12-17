# emit-backend.inc —— C99 文本后端的唯一取值处（source 本文件，别再各写一份旗子名）。
#
# 消费方：c6c/tests/{c99-diff,out-flag,emit-header,test-flag}.sh 与
# tests/unit/run.sh。程序、旗子、扩展名、宿主编译口径和诊断文本都在这里统一。
#
# 阶段 F 批 2 已切默认：ast = c6c --emit-c --single-c，走进程内 AST 发射器。
# legacy 不再是一个可选实现：旧 IR 路由已短路，保留同名分支只会让它走新后端却
# 自称 legacy，故显式退 2。c6c99 暂时保留为独立 oracle，批 7 再清理这个变量。

C6_EMIT_BACKEND=${C6_EMIT_BACKEND:-ast}
C6C99=${C6C99:-$(dirname "$C6C")/c6c99}

case "$C6_EMIT_BACKEND" in
ast)
    EMIT_PROG=$C6C
    EMIT_FLAGS='--emit-c --single-c'
    EMIT_FLAG_NAME='--emit-c'
    EMIT_C_EXT=c
    EMIT_CC_C99DIFF='-w -O1'
    EMIT_CC_UNIT='-std=c99 -O0 -w'
    EMIT_READ_OOS=1
    EMIT_DIAG_O_DIR="-o 给目录只适用于 -c / -S / --emit-c / --emit-llvm"
    ;;
legacy)
    echo "emit-backend: C6_EMIT_BACKEND=legacy 已随批 2 移除（旧 IR 后端不再可选）" >&2
    exit 2
    ;;
*)
    echo "emit-backend: 不认识的 C6_EMIT_BACKEND=$C6_EMIT_BACKEND（只支持 ast）" >&2
    exit 2
    ;;
esac
