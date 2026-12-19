# c6c async 状态机移植设计（设计口径：状态机 + 单线程协作式，无固定上限）

> **2026-12-19 状态**：本设计与 native/C99 两侧的 async/spawn/co/task/thread 路径均已落地（`tests/` 全语料 `c99c6` 与 `c99ext` 正例覆盖）；下文保留设计口径与验收门槛。
>
> 目标：把 `c6c/lib/rt.c6` 的「一任务一 OS 线程 + futex 交接 + poll 64 槽」实现，
> 换成 c6 原本设计的「任务帧在任务块 + await 恢复标签 + 单线程 epoll 调度」。
> 参考实现：`tcc/tccgen.c`（async 代码生成）+ `tcc/lib/libtcc1.c`（任务/帧/调度器），
> 已在本 worktree 构建并实测通过（见 §8）。
>
> 验收硬门槛：
> 1. c6c 编出的 async 程序不再创建每任务线程（`Threads` = 1，或 +1 个测试用线程时
>    只多那一个）；1000+ 并发 fd 可用；单次 `__c6_co_run` 可同时挂 300+ 任务。
> 2. 全程无 async 专用固定上限：任务数、并发 fd 数、挂起点数、帧大小、托管形参
>    个数都按需增长；不得出现 `pf[64]`、固定任务数组、固定槽位、每任务 1 MiB 栈。
> 3. `bench/http/run.sh` 同一次测量里，c6c（修复后）c=1 与 c=64 的 rps 三次中位数
>    都 ≥ Rust tokio current_thread 行；c=64 p99 ≤ Rust 的 1.2×。达不到就继续优化，
>    不交付。
> 4. `./tests/run-tests.sh async async_frame async_highfd gc_async tuple_async`、
>    `ctest -L regression-c6c`、`cmake --build build --target selfhost` 全绿。

## 1. 现状与缺口（侦察结论，带文件:行）

- `c6c/src/parse.c6:14702-14756`：`await` 是普通调用；`await c6_io` 编译成普通
  `c6_io(fd,ev)` 调用（`11993-11998` 只做位置检查），`await task` 编译成
  `__c6_co_await(task)` 后直接读 `t->val`（`14750-14765`）。**没有任何恢复点/状态号**。
- `c6c/src/parse.c6:3129-3163`：任务结构在 body 入口 `calloc(1, sizeof(task))`，
  指针存进 body 自己的栈帧槽 `TASK_SLOT`，再 `__c6_co_publish`。
- `c6c/src/x64.c6:1137-1148`：普通函数序言 `push rbp; mov rbp,rsp; sub rsp,frame`；
  `IR_RET` 用 `x_leave`（`1673-1688`）。局部量/临时值全在 OS 栈。
- `c6c/lib/rt.c6`：`C6Co`（644-664）+ `__c6_co_new/launch`（966-1004）每任务
  `clone()` 一根 1 MiB 栈线程；`c6c_co_yield`（683-699）用 futex 令牌严格交接；
  `c6c_co_poll_ready` 的 `struct c6c_pollfd pf[64]` + `np >= 64`（781-795）
  一次只等 64 个不同 fd；`C6_CO_ALL`/`C6_CO_MAX` 固定任务表。
- **但 c6c 的 vreg 天生是栈槽**：`X64_SLOT(n) = -16*(n+1)`（x64.c6:378），所有
  vreg 读写走 rbp 相对访存（525-531），唯一寄存器缓存是 pending rax 且在
  LABEL/JMP/BR/CALL/RET 前强制 flush（536-578、1179、1294、1689-1692）。因此
  **挂起时没有活着的物理寄存器值**，帧搬进任务块后天然可恢复。
- IR 已有 `IR_JMP(39)/IR_LABEL(40)/IR_LABELADDR(63)/IR_JMPIND(64)`（ir.c6:38-64），
  x64 实现见 x64.c6:1673/1690/1694/1700；恢复分发用 compare 链即可。
- `tests/async_frame.c6` 本来就有「帧在任务里」的能力探针（&local 跨 await 稳定、
  8 KiB/128 KiB 局部、200 任务、defer、回卷），当前因为每任务独立线程栈而“碰巧”
  全绿；移植后必须继续全绿。
- `tests/task_method.c6` 断言 `t = f(x)` 只创建任务、`t->start()` 才跑到第一个挂起点、
  `wait()/done()/kind()/val` 语义；`C6_CO_KIND_DONE/ERR` 符号名不能改。
- 当前任务结构（parse.c6:25191-25216）：`{void *m0..m3; long kind; long state;
  long nmgd; T val;}`；runtime 硬编码 `KIND@32/STATE@40/NMGD@48/VAL@56`
  （rt.c6:597-602），`TASK_MG_CAP=4` 是 async 专用固定上限。
- c6c 内存分配器 `free()` 是 no-op（bump allocator）：任务对象用 malloc 分配会
  只增不减；本设计用「任务对象 freelist 复用 + 数组 realloc 增长」，避免每请求泄漏。

## 2. 目标架构（一层层说清）

### 2.1 任务块布局（每任务一次分配，无固定上限）

```
[C6Co 运行期句柄][pad][struct NAME_task][pad][frame 区][pad]
                    ^task               ^frame（16 对齐，rbp 指向 frame 顶）
```

- `task` 仍是对外句柄（`t->val`、`t->kind`、`t->state`、方法都按名字访问）。
- `frame` 区大小 = 该 async 函数编译期算出的 `fsz`（`16*(nvreg+8+2)+va_bytes`
  同现有公式）；`frame_top = align16(task + tsize) + fsz`，body 的局部量在
  `frame_top - 16*(slot+1)`。
- 任务结构 v2（**去掉 m0..m3 的 4 个固定槽**）：
  ```
  long kind;          // 0 DONE / 1 ERR（对外，保持现有语义）
  long state;         // 0 NEW / -1 DONE（对外 done() 判据，保持现有语义）
  long nmgd;          // 托管形参个数（不再有 4 上限）
  void *__co;         // 指回 C6Co（O(1) 反查，运行期写）
  void *m0..m{N-1};   // 每个托管形参一份引用，N = nmgd（连续数组）
  T val;              // 偏移 val_off = align8(32 + 8*N)，由 wrapper 传给 new2
  ```
  固定偏移：`KIND@0, STATE@8, NMGD@16, CO@24, MGD_BASE@32`；`val_off` 每函数不同，
  运行期从 `co->val_off` 取（destroy/ownval 用）。
  - 跨 TU 声明重建任务结构的 `pa_async_proto_fix`（parse.c6:27434-27468）必须同步
    这套字段表；`m0..m{N-1}` 按形参实际个数生成，不再固定 4。
- C6Co 是运行期私有结构，字段自由，至少要有：`task/frame/fn/arg/resume/kind/
  wait_fd/wait_ev/wait_rev/waiting/parent/child/err_flag/err_id/err_msg/unwind/
  detached/val_mgd/val_off/nogate/next`。`co->fn` 是 `__c6_body_NAME`，`co->arg`
  是调用实参块，`co->resume` 是恢复站点号（不是 `task->state`）。

### 2.2 函数拆分：wrapper + body

每个 `async T f(P0 p0, …)` 生成两个函数：

1. **wrapper（对外符号 `f`，原签名 + 末尾隐藏 `long run`，返回 task 指针）**
   - 参数由正常函数序言落槽；依次把每个实参写进 env 块（`clos_alloc`
     或等价机制，布局 `args[0..n-1]`，8 字节/项）。
   - `h = __c6_co_new2(__c6_body_f, tsize, fsz, env, run, val_off)`
   - `t = __c6_co_launch(h)`（launch 跑 body 到 gate/第一个挂起点）
   - `return t`
   - `tsize/fsz/val_off` 在 body 编译完之后才知道，wrapper 在 body 之后发射。
   - 托管实参不在 wrapper 里 retain；body 入口 state 0 的参数绑定负责 retain，
     且 launch 是同步跑进 body 的，调用方释放引用前 retain 已完成。
2. **body（隐藏符号 `__c6_body_f`，签名 `long (void *task, void *frame,
   long resume)`）**
   - x64 特有 async 序言（见 2.3）；state 0 时跑参数绑定 + gate，resume != 0 时
     跳到对应恢复标签。
   - 正常 return 仍走现有 `task_seal`（写 kind/state），返回 task 指针；运行期
     看到 `task->state == -1` 记为 DONE。
   - 挂起 return 不写 `task->state`，运行期看到 C6Co 里 `resume` 有效、`waiting`
     或 `state` 未 DONE，就保持挂起。

调用点（parse.c6:10735-10776）不再手工搭 env/thunk，改为：求值实参 → 末尾压
`run`（`co` 语句 1，其余 0）→ `IR_CALL` wrapper 符号；返回类型仍是 `ty_ptr(task)`。
`co f(...)` 用 run=1；`await f(...)` / 普通 `f(...)` 用 run=0，然后照旧 `await`。
**async 函数目前禁止取函数指针/作为值传递**（首版直接编译期报错；tcc 也用隐藏 body
符号规避）。

### 2.3 body 的 x64 序言/尾声/恢复分发

保留 4 个保留帧槽（索引 0..3，实际地址 `X64_SLOT(n)`）：

| 槽 | 内容 |
|---|---|
| 0 | task 指针（rdi） |
| 1 | frame 指针（rsi） |
| 2 | resume 站点号（rdx） |
| 3 | 进入 body 时的 rsp（保存的调度器栈顶） |

序言（async body 标志）：

```asm
push rbp
mov  rbp, rsi            ; rbp = frame
mov  [rbp-16], rdi       ; slot0 = task
mov  [rbp-32], rsi       ; slot1 = frame
mov  [rbp-48], rdx       ; slot2 = resume
mov  [rbp-64], rsp       ; slot3 = saved rsp
test rdx, rdx
jne  Ldispatch
; 落进 Lstart：参数绑定 + gate + body
```

尾声（`IR_RET`，async body 标志；不能用 `leave`）：

```asm
mov  rsp, [rbp-64]       ; 恢复调度器栈顶
pop  rbp
ret
```

- body 内调用同步函数用调度器栈（rsp 在 body 入口时是调度器栈，序言只 push rbp，
  不 sub rsp；调用压栈/返回自动复原）。挂起点只发生在语句之间，调用链已展开。
- `Ldispatch` 发在 body 末尾（只由序言的 `jne` 进入）：
  `__c6_co_restore(task)` → 逐站点 `if (resume == site_id) goto Lsite;` →
  不匹配则 `__c6_co_finish(task, ABORT)` + 返回。
- 首版禁止 async body 里的 VLA/alloca、变参、`__attribute__((cleanup))` 组合
  （编译期报错），这些跨挂起点需要 scratch 语义，后续再支持。
- frame 的 4 个保留槽由 parser 先 `frame_slots_for` 拿到；用户局部从 4 开始。

### 2.4 await 的代码形状

`await c6_io(fd, ev)`：

```
fd, ev 求值
__c6_co_set_io(task, fd, ev)
__c6_co_suspend(task, KIND_IO, SITE)
return                       ; 挂起出口（不 seal）
SITE:
rev = __c6_co_rev(task)
unwind_gate()                ; 现有回卷出口
value = rev                  ; tcc 口径：1=可读 2=可写 3=HUP/ERR
```

`await child`：

```
child = 求值
need = __c6_co_await(child, task)   ; 设 parent->child；0=已完成，1=要等
if (need) {
    __c6_co_suspend(task, KIND_CHILD, SITE)
    return
}
SITE:
unwind_gate()
value = child->val                  ; child 指针在帧槽里，跨挂起有效
```

`rev` 语义与 tcc 对齐（目前 c6c 恒返回 1，是缺陷）；影响到的 tests 随移植同步。
`__c6_co_suspend` 把线程错误槽（err_flag/id/msg）park 进 C6Co 并清零；
`__c6_co_restore` 在恢复分发前把它们放回线程槽后清零（tcc 口径）。

### 2.5 gate（保持现有“创建 / start / co”语义）

- `t = f(x)`：launch 跑 body 到 gate 就挂起（参数绑定/retain 已完成），`t->start()`
  才恢复过 gate 跑向第一个真正的 await。
- `co f(x)`：run=1，launch 过 gate 直接跑到第一个 await/完成，然后 detached。
- `await f(x)`：先按普通 f 创建（停在 gate），`__c6_co_await` 让父挂起；调度器
  下钻子任务，从 gate 恢复。
- gate 本身是一个恢复站点：body 里 `if (__c6_co_gate(task, SITE)) return; SITE:
  unwind_gate();`；runtime `gate`：`co->nogate` 为真直接返回 0，否则
  `co->resume = SITE; co->wait_kind = GATE; return 1`。

## 3. 运行期 ABI（编译器与 rt.c6 的契约）

| 符号 | 签名 | 作用 |
|---|---|---|
| `__c6_co_new2` | `void *new2(void *body, long tsize, long fsz, void *env, long run, long val_off)` | 分配 C6Co+task+frame（一次 malloc），写 `task->__co`、零初始化，返回句柄 |
| `__c6_co_launch` | `void *launch(void *h)` | 同步跑 body 一次（到 gate/await/完成），返回 `co->task` |
| `__c6_co_gate` | `long gate(void *task, long site)` | gate 语义，返回 1 表示已挂起 |
| `__c6_co_suspend` | `void suspend(void *task, long kind, long site)` | park 错误槽、记 resume/kind，返回后 body 立即 return |
| `__c6_co_restore` | `void restore(void *task)` | 恢复错误槽（restore 后清零） |
| `__c6_co_set_io` | `void set_io(void *task, long fd, long ev)` | 记 wait_fd/ev/rev=0 |
| `__c6_co_rev` | `long rev(void *task)` | 返回本次就绪掩码 |
| `__c6_co_await` | `long await(void *child, void *parent)` | 建 parent/child 边，返回 0/1 |
| `__c6_co_finish` | `void finish(void *task, long kind)` | 写 task->kind/state，DONE/ERR/ABORT |
| `__c6_co_arg` | `void *arg(void *task)` | 取 env 块（body state 0 绑定参数用） |
| `__c6_co_run` | `long run(void)` | 单线程 pump，返回本线程失败任务数 |
| `__c6_co_wait` | `long wait(void *task)` | 驱动到该任务结束；ERR 返回 -1，其余 0 |
| `__c6_co_start` | `long start(void *task)` | 从 gate 恢复一次，返回 kind |
| `__c6_co_destroy` | `void destroy(void *task)` | 未完成先 unwind，跑清理，release val/prefix，回收 |
| `__c6_co_kind/state/task/ownval/detach/unwind_pending/pub?` | 保持现有签名/语义 | 任务方法、GC、销毁路径 |

- 兼容：现有 `__c6_co_new(env,nogate)` 与旧线程实现在迁移期保留，代码生成切到
  `new2` 后删除旧协程线程路径；`spawn/thread` 的 clone/futex 子系统**原样保留**。
- `__c6_co_run`/`wait` 的错误计数、`co` 自动回收、`__c6_co_kind` 常量
  （DONE=0/ERR=1）保持不变；内部 KIND_IO/CHILD/GATE 只存在 C6Co 里。

## 4. 单线程 epoll 调度器

- 任务表：C6Co 双向链表（无 `C6_CO_MAX`），任务对象 freelist 复用（`free()` 是
  no-op，必须自己回收）。
- 根列表 `runlist`：`co`/普通创建后尚未结束的任务根，头插；普通 `f()` 创建的任务
  也进 runlist（`start/wait` 需要驱动），结束后摘除。
- 每轮 pump：
  1. 对 runlist 每个根 `step`：沿 `parent->child` 下钻到最深未完成子任务；已完成
     则回父；`busy/waiting` 跳过；否则调 `co->fn(task, frame, co->resume)`。
  2. body 返回到 DONE → 结束、回收；到 IO → 收集 `(fd, ev, leaf)`；到 CHILD →
     不收集，下轮由父/子链推进；到 GATE → 不等待，下轮继续。
  3. 收集到 N 个 IO 等待：对每个不同 fd `epoll_ctl(ADD/MOD, EPOLLONESHOT)`，
     合并同一 fd 的 events；`epoll_wait(-1)` 一次；按 fd 唤醒**全部**等待者
     （同 fd 多任务，tests/async.c6:573-594 的 300 任务同 fd）。
  4. 无 IO 等待且没有可跑任务 → 返回。
- 动态结构（全部按需翻倍/链表，禁止固定上限）：
  - `epoll_event *evbuf`、`int *fds`、`int *evs`、`C6Co **leafs`：realloc 扩容。
  - `reg[fd]`：已注册事件位；`slot[fd]`：本轮 fd→leaf（重复 fd 时线性兜底）；
    `reg/slot` 按 fd 号动态增长（fd 2000 用例）。
  - 就绪/等待者用 C6Co 内嵌的 `snext`/链表，不额外分配。
- epoll 不可用（非 Linux/无 epoll_create1）：回退 `poll(2)` 动态数组，同规格
  （tcc libtcc1.c:3158-3183 的做法），同样无 64 窗口。
- 错误槽、unwind、destroy：按 tcc 口径，destroy 先递归 abort child，再在恢复
  点跑 defer/errdefer/托管释放；单线程下错误槽必须 park/restore。

## 5. 无固定上限清单（实现时逐条删除）

| 现状 | 位置 | 处理 |
|---|---|---|
| `struct c6c_pollfd pf[64]` / `np>=64` | rt.c6:781-795 | 动态数组 + epoll，fd 数无上限 |
| `C6_CO_ALL` 固定任务表 / `C6_CO_MAX` | rt.c6 协程段 | 双向链表 + freelist |
| 每任务 1 MiB mmap 栈 + clone | rt.c6:642/894/995 | 删除；帧按函数 fsz 一次分配 |
| `TASK_MG_CAP 4` 托管形参 | parse.c6:3124 附近 | 任务结构动态 `m0..m{N-1}`，见 2.1 |
| `X64_MAXLBL 16384` | x64.c6:74 | 不是 async 专用上限；恢复站点号用现有 label id（u32），不另设 async 上限 |
| 参数个数 `TY_PARAM_MAX` | 语言本身 | 与 async 无关，保持不变 |
| `C6C_TH_MAX 128` | rt.c6 线程子系统 | `spawn/thread` 的线程上限，不是 async；保留并文档说明 |
| `__c6_co_run` 的 `g++ < 1000000` 守卫 | rt.c6:1102 | pump 改为按事件/任务状态退出，不靠固定轮数 |

## 6. 代码改动面

- `c6c/src/parse.c6`
  - async 函数定义：任务结构 v2；拆 wrapper/body；body 参数/保留槽；gate、
    await、c6_io 的挂起/恢复形状；正常 return 的 async 尾声标志；禁止
    async 函数取地址/VLA/变参（首版）。
  - 调用点：wrapper 调用 + run 标志；删除 env/thunk 手工搭建。
  - `pa_async_proto_fix` 同步任务结构字段表。
  - `TASK_MG_CAP` 删除，prefix retain 循环按 nmgd。
- `c6c/src/x64.c6`：async body 序言/尾声（3 处：`x64_func_begin`、
  `IR_RET`、形参落槽/变参区）、`Ldispatch` 元数据、保留槽访问；普通函数路径
  不得改变。
- `c6c/src/ir.c6`：若需要，补 async body 元数据（标志/保留槽/分发标签）；
  `IR_JMP/LABEL` 已有，不改语义。
- `c6c/src/c99.c6`、`llvm.c6`：首版对 async **显式报错**（“async 帧在任务里，
  该后端未实现；请用 native x64 后端”），避免静默错编；后续再移植。
- `c6c/lib/rt.c6`：新增 §3 ABI + §4 调度器；删除旧协程线程路径（保留
  `spawn/thread` 子系统）；`task_method`/GC 入口按新 C6Co 适配。
- 测试：新增 `tests/async_state.c6`（线程数=1、>64 fd、300 任务、无固定池），
  现有 `async/async_frame/async_highfd/gc_async/tuple_async/task_method` 必须绿。
- 文档：本文件 + `docs/async-comparison.md` 的机制描述同步；bench 文档最终写
  「修复后 c6c」一列。

## 7. 实施分期

| 阶段 | 内容 | 验收 |
|---|---|---|
| P1 runtime | rt.c6 新 ABI + 单线程 epoll pump + 动态结构 + freelist；旧协程路径保留 | 手写 body 的 /tmp 测试：suspend/resume、gate、await、300 任务、>64 fd、Threads=1 |
| P2 codegen | parse/x64 wrapper+body、帧搬任务、await/gate 恢复、调用点 | `c6c` 自举可构建；`tests/async.c6`/`async_frame` 首个用例过 |
| P3 语义补齐 | 错误槽、defer/unwind、destroy、GC、task_method、同 fd 多等待 | 全部 async 测试绿 |
| P4 无上限 | 删 TASK_MG_CAP、动态任务结构、1000 fd/任务压测 | `tests/async_highfd` + 新 async_state 绿 |
| P5 后端 | c99/llvm 显式报错或移植；regression/selfhost | `ctest -L regression-c6c`、`selfhost` 绿 |
| P6 性能 | ready 队列、少 syscall、bench 服务端热路径；跑 run.sh | 达到 §0 的 Rust tokio 门槛 |

## 8. tcc 参考实现已核实的事实（可直接照搬）

- 任务头 88B（state/kind/wait_fd/wait_ev/wait_rev/err_*/desc/frame/parent/child/
  err_msg/snext/busy/waiting），句柄=head；c6c 用 C6Co 私有句柄 + task->__co 即可，
  不必照抄头布局。
- 描述符 32B `{size,align,entry,release,frame_size}`；c6c 用 wrapper 传
  tsize/fsz/val_off，省掉数据描述符与重定位。
- body 序言 `push rbp; mov rsi,rbp`（frame 是**第二个**参数），不 sub rsp；
  尾声 `pop rbp; ret`；入口 `if (state) restore+dispatch`，分发在 body 末尾 compare 链。
- `set_io` → `suspend(task,IO,state)` → return 1；恢复后 `rev(task)` 取值；
  `await(child,parent)` 完成返回 0（不挂起），否则 `suspend(task,CHILD,state)`。
- pump：`step` 沿 child 下钻、epoll ONESHOT、动态 `reg/slot/evbuf`、同 fd 唤醒全部；
  无固定窗口。
- 实测：`./tcc/c6 -B tcc -run` 的嵌套 await/已就绪 fd/跨 await 局部量通过；
  `objdump` 见 `push %rbp; mov %rsi,%rbp`、desc `{size=0x68, frame_size=0x40}`。

## 9. 风险

1. **wrapper 合成**是最大改动：parser 要在 body 之后生成第二个 IrFn，且要进
   发射列表/可达集；`def_fn_add` 两遍发射要保证 body 不被 DCE。
2. **任务结构 v2 与跨 TU 声明**（`pa_async_proto_fix`）双写偏移，必须同步；
   runtime 固定常量（KIND/STATE/NMGD/CO/MGD_BASE）与 `val_off` 传递。
3. 错误槽/回卷/defer 在单线程下语义最易错；`task_method.c6` 的
   `t=f(); t->start()` 时序必须保持。
4. c6c bump allocator：任务/数组必须 freelist/realloc，不能每请求 malloc 泄漏。
5. 性能：tcc 的 pump 是「每轮 step 所有根」，64/1000 连接会 O(n²)；P6 必须
   改成 ready 队列 + 只 step 就绪者，否则达不到 tokio 门槛。
6. selfhost：rt.c6 进自举产物，任何未定义行为/地址相关值会让 fixpoint 偶发红。
7. 变参/VLA/async 函数指针首版拒绝；文档要写清楚，避免用户撞到。

## 10. 实施结果与 v1 限制（代码已落地）

### 10.1 与设计稿的差异（实现时发现，已按此为准）

- 恢复分发里 `__c6_co_restore(task)` 的“取 task”必须发在 `Ldispatch` 标签
  **之后**：序言的 `jne` 直接跳过分发块之前的指令，先取 task 会把槽里的旧值
  传给 restore（首版踩过，已修）。
- x86 条件码直接用原始 `0x5`（jne）；IR 层的 `IRCC_NE` 编出来是 `jf 81`
  （jno），等于无条件跳转（首版踩过，已修）。
- 任务体序言固定预留 4 槽：`0=task / 1=frame / 2=resume / 3=进入体时的 rsp`；
  用户局部量从槽 4 开始。尾声 `mov rsp,[rbp-64]; pop rbp; ret`，callee-saved
  的恢复仍在它之前（有内联汇编时）。
- 站点表在编译期按需 `realloc`（不是固定数组）；恢复分发是逐站点
  `cmp resume, site / je site` 的比较链，没有站点数上限。
- 任务结构 `val` 偏移：具体类型静态给出；通用 `task` 句柄按
  `32 + 8*(long*)(task+16)` 运行时算（`nmgd` 在 `task+16`）。
- 运行时 `__c6_co_finish(task, kind)` 把任何非 0 kind 映射成对外 `ERR(1)`；
  对外 `kind()` 仍只有 `0=DONE / 1=ERR`。

### 10.2 已验证的运行时性质

- 1000 个任务同时挂起时 `/proc/self/status` 的 `Threads=1`（不 clone 线程）。
- 200 个任务挂同一个 fd：一次事件全部唤醒；200 个不同 fd 同时挂起全部等到。
- fd 号 2000 可挂起（无 `FD_SETSIZE`/1024 窗口）；无 epoll 时 poll(2) 回退
  用动态数组。
- 任务表双向链表 + freelist 复用；2000 次建/销不增长；`destroy` 挂起任务
  会回卷并跑 defer/清理；`__c6_co_run()` 返回失败任务数。
- 竞态：`send/recv` 的 weak 包装原用 4 参 `c6c_sys4` 发 6 参
  sendto/recvfrom，内核读到的 addr/len 是寄存器垃圾（HTTP 压测暴露
  `EFAULT`）；已改成 `c6c_sys6(..., 0, 0)`。

### 10.3 v1 明确限制（编译器报错，不静默错编）

1. `await` 只接受“一次 async 调用”或 `await c6_io(fd, ev)`；`await t`
   （t 是已创建的任务句柄）暂不支持，用 `t->wait()` 后读 `t->val`。
2. async 函数不能取地址/当函数指针传递；不能是变参函数；body 内不能用
   VLA、`alloca`、`__attribute__((cleanup))`。
3. async 只在 native x64 后端实现；`--emit-llvm` 遇到 async body 直接报错退出
   （rc=1），不会输出半截 LLVM。
   > **2026-12-15 复核更正（`--emit-c` 那半句已过时）**：本节原写「`--emit-c` /
   > `--emit-llvm` 遇到 async body 直接报错退出（rc=1）」。实测旧 C99 后端
   > （`c6c/src/c99.c6`）对 **`tests/async.c6`**（仓库根的语料，不在 `c6c/tests/` 下）
   > **不报错**：`c6c --emit-c` **rc=0**，产物含 **43 处** `s___c6_co_new2` /
   > `s___c6_co_await2` 与任务体，宿主 `cc -w -O1` 编过、跑 **rc=0**；同输入 native 亦
   > rc=0。也就是说「async 在文本后端一律 rc=1」是状态机改造期的旧口径，今天只对
   > `--emit-llvm` 成立。这条与阶段 F 有关：AST 新后端对同一文件是 **rc=1**
   > （`c6c99: error: 发射失败：有 50 处未支持构造`，含 `em_todo("AE_AWAIT")`、
   > `em_todo("async function")`），**旧后端反而能出可跑的产物**，所以 async 属新后端
   > 真缺口（批次 6），不许按「旧后端也不行」登记进 `c6c/tests/c99-out-of-scope.txt`。
   > 契约见 `docs/design/c99-runtime-contract.md` A 节。
4. 跨 TU 的 async 原型必须可见（`pa_async_proto_fix` 会重建同一张任务字段
   表）；没有原型的老式隐式声明不在支持范围。
5. 旧的每任务一线程协程 ABI（`__c6_co_new/launch/publish`）已不被代码生成
   引用；运行时保留它是迁移期的兼容层，后续删除时不影响源码语义。
