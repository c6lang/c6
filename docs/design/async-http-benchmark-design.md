# 异步 HTTP 基准：c6 async/await vs Go vs Rust(tokio) vs Python asyncio

> **状态**：进行中 · **目标文档**：[async-http-comparison.md](../async-http-comparison.md) ·
> **相关**：[async-comparison.md](../async-comparison.md)（fd 就绪层，无网络）、
> [async-framework.md](../async-framework.md)、[c6c/docs/todo.md](../../c6c/docs/todo.md)

## 1. 为什么做，以及两条 c6 口径

现有 `docs/async-comparison.md` 只比到「等一个 fd 可读」——create / switch /
conns / RSS 四项全部用管道或 `socketpair`，明确写了**无网络 IO**。用户问的是
「c6 的 async HTTP 和 Go、Rust、asyncio 做对比」，缺的正是 HTTP 这一层。

c6 的 async **设计口径**是「状态机 + 单线程协作式」：

- 帧住在任务块里（`__c6_co_new` 一次分配任务 + 帧），挂起时把恢复点写进
  `state`，函数入口按 `state` 跳到恢复标签；
- 调度器一个线程，用 `epoll(7)`（非 Linux 退化 `poll(2)`）等全部挂起点；
- 参考实现：`tcc/lib/libtcc1.c` 的 `__c6_co_new` / `__c6_co_suspend` /
  `__c6_co_restore` / `tcc_co_wait_all`，源码生成在 `tcc/tccgen.c`。

**历史背景**：本任务开始时，默认编译器 c6c 的 native 后端还没有移植状态机，
`c6c/lib/rt.c6` 用「一任务一 OS 线程（1 MiB 栈）+ futex 令牌严格交接 +
`poll(2)`（单次最多 64 个 fd）」模拟挂起。实测差距：

| | c6 设计口径（tcc 参考后端） | c6c 移植前（线程模拟） |
|---|---|---|
| 每任务 | 一次 malloc（任务 + 帧），几百 B | 一个 `clone()` 线程 + 1 MiB 栈 |
| 挂起 | 写 `state` 标签，返回调度器 | futex 令牌交接，线程阻塞 |
| 等待 | `epoll` 动态数组，fd 数只受内存/RLIMIT 限制 | `poll(2)` 固定 64 槽窗口 |
| 实测 c=1 HTTP | 待测 | ~2.5k rps / ~0.4–0.7 ms |
| 实测 c=64 HTTP | 待测 | ~0.9–1.5k rps / 40–70 ms |
| 1000 空闲连接 | 待测（设计上支持） | 只 accept ~632 条（64-fd 窗口） |

这份差距促成了后续修复：c6c 的 async/await 已按设计口径重写为
**状态机 + 单线程协作式**——帧住在任务块里（`await` 只写恢复站点号并返回
调度器）、调度器一个线程用持久 level-triggered `epoll`（无 epoll 时才退回
`poll(2)`）；任务表、等待 fd、挂起点都按需增长，没有固定上限。实现见
`c6c/lib/rt.c6` 与 `c6c/src/{parse,ir,x64}.c6`，设计文档
[c6c-async-state-machine-design.md](c6c-async-state-machine-design.md)。
本文档 §6 的验收硬门槛按**修复后的 c6c 单线程实现**写；`c6`（tcc 参考后端）
行保留作设计口径对照，`c6c 移植前` 的数据只作为差距证据。

## 2. 目标 / 非目标

**目标**

- 五个单线程 HTTP/1.1 keep-alive 服务端：c6（同一份 `bench_c6.c6` 分别用
  tcc 参考后端与 c6c 默认后端编出来）、Go（`net/http`，`GOMAXPROCS=1`）、
  Rust（tokio 1.40 `current_thread`）、Python（`asyncio`）。
- 指标：吞吐（c=1 / 64；c=256 仅对支持的五分之四）、c=64 的 p50/p99 延迟、
  64 路空闲连接的 RSS/连接与进程线程数。
- 可复现：`bench/http/run.sh` 一条命令编译 + 起服务 + 打流 + 打表，输出
  `$C6_CASE_OUT/bench-http.csv` 与 markdown 表。
- 文档 `docs/async-http-comparison.md`：源码写法对照、机制对照、两张实测表
  （设计口径 / 默认后端现状）、口径与不公平清单、复现命令。
- CMake/CTest：`bench-http` 目标 + `ctest -R '^bench-http$'`，标签
  `aux;bench`（不进 `ctest -L c6c` 门禁），缺 go/rustc/python3/wrk 时
  SKIP 并 exit 0。

**非目标**

- ~~本任务不重写 c6c 的协程后端~~：该条已被用户要求推翻——c6c 的状态机
  单线程运行时与编译器 v2 任务 ABI 已在本次完成，并纳入 §6 性能硬门槛
  （原「先量化、后决定」的差距数据保留在 §1）。
- 不做 HTTP 功能对比（路由、TLS、HTTP/2、静态文件）。
- 不做多核扩展性对比；Go 固定 `GOMAXPROCS=1`，tokio 用 `current_thread`，
  与 c6/Python 的单线程口径对齐，多核另作文字说明。

## 3. 服务端契约（所有实现必须一致）

- 监听 `127.0.0.1`，端口取 `argv[1]`。
- HTTP/1.1，keep-alive：一条连接上连续处理多个请求，直到对端关闭。
- 任意路径都回同一响应：

  ```
  HTTP/1.1 200 OK\r\n
  Content-Type: text/plain\r\n
  Content-Length: 13\r\n
  Connection: keep-alive\r\n
  \r\n
  hello, world\n
  ```

- 每连接读缓冲统一 1024 字节；必须处理请求跨多次 `read` 的分片。
- 接受连接后设置 `TCP_NODELAY`（Go 默认开，其余显式设）。
- 不打印每请求日志；启动后正常服务，SIGTERM 退出。
- 单线程：c6 一个调度线程；Go `GOMAXPROCS=1`（由 run.sh 设置）；
  tokio `#[tokio::main(flavor="current_thread")]`；Python 单事件循环。
- c6 服务端源码一份（`bench_c6.c6`），两个后端各自编译，不允许为后端写分支。

## 4. 文件与写入边界

| 文件 | 谁写 | 内容 |
|---|---|---|
| `bench/http/bench_c6.c6` | W1（已完成） | c6 服务端，自包含（只用 libc 头，不 import std） |
| `bench/http/bench_go.go` | W2（已完成） | Go 服务端，stdlib only |
| `bench/http/bench_py.py` | W2（已完成） | Python asyncio 服务端 |
| `bench/http/tokio_http/` | W3（已完成） | tokio 1.40 `current_thread` 服务端 + Cargo.lock |
| `bench/http/idle_hold.py` | W4 | 空闲连接保持器（RSS / 线程数测量） |
| `bench/http/run.sh` | W4 | 编译（c6c + 可选 tcc 参考后端）、起停、wrk 矩阵、RSS/线程、CSV/markdown |
| tcc 参考后端构建与 c6 行验证 | W5 | `build-tcc/` 配置 + `tcc/c6` 编译同一份 bench_c6.c6，验证 c=256 / 1000 空闲连接 |
| `cmake/*`（bench-http 目标/用例） | W6 | CTest 注册 + `bench-http` 兼容目标 + .gitignore |
| `docs/async-http-comparison.md`、索引链接 | 主控（docs 允许本人写） | 结果与口径 |

红线：任何 worker 不跑 git（不 commit / merge / rebase / stash）；不改
`tcc/` 源码、`c6c/src/`、`std/`；除上表文件外不碰其他文件。

## 5. 测量方法（run.sh）

1. 用 Python 找 5 个空闲端口；`ulimit -n 8192`（失败只告警）。
2. 编译：
   - `c6c` 行：`"$C6_CC" -I . -O2 -o $out/bench_http_c6c bench/http/bench_c6.c6`
   - `c6` 行（设计口径）：若 `tcc/c6` 可执行，`./tcc/c6 -B tcc -I . -O2 -o
     $out/bench_http_c6 bench/http/bench_c6.c6`；没有就这一行 SKIP 并注明
   - Go / Rust / Python 同前；任一非 c6 工具链缺失 → 该语言 SKIP。
3. 每个服务端串行：启动 → `curl` 探活（10 s）→ 预热 1 轮 →
   每个口径跑 `BENCH_HTTP_REPEAT`（默认 3）次取中位数：
   - c=1：`wrk -t1 -c1 -d2s --latency`（wrk 的 -c1 有已知缺陷时用
     `ab -t2 -c1 -k` 兜底，CSV 里记 `rps_c1_ab` 口径）
   - c=64：`wrk -t2 -c64 -d3s --latency`
   - c=256：`wrk -t2 -c256 -d4s --latency`；c6c 行同样跑（等待集/任务表
     按需增长，没有固定 fd 窗口）
4. RSS/线程：重启干净进程 → 基线 `VmRSS`/`Threads` → `idle_hold.py` 开
   64 条空闲连接 → 等 2 s → 再读 `VmRSS`/`Threads` → RSS 差值/64（B/连接）。
5. 打 CSV（`lang,metric,value`）到 `$out/bench-http.csv`，同时把 markdown
   表打到 stdout 和 `$out/bench-http.md`。行标签：
   `c6 (tcc 参考后端：状态机 + epoll)`、`c6c (状态机 + epoll)`、
   `Go (net/http, GOMAXPROCS=1)`、`Rust (tokio current_thread)`、
   `Python (asyncio)`。

口径说明：wrk 与服务端同机，2 个 wrk 线程；单线程服务端是瓶颈时数字反映
服务端，反之反映打流端。文档必须写明机器、日期、commit。

## 6. 验收标准

- `cmake -S . -B build -DC6_ENABLE_TCC=OFF && cmake --build build --target c6c`
  成功。
- 五个服务端都能编译（tcc 参考后端为可选：`-DC6_ENABLE_TCC=ON` 构建后
  验证）；`curl -sS http://127.0.0.1:<port>/hello` 返回 `hello, world`；
  同一条连接上连续两次请求成功。
- `./bench/http/run.sh` 在一个干净进程里产出完整 CSV：至少
  c6c + 三个语言，tcc 参考后端在场时再多一行；退出码 0。只有缺失工具时才
  允许缺行并在 stderr 标注 SKIP。
- `cmake --build build --target bench-http` 与
  `ctest --test-dir build -R '^bench-http$' --output-on-failure` 通过。
- `docs/async-http-comparison.md` 的数字来自同一次 `run.sh` 输出；索引
  `docs/README.md` 与 `docs/async-comparison.md` 有链接；文档明确写出
  「设计口径 vs c6c 修复后实现」，并保留 c6c 移植前 64-fd/线程模拟的证据。
- 既有构建不受影响：`cmake --build build --target c6c` 仍通过。
- **性能硬门槛**：同机、同一次 `run.sh`、c6c 已是修复后的状态机单线程实现，
  并且 c6c 行是最终交付形态（不是 tcc 参考后端）。c=1 与 c=64 的 rps 三次
  中位数都不得低于同一次测量的 Rust tokio `current_thread` 行；c=64 的 p99
  不得高于 Rust 行的 1.2 倍。达不到就继续优化调度器/代码生成（任务分配、
  epoll 批量、恢复分发、请求热路径无额外分配），不能以「先交付再优化」收尾。
  参考量级：本机 Rust tokio current_thread 实测约 c=1 40k rps、c=64 126k rps；
  即 c6c 在 c=64 至少要跑到约 125k rps、单请求约 8 µs 以内。

## 7. 风险与对策

| 风险 | 对策 |
|---|---|
| tcc 参考后端构建失败/太慢 | 它只是「设计口径」的可选行；失败就 SKIP 并在文档里用 `docs/async-comparison.md` 的既有 fd 级数据 + c6c 现状两行说明，不阻塞主验收 |
| tcc 参考后端运行期有 bug，1000 连接挂住 | 先试 c=64/256，挂住就缩小口径并记录；不在本任务修 tcc |
| c6c 编译器不允许 `co` 出现在 async 体里 | 已实测可行（W1 探针），当前实现直接用 `co serve_conn`；若回归再退回静态任务数组 |
| c6c 未忽略 SIGPIPE | c6 服务端写响应用 `send(MSG_NOSIGNAL)`（不改变写路径成本），文档注明 |
| Rust crates 离线缓存不全 | 本机代理 `http://localhost:2334` 建 lock；run.sh 先离线后联网回退；Cargo.lock 一并提交 |
| wrk 与服务端同机抢 CPU，数字抖动 | 每口径 3 次取中位数；文档给数量级结论，不吹微秒级差异 |
| wrk 4.1.0-3 的 -c1 已知缺陷 | run.sh 检测 0 请求 + connect 错误时用 `ab -t2 -c1 -k` 兜底，并在 CSV/表里标注口径 |
| 1000 连接超过默认 fd 限制 | run.sh 先 `ulimit -n 8192`；c6c v2 的等待集按需增长，1000 连接可测 |
| 把 c6c 的线程开销误读成 c6 语言/设计成本 | 文档与表头把「移植前线程模拟」与「修复后状态机实现」分开列，结论段明确二者不是一回事 |
