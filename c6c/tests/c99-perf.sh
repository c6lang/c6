#!/bin/sh
# public c6c --emit-c（进程内 AST -> 可读 C99）的性能门禁薄封装。
#
# 定位仓库根后转交 c6c/bench/c99perf.py；同一个 c6c 既跑 native 基线，也跑
# --emit-c --single-c 与真实默认 per-file 两种文本后端模式。
#
# 用法（仓库根目录或任意目录）：
#   c6c/tests/c99-perf.sh                 # 默认 both 模式 + --assert
#   c6c/tests/c99-perf.sh --mode single --filter arith --verbose
#   C6C=/path/to/c6c c6c/tests/c99-perf.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)

C6C=${C6C:-$ROOT/c6c/build/c6c}
PYTHON=${PYTHON:-python3}

if [ ! -x "$C6C" ]; then
    echo "c99-perf: 找不到可执行的 c6c：$C6C" >&2
    echo "c99-perf: 先构建 c6c（cmake --build build --target c6c），或用 C6C=/path/to/c6c 覆盖" >&2
    exit 2
fi

exec "$PYTHON" "$ROOT/c6c/bench/c99perf.py" \
    --root "$ROOT" --c6c "$C6C" --assert "$@"
