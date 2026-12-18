#!/bin/sh
# c6c 工程管理子命令的回归：init/scan/build/test/run + 清单解析 + 原 CLI 不回归。
set -u

C6C=${C6C:-./build/c6c}
case "$C6C" in
  /*) ;;
  *) C6C=$(cd "$(dirname "$C6C")" && pwd)/$(basename "$C6C") ;;
esac
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

mkdir -p "$WORK/app/src"
cat > "$WORK/app/src/main.c6" <<'EOF'
int util_answer(void);
int main(void) { return util_answer() == 42 ? 0 : 1; }
test "answer" {
    if (util_answer() != 42)
        return err(1, "answer != 42");
}
EOF
cat > "$WORK/app/src/util.c6" <<'EOF'
int util_answer(void) { return 42; }
EOF

# 1) scan 不改文件、能推断 app
(cd "$WORK/app" && "$C6C" scan > scan.log 2>&1)
if grep -q 'kind=app' "$WORK/app/scan.log" && grep -q '源文件 2 个' "$WORK/app/scan.log"; then
  ok "scan 推断 app + 两个源文件"
else
  bad "scan 推断"
fi
if [ -e "$WORK/app/c6c.yaml" ]; then bad "scan 不该写清单"; else ok "scan 只读"; fi

# 2) init 写清单
(cd "$WORK/app" && "$C6C" init > init.log 2>&1)
if [ -f "$WORK/app/c6c.yaml" ] && grep -q '^kind: app$' "$WORK/app/c6c.yaml" \
   && grep -q '  - src/main.c6' "$WORK/app/c6c.yaml"; then
  ok "init 生成 c6c.yaml"
else
  bad "init 生成清单"
fi

# 3) build / run / test 闭环
(cd "$WORK/app" && "$C6C" build > build.log 2>&1)
if [ -x "$WORK/app/build/app" ]; then ok "build 产出 build/app"; else bad "build 产出"; fi
"$WORK/app/build/app"
if [ $? -eq 0 ]; then ok "产物退出码 0"; else bad "产物退出码"; fi
(cd "$WORK/app" && "$C6C" test > test.log 2>&1)
if grep -q '1 test(s), 0 failure(s)' "$WORK/app/test.log"; then ok "test 跑 test 块"; else bad "test 跑 test 块"; fi
(cd "$WORK/app" && "$C6C" run > run.log 2>&1)
if [ $? -eq 0 ]; then ok "run 先编再跑"; else bad "run 先编再跑"; fi

# 4) init 覆盖保护 / --force
(cd "$WORK/app" && "$C6C" init > again.log 2>&1)
if [ $? -eq 2 ]; then ok "init 默认拒绝覆盖"; else bad "init 覆盖保护"; fi
(cd "$WORK/app" && "$C6C" init --force > force.log 2>&1)
if [ $? -eq 0 ]; then ok "init --force 覆盖"; else bad "init --force"; fi

# 5) 固件推断：_start 无 main → firmware + -nostdlib
mkdir -p "$WORK/fw"
cat > "$WORK/fw/start.c6" <<'EOF'
void _start(void) { for (;;) {} }
EOF
(cd "$WORK/fw" && "$C6C" init > init.log 2>&1)
if grep -q '^kind: firmware$' "$WORK/fw/c6c.yaml" && grep -q -- '-nostdlib' "$WORK/fw/c6c.yaml"; then
  ok "init 推断 firmware + -nostdlib"
else
  bad "firmware 推断"
fi

# 6) 原编译器 CLI 不回归（子命令名不能吃掉普通编译）
"$C6C" --version > /dev/null 2>&1
if [ $? -eq 0 ]; then ok "--version 正常"; else bad "--version"; fi
printf 'int main(void){return 7;}\n' > "$WORK/hello.c6"
"$C6C" -o "$WORK/hello" "$WORK/hello.c6" > /dev/null 2>&1
"$WORK/hello"
if [ $? -eq 7 ]; then ok "普通编译仍是编译器"; else bad "普通编译"; fi

# 7) 固件：_start → 两阶段链接 + BIN/HEX + flash/monitor/debug 模板
mkdir -p "$WORK/fwproj"
cat > "$WORK/fwproj/start.c6" <<'EOF'
void _start(void) { }
EOF
cat > "$WORK/fwproj/c6c.yaml" <<'EOF'
name: fw
version: 0.1.0
kind: firmware
out: build/fw.elf
sources:
  - start.c6
include:
  - .
flags:
  - -nostdlib
fw_formats:
  - elf
  - bin
  - hex
flash_cmd:
  - echo
  - FLASH
  - "{elf}"
  - "{bin}"
monitor_cmd:
  - echo
  - MONITOR
debug_cmd:
  - echo
  - DEBUG
  - "{elf}"
EOF
(cd "$WORK/fwproj" && "$C6C" build > build.log 2>&1)
if [ -f "$WORK/fwproj/build/fw.elf" ] && [ -f "$WORK/fwproj/build/fw.elf.bin" ] \
   && [ -f "$WORK/fwproj/build/fw.elf.hex" ]; then
  ok "firmware: ELF + BIN + HEX"
else
  bad "firmware 产物"
fi
(cd "$WORK/fwproj" && "$C6C" flash --dry-run > flash.log 2>&1)
if grep -q 'FLASH build/fw.elf build/fw.elf.bin' "$WORK/fwproj/flash.log"; then
  ok "flash 模板展开 {elf}/{bin}"
else
  bad "flash 模板展开"
fi
(cd "$WORK/fwproj" && "$C6C" monitor > monitor.log 2>&1 && "$C6C" debug > debug.log 2>&1)
if grep -q 'MONITOR' "$WORK/fwproj/monitor.log" && grep -q 'DEBUG build/fw.elf' "$WORK/fwproj/debug.log"; then
  ok "monitor / debug 模板"
else
  bad "monitor / debug 模板"
fi

# 8) dogfood：c6c/ 自己的 c6c.yaml（真正的工程配置，不是玩具用例）
# 清单的 out 是 build/c6c。整个 dogfood 都在临时镜像里跑：fast -j 下其他
# 回归仍在执行 $C6C，源码树里的重建或恢复会让它们撞上 ETXTBSY。
SELF=$(cd "$(dirname "$C6C")/.." && pwd)
DOGFOOD_ROOT="$WORK/c6c-dogfood"
DOGFOOD_SELF="$DOGFOOD_ROOT/c6c"
# 自编时要编自带的 rt.c6，而 c6c 按自身路径找 ../lib/rt.c6 和 ../include；
# 引导副本因此也放在镜像的 build/ 下。src 的本地 #include 还需要同级 std/。
DOGFOOD_C6C="$DOGFOOD_SELF/build/c6c-dogfood"
mkdir -p "$DOGFOOD_SELF/build"
cp -a "$SELF/src" "$SELF/include" "$SELF/lib" \
  "$SELF/c6c.yaml" "$SELF/c6c.lock" "$DOGFOOD_SELF/"
cp -a "$SELF/../std" "$DOGFOOD_ROOT/std"
cp "$C6C" "$DOGFOOD_C6C" && chmod +x "$DOGFOOD_C6C"
if [ -f "$SELF/c6c.yaml" ]; then ok "c6c/ 自带 c6c.yaml"; else bad "c6c.yaml 缺失"; fi
# 两条 build 用 && 串联，首次失败会让增量那条根本不执行。
(cd "$DOGFOOD_SELF" && "$DOGFOOD_C6C" build > /dev/null 2>&1 && "$DOGFOOD_C6C" build > "$WORK/inc.log" 2>&1)
if grep -q '已是最新' "$WORK/inc.log"; then ok "增量构建跳过重编"; else bad "增量构建"; fi
if [ -x "$DOGFOOD_SELF/build/c6c" ] && "$DOGFOOD_SELF/build/c6c" --version > /dev/null 2>&1; then
  ok "c6c 清单自编产物可用"
else
  bad "c6c 清单自编"
fi
# 自编译产物必须把完整环境传给子进程（environ 不再是一格零存储）
mkdir -p "$WORK/fakebin" "$WORK/envfw"
printf '#!/bin/sh\nprintf "ENVMARK=%s\\n" "$PATH"\nexit 0\n' > "$WORK/fakebin/cc"
chmod +x "$WORK/fakebin/cc"
printf 'void _start(void) { }\n' > "$WORK/envfw/start.c6"
cat > "$WORK/envfw/c6c.yaml" <<'EOF'
name: envfw
version: 0.1.0
kind: firmware
out: build/envfw.elf
sources:
  - start.c6
fw_formats:
  - elf
EOF
(cd "$WORK/envfw" && PATH="$WORK/fakebin:$PATH" "$DOGFOOD_SELF/build/c6c" build > envfw.log 2>&1)
if grep -q 'ENVMARK=' "$WORK/envfw/envfw.log"; then
  ok "自编译 c6c 传递完整环境"
else
  bad "自编译环境"
fi
# 后续用例继续用宿主 cc 引导的原编译器，避免把自举产物带进无关回归。
(cd "$DOGFOOD_SELF" && "$C6C" package > "$WORK/pkg.log" 2>&1)
if grep -q 'c6c-0.6.3.tar.gz' "$WORK/pkg.log"; then ok "package 出 TGZ"; else bad "package 出 TGZ"; fi
(cd "$DOGFOOD_SELF" && "$C6C" install --destdir="$WORK/stage" > /dev/null 2>&1)
if [ -x "$WORK/stage/usr/bin/c6c" ] && "$WORK/stage/usr/bin/c6c" --version > /dev/null 2>&1; then
  ok "install 安装可执行 c6c"
else
  bad "install 安装"
fi
(cd "$DOGFOOD_SELF" && "$C6C" publish --dry-run > "$WORK/pub.log" 2>&1)
if grep -q '预览' "$WORK/pub.log"; then ok "publish 预览"; else bad "publish 预览"; fi

# 9) cargo/go 习惯：清单内 destdir/prefix + DESTDIR 环境变量 + 向上发现
if grep -q '^destdir: pkg$' "$WORK/app/c6c.yaml" && grep -q '^prefix: /usr$' "$WORK/app/c6c.yaml"; then
  ok "init 生成 destdir/prefix"
else
  bad "init 落点字段"
fi
rm -rf "$WORK/envstage"
(cd "$WORK/app" && DESTDIR="$WORK/envstage" PREFIX=/opt/c6 "$C6C" install > /dev/null 2>&1)
if [ -x "$WORK/envstage/opt/c6/bin/app" ]; then ok "DESTDIR/PREFIX 环境变量覆盖清单"; else bad "DESTDIR 覆盖"; fi
mkdir -p "$WORK/app/sub/deep"
(cd "$WORK/app/sub/deep" && "$C6C" env > "$WORK/env.log" 2>&1)
if grep -q "manifest=$WORK/app/c6c.yaml" "$WORK/env.log"; then
  ok "向上发现 c6c.yaml（go.mod 风格）"
else
  bad "向上发现"
fi
(cd /tmp && "$C6C" env --manifest-path="$WORK/app/c6c.yaml" > "$WORK/mp.log" 2>&1)
if grep -q 'name=app' "$WORK/mp.log"; then ok "--manifest-path"; else bad "--manifest-path"; fi

# 10) cargo 风格辅助命令：env / list --json / check / clean / profile
(cd "$WORK/app" && "$C6C" list --json > list.json 2>&1 && "$C6C" check > check.log 2>&1)
check_rc=$?
if grep -q '"sources": \["src/main.c6", "src/util.c6"\]' "$WORK/app/list.json"; then
  ok "list --json"
else
  bad "list --json"
fi
if [ $check_rc -eq 0 ] && [ ! -s "$WORK/app/check.log" ]; then ok "check 只检查不落盘"; else bad "check"; fi
(cd "$WORK/app" && "$C6C" clean --dry-run > clean.log 2>&1)
if grep -q 'clean 预览：rm -f build/app' "$WORK/app/clean.log"; then ok "clean 预览"; else bad "clean 预览"; fi
(cd "$WORK/app" && "$C6C" env --release > rel.log 2>&1)
if grep -q 'profile=release' "$WORK/app/rel.log"; then ok "profile=release"; else bad "profile"; fi
if [ -f "$SELF/c6c.yaml" ] && grep -q '^destdir: pkg$' "$SELF/c6c.yaml"; then
  ok "c6c 自身清单含安装落点"
else
  bad "c6c 自身清单"
fi

# 11) lockfile：生成 / --locked 校验 / 漂移拒绝
(cd "$WORK/app" && "$C6C" lock > lock.log 2>&1 && "$C6C" build --locked > locked.log 2>&1)
lock_rc=$?
if [ -f "$WORK/app/c6c.lock" ] && grep -q 'src/main.c6' "$WORK/app/c6c.lock"; then
  ok "lock 生成含源文件"
else
  bad "lock 生成"
fi
if [ $lock_rc -eq 0 ] && grep -q '已是最新' "$WORK/app/locked.log" \
   && grep -q '已写入 c6c.lock' "$WORK/app/lock.log"; then
  ok "--locked 通过"
else
  bad "--locked 通过"
fi
cp "$WORK/app/src/main.c6" "$WORK/app/src/main.c6.bak"
printf '\n' >> "$WORK/app/src/main.c6"
(cd "$WORK/app" && "$C6C" build --locked > drift.log 2>&1)
if [ $? -eq 2 ] && grep -q '不符' "$WORK/app/drift.log"; then ok "--locked 拒绝漂移"; else bad "--locked 漂移"; fi
mv "$WORK/app/src/main.c6.bak" "$WORK/app/src/main.c6"

# 12) doctor：源文件 / import 诊断
(cd "$WORK/app" && "$C6C" doctor > doctor.log 2>&1)
if grep -q '源文件 2（缺失 0）' "$WORK/app/doctor.log"; then ok "doctor 诊断"; else bad "doctor 诊断"; fi

# 13) 迁移：从 CMakeLists.txt / Cargo.toml 提取元数据
mkdir -p "$WORK/imcmake" "$WORK/imcargo"
cat > "$WORK/imcmake/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.20)
project(hello VERSION 1.2.3 LANGUAGES C)
add_executable(hello src/main.c6)
EOF
cat > "$WORK/imcargo/Cargo.toml" <<'EOF'
[package]
name = "cargohello"
version = "2.0.1"
description = "demo from cargo"
license = "MIT"
EOF
(cd "$WORK/imcmake" && "$C6C" init --from=cmake > /dev/null 2>&1)
(cd "$WORK/imcargo" && "$C6C" init --from=cargo > /dev/null 2>&1)
if grep -q '^name: hello$' "$WORK/imcmake/c6c.yaml" && grep -q '^version: 1.2.3$' "$WORK/imcmake/c6c.yaml"; then
  ok "CMake 元数据迁移"
else
  bad "CMake 元数据迁移"
fi
if grep -q '^name: cargohello$' "$WORK/imcargo/c6c.yaml" && grep -q '^pkg_desc: demo from cargo$' "$WORK/imcargo/c6c.yaml"; then
  ok "Cargo 元数据迁移"
else
  bad "Cargo 元数据迁移"
fi

# 14) workspace：自动发现成员 + 逐成员执行
mkdir -p "$WORK/ws/a" "$WORK/ws/b"
cat > "$WORK/ws/a/c6c.yaml" <<'EOF'
name: a
version: 0.1.0
kind: app
out: build/a
sources:
EOF
cat > "$WORK/ws/b/c6c.yml" <<'EOF'
name: b
version: 0.1.0
kind: app
out: build/b
sources:
EOF
(cd "$WORK/ws" && "$C6C" workspace init > /dev/null 2>&1)
if grep -q '  - a' "$WORK/ws/c6c-workspace.yaml" && grep -q '  - b' "$WORK/ws/c6c-workspace.yaml"; then
  ok "workspace init 发现成员"
else
  bad "workspace init"
fi
(cd "$WORK/ws" && "$C6C" workspace doctor > ws.log 2>&1)
if grep -q 'workspace \[a\]' "$WORK/ws/ws.log" && grep -q 'workspace \[b\]' "$WORK/ws/ws.log"; then
  ok "workspace 逐成员执行"
else
  bad "workspace 逐成员执行"
fi
ROOT=$(cd "$SELF/.." && pwd)
(cd "$ROOT" && "$C6C" workspace list > "$WORK/root-ws.log" 2>&1)
if grep -q '^c6c$' "$WORK/root-ws.log"; then ok "仓库 workspace 配置"; else bad "仓库 workspace 配置"; fi
# c6c 自身锁文件必须覆盖真实闭包；在临时镜像内同时钉正/反例，
# 不在源码树跑 build，避免与并发构建争用 c6c/build/。
LOCK_MIRROR="$WORK/c6c-locked"
lock_gate_detail=
if ! grep -q '\["src/pm\.c6"' "$SELF/c6c.lock"; then
  lock_gate_detail='原 lock 缺 src/pm.c6'
elif ! mkdir -p "$LOCK_MIRROR/c6c" \
   || ! cp -a "$SELF/src" "$SELF/include" "$SELF/lib" \
      "$SELF/c6c.yaml" "$SELF/c6c.lock" "$LOCK_MIRROR/c6c/" \
   || ! cp -a "$ROOT/std" "$LOCK_MIRROR/std"; then
  lock_gate_detail='复制临时镜像失败'
else
  (cd "$LOCK_MIRROR/c6c" && "$C6C" build --locked > "$WORK/c6c-lock-ok.log" 2>&1)
  lock_ok_rc=$?
  if [ $lock_ok_rc -ne 0 ]; then
    lock_gate_detail="正例 rc=$lock_ok_rc"
  elif ! sed -i '/\["src\/pm\.c6"/d' "$LOCK_MIRROR/c6c/c6c.lock"; then
    lock_gate_detail='删除镜像 lock 的 src/pm.c6 失败'
  else
    (cd "$LOCK_MIRROR/c6c" && "$C6C" build --locked > "$WORK/c6c-lock-bad.log" 2>&1)
    lock_bad_rc=$?
    if [ $lock_bad_rc -ne 2 ]; then
      lock_gate_detail="反例 rc=$lock_bad_rc（预期 2）"
    elif ! grep -q '不符' "$WORK/c6c-lock-bad.log"; then
      lock_gate_detail='反例输出缺「不符」'
    fi
  fi
fi
if [ -z "$lock_gate_detail" ]; then
  ok "c6c.lock 覆盖 pm.c6 + --locked 正/反门禁"
else
  bad "c6c.lock / --locked 正/反门禁" "$lock_gate_detail"
fi

# 15) help 与 YAML 边界：未知键不能把后续列表项塞进上一个 section
"$C6C" help > "$WORK/help.log" 2>&1
if grep -q '用法：c6c <子命令>' "$WORK/help.log" && grep -q 'workspace <cmd>' "$WORK/help.log"; then
  ok "help 打印完整帮助"
else
  bad "help"
fi
mkdir -p "$WORK/hard/src"
cat > "$WORK/hard/src/main.c6" <<'EOF'
int main(void) { return 0; }
EOF
cat > "$WORK/hard/c6c.yaml" <<'EOF'
name: hard
version: 9.8.7
kind: app
out: build/hard
sources:
  - src/main.c6
bogus_key:
  - src/not_in_manifest.c6
pkg_formats:
  - tgz
pkg_files:
  - build/hard:bin/hard
pkg_license: ISC
EOF
(cd "$WORK/hard" && "$C6C" build > build.log 2>&1 && "$C6C" list --json > list.json 2>&1)
if grep -q '"sources": \["src/main.c6"\]' "$WORK/hard/list.json"; then
  ok "未知 YAML 键不吞掉后续列表"
else
  bad "未知 YAML 键"
fi

# 16) --locked 同时校验配置漂移（out / flags 也进锁文件）
(cd "$WORK/hard" && "$C6C" lock > /dev/null 2>&1 && "$C6C" build --locked > lockok.log 2>&1)
locked_rc=$?
if [ $locked_rc -eq 0 ] && grep -q '已是最新' "$WORK/hard/lockok.log"; then
  ok "--locked 配置未漂移"
else
  bad "--locked 配置未漂移"
fi
sed -i 's|^out: build/hard$|out: build/hard2|' "$WORK/hard/c6c.yaml"
(cd "$WORK/hard" && "$C6C" build --locked > lockdrift.log 2>&1)
if [ $? -eq 2 ] && grep -q '不符' "$WORK/hard/lockdrift.log"; then
  ok "--locked 拒绝配置漂移"
else
  bad "--locked 配置漂移"
fi
sed -i 's|^out: build/hard2$|out: build/hard|' "$WORK/hard/c6c.yaml"

# 17) publish 先 build；SHA256SUMS 覆盖归档；不经 sh -c
rm -f "$WORK/hard/build/hard" "$WORK/hard/build/SHA256SUMS"
(cd "$WORK/hard" && "$C6C" publish > pub.log 2>&1)
if [ -x "$WORK/hard/build/hard" ] && grep -q 'hard-9.8.7.tar.gz' "$WORK/hard/build/SHA256SUMS"; then
  ok "publish 先 build 并写 SHA256SUMS"
else
  bad "publish 先 build / SHA256SUMS"
fi

# 18) clean 清掉归档、指纹与 staging 树
(cd "$WORK/hard" && "$C6C" clean > clean2.log 2>&1)
if [ ! -f "$WORK/hard/build/hard-9.8.7.tar.gz" ] \
   && [ ! -f "$WORK/hard/build/SHA256SUMS" ] \
   && [ ! -f "$WORK/hard/build/hard.fingerprint" ] \
   && [ ! -d "$WORK/hard/build/package/hard-9.8.7" ]; then
  ok "clean 清理归档 / 指纹 / staging"
else
  bad "clean 清理"
fi

# 19) workspace 拒绝越界成员和未知子命令
mkdir -p "$WORK/ws-bad"
printf 'members:\n  - ../escape\n' > "$WORK/ws-bad/c6c-workspace.yaml"
(cd "$WORK/ws-bad" && "$C6C" workspace doctor > badws.log 2>&1)
if [ $? -eq 2 ] && grep -q '非法成员' "$WORK/ws-bad/badws.log"; then
  ok "workspace 拒绝 ../ 成员"
else
  bad "workspace 越界成员"
fi
(cd "$WORK/ws" && "$C6C" workspace bogus > bogus.log 2>&1)
if [ $? -eq 2 ] && grep -q '未知子命令' "$WORK/ws/bogus.log"; then
  ok "workspace 未知子命令报错"
else
  bad "workspace 未知子命令"
fi

# 20) pkg_files 路径穿越必须被拒绝
cp "$WORK/hard/c6c.yaml" "$WORK/hard/c6c.yaml.bak"
sed -i 's|build/hard:bin/hard|build/hard:../../escape|' "$WORK/hard/c6c.yaml"
(cd "$WORK/hard" && "$C6C" package > escape.log 2>&1)
if [ $? -eq 2 ] && grep -q '安全路径' "$WORK/hard/escape.log"; then
  ok "package 拒绝 pkg_files 路径穿越"
else
  bad "package 路径穿越"
fi
mv "$WORK/hard/c6c.yaml.bak" "$WORK/hard/c6c.yaml"

# 21) DEB：control 有 License，TGZ 不含 DEBIAN，SHA256SUMS 覆盖两种归档
if command -v dpkg-deb >/dev/null 2>&1; then
  sed -i 's|^  - tgz$|  - tgz\n  - deb|' "$WORK/hard/c6c.yaml"
  (cd "$WORK/hard" && "$C6C" publish > pubdeb.log 2>&1)
  if grep -q 'hard-9.8.7.deb' "$WORK/hard/build/SHA256SUMS" \
     && dpkg-deb -I "$WORK/hard/build/hard-9.8.7.deb" control | grep -q '^License: ISC$'; then
    ok "DEB License + SHA256SUMS 覆盖 deb"
  else
    bad "DEB / SHA256SUMS"
  fi
  if [ ! -f "$WORK/hard/build/hard-9.8.7.tar.gz" ]; then
    bad "TGZ 产物缺失"
  elif tar -tzf "$WORK/hard/build/hard-9.8.7.tar.gz" > "$WORK/tgz.list" 2>/dev/null \
       && ! grep -q 'DEBIAN' "$WORK/tgz.list"; then
    ok "TGZ 不含 DEBIAN"
  else
    bad "TGZ 混入 DEBIAN 或无法读取"
  fi
else
  echo "skip DEB 检查（环境无 dpkg-deb）"
fi

# 22) 增量指纹覆盖本地头文件：改 header 必须重编
mkdir -p "$WORK/hdr/src"
cat > "$WORK/hdr/src/ver.h" <<'EOF'
#define VER 7
EOF
cat > "$WORK/hdr/src/main.c6" <<'EOF'
#include "ver.h"
int main(void) { return VER - 7; }
EOF
cat > "$WORK/hdr/c6c.yaml" <<'EOF'
name: hdr
version: 0.1.0
kind: app
out: build/hdr
sources:
  - src/main.c6
include:
  - .
EOF
(cd "$WORK/hdr" && "$C6C" build > b1.log 2>&1 && "$C6C" build > b2.log 2>&1)
if grep -q '已是最新' "$WORK/hdr/b2.log"; then
  ok "头文件未变时跳过重编"
else
  bad "头文件未变增量"
fi
printf '#define VER 7 /* changed */\n' > "$WORK/hdr/src/ver.h"
touch -d '2030-01-01 00:00:00' "$WORK/hdr/src/ver.h"
(cd "$WORK/hdr" && "$C6C" build > b3.log 2>&1)
if ! grep -q '已是最新' "$WORK/hdr/b3.log"; then
  ok "头文件 mtime 变化触发重编"
else
  bad "头文件变化未重编"
fi

# 23) install 对绝对路径目标与 package 语义一致（都当作 prefix 相对路径）
cp "$WORK/hard/c6c.yaml" "$WORK/hard/c6c.yaml.bak"
sed -i 's|build/hard:bin/hard|build/hard:/usr/bin/hard|' "$WORK/hard/c6c.yaml"
rm -rf "$WORK/absstage"
(cd "$WORK/hard" && DESTDIR="$WORK/absstage" "$C6C" install > abs.log 2>&1)
if [ -x "$WORK/absstage/usr/bin/hard" ]; then
  ok "install 绝对路径目标按 prefix 落点"
else
  bad "install 绝对路径落点"
fi
mv "$WORK/hard/c6c.yaml.bak" "$WORK/hard/c6c.yaml"

# 24) 固件只声明 elf 时不应永远重编
mkdir -p "$WORK/fwonly"
cat > "$WORK/fwonly/start.c6" <<'EOF'
void _start(void) { }
EOF
cat > "$WORK/fwonly/c6c.yaml" <<'EOF'
name: fwonly
version: 0.1.0
kind: firmware
out: build/fwonly.elf
sources:
  - start.c6
fw_formats:
  - elf
EOF
(cd "$WORK/fwonly" && "$C6C" build > f1.log 2>&1 && "$C6C" build > f2.log 2>&1)
if grep -q '已是最新' "$WORK/fwonly/f2.log" && [ ! -e "$WORK/fwonly/build/fwonly.elf.bin" ]; then
  ok "固件仅 elf 时增量正确"
else
  bad "固件仅 elf 增量"
fi

# 25) list --json 对引号做转义
mkdir -p "$WORK/jsonproj"
cat > "$WORK/jsonproj/c6c.yaml" <<'EOF'
name: a"b
version: 0.1.0
kind: app
out: build/a"b
sources:
EOF
(cd "$WORK/jsonproj" && "$C6C" list --json > list.json 2>&1)
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["name"] == "a\"b"' "$WORK/jsonproj/list.json" 2>/dev/null; then
  ok "list --json 转义引号"
else
  bad "list --json 转义"
fi

# 26) 多源文件固件：每个源各出一个对象，再一起链接
mkdir -p "$WORK/fwmulti"
cat > "$WORK/fwmulti/start.c6" <<'EOF'
extern int uart_init(void);
void _start(void) { uart_init(); }
EOF
cat > "$WORK/fwmulti/uart.c6" <<'EOF'
int uart_init(void) { return 0; }
EOF
cat > "$WORK/fwmulti/c6c.yaml" <<'EOF'
name: fwmulti
version: 0.1.0
kind: firmware
out: build/fwmulti.elf
sources:
  - start.c6
  - uart.c6
fw_formats:
  - elf
EOF
(cd "$WORK/fwmulti" && "$C6C" build > m1.log 2>&1 && "$C6C" build > m2.log 2>&1)
if [ -f "$WORK/fwmulti/build/fwmulti.elf.0.o" ] \
   && [ -f "$WORK/fwmulti/build/fwmulti.elf.1.o" ] \
   && grep -q '已是最新' "$WORK/fwmulti/m2.log"; then
  ok "多源文件固件增量正确"
else
  bad "多源文件固件"
fi

# 27) test/check 跟随清单 flags 与 profile
mkdir -p "$WORK/flg"
cat > "$WORK/flg/main.c6" <<'EOF'
int main(void) { return VER - 42; }
test "ver" { if (VER != 42) return err(1, "bad"); }
EOF
cat > "$WORK/flg/c6c.yaml" <<'EOF'
name: flg
version: 0.1.0
kind: app
out: build/flg
sources:
  - main.c6
flags:
  - -DVER=42
EOF
(cd "$WORK/flg" && "$C6C" test > t.log 2>&1 && "$C6C" check > c.log 2>&1)
if [ $? -eq 0 ] && grep -q '0 failure' "$WORK/flg/t.log"; then
  ok "test/check 使用清单 flags"
else
  bad "test/check flags"
fi
sed -i '/DVER=42/d' "$WORK/flg/c6c.yaml"
(cd "$WORK/flg" && "$C6C" check > c2.log 2>&1)
if [ $? -ne 0 ]; then
  ok "check 失去 flags 后失败"
else
  bad "check 忽略 flags"
fi

# 28) include: 目录里的头文件变更也要触发重编
mkdir -p "$WORK/incdir/src" "$WORK/incdir/include"
printf '#define VER 7\n' > "$WORK/incdir/include/ver.h"
printf '#include "ver.h"\nint main(void) { return VER - 7; }\n' > "$WORK/incdir/src/main.c6"
cat > "$WORK/incdir/c6c.yaml" <<'EOF'
name: incdir
version: 0.1.0
kind: app
out: build/incdir
sources:
  - src/main.c6
include:
  - .
  - include
EOF
(cd "$WORK/incdir" && "$C6C" build > i1.log 2>&1 && "$C6C" build > i2.log 2>&1)
if grep -q '已是最新' "$WORK/incdir/i2.log"; then ok "include 目录头文件未变增量"; else bad "include 目录增量"; fi
printf '#define VER 7 /* changed */\n' > "$WORK/incdir/include/ver.h"
touch -d '2031-01-01 00:00:00' "$WORK/incdir/include/ver.h"
(cd "$WORK/incdir" && "$C6C" build > i3.log 2>&1)
if ! grep -q '已是最新' "$WORK/incdir/i3.log"; then ok "include 目录头文件变化触发重编"; else bad "include 目录头文件漏检"; fi

# 29) import 路径按分段匹配，nota/b.c6 不算 a.b
mkdir -p "$WORK/impbound/src/nota"
printf 'import a.b;\n' > "$WORK/impbound/src/main.c6"
printf 'int b(void) { return 0; }\n' > "$WORK/impbound/src/nota/b.c6"
cat > "$WORK/impbound/c6c.yaml" <<'EOF'
name: impbound
version: 0.1.0
kind: app
out: build/impbound
sources:
  - src/main.c6
  - src/nota/b.c6
EOF
(cd "$WORK/impbound" && "$C6C" doctor > d.log 2>&1)
if [ $? -ne 0 ] && grep -q 'import a.b 没有' "$WORK/impbound/d.log"; then
  ok "import 路径分段边界"
else
  bad "import 路径边界"
fi

# 30) 未知/误用选项必须报错
(cd "$WORK/app" && "$C6C" build --releas > opt.log 2>&1)
if [ $? -eq 2 ] && grep -q '未知选项 --releas' "$WORK/app/opt.log"; then
  ok "拒绝未知选项"
else
  bad "未知选项"
fi
(cd "$WORK/app" && "$C6C" test --locked > opt2.log 2>&1)
if [ $? -eq 2 ] && grep -q '只用于 build' "$WORK/app/opt2.log"; then
  ok "拒绝误用 --locked"
else
  bad "误用 --locked"
fi

# 31) out 无斜杠时 run 也从当前目录执行
mkdir -p "$WORK/noslash"
printf 'int main(void) { return 0; }\n' > "$WORK/noslash/main.c6"
printf 'name: noslash\nversion: 0.1.0\nkind: app\nout: hello\nsources:\n  - main.c6\n' > "$WORK/noslash/c6c.yaml"
(cd "$WORK/noslash" && "$C6C" run > r.log 2>&1)
if [ $? -eq 0 ] && [ -x "$WORK/noslash/hello" ]; then ok "run 解析无斜杠 out"; else bad "run 无斜杠 out"; fi

# 32) 空 workspace 的未知子命令也要报错
mkdir -p "$WORK/wsempty"
printf 'members:\n' > "$WORK/wsempty/c6c-workspace.yaml"
(cd "$WORK/wsempty" && "$C6C" workspace bogus > emptyws.log 2>&1)
if [ $? -eq 2 ] && grep -q '未知子命令' "$WORK/wsempty/emptyws.log"; then
  ok "空 workspace 拒绝未知子命令"
else
  bad "空 workspace 子命令"
fi

# 33) 子目录 scan 仍取仓库根 VERSION
mkdir -p "$WORK/verroot/sub"
printf '9.9.9\n' > "$WORK/verroot/VERSION"
printf 'int main(void) { return 0; }\n' > "$WORK/verroot/sub/main.c6"
(cd "$WORK/verroot/sub" && "$C6C" scan > s.log 2>&1)
if grep -q 'version=9.9.9' "$WORK/verroot/sub/s.log"; then ok "scan 向上找 VERSION"; else bad "scan 版本"; fi

# 34) 注释/字符串里的 _start / test 不算定义
mkdir -p "$WORK/cmt"
cat > "$WORK/cmt/main.c6" <<'EOF'
// _start(void) { }
/* int main(void) { } */
const char *s = "test \" fake";
EOF
(cd "$WORK/cmt" && "$C6C" scan > cm.log 2>&1)
if grep -q 'kind=app' "$WORK/cmt/cm.log"; then ok "扫描忽略注释与字符串"; else bad "扫描误判注释"; fi

# 35) --manifest-path 绝对路径
(cd /tmp && "$C6C" env --manifest-path="$WORK/app/c6c.yaml" > absman.log 2>&1)
if grep -q '^name=app$' /tmp/absman.log; then ok "--manifest-path 绝对路径"; else bad "--manifest-path 绝对路径"; fi
rm -f /tmp/absman.log

# 36) merge_c6：多 .c6 合并单 TU，static 跨文件可见；关掉则跨 TU 不可见
mkdir -p "$WORK/mrg/on" "$WORK/mrg/off" "$WORK/mrg/rev"
for d in on off rev; do
  printf 'static int hidden(void) { return 42; }\n' > "$WORK/mrg/$d/a.c6"
  printf 'int main(void) { return hidden() == 42 ? 0 : 1; }\n' > "$WORK/mrg/$d/b.c6"
done
printf 'name: on\nversion: 0.1.0\nkind: app\nout: build/on\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/on/c6c.yaml"
(cd "$WORK/mrg/on" && "$C6C" build > b.log 2>&1)
if [ -x "$WORK/mrg/on/build/on" ] && "$WORK/mrg/on/build/on"; then
  ok "merge_c6=true 合并单 TU 跨文件 static 可见"
else
  bad "merge_c6=true 合并单 TU"
fi
printf 'name: off\nversion: 0.1.0\nkind: app\nout: build/off\nmerge_c6: false\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/off/c6c.yaml"
(cd "$WORK/mrg/off" && "$C6C" build > b.log 2>&1)
if [ $? -ne 0 ]; then ok "merge_c6=false 跨 TU static 不可见"; else bad "merge_c6=false 应失败"; fi
printf 'name: rev\nversion: 0.1.0\nkind: app\nout: build/rev\nmerge_c6: true\nsources:\n  - b.c6\n  - a.c6\n' > "$WORK/mrg/rev/c6c.yaml"
(cd "$WORK/mrg/rev" && "$C6C" build > b.log 2>&1)
if [ $? -ne 0 ]; then ok "合并顺序颠倒要求定义先于调用"; else bad "合并顺序不敏感"; fi

# 37) 合并大 .c6（>1MB）不得静默截断
mkdir -p "$WORK/mrg/big"
printf 'name: big\nversion: 0.1.0\nkind: app\nout: build/big\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/big/c6c.yaml"
{ printf '/*\n'; dd if=/dev/zero bs=1024 count=1200 2>/dev/null | tr '\000' 'a'; printf '\n*/\nstatic int f(void){return 9;}\n'; } > "$WORK/mrg/big/a.c6"
printf 'int main(void){return f() == 9 ? 0 : 1;}\n' > "$WORK/mrg/big/b.c6"
(cd "$WORK/mrg/big" && "$C6C" build > b.log 2>&1)
if [ -x "$WORK/mrg/big/build/big" ] && "$WORK/mrg/big/build/big"; then
  ok "合并 >1MB 源文件未截断"
else
  bad "合并大源文件"
fi

# 38) 编译失败后必须清掉 merged 临时文件
mkdir -p "$WORK/mrg/fail"
printf 'name: fail\nversion: 0.1.0\nkind: app\nout: build/fail\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/fail/c6c.yaml"
printf 'static int f(void){return 1;}\n' > "$WORK/mrg/fail/a.c6"
printf 'int main(void){ return f( ; }\n' > "$WORK/mrg/fail/b.c6"
(cd "$WORK/mrg/fail" && "$C6C" build > b.log 2>&1)
if [ $? -ne 0 ] && [ -z "$(ls "$WORK/mrg/fail"/build/fail.merged.*.c6 2>/dev/null)" ]; then
  ok "编译失败清理 merged"
else
  bad "编译失败清理 merged"
fi

# 39) 切换 merge_c6 触发重编（fingerprint 含该字段）
mkdir -p "$WORK/mrg/fp"
printf 'name: fp\nversion: 0.1.0\nkind: app\nout: build/fp\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/fp/c6c.yaml"
printf 'static int f(void){return 3;}\n' > "$WORK/mrg/fp/a.c6"
printf 'int main(void){return f();}\n' > "$WORK/mrg/fp/b.c6"
(cd "$WORK/mrg/fp" && "$C6C" build > b.log 2>&1)
OUT=$(cd "$WORK/mrg/fp" && "$C6C" build 2>&1)
case "$OUT" in
  *已是最新*) ok "未变更跳过重编" ;;
  *) bad "未变更却重编" ;;
esac
printf 'name: fp\nversion: 0.1.0\nkind: app\nout: build/fp\nmerge_c6: false\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/mrg/fp/c6c.yaml"
OUT=$(cd "$WORK/mrg/fp" && "$C6C" build 2>&1)
case "$OUT" in
  *已是最新*) bad "切 merge_c6 应重编" ;;
  *) ok "切 merge_c6 触发重编" ;;
esac

# 40) firmware 逐文件 -c，不得创建 merged 残留
mkdir -p "$WORK/mrg/fw"
cat > "$WORK/mrg/fw/c6c.yaml" <<'EOF'
name: fw
version: 0.1.0
kind: firmware
out: build/fw
merge_c6: true
sources:
  - start.c6
  - aux.c6
fw_formats:
  - elf
EOF
printf 'void _start(void) { for(;;){} }\n' > "$WORK/mrg/fw/start.c6"
printf 'int aux(void){return 1;}\n' > "$WORK/mrg/fw/aux.c6"
(cd "$WORK/mrg/fw" && "$C6C" build > b.log 2>&1)
if [ -z "$(ls "$WORK/mrg/fw"/build/fw.merged.*.c6 2>/dev/null)" ]; then
  ok "firmware 不产生 merged 残留"
else
  bad "firmware merged 残留"
fi

# 41) 超长 out 路径应拒绝，且不得清空 out 文件
LONG=$(awk 'BEGIN { for (i = 0; i < 500; i++) printf "z" }')
mkdir -p "$WORK/mrg/long"
printf 'name: lng\nversion: 0.1.0\nkind: app\nout: %s\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' "$LONG" > "$WORK/mrg/long/c6c.yaml"
printf 'static int f(void){return 1;}\n' > "$WORK/mrg/long/a.c6"
printf 'int main(void){return f();}\n' > "$WORK/mrg/long/b.c6"
(cd "$WORK/mrg/long" && "$C6C" build > b.log 2>&1)
if [ $? -ne 0 ] && [ ! -e "$WORK/mrg/long/$LONG" ]; then
  ok "超长 out 拒绝且未触碰产物"
else
  bad "超长 out"
fi

# 42) 并发：同工程 merge=true 的 build×N（工程锁 + merged 文件带 pid）
mkdir -p "$WORK/conc/bb"
{ printf '/*\n'; head -c 200000 /dev/zero | tr '\000' x; printf '\n*/\nstatic int ans(void){return 42;}\n'; } > "$WORK/conc/bb/a.c6"
printf 'int main(void){return ans()==42?0:1;}\n' > "$WORK/conc/bb/b.c6"
printf 'name: bb\nversion: 0.1.0\nkind: app\nout: build/app\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/conc/bb/c6c.yaml"
(cd "$WORK/conc/bb" && "$C6C" build > /dev/null 2>&1)
conc_bad=0
r=1
while [ $r -le 8 ]; do
  : > "$WORK/conc/pids"
  (cd "$WORK/conc/bb" && "$C6C" build --force > "$WORK/conc/x.log" 2>&1; echo $? > "$WORK/conc/x.rc") & echo $! >> "$WORK/conc/pids"
  (cd "$WORK/conc/bb" && "$C6C" build --force > "$WORK/conc/y.log" 2>&1; echo $? > "$WORK/conc/y.rc") & echo $! >> "$WORK/conc/pids"
  while read -r p; do wait "$p"; done < "$WORK/conc/pids"
  xy="$(cat "$WORK/conc/x.rc" 2>/dev/null)$(cat "$WORK/conc/y.rc" 2>/dev/null)"
  [ "$xy" = 00 ] || conc_bad=$((conc_bad + 1))
  [ -z "$(ls "$WORK/conc/bb"/build/*.merged.*.c6 2>/dev/null)" ] || conc_bad=$((conc_bad + 1))
  r=$((r + 1))
done
if [ $conc_bad -eq 0 ]; then ok "并发：同工程 merge=true build×2"; else bad "并发 build"; fi

# 43) 并发：build + clean（串行化后两命令都应 rc=0；产物存在与否取决于先后，均合法）
mkdir -p "$WORK/conc/bc"
cp "$WORK/conc/bb/a.c6" "$WORK/conc/bb/b.c6" "$WORK/conc/bc/"
printf 'name: bc\nversion: 0.1.0\nkind: app\nout: build/app\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/conc/bc/c6c.yaml"
conc_bad=0
r=1
while [ $r -le 8 ]; do
  (cd "$WORK/conc/bc" && "$C6C" build > /dev/null 2>&1)
  : > "$WORK/conc/pids"
  (cd "$WORK/conc/bc" && "$C6C" build --force > "$WORK/conc/kb.log" 2>&1; echo $? > "$WORK/conc/kb.rc") & echo $! >> "$WORK/conc/pids"
  (cd "$WORK/conc/bc" && "$C6C" clean > "$WORK/conc/kl.log" 2>&1; echo $? > "$WORK/conc/kl.rc") & echo $! >> "$WORK/conc/pids"
  while read -r p; do wait "$p"; done < "$WORK/conc/pids"
  kl="$(cat "$WORK/conc/kb.rc" 2>/dev/null)$(cat "$WORK/conc/kl.rc" 2>/dev/null)"
  [ "$kl" = 00 ] || conc_bad=$((conc_bad + 1))
  [ -z "$(ls "$WORK/conc/bc"/build/*.merged.*.c6 2>/dev/null)" ] || conc_bad=$((conc_bad + 1))
  r=$((r + 1))
done
if [ $conc_bad -eq 0 ]; then ok "并发：build + clean 串行化"; else bad "并发 build+clean"; fi

# 44) 并发：两独立工程各自 build（编译器进程间无共享状态）
mkdir -p "$WORK/conc/pa" "$WORK/conc/pb"
cp "$WORK/conc/bb/a.c6" "$WORK/conc/bb/b.c6" "$WORK/conc/pa/"
cp "$WORK/conc/bb/a.c6" "$WORK/conc/bb/b.c6" "$WORK/conc/pb/"
printf 'name: pa\nversion: 0.1.0\nkind: app\nout: build/x\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/conc/pa/c6c.yaml"
printf 'name: pb\nversion: 0.1.0\nkind: app\nout: build/y\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/conc/pb/c6c.yaml"
(cd "$WORK/conc/pa" && "$C6C" build > /dev/null 2>&1)
(cd "$WORK/conc/pb" && "$C6C" build > /dev/null 2>&1)
: > "$WORK/conc/pids"
(cd "$WORK/conc/pa" && "$C6C" build --force > "$WORK/conc/pa.log" 2>&1; echo $? > "$WORK/conc/pa.rc") & echo $! >> "$WORK/conc/pids"
(cd "$WORK/conc/pb" && "$C6C" build --force > "$WORK/conc/pb.log" 2>&1; echo $? > "$WORK/conc/pb.rc") & echo $! >> "$WORK/conc/pids"
while read -r p; do wait "$p"; done < "$WORK/conc/pids"
if [ "$(cat "$WORK/conc/pa.rc" 2>/dev/null)$(cat "$WORK/conc/pb.rc" 2>/dev/null)" = 00 ]; then
  ok "并发：两独立工程 build"
else
  bad "并发独立工程"
fi

# 45) kill -9 后工程锁自动释放（fcntl 记录锁随进程退出释放，无 stale 锁）
mkdir -p "$WORK/conc/kill"
cp "$WORK/conc/bb/a.c6" "$WORK/conc/bb/b.c6" "$WORK/conc/kill/"
printf 'name: kill\nversion: 0.1.0\nkind: app\nout: build/app\nmerge_c6: true\nsources:\n  - a.c6\n  - b.c6\n' > "$WORK/conc/kill/c6c.yaml"
(cd "$WORK/conc/kill" && "$C6C" build --force > /dev/null 2>&1) &
kp=$!
sleep 0.05
kill -9 "$kp" 2>/dev/null
wait "$kp" 2>/dev/null
(cd "$WORK/conc/kill" && "$C6C" build --force > "$WORK/conc/kill.log" 2>&1)
if [ $? -eq 0 ]; then ok "并发：kill -9 后锁自动释放"; else bad "kill 后锁未释放"; fi

# 46) 新安装布局：<prefix>/bin/c6c + <prefix>/c6/lib/rt.c6 + <prefix>/c6/include/*
# 宿主头 c6lib.h 单独落在 <prefix>/c6/host/include，与 c6 语言头分开。
# 模块路径（pm_mod_rt_obj）与单 TU 路径（find_runtime）都得自己找到运行时。
# 用一个独立的迷你工程来 stage install：清单的 pkg_files 与 c6c/c6c.yaml
# 完全一致，但源是一个不依赖自举的 dummy；bin/c6c 直接放已编好的 $C6C。
STAGE_MOD="$WORK/stage-mod"
STAGE_PROJ="$WORK/stage-mod-proj"
rm -rf "$STAGE_MOD" "$STAGE_PROJ"
mkdir -p "$STAGE_PROJ/build" "$STAGE_PROJ/lib" "$STAGE_PROJ/include/sys"
cp "$C6C" "$STAGE_PROJ/build/c6c"
cp "$SELF/lib/rt.c6" "$STAGE_PROJ/lib/rt.c6"
cp "$SELF"/include/*.h "$STAGE_PROJ/include/"
cp "$SELF/include/sys/stat.h" "$STAGE_PROJ/include/sys/stat.h"
printf 'int main(void) { return 0; }\n' > "$STAGE_PROJ/dummy.c6"
cat > "$STAGE_PROJ/c6c.yaml" <<'EOF'
name: stage-mod
version: 0.1.0
kind: app
out: build/dummy
sources:
  - dummy.c6
pkg_files:
  - build/c6c:bin/c6c
  - lib/rt.c6:c6/lib/rt.c6
  - include/c6lib.h:c6/host/include/c6lib.h
  - include/ctype.h:c6/include/ctype.h
  - include/errno.h:c6/include/errno.h
  - include/fcntl.h:c6/include/fcntl.h
  - include/float.h:c6/include/float.h
  - include/fnmatch.h:c6/include/fnmatch.h
  - include/getopt.h:c6/include/getopt.h
  - include/iso646.h:c6/include/iso646.h
  - include/limits.h:c6/include/limits.h
  - include/stdalign.h:c6/include/stdalign.h
  - include/stdarg.h:c6/include/stdarg.h
  - include/stdatomic.h:c6/include/stdatomic.h
  - include/stdbool.h:c6/include/stdbool.h
  - include/stddef.h:c6/include/stddef.h
  - include/stdint.h:c6/include/stdint.h
  - include/stdio.h:c6/include/stdio.h
  - include/stdlib.h:c6/include/stdlib.h
  - include/stdnoreturn.h:c6/include/stdnoreturn.h
  - include/string.h:c6/include/string.h
  - include/unistd.h:c6/include/unistd.h
  - include/sys/stat.h:c6/include/sys/stat.h
EOF
(cd "$STAGE_PROJ" && "$C6C" install --destdir="$STAGE_MOD" --prefix=/usr \
  > "$WORK/stage-mod-install.log" 2>&1)
LAYOUT_OK=1
[ -x "$STAGE_MOD/usr/bin/c6c" ] || LAYOUT_OK=0
[ -f "$STAGE_MOD/usr/c6/lib/rt.c6" ] || LAYOUT_OK=0
for h in "$SELF"/include/*.h; do
  # c6lib.h 是宿主头，装到 c6/host/include，不能混进 c6 语言头目录。
  [ "${h##*/}" = c6lib.h ] && continue
  [ -f "$STAGE_MOD/usr/c6/include/${h##*/}" ] || LAYOUT_OK=0
done
[ -f "$STAGE_MOD/usr/c6/include/sys/stat.h" ] || LAYOUT_OK=0
[ -f "$STAGE_MOD/usr/c6/host/include/c6lib.h" ] || LAYOUT_OK=0
[ ! -e "$STAGE_MOD/usr/c6/include/c6lib.h" ] || LAYOUT_OK=0
if [ "$LAYOUT_OK" -eq 1 ]; then
  ok "stage-install 新布局 bin/c6c + c6/lib/rt.c6 + c6/include/*.h + c6/host/include/c6lib.h"
else
  bad "stage-install 新布局"
fi
mkdir -p "$WORK/modinst/src"
printf 'int main(void) { return 0; }\n' > "$WORK/modinst/src/main.c6"
cat > "$WORK/modinst/c6c.yaml" <<'EOF'
name: modinst
version: 0.1.0
kind: app
out: build/modinst
sources:
  - src/main.c6
EOF
# C6C_RT 不参与：这些只用 PATH 里的裸 c6c，验按新布局自己找运行时。
CV=$(cd "$WORK/modinst" && env -u C6C_RT PATH="$STAGE_MOD/usr/bin:$PATH" \
  sh -c 'command -v c6c')
if [ "$CV" = "$STAGE_MOD/usr/bin/c6c" ]; then
  ok "新布局 PATH 里裸 c6c 指向 staged 二进制"
else
  bad "新布局 PATH 裸 c6c" "$CV"
fi
(cd "$WORK/modinst" && env -u C6C_RT PATH="$STAGE_MOD/usr/bin:$PATH" \
  c6c build --modules --force > modules.log 2>&1)
if [ -x "$WORK/modinst/build/modinst" ] \
   && "$WORK/modinst/build/modinst" \
   && ! grep -q '编不出自带运行时' "$WORK/modinst/modules.log"; then
  ok "新布局 build --modules --force 找到自带运行时"
else
  bad "新布局 build --modules"
fi
mkdir -p "$WORK/singleinst"
printf 'int main(void) { return 42; }\n' > "$WORK/singleinst/hello.c6"
(cd "$WORK/singleinst" && env -u C6C_RT PATH="$STAGE_MOD/usr/bin:$PATH" \
  c6c hello.c6 -o hello > single.log 2>&1)
single_rc=$?
"$WORK/singleinst/hello"
hello_rc=$?
if [ "$single_rc" -eq 0 ] && [ "$hello_rc" -eq 42 ]; then
  ok "新布局单 TU 编译经 parse.c6 找到 rt.c6"
else
  bad "新布局单 TU 编译"
fi

# 47) scan/init/list 的 sources 顺序确定化：与源文件创建顺序、readdir 顺序无关。
# 前面 $WORK/app 是先写 main.c6 再写 util.c6，这里 $WORK/order 反过来写，
# 两边的 list --json 都必须给出同一个字典序（src/main.c6 在 src/util.c6 前）。
want='  "sources": ["src/main.c6", "src/util.c6"]'
mkdir -p "$WORK/order/src"
cat > "$WORK/order/src/util.c6" <<'EOF'
int util_answer(void) { return 42; }
EOF
cat > "$WORK/order/src/main.c6" <<'EOF'
int util_answer(void);
int main(void) { return util_answer() == 42 ? 0 : 1; }
EOF
(cd "$WORK/order" && "$C6C" init > /dev/null 2>&1 && "$C6C" list --json > list.json 2>&1)
(cd "$WORK/app" && "$C6C" list --json > list-order.json 2>&1)
got_order=$(grep '"sources":' "$WORK/order/list.json" 2>/dev/null)
got_app=$(grep '"sources":' "$WORK/app/list-order.json" 2>/dev/null)
if [ "$got_order" = "$want" ] && [ "$got_app" = "$want" ]; then
  ok "sources 字典序（与创建/readdir 顺序无关）"
else
  bad "sources 顺序不确定" "order=$got_order app=$got_app"
fi

echo "c6c pm: 通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
