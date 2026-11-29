# 内核用户态启动判据（可靠 rc=3）

## 为什么需要 iopl
`isa-debug-exit` 设备通过 `outb(value, 0xf4)` 让 QEMU 退出，退出码为
`(value << 1) | 1`。但用户态执行 `outb` 需要 IOPL=3，否则触发 SIGSEGV
（内核打印 `Attempted to kill init! exitcode=0x0000000b`），QEMU 只会超时
（rc=124），无法与"未到用户态"区分。

`mininit.c` 先用 `sys_iopl(3)`（syscall 172）取得端口权限，再 `outb(1, 0xf4)`，
这样成功进入用户态时 QEMU 以 rc=3 退出——一个与串口无关的可靠判据。

## 构建 initramfs
```sh
gcc -static -nostdlib -o /tmp/mininit tests/kernel-boot/mininit.c
mkdir -p /tmp/ird && cp /tmp/mininit /tmp/ird/init
(cd /tmp/ird && find . -print0 | cpio --null -ov --format=newc) > /tmp/initrd.cpio
```

## 判据
- rc=3 + 串口 `C6C INIT: userspace reached` → 用户态到达（成功）
- rc=124（超时） → 未到用户态（失败）
- rc=0 + -no-reboot → 内核崩溃/重启

## 对照（2026-11 实测）
同一 QEMU 环境 + 同一 initramfs：
- gcc baseline 内核 → rc=3（用户态可达，环境正常）
- c6c 全编译内核 → rc=124（当前未达成，见 docs/kernel-boot-diagnostics）
