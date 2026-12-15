# C99 运行时契约（新后端开工前冻结）

> 目的：批次 5（GC）与批次 6（async / spawn / thread）要在 `std/analysis/emitc.c6`
> 里落地，前提是**新后端发的 C 文本必须和调用方/运行时的约定逐字对上**。
> 这份文档把那份约定抄成可核对的表格，每条带 `文件:行` 依据 + 探针实测输出。
>
> 只读梳理，未改任何代码。范围 = 旧 C99 后端（`c6c/src/c99.c6` + `c6c/lib/rt.c6`）、
> tcc 形态（`tcc/c99-gen.c` + `tcc/c99-rt.inc` + `tcc/tccpp.c`）、新 C99 后端
> （`std/analysis/emitc.c6`）三方对照。
>
> 关键前提（先说结论）：**这三套 C99 路的运行时契约互不相同**。新后端要复刻的是
> **旧后端那份**（因为门禁是三向差分 native vs c6c-C99 vs 新后端），
> tcc 那份只作为"第三种可能形态"记录在案，不作为复刻目标。

---

## 契约表（协程 / GC / 线程与原子）

### A. 协程与任务帧

任务体（body）与包装器（wrapper）是编译器生成的两个函数，运行时提供调度器。
签名和时序**全部由编译器写死**，运行时靠偏移硬读任务结构，所以是双向 ABI。

| # | 项 | 契约 | 依据 |
|---|---|---|---|
| 1 | body 签名 | `long body(void *task, void *frame, long resume)` —— 三个 u64，`nparams` 在 IR 里是 0 | `c6c/src/c99.c6:384-386`（`C99_FNNP = f->is_async_body ? 3 : f->nparams`）、`c6c/lib/rt.c6:1045`（`long __c6_body_f(void *task, void *frame, long resume)`） |
| 2 | body 发射形态 | C 侧一律 `uint64_t s_<name>_body(uint64_t p0, uint64_t p1, uint64_t p2, ...)` | 实测：`p1/old.c:37611` / `:37713` |
| 3 | body 序言 | `rbp = (unsigned char*)(uintptr_t)p1;` 然后把 task/frame/resume 落到槽 0/1/2，`if (p2) goto L<async_dispatch>;` | `c99.c6:411-417`；实测 `p1/old.c:37613-37617` |
| 4 | 帧不用栈 | body 的帧住在任务块里（`FR[]` 是普通函数的），**不能 memset**（恢复调用带着上次的帧回来） | `c99.c6:407-410` 注释；实测 body 里确实无 `FR[`、无 `memset` |
| 5 | 槽寻址 | 普通函数 `R(i) = *(uint64_t*)(rbp - 16*i - 16)`；形参落槽 `rbp - 16*(slot+1)` | `c99.c6:957`（`#define R(i)`）、`:449-451`；实测 `p1/old.c:52` |
| 6 | 帧大小公式 | `fsz = 16u * (FN.nvreg + 8u + 2u)`（+变参区是普通函数另算） | C99 路 `parse_toplevel.c6:588`；native `:627`；wasm `wasm.c6:1788` |
| 7 | 普通函数帧 | `frame = 16*(nvreg+8+2) + (is_variadic ? X64_VA_BYTES : 0)`，16 对齐，发 `unsigned char FR[frame+64]`、`rbp = FR + frame`、`memset(FR,0,sizeof FR)` | `c99.c6:439-446` |
| 8 | `tsize` | `ty_size(task_ty) ?: 8`，再由运行时夹到 `>= 32` | `parse_toplevel.c6:377`；`rt.c6:1944-1945`（`if (tsize < 32) tsize = 32;`） |
| 9 | `val_off` | `task_off("val", 3)` = `align8(32 + 8*nmgd)`，即托管实参数组之后 | `parse_const.c6:131-147`、`:173-227`（task_struct_build） |
| 10 | 任务块布局 | 一次 malloc：`[C6Co][pad16][task][pad16][frame]`；`frame 顶 = align16(task+tsize) + fsz`，body 的 rbp 指帧顶 | `rt.c6:1046-1049` 注释 + `:1935/1958-1962` 实现 |
| 11 | 任务结构 ABI | `{kind@0, state@8, nmgd@16, __co@24, m0..m{N-1}@32, val@val_off}`；偏移是**运行期写死**的，val 偏移每函数不同由 `new2` 传入 | `rt.c6:829-846`（契约注释 + `C6_CO2_*` 宏） |
| 12 | 句柄校验 | `C6Co->v2 == C6_CO2_MAGIC = 0x4336434f32534d31`，不等就不是 v2 任务 | `rt.c6:834`；用法 `:1978`、`:1993` |
| 13 | 挂起 = return | 挂起时 body **直接 return，不写 state**；state/wait_kind 由 `__c6_co_suspend`/`gate2`/`io_wait` 写 | `parse_const.c6:338-345` 注释；实测 `old.c:37631-37632`（`L2:; return R(0);`） |
| 14 | 恢复分发 | 体尾 `L<dispatch>: restore(task)` → 逐站点 `if (resume == N) goto L<N>` → 全不匹配 `finish(task, 4)`（K_ABORT） | `parse_const.c6:480-530`（含"标签必须在取 task 的 op 之前"）；实测 `old.c:37666-37677` |
| 15 | 站点号 | 每个挂起点一个 IR 标签号；**起点闸门也是站点**（`gate2(task, 1)` 的 1 就是站点号） | `parse_const.c6:370-402`（async_gate）；实测 `old.c:37629` |
| 16 | wrapper 签名 | 原签名 + 末尾隐藏 `long run`；C 侧 `uint64_t s_<name>(uint64_t p0, ..., ...)` | `parse_toplevel.c6:108-202`；实测 `old.c:37683`（`s_add(p0,p1,p2,...)`，p2 是 run） |
| 17 | 实参块 env | `env = malloc(8 * n)`，逐形参 8 字节存；body 用 `__c6_co_arg2(task)` 取 env 基址再按 `+8*i` 读 | `parse_toplevel.c6:108-202`；实测 `old.c:37691-37700`（malloc(16) + 两槽）、body `:37620`（`co_arg2` → `+8`） |
| 18 | new2 六参 | `h = __c6_co_new2(body, tsize, fsz, env, run, val_off)`（IR `narg=6`）→ `t = __c6_co_launch2(h)` → 返回 t | `parse_toplevel.c6:111-112`（注释）/ `:180-192`（`x64_sym("__c6_co_new2")` 发射）；实测 `old.c:37707`（`s_add`）/ `:37839`（`s_session`） |
| 19 | run 语义 | `co f()` → `run=1`（`nogate=1 detached=1`，跑完调度器回收）；`t=f()` / `await` → `run=0`（停起点闸门） | `rt.c6:1971-1973`（`c->nogate = run ? 1 : 0;` 同 detached） |
| 20 | body 符号 | `<name>$body`，`static`；C99 路把 `$` 变 `_` → `s_<name>_body` | `parse_toplevel.c6:358`；实测 `old.c:37611` |
| 21 | 发射顺序 | dispatch → body → wrapper（wrapper 的 tsize/fsz/val_off 要等 body 发完才知道） | `parse_toplevel.c6:580-591`；`wasm.c6:2329-2331` 同口径 |
| 22 | 保留槽 | `ASYNC_RSV_SLOTS = 4`（task/frame/resume + 1 备用） | `parse_const.c6:345` |
| 23 | 托管实参 | 在 **body 的 state-0** 逐个 retain（不在 wrapper）；`nmgd` 写进任务结构 `@16` | `parse_toplevel.c6:511`、`:544-552`（`task_off("nmgd",4)` store） |
| 24 | 体尾 seal | `task_seal` 写最终 kind/state；fallible 判据 = 当前 `err_flag` 是否 != 入口存的 `TASK_ERR_SLOT` | `parse_const.c6:287-336`；`parse_toplevel.c6:566-572` |
| 25 | 对外 kind | `DONE=0 / ERR=1 / RUNNING=2`；`STATE_NEW=0 / STATE_DONE=-1`；内部 `K_IO=1 / K_CHILD=2 / K_GATE=3 / K_ABORT=4` 走 `C6Co->wait_kind`，不外泄 | `rt.c6:740-748`、`:841-846` |
| 26 | 回卷标志 | `extern long __c6_co_unwind_flag`（进程级，不是每线程）；C99 prologue 显式发这条 extern | `rt.c6:891`；`c99.c6:885-918`（原型表）；实测 `old.c:22` |
| 27 | 每线程调度器 | `C6Co2Tls`（cur/run/free/tasks/epfd/…），`c6c_co2_tls()` 用 `%fs` 基址减 `C6C_TLS_STEP` 拿；wasm 下退化成静态块 | `rt.c6:860-888`、`:893-910` |

> 任务描述说"协程 14 个函数"。**实际冻结下来的是 13 个 `__c6_co_*` 对外入口**
> （new2 / launch2 / gate2 / suspend / restore / set_io / io_wait / rev / await2 /
> finish / arg2 / run / wait），加 `destroy`/`start`/`kind`/`state`/`detach`/`ownval`/
> `entry` 后 rt.c6 里共 21 个 `__c6_co_*` 符号（见下节三列表）。
> 13 这个数字的来源是 `c99.c6:218-224` 的 `c99_predecl_fn` 表：
> `s_malloc` + 13 个 co 符号 = 14 项，**"14 个函数"其实是含 malloc 的 14 条前置声明**。

### B. GC 描述符与插桩

| # | 项 | 契约 | 依据 |
|---|---|---|---|
| 1 | 描述符 | `C6GcDesc { void (*drop)(void*); const long *foff; long nfoff; }` = **24 字节 / 3 槽** | `rt.c6:506-510` |
| 2 | 对象头 | `C6GcHdr { long rc; long sz; const C6GcDesc *desc; long esz; long nel; }` = **40 字节**；负载指针 = `__c6_gc_new` 返回值（= hdr+40） | `rt.c6:512-518`；`c6c_gc_new` 用法 `:594-609` |
| 3 | 分配入口 | `void *__c6_gc_new(long sz, const C6GcDesc *desc)`（**2 参**）；`void *__c6_gc_new_arr(long n, long esz, const C6GcDesc *desc)`（**3 参**） | `rt.c6:594`、`:600`；实测调用 `p2/old.c:37637`（`gc_new(sz, desc)`）、`:37648` |
| 4 | 描述符生成 | `mgd_desc(ty)`：先 `mgd_offsets` 收集 `@T` 字段偏移 → `data_alloc(nf*8, 8)` 放偏移表 → `data_alloc(24, 8)` 放描述符 → `data_u64(+0 drop)` 由重定位填、`data_u64(+8 foff)`、`data_u64(+16 nf)` | `parse_gc.c6:371-419` |
| 5 | 符号名 | `__c6_fo_<ty>`（u64 偏移表）+ `__c6_desc_<ty>`（24B 描述符）；`drop` 槽是**函数指针重定位** | `parse_gc.c6:362-419`；实测 `p2/old.c:38567`（`c6_st8(D+153896, &s_Node_drop)`）、`:38568`（`c6_st8(D+153904, D+153888)`）、`D[153912]=1` |
| 6 | 嵌套展开 | 按值嵌套的结构体**递归展开**成绝对偏移进 `foff` 表（不生成子描述符） | `parse_gc.c6:335-359`（`mgd_offsets` 递归 `ty_member`） |
| 7 | 字段 kind | 内部编码：`0=引用`、`1=引用数组`（8 字节步进 cnt 个，cnt=min(n,255)）、`2=弱`、`3=按值嵌套`、`4=own` | `parse_tmpl.c6:502-527`；对外映射 `parse_gc.c6:87-105`（`mgdst_kind`） |
| 8 | `@weak` | **不进 foff 表**；槽用 `__c6_gc_weak(&slot, p)` 登记，全局表 `C6_WEAK_MAX = 4096`，对象释放时把登记槽清零 | `parse_tmpl.c6:502-527`；`rt.c6:536`（`__c6_gc_weak`） |
| 9 | `@own` | 进 foff 表但**不参与引用环检测**（环检测靠 drop 自己处理） | `parse_tmpl.c6:502-527`；`parse_gc.c6:4-16`（MGDST 表） |
| 10 | 计数原子性 | `retain/release` 走 `__c6_atomic_inc/dec`（`lock xadd`），返回**加/减之后**的值 | `rt.c6:611-708`；`asmblob.c6:96-111` |
| 11 | rc→0 | 不是立即递归释放：入队 + `__c6_gc_drain_budget` 排空，**释放链长度与栈深无关** | `rt.c6:682-708`、`:725` |
| 12 | 插桩点清单 | 见下表；核心是"赋值即 retain/release"，且**临时引用有 flush 队列**保证语句末清零 | `parse_expr.c6:2320-2428`（语义注释 + `mgd_call1/retain/release/tmp_add/has/take/flush/weak`） |
| 13 | `new` | 类型上有 `@` 才发 `__c6_gc_new(sz, &__c6_desc_T)` / `__c6_gc_new_arr(n, esz, desc)`，随后 `mgd_tmp_add` 登记为临时引用 | `parse_types.c6:1490-1546`、`:1367` |
| 14 | 托管局部赋值 | 旧值 release、新值 retain；`@weak` 走 take、`@own` 走 take-or-retain | `parse_arith.c6:910-933` |
| 15 | 初始化 | 声明即 retain；defer 压栈时也要 retain | `parse_init.c6:1972-2005`、`:2172`、`:2183` |
| 16 | 临时队列 | 每条语句结束 `mgd_tmp_flush`；函数返回 / 作用域末同理 | `parse_gen.c6:38`、`:1653`、`:578-584` |
| 17 | 成员读 | 读托管成员隐式 retain（借出引用） | `parse_postfix.c6:1366-1367` |
| 18 | 用户 drop | 用户写 `void drop(struct T *self)` 即被 `mgd_desc` 填进描述符 `[0]` | 实测 `p2/old.c:38567`；语法见 `tests/gc_drop.c6` |
| 19 | 自省 API | `__c6_gc_live()` / `__c6_gc_refcount(p)` / `__c6_gc_shutdown()` | `rt.c6:709/714/721` |

`@managed`（整类型托管）/ `@T`（单字段）/ `@weak` / `@own` 的差异最终都落在
**foff 表进不进、kind 编几号、赋值走 retain 还是 take** 这三处，没有第四种分支。

### C. 线程与原子跳板（c99_blobs）

`c6c/src/c99.c6:824-883`：把 `src/asmblob.c6` 的同一份 GAS 文本塞进文件作用域
`__asm__("...")`，符号加 `s_` 前缀、文本里所有 `__c6_` 跟着改成 `s___c6_`
（于是 `call __c6_co_entry` 指向本文件的 `s___c6_co_entry`）；
逐 TU 输出（`C6C_OBJ_OUT`）时把 `.globl` 改写成 `.weak` 免重复定义；
`c99_wasm_mode()` 下**一个都不发**，只发 13 个 `uint64_t s_<name>(uint64_t, ...) { return 0; }` 桩子（`:830-838`）。

> **跳板数量：实测 13 个，不是任务描述里的 16 个。**
> 依据：`ASMBLOBS[]` 表 `c6c/src/asmblob.c6:192-240` 共 13 条；
> 探针产物里 `grep -c '__asm__(' = 13`（见实测 (a)）。

| 名字 | 签名 / 语义 | blob 依据 | 新后端替代方案 |
|---|---|---|---|
| `__c6_th_spawn` | `long (unsigned long flags, void *sp, void *slot)`：`clone(56)`，`rdx/r10/r8` 清零；父返 tid，子在**新栈**上 `call __c6_th_entry(slot)` 后 `hlt`；槽位号走 r9 寄存器不经全局（无握手） | `asmblob.c6:30-51`（含反汇编）/ 表 `:193` | 可保留 `__asm__`（实测严格 `gcc -pedantic -Werror` 不报），或改 pthread；跨 arch 必须 `#if defined(__x86_64__)` 包起来 |
| `__c6_swapstack` | `void (void **save_sp, void *new_sp)`：push/pop 6 个 callee-saved（rbp/rbx/r12-r15）后换 rsp，单向跳不返回值 | `:53-65` / 表 `:198` | **v2 无栈调度器根本不用它**（全仓库仅 asmblob.c6 自己提到，见实测 (c)）→ 新后端不该复刻 |
| `__c6_co_spawn` | 同 th_spawn，只是子线程进 `__c6_co_entry`；第 4 参 ctid 兼作 clone 的 ptid/ctid，配合 CHILD_SET/CLEARTID 回收退役栈 | `:67-79` / 表 `:209` | **已退役**（`rt.c6:1002` 明说老实现已删）→ 不复刻，只留链接期空桩 |
| `__c6_tsl` | `int (void *p)`：`xchg $1,(p)`，返回"之前是不是 0"（1 = 拿到锁） | `:81-91` / 表 `:204` | 内联 `__sync_bool_compare_and_swap` 或继续 `__asm__` |
| `__c6_unlock_` | `void (void *p)`：`movl $0,(p)`（x86 普通 store 即可） | `:86-94` / 表 `:207` | 同上 |
| `__c6_atomic_inc` | `long (void *p)`：`lock xadd`，返回**加之后**的值 | `:96-107` / 表 `:214` | 必须原子（`tests/gc_thread.c6` 跨线程），可用 C11 `atomic_fetch_add` 或 `__sync_add_and_fetch` |
| `__c6_atomic_dec` | 同上，imm=-1，返回**减之后**的值 | `:96-111` / 表 `:217` | 同上 |
| `__c6_xchg8` | `long (void *p, long v)`：1 字节原子交换，返回**旧值** | `:128-135` / 表 `:220` | 自旋锁必需；`__sync_lock_test_and_set` |
| `__c6_fsbase` | `long (void)`：`mov %fs:0,%rax` 读段基址（rdfsbase 要 FSGSBASE 位，普通指令读不到） | `:118-126` / 表 `:223` | 新后端可直接用 C 的 `__thread`，**不必复刻 fsbase**（旧后端是因为自己没有 TLS 模型） |
| `__c6_memcpy_rep` | `void *(dst, src, long n)`：`rep movsb`，返 dst。性能件：C 循环只有 0.083/0.62 GB/s，rep 在 ERMSB 上到 6.8 GB/s；阈值在 `c6c_mem_copy` | `:137-149` / 表 `:225` | 新后端发的是给宿主 cc 编的 C，直接用 libc `memcpy` 就有同等性能 → **不复刻** |
| `__c6_strlen_rep` | `long (const char *s)`：`repne scasb`，不越 NUL 所以无跨页读风险。strlen 占自举编译约 18% 时间 | `:151-164` / 表 `:228` | 同上，用 libc `strlen` |
| `__c6_memset_rep` | `void *(dst, int c, long n)`：`rep stosb`，填低 8 位，返 dst | `:166-176` / 表 `:232` | 同上，用 libc `memset` |
| `__c6_sigrestorer` | `void (void)`：`mov $15,%eax; syscall; int3`（rt_sigreturn）。x86-64 内核要求 `SA_RESTORER` 给出这段地址，否则 `rt_sigaction` 直接 `-EFAULT` | `:180-190` / 表 `:236` | 唯一**语义上不可替代**的一条（没有 libc 兜底）→ 保留 `__asm__` 或改 `sigaction` + libc |

线程侧的 C 层入口：`__c6_th_entry` / `__c6_thr_start` / `__c6_th_done` /
`__c6_th_value` / `__c6_th_join_all`（`rt.c6:2218+`，`spawn` 语法走这里；
`tests/thread.c6` = `spawn f(x); __c6_th_join_all();`，
`tests/thread_handle.c6` = `thread h = spawn f(); h->join()/done()/value()`）。
wasm 下 `__c6_th_spawn` 返回 **-1**（诚实失败，不造假 tid，否则 join 永挂），
`__c6_sigrestorer` 发空函数（见 `c6c/lib/rt_wasm.c6:123-141`）。

### D. 对照：tcc 形态是**另一套 ABI**（不是复刻目标，但门禁 daily 在跑它）

| 项 | 旧后端（要复刻） | tcc 形态（另一套） |
|---|---|---|
| 协程 ABI | v2 无栈状态机 | v1（每任务一条栈 + 复制帧的旧口径） |
| body 签名 | `long (void *task, void *frame, long resume)` | `int (*entry)(void *task, void *frame)`（**2 参，无 resume**，`C99CoDesc.entry`） |
| 建任务 | `__c6_co_new2(body, tsize, fsz, env, run, val_off)` **六参** | `__c6_co_new(const C99CoDesc *d)` **一参**，全部信息在描述符里 |
| 描述符 | 无协程描述符 | `C99CoDesc { unsigned size; unsigned align; int (*entry)(void*,void*); void (*release)(void*); unsigned frame_size; }` = 32B（`tcc/c99-rt.inc:512-519`） |
| 块布局 | `[C6Co][pad16][task][pad16][frame]`，句柄是 C6Co*，task 从 `+co_sz` 起 | `[task][pad16][frame]`，**句柄就是 task 指针本身**（`tcc/c99-rt.inc:587-613`） |
| 任务头 | `{kind,state,nmgd,__co,m[],val}`（8 字节字段） | `C99CoTask { int state,kind,wait_fd,wait_ev,wait_rev,err_flag,err_id,pad0; void *desc,*frame,*parent,*child; const char *err_msg; void *snext; int busy,waiting; }` = **88 字节，全是 int**（`:501-510`） |
| 对外 kind | `DONE=0 ERR=1 RUNNING=2`（+内部 K_IO=1/CHILD=2/GATE=3/ABORT=4） | `C6_CO_KIND_DONE=0 IO=1 CHILD=2 ERR=3 SKIP=4 ABORT=5`（`:492-497`）——**同一数字两套含义**，ERR 一个是 1 一个是 3 |
| 挂起 | body 直接 return + `__c6_co_suspend/gate2/io_wait(task, site, ...)` | `__c6_co_suspend(self, kind, state)` 三参（实测 `p1/tcc.c:217`） |
| 恢复 | `__c6_co_restore(task)` 返回值丢弃，body 尾按 resume 分发 | `__c6_co_restore(task)`，**无站点号**，靠 `__c6_co_state(task)` 判断（实测 `p1/tcc.c:107-113`） |
| GC 头 | `C6GcHdr {rc,sz,desc,esz,nel}` 40B | `C99GcHdr {rc, meta, desc, u.weak/next}` 32B |
| GC 描述符 | `C6GcDesc {drop, foff, nfoff}` 24B | `struct __c6_gc_desc {unsigned size, align, nfields, flags; void *drop; struct C99GcField *fields;}`，字段 `{off,kind,count,stride,sub}`（`c99-rt.inc:1299-1320`） |
| 分配 | `__c6_gc_new(sz, desc)` 2 参 | `__c6_gc_new(size, count, desc, flags)` **4 参**（实测 `p2/tcc.c:178`），flags ∈ `C6_GC_FRESH=1 ATOMIC=2 WEAK=4 OWN=8 INIT=16`（`tcc/tccpp.c:tcc_predefs`） |
| 插桩 | retain/release（值语义，1 参） | **槽语义**：`__c6_gc_store(slot, nv, mode)` / `__c6_gc_release(slot, mode)` / `__c6_gc_move` / `__c6_gc_incref` / `__c6_gc_root`（实测 `p2/tcc.c:179/199/229`） |
| 线程 | `clone` 跳板 `__c6_th_spawn`（无 libc） | `pthread_create`（实测 `nm -u` 有 `pthread_create@GLIBC_2.34` 等 8 个 `pthread_*`，产物里 `__asm__` 计数 = **1**，只是 `printf` 的别名） |
| 编译期 | 无需特殊 flags（线程/原子都在自己代码里） | 必须 `-pthread`（`tests/run-tests.sh:135-176`） |

---

## 新后端 helper 缺口三列表

新后端 = `std/analysis/emitc.c6`。runtime 只有三组：**slice / err / fstr**，
对应 `emitc_runtime_flags` 的位 `1 / 2 / 4`（`emitc.c6:8363-8376`）。
模式枚举 `EMIT_RT_AUTO=0 SHARED=1 INLINE=2 NONE=3`（`:172-175`），
落盘 `c6rt.h` / `c6rt.c` 由 `em_rt_header`（`:6793`）/ `em_rt_source`（`:6835`）。

**实测 shared 模式跑出来的 helper 全集 = 20 个**（`c6rt.h` 声明计数，见实测 (d)）：

| 组 | 新后端现有 helper |
|---|---|
| slice | `c6_slice_at`、`c6_slice_span`（+ 内部 `c6_slice_fail`） |
| err | `c6_err_set`、`c6_err_iserr`、`c6_err_clear`、`c6_err_take`、`c6_err_peek`、`c6_catch_fallthrough`（+ `__thread` 的 `c6_err_flag/id/msg/buf[256]`） |
| fstr | `c6_fmt_begin`、`c6_fmt_bool`、`c6_fmt_char`、`c6_fmt_dbl`、`c6_fmt_end`、`c6_fmt_end_dup`、`c6_fmt_int`、`c6_fmt_ptr`、`c6_fmt_slice`、`c6_fmt_str`、`c6_fmt_text`、`c6_fmt_uint` |

### 三列表（旧有 / 新有 / 缺）

| 契约域 | 旧后端有（53 个 `__c6_*` 符号） | 新后端有 | 缺 |
|---|---|---|---|
| 协程 | 21 个：`co_new2 launch2 gate2 suspend restore set_io io_wait rev await2 finish arg2 run wait destroy start kind state detach ownval entry` + `co_unwind_flag`（数据） | **0** | **全部 21 个 + 帧/尺寸公式 + dispatch/gate/suspend 插桩**（emitc 现在只 `em_todo("AE_AWAIT")` `:4600`、`"async function"` `:5135/:7824`） |
| GC | 10 个：`gc_new gc_new_arr gc_retain gc_release gc_weak gc_live gc_refcount gc_shutdown gc_drain_budget` + 描述符生成（`__c6_desc_<ty>`/`__c6_fo_<ty>`） | **0** | **全部 9 个函数 + `mgd_desc` 等价物（24B 描述符 + foff 表 + drop 重定位）+ 8 处插桩点** |
| 线程 | `th_spawn th_entry thr_start th_done th_value th_join_all` | **0** | **全部 6 个 + `spawn`/`thread` 语法**（emitc `em_todo("AS_SPAWN")` `:6453`、`"AS_THREAD"` `:6463`、`"thread-local"` `:5030`、`"AS_CO"` `:6448`、`"AS_TASK"` `:6458`、`"AS_ASM"` `:6471`） |
| 原子 | `atomic_inc atomic_dec at_cas at_rmw at_xchg xchg8 tsl unlock_` | **0** | 全部（`atomic.*` 包与 `@atomic` 一起是批次 6 的账） |
| 汇编跳板 | 13 个 `__asm__` blob | **0** | 见 C 节"替代方案"列：新后端只需要 `sigrestorer`（若沿用 rt 的 sigaction 路径），其余都能用宿主 cc / libc / `__thread` 顶掉 |
| 字符串/内存 | `str_len memcpy_rep memset_rep strlen_rep fmt_bin` | `c6_fmt_*` 12 个（格式化）+ slice | 底层 `memcpy/memset/strlen` 新后端**发原生 C 调 libc**，不算缺 |
| 错误槽 | `__c6_set_err` 等（rt 内部） | `c6_err_*` 6 个 | 无（这是新后端唯一已经对齐的部分） |

计数结论：**旧后端 53 个运行时符号，新后端 0 个重叠；新后端自己有 20 个 helper，旧后端全都不需要。**
两边是两套命名（`__c6_*` vs `c6_*`），连"错误槽"这种已经实现的域也不同名——
所以"三向差分"门禁比的必须是**行为**（stdout + 退出码），不是符号。

---

## 最小新增集建议

原则：**能不发汇编就不发**（新后端产物交给宿主 cc 编，libc/`__thread`/`atomic` 都可用），
只在 `__c6_*` 名字和布局上对齐，这样同一份 rt 的 shared 模式可以直接链。

### 1. shared / inline 两模式都要发

`emitc_runtime_flags` 现在只有 `1/2/4`。建议加：

```
BIT_GC  = 8    /* 触到 new/@T/drop 就要 gc 描述符 + 9 个入口 */
BIT_CO  = 16   /* 触到 async/await/co/spawn 就要协程 ABI */
```

发法沿用现有 `em_rt_pub` / `em_rt_int`（`emitc.c6:6494-6790`）：

- **inline**：整段 C 文本内联进产物 .c，且**必须带 `static`**（现有 fstr 就是这么处理的），
  否则逐文件模式会重复定义；
- **shared**：原型进 `c6rt.h`、定义进 `c6rt.c`，此时**不能 static**，且要考虑
  与旧后端 `--emit-c` 产物链在一起的符号冲突（旧后端把整套 rt 内联成 `s___c6_*`，
  前缀不同 → 天然不撞，但**布局必须一致**，否则同一个对象被两种 `release` 读）。

### 2. 必发清单（批次 6 的协程最小集）

| 层 | 要新增的东西 |
|---|---|
| 类型 | `C6GcDesc`(24B)、`C6GcHdr`(40B)、任务结构 `{kind,state,nmgd,__co,m[N],val}` —— **字段偏移一个都不能改**，用 `#define C6_CO2_*` 镜像 |
| 帧 | 复刻 `R(i)` 宏（`rbp - 16i - 16`）+ `fsz = 16*(nvreg+8+2)` 的记账（新后端按 AST 没有 IR，需要**另算一个等价 nvreg**，或直接放弃"帧槽表"改成真 C 局部变量——见风险 R6） |
| body | 序言三字 + `if (resume) goto dispatch`；每个 await 站点：`suspend/gate/io_wait(task, site)` → `return`；体尾 dispatch：`restore` → 逐站点比 resume → 兜底 `finish(task, 4)` |
| wrapper | env 块 + `new2(...)` 六参 + `launch2`；`run` 尾参语义（`co f()`→1，其余 0） |
| 入口 | 至少 13 个：`new2 launch2 gate2 suspend restore io_wait rev await2 finish arg2 run wait destroy`（+ `set_io/start/kind/state/detach/ownval/entry` 视语法支持范围） |

### 3. 必发清单（批次 5 的 GC 最小集）

| 层 | 要新增的东西 |
|---|---|
| 入口 | `__c6_gc_new`、`__c6_gc_new_arr`、`__c6_gc_retain`、`__c6_gc_release`、`__c6_gc_weak`、`__c6_gc_live`、`__c6_gc_refcount`、`__c6_gc_drain_budget`（+ `shutdown`） |
| 描述符 | 每个托管类型一份 `{drop, foff, nfoff}` + foff 表；名字建议直接沿用 `__c6_desc_<ty>` / `__c6_fo_<ty>`，便于三后端产物 diff |
| 插桩 | 8 个点（new / 声明初始化 / 成员赋值 / 成员读 / 作用域末 flush / defer / 返回 / 参数）—— 对应 `parse_*.c6` 那 8 处 |
| 原子 | `retain/release` 底层换成 `__atomic_add_fetch(&rc, 1, __ATOMIC_SEQ_CST)` 之类的宿主内建，**语义口径 = 返回加减之后的值**（否则 `rt.c6:611-708` 的判断全反） |

### 4. 明确**不该**复刻的

`__c6_swapstack`、`__c6_co_spawn`（v2 已不用/已退役）、
`memcpy_rep`/`memset_rep`/`strlen_rep`（宿主 cc 的 libc 更快，复刻反而慢）、
`__c6_fsbase`（新后端可以直接用 C 的 `__thread`）。
理由与依据见 C 节表格最后一列 + 实测 (c)。

---

## 实测佐证

探针目录 `$SCR = /media/winger/_dde_data/tmp-probe/contract-9001`（仓库外，
本 worktree 内不留 `.c6` 中间产物）。仓库根 = 本 worktree。

### (a) 协程探针：`async int add` + `async int session`（await）+ `spawn worker`

`$SCR/p1/co.c6`：

```c
async int add(int a, int b) { return a + b; }
async int session(int seed) { int keep = seed * 100; int x = 0; x = await add(keep, 7); return x; }
int worker(int n) { return n + 1; }
int main(void) {
    struct session_task *t = session(3);
    __c6_co_wait(t);
    int v = t->val;
    __c6_co_destroy(t);
    spawn worker(41);
    __c6_th_join_all();
    printf("v=%d\n", v);
    return 0;
}
```

两后端产出 + 编译 + 运行：

```
$ ./tcc/c6 -B tcc -o $SCR/p1/tcc.c $SCR/p1/co.c6          # 96961 B
$ ./c6c/build/c6c --emit-c -o $SCR/p1/old.c $SCR/p1/co.c6 # 1213337 B（644 符号）
$ gcc -std=c99 -w -pthread -o $SCR/p1/old.bin $SCR/p1/old.c && $SCR/p1/old.bin
v=307
run old rc=0
$ gcc -std=c99 -w -pthread -o $SCR/p1/tcc.bin $SCR/p1/tcc.c && $SCR/p1/tcc.bin
v=307
run tcc rc=0
```

旧后端布局证据（`$SCR/p1/old.c`）：

```
52:#define R(i) (*(uint64_t*)(rbp - 16 * (long)(i) - 16))
9-22:  13 条 co 原型 + extern uint64_t s___c6_co_unwind_flag;

37611:uint64_t s_add_body(uint64_t p0, uint64_t p1, uint64_t p2, ...)
37613:  unsigned char *rbp = (unsigned char*)(uintptr_t)p1;     // 帧 = 运行时给的，不用 FR
37614:  c6_st8(rbp + (int)-16, p0);                             // 槽0 = task
37615:  c6_st8(rbp + (int)-32, p1);                             // 槽1 = frame
37616:  c6_st8(rbp + (int)-48, p2);                             // 槽2 = resume
37617:  if (p2) goto L0;                                        // L0 = async_dispatch
37620:  R(7) = (...s___c6_co_arg2)(R(6));                  // 取 env 基址
37624:  R(11) = (...s___c6_co_arg2)(R(10)); R(14) = R(11)+8;   // 再取 env 基址，+8 = env[1]（= b）
37629:  R(18) = (...s___c6_co_gate2)(R(16), R(17));             // 站点号 1 = 起点闸门
37630:  if (R(18)) goto L2; else goto L3;
37631:L2:;
37632:  return R(0);                                            // 挂起 = 直接 return
37634:L1:;                                                      // ← 闸门恢复点
37666:L0:;                                                        // = async_dispatch
37669:  R(4) = (...s___c6_co_restore)(R(46));               // 恢复分发
37673:  R(50) = ((int64_t)R(48) == (int64_t)R(49)) ? 1 : 0;      // 比 resume == 1
37674:  if (R(50)) goto L1; else goto L6;
37677:  R(52) = (...s___c6_co_finish)(R(46), R(51));             // 兜底 kind 4 = K_ABORT

37703:  R(12) = (uint64_t)(uintptr_t)&s_add_body;
37704:  R(13) = (uint64_t)(uint64_t)40;       // tsize = 40  = kind/state/nmgd/__co + val(+pad)
37705:  R(14) = (uint64_t)(uint64_t)1008;     // fsz    = 1008 = 16*(53+8+2)
37706:  R(15) = (uint64_t)(uint64_t)32;       // val_off = 32 = align8(32 + 8*nmgd=0)
37707:  R(16) = (...s___c6_co_new2)(R(12), R(13), R(14), R(3), R(2), R(15));   // 六参
37708:  R(17) = (...s___c6_co_launch2)(R(16));
37683:uint64_t s_add(uint64_t p0, uint64_t p1, uint64_t p2, ...)   // p2 = 隐藏 run
37691:  R(4) = 16;  R(3) = (...s_malloc)(R(4));                   // env = malloc(8*2)
37700:  c6_st8((void*)R(10), R(8));                               // env[1] @ +8
```

`s_session` wrapper 同理（`old.c:37821` 起，`old.c:37835-37839`）：
`&s_session_body / tsize=40 / fsz=1376 / env / run / val_off=32`。
fsz 与公式对得上：`1376 = 16*(76+8+2)`、`1008 = 16*(53+8+2)`。

tcc 形态证据（`$SCR/p1/tcc.c`，**同一份源码，完全不同的 ABI**）：

```
71:union { unsigned char b[32]; long double _a; } __c6_desc_add =
     { {104,0,0,0, 8,0,0,0, 0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0, 64,0,0,0, 0,0,0,0} };
     /* C99CoDesc{ size=104, align=8, entry=<重定位>, release=<重定位>, frame_size=64 } */
72:union { ... } __c6_desc_session = { {96,0,0,0, 8,0,0,0, ... 80,0,0,0, ...} };
83-94:__c99_rt_linkage void __c6_co_destroy(); int __c6_co_wait(); void __c6_co_suspend();
      int __c6_co_await(); void *__c6_co_new(); void __c6_co_restore();   // 全是无原型声明
107:__c6_co_state((void *)*(void **)(__c99_frmp + (-8)))          // 靠 state 判断，不比 resume
113:__c6_co_restore((void *)*(void **)(__c99_frmp + (-8)));       // 单参
199:__c99_r[0].p = (void *)__c6_co_new((__c99_s1 *)((char *)&__c6_desc_add));   // 一参！
211:__c6_co_await(child, self);                                    // 两参
217:__c6_co_suspend(self, (int)2LL, (int)1LL);                      // kind=2(CHILD), state=1
2974:*(void **)((char *)&__c6_desc_add + 8) = __c99_pf((void (*)(void))__c6_body_add);
2976:*(void **)((char *)&__c6_desc_session + 8) = __c99_pf((void (*)(void))__c6_body_session);
```

即：**旧后端 tsize=40 / 六参 new2 / 站点号恢复** vs **tcc size=104 / 一参 co_new /
描述符带 entry+frame_size / 无站点号**。任务结构大小差 64 字节（tcc 的
`C99CoTask` 头是 88B，旧后端是 32B）。

### (b) GC 探针：`new` + `drop` + `@T` 字段 + `__c6_gc_live`

`$SCR/p2/gcdrop.c6`：`struct Tail { int w; }; struct Node { int v; @Tail t; };`
+ `void drop(struct Node *self) { drops++; self->t = NULL; }`
+ `@Node a = new Node; a->t = new Tail; a = NULL;`

```
$ ./tcc/c6 -B tcc -o $SCR/p2/tcc.c $SCR/p2/gcdrop.c6      # 90690 B
$ ./c6c/build/c6c --emit-c -o $SCR/p2/old.c $SCR/p2/gcdrop.c6   # 1205192 B（645 符号）
$ gcc ... && $SCR/p2/tcc.bin   →  rc=1 live=2 / live2=0 drops=1   (rc 0)
$ gcc ... && $SCR/p2/old.bin   →  rc=1 live=2 / live2=0 drops=1   (rc 0)
```

两后端**行为一致**（这是批次 5 的验收口径），描述符布局**完全不同**：

旧后端 `__c6_desc_Node` = 24B，落在数据段 `D+153896`，靠重定位填两个指针
（`$SCR/p2/old.c`）：

```
37635:  R(3) = (uint64_t)(uintptr_t)D + (uint64_t)(int64_t)153896;   // &__c6_desc_Node
37636:  R(1) = (uint64_t)(uint64_t)16;                                // sz = sizeof(Node)
37637:  R(4) = ((uint64_t(*)(uint64_t, ...))s___c6_gc_new)(R(1), R(3));   // 两参
38527:  D[153888] = 8;        // foff 表（D+153888，1 项）：@Tail t 在偏移 8
38528:  D[153912] = 1;        // nfoff = 1
38567:  c6_st8(D + 153896, (uint64_t)(uintptr_t)((char *)&s_Node_drop + 0));  // [0] drop
38568:  c6_st8(D + 153904, (uint64_t)(uintptr_t)(D + 153888));                // [8] foff
```

tcc `__c6_gc_desc_Node` = 32B，entry 与 fields 同样靠补丁：

```
73:union { ... } __c6_gc_db870033a_1 = { {16,0,0,0, 8,0,0,0, 1,0,0,0, 0,0,0,0, 0...,0...} };
    /* { size=16, align=8, nfields=1, flags=0, drop=<补丁>, fields=<补丁> } */
178:__c6_gc_new(16LL, 1LL, (__c99_s2 *)&__c6_gc_db870033a_1, 0LL);   // 四参
179:__c6_gc_store((void * *)(__c99_frm.f + 64 + (-32)), p, 17LL);     // 槽语义，17=FRESH|INIT
199:__c6_gc_release((void * *)(__c99_frm.f + 64 + (-32)), 0LL);
2801:  *(void **)((char *)&__c6_gc_db870033a_1 + 16) = __c99_pf((void (*)(void))Node_drop);
2803:  *(void **)((char *)&__c6_gc_db870033a_1 + 24) = (void *)((char *)__c99_d2 + 8);
```

即：**旧后端 retain/release 走"值"（`gc_retain(p)`/`gc_release(p)`，实测 2 处 retain、
9 处 release），tcc 走"槽 + 模式位"（`gc_store(slot, nv, mode)`）**。新后端要复刻前者。

### (c) 跳板计数与死活

```
$ grep -c '__asm__(' $SCR/p1/old.c        → 13
$ grep -o 'globl s___c6_[a-z0-9_]*' $SCR/p1/old.c   → 13 个，顺序为
  th_spawn swapstack tsl unlock_ co_spawn atomic_inc atomic_dec xchg8
  fsbase memcpy_rep strlen_rep memset_rep sigrestorer
$ grep -c '__asm__' $SCR/p1/tcc.c $SCR/p2/tcc.c     → 1 / 1（只是 printf 别名）
$ nm -u $SCR/p1/tcc.bin | grep -c pthread           → 8（pthread_create/join/key_create/...）
$ grep -rn "__c6_swapstack" --include=*.c6 --include=*.inc .   → 只有 asmblob.c6 自己
$ grep -rn "__c6_co_spawn"  ...                    → asmblob.c6 + rt.c6:1002 注释
$ grep -c "__c6_fsbase" c6c/lib/rt.c6             → 15 处引用（TLS 活口）
$ nm $SCR/p1/old.bin | grep -c " T s___c6_co"     → 20 个 co 符号被内联进产物
```

**关键结论：`__c6_swapstack` 与 `__c6_co_spawn` 是死代码**（全仓库除定义处无人引用，
v2 无栈调度器不需要换栈），新后端不必复刻。

### (d) 新后端 runtime helper 实测

```
$ cp tests/err.c6 tests/fstr.c6 tests/slice.c6 $SCR/p3/
$ ./c6c/build/c6c99 -I . --c99-runtime=shared -o $SCR/p3 $SCR/p3/{err,fstr,slice}.c6
$ grep -oE "^[a-z].*c6_[a-z_0-9]+\(" $SCR/p3/c6rt.h | sort -u | wc -l   → 20
```

（`c6_slice_fail` 只在实现里、不进 `c6rt.h`，所以声明数 20 < 实现数 21。）

两探针的新后端现状：

```
$ ./c6c/build/c6c99 -I . --c99-runtime=inline --single-c -o $SCR/p1/new.c $SCR/p1/co.c6
c6c99: error: 发射失败：有 4 处未支持构造          → AE_AWAIT / async function / AS_SPAWN / thread-local
$ ./c6c/build/c6c99 ... -o $SCR/p2/new.c $SCR/p2/gcdrop.c6
c6c99: error: 发射失败：有 2 处未支持构造          → @ 托管类型走 6005 的 "返回 0 交 em_todo"
```

`grep -c "__c6_co_|__c6_gc_|asmblob|clone|swapstack" std/analysis/emitc.c6` → **0**：
新后端源码里**一个运行时契约符号都没有**。

---

## 风险清单

| ID | 风险 | 具体表现 | 依据 |
|---|---|---|---|
| R1 | **三后端 ABI 不一致，同一个对象两种读法** | 旧后端 `C6GcHdr` 40B + `desc{drop,foff,nfoff}` 24B；tcc `C99GcHdr` 32B + `desc{size,align,nfields,flags,drop,fields}`；协程 `size` 40 vs 104、`kind` 编码 1 vs 3。若新后端发 `__c6_*` 名字却按 tcc 布局，混链必崩（rc 读到 desc 的位置） | 实测 (a)(b)；`rt.c6:506-518` vs `c99-rt.inc:501-519/1299-1320` |
| R2 | **任务描述里的数字与树不符** | ①跳板 **13 个**不是 16 个；②"协程 14 个函数"实为 `c99_predecl_fn` 的 14 条（含 `s_malloc`），真正 co 入口是 13 个对外 / rt 里 21 个符号 | `asmblob.c6:192-240`；`c99.c6:218-224`；实测 (a)(c) |
| R3 | **引用不存在** | 任务给的 `c6c/docs/design.md:66` 那句「跨后端语义等价只适用于 native 与 C99 文本后端」**在仓库里搜不到**（`grep -rn "跨后端"` 全仓库 0 命中；`design.md:66` 实为 `## 2. 词法与预处理层`）。→ 这份契约的适用范围**没有权威文档背书**，只能按实测 + 门禁脚本推断 | 实测（本仓库 grep） |
| R4 | **emitc 行号漂移** | 任务给的 `emitc_runtime_header/source/flags = :7612/:7617/:7541`，当前树是 **`:8434` / `:8439` / `:8363`**（文件 9149 行）。按行号定位会改错地方，**要按函数名定位** | `std/analysis/emitc.c6:8363/8434/8439` |
| R5 | **wasm 模式发 `return 0` 桩子** | `c99_wasm_mode()` 下 13 个跳板全发空桩（`c99.c6:830-838`），且 `rt_wasm.c6:31-38` 只给 7 个跳板写了语义等价的纯 C 替身，`th_spawn` 直接 `return -1`、`sigrestorer` 空函数。⇒ **wasm 只共用"协程/GC 的结构契约"（同一份 rt.c6 源码），不共用线程/原子实现**。新后端若发 `__asm__`，必须能被 `#if defined(__x86_64__)` 之类圈住，否则 wasm/aarch64 目标编不过 | `c99.c6:830-838`；`rt_wasm.c6:1-18/123-141` |
| R6 | **新后端没有 IR，帧公式不能照抄** | `fsz = 16*(nvreg+8+2)` 里的 `nvreg` 是 IR 虚拟寄存器数；新后端走 AST，没有这个数。两条路：要么在 emitc 里维护一个"槽计数器"喂给同一个公式（和 native/wasm 同源，差分最稳），要么改成真 C 局部变量 —— **后者会让 `t->val` / `&local 跨 await 稳定` 这两条语义失效**，因为帧不再是运行时给的固定区 | `parse_toplevel.c6:588/627`；`rt.c6:1046-1050`；`wasm.c6:1788` |
| R7 | **aarch64 与 `--emit-ctu` 的牵连** | ①`--target=aarch64` 只支持 `-S`，且**探针直接编不过**（"暂不支持 f2i / 变参函数"）→ 目前只有 x86-64 汇编文本，不存在 aarch64 的跳板可对齐；`grep asmblob` 命中文件里**没有 asms.c6** → aarch64 后端根本不发跳板。②`--emit-ctu` 明确"**不带 lib/rt.c6**、不要求 main、真 C ABI、不进 pa_compile_ex"（`ctu.c6:14-19`），且 c6 扩展（含 async）**原样落进输出、由目标 cc 报错**（`:29`）→ 所以 GC/协程契约的改动**不应**碰 ctu 路；但 `main.c6:306-311` 说明 ctu.c6 是 include 在 main.c6 后面共享 OUTBUF/emit_one 的，改 prologue 表时容易串味 | `main.c6:2267/306-311`；`ctu.c6:1-40`；实测（aarch64 试编报错） |
| R8 | **旧后端产物过不了严格编译** | `gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror` 编旧后端 `--emit-c` 产物会 **`label defined but not used` 直接 -Werror 挂**（`old.c:704 L9:;` / `:693 L19:;`）。tcc 产物 gcc 严格编能过，但 **clang 严格编会挂**（无原型调用 `-Werror,-Wdeprecated-non-prototype`）。⇒ 新后端批次 5/6 落地时，**不能沿用旧后端的"无原型 + 强转"调用法**，`c6rt.h` 必须给出真原型，否则新后端的严格编译门禁（`c99-cli.sh:55` 用 `-Werror`）过不了 | 实测：严格编译三份产物的输出 |
| R9 | **`co_spawn` 退役但仍在发** | `rt.c6:1002` 说老协程实现已删、跳板只是"留个链接期符号"，但 `c99_blobs` 是**无条件发全表**（`:840` 循环 NASMBLOBS），旧后端产物里因此有 2 个死跳板。新后端复刻时若照抄表长度，会连死码一起复刻 | `rt.c6:1002`；`c99.c6:824-883`；实测 (c) |
| R10 | **并行 worker 持有 emitc.c6** | `std/analysis/emitc.c6`（sub-15）、`c6c/src/**`（sub-14）正被其他会话改；本文档的所有行号都可能继续漂移 | 任务约束 |
| R11 | **c6c 版本自述与 VERSION 不一致** | `./c6c/build/c6c -v` 报 `0.7.0`，仓库 `VERSION` 是 `0.8.0`（可能是并行 worker 的旧构建产物）。本文档的行号取自当前源码树，产物文本证据取自该 build —— 若 build 落后，(a)(b) 的产物文本与当前源码可能有细微差 | 实测 |

---

## 开工顺序建议

### 批次 5（GC：`gc` / `gc_drop` / `gc_return`）前置

1. **先冻结描述符**：`emitc.c6` 里加 `mgd_desc` 等价物（24B `{drop,foff,nfoff}` +
   u64 偏移表 + drop 重定位），命名沿用 `__c6_desc_<ty>` / `__c6_fo_<ty>`。
   —— 没有它，`new T` 发不出第二个参数，`emitc.c6:6005` 那条"托管类型返回 0 交
   em_todo"永远摘不掉。
2. **再发 9 个入口**（`gc_new/new_arr/retain/release/weak/live/refcount/drain_budget/shutdown`），
   两模式都发：inline 带 `static`，shared 进 `c6rt.h`（真原型，见 R8）；
   `emitc_runtime_flags` 加 `BIT_GC=8`。
3. **最后铺 8 处插桩**（new → 声明 → 成员赋值 → 成员读 → 语句末 flush → defer →
   return → 形参），口径按 `parse_expr.c6:2320-2428` 的注释。
4. 验收 = `tests/gc.c6 gc_drop.c6 gc_return.c6` 三向差分（native vs c6c-C99 vs 新后端）
   stdout + 退出码一致；本探针的 `rc=1 live=2 / live2=0 drops=1` 可当最小回归断言。

**不要**在批次 5 里碰原子实现：`retain/release` 先单线程 `++/--`，
等批次 6 的线程域一起换成宿主 `__atomic_*`（口径 = 返回加减之后的值）。

### 批次 6（async 9 文件 + spawn/thread/atomic）前置

1. **协程 helper 必须整批到位，不能拆**：`new2 + launch2 + gate2 + suspend +
   restore + finish + arg2` 是一组（缺任何一个，body 就发不出可运行的挂起/恢复对）。
   `io_wait + rev + set_io + await2` 是第二组（IO await 与子任务 await），
   `run + wait + destroy + start + kind + state + detach + ownval + entry` 是语法糖组。
2. **先定帧口径（R6）**：在 emitc 里做一个与 `nvreg` 等价的槽位计数，把
   `fsz = 16*(nvreg+8+2)`、`R(i)` 宏、`rbp = 运行时给的帧顶`、"body 不 memset"
   这四条一起钉死，然后才发 body。**这一步错了，后面每个 async 测试都是段错误。**
3. **再发 wrapper**（env 块 + 六参 new2 + launch2 + `run` 尾参语义），
   以及 `struct <name>_task` 对外可见（`t->val` 要能用）。
4. **站点表**：await/IO/gate 三类挂起点都要登记站点号，且**标签必须发在取 task 的
   op 之前**（`parse_const.c6:480-530` 的注释），体尾兜底 `finish(task, 4)`。
5. **线程/原子最后**：`th_spawn/th_entry/thr_start/th_done/th_value/th_join_all` +
   `atomic_*` 换宿主内建；`sigrestorer` 是唯一建议保留 `__asm__` 的一条，
   且必须 `#if defined(__x86_64__)` 包起来（R5/R7）。
6. `emitc_runtime_flags` 加 `BIT_CO=16`；`--c99-runtime=none` 模式下这些一律不发
   （沿用现有 slice/err 的三门逻辑）。

### 建议的批次顺序（跨 5/6）

```
5a 描述符 + gc_new/new_arr/retain/release      → gc.c6 前半
5b weak/live/refcount/drain/shutdown + 插桩补齐 → gc_drop / gc_return / gc_thread(单线程)
6a 协程 helper 7 个 + 帧口径 + body/wrapper     → async 无 IO 的用例
6b await2/io_wait/rev/set_io + 站点表兜底        → IO await 用例
6c run/wait/destroy/start/kind/state/detach      → tests/async.c6 的 co/wait/destroy
6d 线程 6 个 + 原子换内建 + gc 计数转原子        → thread / thread_handle / gc_thread
```

---

## 没冻结下来的东西（如实留白）

1. **`c6c/docs/design.md:66` 那句"跨后端语义等价只适用于 native 与 C99 文本后端"
   找不到**（R3）。⇒ "新后端是否必须与 tcc 形态同契约"这个问题**没有文档裁决**，
   本文档按"复刻旧后端、tcc 仅记录"处理，需要人确认。
2. **`__c6_co_entry` 的完整恢复时序**只核对了编译器侧的调用约定和 rt 里的偏移；
   `c6c_co2_step / pump / reap` 的调度细节（epoll ONESHOT、ARMED 位、freelist 复用
   判据 `bsize`）**没读全**，批次 6 若要让新后端自带调度器（而不是链 rt），
   这部分得再补一轮。
3. **`@atomic` / `atomic.*` 包的运行时语义**没盘（属于批次 6 后半，
   `tests/atomics.c6` 等），只在跳板层记了 `atomic_inc/dec/xchg8/tsl/unlock_/
   at_cas/at_rmw/at_xchg` 的名字和返回值口径。
4. **`__c6_gc_drain_budget` 的预算制具体数值与重入规则**没记（tcc 侧是预算制，
   c6c 侧是链长无关栈深），批次 5 换成宿主实现前需要读一遍 `rt.c6:617-708` 全文。
5. **接口/泛型类型上的托管字段**（`MGDST_T` 的泛型展开路径，`parse_tmpl.c6:587`
   `mgdst_add`）没验证过新后端能不能拿到类型实例的偏移，描述符生成可能要多一轮。
6. **aarch64 后端连探针都编不过**（R7），所以"aarch64 上三份 C99 路是否等价"
   这条**没有实测支撑**，只是从"asms.c6 不引用 asmblob"推断。
7. 旧后端 `--emit-c` 单文件产物是**自包含**的（rt.c6 整个被翻译成 `s___c6_*`
   内联进 .c）。新后端要复刻时"内联整套 rt" vs "shared 链现成 rt"这个**二选一
   还没定**，需要与持有 `c6c/tests/c99-cli.sh` 的会话对齐门禁口径。
