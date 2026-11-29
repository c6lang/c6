# `.S` 里程碑证据

这三份日志来自 round 216（本会话）的一次完整构建：

- **构建**：Linux 7.3，`make C6C_BIN=<c6c> C6C_AS_FORCE=1 MODPOST=<wrapper> -j16 vmlinux bzImage`
- **输入**：
  - 609 个内核 C 编译单元 —— 全部由 **c6c** 编译（零源码补丁）
  - 30 个受触及的 `.S` 文件中 **20 个由 c6c 汇编**（10 个回退 GNU as：
    2 个 realmode `.code16`、5 个 crypto SIMD、`memmove_64`、`vgetrandom-chacha`、
    `la57toggle`）
  - 链接 —— GNU ld
- **结果**：`link rc=0`，`bzImage` 1,049,600 字节，**3/3 启动**，
  165–167 行控制台输出，无 panic，进入用户态并打印 `C6C IOPL ok`

启动命令（与日志一致）：

```sh
qemu-system-x86_64 -L <pc-bios> -kernel arch/x86/boot/bzImage \
  -initrd initramfs.cpio -m 512M -nographic -no-reboot -cpu Nehalem \
  -device isa-debug-exit,iobase=0xf4,iosize=0x4 \
  -append "console=ttyS0 earlyprintk=ttyS0,115200 keep_bootcon loglevel=8 rdinit=/init"
```

initramfs 的 `/init` 是一个静态 ELF，会打印
`C6C INIT: userspace reached` 与 `C6C IOPL ok`（后者证明用户态代码
能在 IOPL 检查下正常执行）。

> 说明：这些日志是"脏树"（`/tmp/l73b`，C 目标来自本会话稍早的 c6c、
> `.S` 目标来自当前 c6c）上的结果；全新树复现受 `/tmp` 空间与 `.config`
> 丢失限制未完成（见 `../kernel-boot-diagnostics-2026-11.md` 的 docs 337）。
