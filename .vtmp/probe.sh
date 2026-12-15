#!/usr/bin/env bash
# 用法: .vtmp/probe.sh <outsubdir> [files...]
cd "$(dirname "$0")/.." || exit 1
export TMPDIR=$PWD/.vtmp
OUT=.vtmp/$1; shift
mkdir -p "$OUT"
FILES=${@:-"try tuple_error tuple tuple_async generic generic_fn method module"}
for f in $FILES; do
  echo "=== $f ==="
  ./c6c/build/c6c99 -I . --c99-runtime=inline --single-c -o "$OUT/$f.c" tests/$f.c6 > "$OUT/$f.log" 2>&1
  echo "rc=$?"
  head -4 "$OUT/$f.log"
  if [ -f "$OUT/$f.c" ]; then
    cc -std=c99 -w -I. -c "$OUT/$f.c" -o "$OUT/$f.o" > "$OUT/$f.cc.log" 2>&1
    echo "cc rc=$?"
    head -3 "$OUT/$f.cc.log"
  fi
done
