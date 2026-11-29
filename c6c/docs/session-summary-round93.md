# c6c 全替代 gcc/binutils 内核构建 —— 会话综合总结（round 93）

## 目标（未达成，保持 active）
完全用 c6c 替代 gcc/binutils 编译 Linux 内核并产出可启动 vmlinux：
消除 gcc(CC)、as、host tools 的 gcc 编译、GNU ld 链接的依赖。

## 本会话真实交付（已 commit 并验证）
### 编译器正确性修复（24 项，节选关键）
- 常量折迭符号性/UAC（4c1d7b0, 7a7c11f）
- 操作数宽度截断与整型提升（482ff56, 73e2866, f852175）——差分 fuzz 找到
- 常量移位计数超宽度（6ba5081）——差分 fuzz 找到
- union 非首成员嵌套初始化（123d67c）
- 字符串全局 __aligned 属性（63af1f5）
- xadd 指令、scoped_guard cleanup、cpuid 指针写回（77e14ab, 7d5688f, 9452911）
- 具名段：initcall / init.setup / apicdrivers / sched_class（f236521, c7cd986, a554503）
- host tool 头兼容：ssize_t / stdbool guard（b39aeb7, e74f60a）
- selfhost 显式初始化（f178c20）
- 新增 ~10 个永久回归测试（tests/c 共 100 个）

### 验证结果
- selfhost fixpoint 逐字节一致（36,239,880 字节）
- C 套件 95/95，obj-check 12/12
- 608/608 内核 TU 可编译并链接；host tools 全 TU 可编译，c6c modpost 接入

## 内核启动状态
- 可靠判据（round 152 建立）：iopl 版 mininit + isa-debug-exit → rc=3 表示用户态
- gcc baseline 用同一 initramfs → rc=3（用户态可达，环境正常）
- c6c 内核 → rc=124（确实未进入用户态，非串口误判）

## 根本障碍
- c6c 后端对大型内核函数存在上下文相关误编译，随代码布局漂移，
  probe/GDB/隔离 repro 均无法稳定定位（round 149 结论）
- 静态检查基础路径（帧/槽/memcpy/memset/算术）均正确（round 150/151）
- 瓶颈集中在 exec→用户态切换路径，但每次重编卡点漂移

## 未消除的依赖
- GNU as：3 个 .S 文件（header.S 619 行 + 2 个 .incbin piggy）
- GNU ld：c6c ld 不支持内核链接脚本/高半核布局
- kbuild HOSTCC 仍指向 gcc（虽所有 host tool TU 已可用 c6c 编译）

## 结论
objective 远未达成；本会话核心价值是 24 项可独立验证的编译器正确性修复，
显著提升 c6c 可靠性。goal 保持 active，需后续攻后端上下文误编译及 as/ld 子项目。
