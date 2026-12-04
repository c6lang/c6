# c6 async/await HTTP 基准：c6 / c6c vs Go / Rust(tokio) / Python(asyncio)

> 状态：已完成 · 设计：[async-http-benchmark-design.md](design/async-http-benchmark-design.md) ·
> 同系列 fd 级对比：[async-comparison.md](async-comparison.md)

这份文档回答一个具体问题：**同一个 HTTP/1.1 keep-alive 服务端，用 c6 的
`async`/`await` 状态机写出来，和 Go 的 goroutine、Rust tokio
`current_thread`、Python asyncio 比，吞吐和延迟差多少？** 代码只有一份
`bench/http/bench_c6.c6`，由 tcc 参考后端和 c6c 默认后端各编一次；Go/Rust/
Python 各一份等价实现。所有数字由同一次 `bench/http/run.sh` 产生。

实测环境：Linux x86_64，44 核，gcc/g++ 12.3，go 1.22.12，rustc 1.81.0，
tokio 1.40.0，python 3.12.11，wrk 4.1.0-3；机器日常负载约 3–5（非独占）。
数据 commit：`545d595`（最终代码）；本文档随附提交。

---

## 1. 结论

- **c=1（单连接串行）**：c6c 38,489.6 rps，Rust tokio `current_thread` 38,050.7 rps，
  c6c 高 **1.15%**；tcc 参考后端 38,432.6，Go 22,508.6，Python 22,484.1。
- **c=64（64 路 keep-alive）**：c6c 136,075.6 rps，Rust 135,439.9 rps，c6c 高
  **0.47%**；p99 0.554 ms vs Rust 0.759 ms（**0.73×**），p50 0.454 vs 0.453 ms。
  c6 设计口径（tcc 参考后端）122,014.9 rps。
- **c=256**：c6c 124,173.8 rps，Rust 131,446.6 rps；这一档 Rust 领先约 5.9%，
  c6c 的 64→256 扩展不如 tokio。Go/Python 在 c=256 分别 35,715.1 / 50,008.4。
- **内存**：64 条空闲连接时 c6c 6,912 B/连接，Rust 1,792 B/连接，tcc 参考后端
  1,280 B/连接；c6c 的任务块里带 1 KiB 读缓冲，内存不是本任务的硬门槛。
- **硬门槛结论**：同一次 `run.sh` 的 c=1、c=64 rps 与 c=64 p99 三项全部达标，
  见 §8。

---

## 2. 同一件事的四种写法

### c6 / c6c：`async` 是声明符，`await c6_io` 是挂起点

```c
async int serve_conn(int fd)
{
    char buf[1024] = { 0 };
    int len = 0;

    for (;;) {
        int end = head_end(buf, len);

        while (end < 0) {                 /* 头不完整：挂起等可读 */
            long n = await c6_io(fd, C6_CO_EV_READ);
            if (n <= 0)
                return 0;
            len += (int)n;
            end = head_end(buf, len);
        }
        /* 先直接 send 102 字节；只有 EAGAIN/部分写才 await 可写 */
        {
        const char *p = RESP;
        int left = (int)sizeof RESP - 1;

        while (left > 0) {
            long n = send(fd, p, (size_t)left, MSG_NOSIGNAL);
            if (n < 0 && errno == EAGAIN)
                await c6_io(fd, C6_CO_EV_WRITE);
            else if (n > 0)
                p += (int)n, left -= (int)n;
        }
        }
        /* 把 buf[end..len) 的剩余字节搬到开头，继续下一条请求 */
    }
}
```

`await` 由编译器织成「写恢复站点号 → 返回调度器」；帧住在任务块里，没有
独立协程栈。调度器只有一个线程，用持久 level-triggered `epoll` 等所有
`c6_io` 挂起点；没有 epoll 的平台上退回动态数组 `poll(2)`。

### Go：goroutine + 阻塞式 `Read`

```go
func handle(c net.Conn) {
    defer c.Close()
    buf := make([]byte, 1024)
    for {
        n, err := c.Read(buf)
        if err != nil { return }
        // 找 \r\n\r\n，写响应
    }
}
```

goroutine 有可增长的栈，`Read` 阻塞时由 Go runtime 的 netpoller 换出；调度器
是 GMP，即使 `GOMAXPROCS=1` 也有 runtime 自己的线程。

### Rust tokio：`async fn` + `.await`

```rust
async fn serve_conn(mut stream: TcpStream) {
    let mut buf = [0u8; 1024];
    loop {
        let n = stream.read(&mut buf).await.unwrap();
        if n == 0 { return; }
        stream.write_all(RESP).await.unwrap();
    }
}
```

tokio `current_thread` 是单线程执行器 + mio/epoll；`Future` 是编译器生成的
状态机，任务体由执行器分配和调度。

### Python asyncio：`async def` + `await reader.read()`

```python
async def handle(reader, writer):
    while True:
        data = await reader.read(1024)
        if not data:
            break
        writer.write(RESP)
        await writer.drain()
```

asyncio 是单线程事件循环 + selector/epoll；每个协程是堆上的 coroutine
frame，`await` 让出到事件循环。

---

## 3. 机制对照

| | c6（tcc 参考后端） | c6c（修复后默认后端） | Go net/http | Rust tokio current_thread | Python asyncio |
|---|---|---|---|---|---|
| 语言级写法 | `async` 函数 + `await c6_io(fd, ev)` | 同左 | `go handle(conn)` + `Read` | `async fn` + `.await` | `async def` + `await read()` |
| 任务表示 | 任务块 + 帧，无栈 | 任务块 + 帧，无栈（v2 ABI） | goroutine 栈（2 KB 起，可增长） | `Future` 状态机 + 执行器任务体 | coroutine frame（堆） |
| 调度者 | 单线程 `epoll` 循环 | 单线程 `epoll` 循环（无 epoll 用 `poll`） | GMP + netpoller（`GOMAXPROCS=1`） | `current_thread` 执行器 + mio/epoll | 单线程事件循环 + selector/epoll |
| 一次挂起存什么 | 恢复站点号；帧本来就在任务块里 | 同左 | 整个 goroutine 栈被换出 | `Future` 状态 + Waker | coroutine frame + 回调 |
| 同时挂几千路 | 任务表/等待集按需增长，无固定 fd 窗口 | 同左（v2 无固定上限） | goroutine 栈按需增长 | 任务体按需堆分配 | coroutine frame 按需分配 |
| 本机 RSS/空闲连接 | 1280.0 B | 6912.0 B | 6912.0 B | 1792.0 B | 0.0 B |
| 本机进程线程数（64 空闲） | 1 | 1 | 4 | 1 | 1 |

---

## 4. 实测结果（同一次 `run.sh`）

| 语言 | rps c=1 | rps c=64 | rps c=256 | p50 ms (c=64) | p99 ms (c=64) | RSS B/连接 (64 空闲) | 线程数 (64 空闲) |
|---|---|---|---|---|---|---|---|
| c6 (tcc 参考后端：状态机 + epoll) | 38432.6 | 122014.9 | 117769.4 | 0.513 | 0.609 | 1280.0 | 1 |
| c6c (当前默认后端：单线程状态机 + epoll) | 38489.6 | 136075.6 | 124173.8 | 0.454 | 0.554 | 6912.0 | 1 |
| Go (net/http, GOMAXPROCS=1) | 22508.6 | 36871.7 | 35715.1 | 1.760 | 3.820 | 6912.0 | 4 |
| Rust (tokio current_thread) | 38050.7 | 135439.9 | 131446.6 | 0.453 | 0.759 | 1792.0 | 1 |
| Python (asyncio) | 22484.1 | 51343.7 | 50008.4 | 1.230 | 1.420 | 0.0 | 1 |

口径：`BENCH_HTTP_REPEAT=3`，每格为 3 次中位数；wrk `-t2`，c=1 用 `wrk`
（CSV `rps_c1_src=wrk`），c=64 3 s、c=256 4 s。原始 CSV：
`build/bench-http.csv`；本次运行日志：`build/logs/`。

---

## 5. c6c 修复前后的证据

本任务开始时 c6c 的 native 后端还没有状态机运行时：`async` 任务被实现成
「一任务一 OS 线程（1 MiB 栈）+ futex 令牌交接 + `poll(2)`（单次最多 64 个
fd）」的线程模拟。实测差距（设计文档 §1 保留）：

| | c6 设计口径（tcc 参考后端） | c6c 移植前（线程模拟） |
|---|---|---|
| 每任务 | 一次 malloc（任务 + 帧），几百 B | 一个 `clone()` 线程 + 1 MiB 栈 |
| 挂起 | 写 state 标签，返回调度器 | futex 令牌交接，线程阻塞 |
| 等待 | `epoll` 动态数组，fd 数只受内存/RLIMIT 限制 | `poll(2)` 固定 64 槽窗口 |
| 实测 c=1 HTTP | 见上表 | ~2.5k rps / 0.4–0.7 ms |
| 实测 c=64 HTTP | 见上表 | ~0.9–1.5k rps / 40–70 ms |
| 1000 空闲连接 | 支持 | 只 accept ~632 条（64-fd 窗口） |

c6c 修复后，`async`/`await` 走 v2 任务 ABI：帧在任务块里，`await` 只写
恢复站点号并返回调度器；任务表、等待 fd 数组、挂起点都按需增长。老的每任务
线程协程调度器已整体删除（`c6c/lib/rt.c6` 7690→6991 行），`spawn/thread`
的真线程子系统保留。

---

## 6. 口径与不公平清单

- **同机打流**：wrk 与服务端在同一台机器，`-t2` 两个打流线程；单线程服务端
  是瓶颈时数字反映服务端，反之反映打流端。机器日常负载约 3–5，绝对值有
  抖动，结论看数量级与同一轮内相对关系。
- **单线程对齐**：c6/c6c 一个调度线程；Go `GOMAXPROCS=1`；Rust
  `#[tokio::main(flavor = "current_thread")]`；Python 单事件循环。多核扩展性
  不在本表范围。
- **c=1**：wrk 4.1.0-3 的 `-c1` 有已知缺陷，`run.sh` 检测到 0 请求/连接错误
  时改用 `ab -t2 -c1 -k`，CSV 里的 `rps_c1_src` 会记 `wrk` 或 `ab`。本表数字
  的 `rps_c1_src` 见 CSV。
- **c=256**：c6c 的等待集/任务表按需增长，没有固定 fd 窗口；tcc 参考后端与
  三个语言按各自能力跑。Go/Python 在 c=256 受 runtime/事件循环实现影响，
  不当作 c6 的对比门槛。
- **RSS**：`idle_hold.py` 开 64 条空闲连接，读数减去干净进程基线；Python
  基线本身较大，差值可能为 0（表里按原始差值/64 记）。
- **响应体**：四份实现都回同一段 102 字节固定响应（89 字节头 + 13 字节
  body `hello, world\n`），每连接读缓冲 1024 字节；不允许为某个后端写
  特殊分支。
- **公平性**：c6c 行是修复后的最终交付形态；c6（tcc 参考后端）行只作设计
  口径对照，不参与硬门槛。

---

## 7. 复现

```bash
cmake -S . -B build -DC6_ENABLE_TCC=OFF    # 只建 c6c 也可
cmake --build build --target c6c -j8
BENCH_HTTP_REPEAT=3 ./bench/http/run.sh
# 表：$C6_CASE_OUT/bench-http.md；CSV：$C6_CASE_OUT/bench-http.csv
```

`C6_CASE_OUT` 默认 `build`。缺 go/rustc/python3/wrk 时对应行 SKIP 并在
stderr 标注，退出码仍为 0。单测入口：

```bash
tests/run-tests.sh async async_state async_frame async_highfd gc_async \
    tuple_async task_method thread errors/async
ctest --test-dir build -L regression-c6c -j8
```

---

## 8. 结论与边界

- **c6 的设计口径成立**：状态机 + 单线程协作式在 HTTP 层能跑出与 Rust
  tokio `current_thread` 同一数量级的吞吐；c6c 的 v2 运行时没有任务/fd/
  挂起点固定上限。
- **c6c 的代码生成仍是短板**：同一份 `bench_c6.c6`，c6c 生成的请求热路径
  指令数仍高于 tcc 参考后端和 Rust；本任务通过调度器热路径优化和
  `head_end`/`read`/`send` 的裸 syscall/汇编路径把 c=1、c=64 的差距补上，
  但 c=256 档 Rust 仍领先约 5.9%，后续需要继续优化 c6c 的代码生成
  （寄存器分配/指令选择/内联），这不是运行时调度器单方面能补上的。
- **不把微基准数字外推**：本表是单机、单进程、loopback、固定响应；
  TLS、HTTP/2、路由、多核扩展、真实网络 RTT 都不在范围内。

> **§6 性能硬门槛（同一次 `run.sh`，`BENCH_HTTP_REPEAT=3`）**
>
> - c=1：c6c **38,489.6** ≥ Rust **38,050.7** rps（+1.15%）
> - c=64：c6c **136,075.6** ≥ Rust **135,439.9** rps（+0.47%）
> - c=64 p99：c6c **0.554 ms** ≤ 1.2 × 0.759 ms = **0.911 ms**（0.73×）
>
> **三项全部通过。** 绝对值受机器日常负载影响（本次 load average 约 3.1），
> 门禁只比较同一次运行内的同口径比值；c=256 不在硬门槛内，Rust 在该档仍
> 领先约 5.9%。

