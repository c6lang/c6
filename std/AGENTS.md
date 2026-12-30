# std/AGENTS.md —— 标准库实现规范（给 AI / 新贡献者）

> **状态**：现行 · **适用**：`std/` 下所有 `*.c6` · **语言规范**：[grammar.md](../docs/reference/grammar.md) ·
> **API 与设计**：[stdlib.md](../docs/stdlib.md) · **收录标准与覆盖矩阵**：[stdlib-coverage.md](../docs/stdlib-coverage.md) ·
> **文档索引**：[docs/README.md](../docs/README.md)
>
> 本文件只回答一件事：**新写或修改 `std/` 代码时，应该怎么写**。语法与语义以 `grammar.md` 为准，
> API 清单以 `stdlib.md` 为准；两者与本文件的例子冲突时，先改文档再改代码，**不要照着例子猜语法**。

---

## 0. 总纲：把 C6 当 C6 写

`std/` 不只是函数集合，它还是 C6 语言特性的**第一样板**：用户读标准库来学这门语言。
因此这里有一条高于“能跑就行”的要求：

> **能用 C6 语言设施表达的设计，不得退回 C 的写法。**

具体到本仓库：

- 抽象用 `struct` + 方法、`interface`、泛型 `@T`，不用 `void *` + 手工 vtable；
- 错误用 `T!error` / `err()` / `try` / `catch` / `defer` / `errdefer`，不靠返回 `-1` 让调用方猜；
- 内存视图用切片 `T[:]`、`Str`、`Span@T`、`Buf@(N)`，不传裸 `(ptr, len)` 两件套；
- 遍历实现 `has()` / `next()`，消费方用 `foreach`，不手写 `while (it.next())` 循环；
- 字符串视图用 `S("...")` 与切片字面量，带变量的诊断用 `f"..."`；
- 多实现分派用 `interface`，回调用函数字面量/闭包，可捕获状态不再往 `void *state` 里塞；
- 可增长对象用托管引用 `@T` + `new`，零成本小工具用 C6 宏。

但**特性服从库的不变量**，不为用而用：

1. **零分配**：解析器、编解码器、视图类模块不调用 `malloc`，容量由调用方给；
2. **失败不写半截**：返回 `-1`/错误时，输出缓冲与接收者保持原样；
3. **无环、无隐藏全局**：不引入静态可变状态，模块依赖无环（见 §2.4）；
4. **C ABI 友好**：结构体与方法符号要能被 C 调用方用，托管引用只留在库内；
5. **无第三方依赖**：不 vendor 外部库，不链 `libm` 之外的第三方库。

**旧代码不强制迁移。** 修改某个模块时，只把它触到的部分按本规范改；全库性重构另立任务，
不要在一次改动里顺手重写几百个模块。

---

## 1. 硬规则速查（违反即打回）

| # | 规则 | 依据 |
|---|---|---|
| 1 | 一文件一模块；`module std.<dir>.<file>;` 与磁盘路径逐段一致 | [stdlib.md:7-9](../docs/stdlib.md), [diagnostics.md C122](../docs/reference/diagnostics.md) |
| 2 | `#include` 在 `module` 之前；模块里不能有 `main` | [stdlib.md（写法约定）](../docs/stdlib.md) |
| 3 | 每个模块至少一个 `test` 块；新模块建议 2 个：正常规范向量 + 坏输入 | [testing.md](../docs/manual/testing.md), [stdlib-coverage.md §5](../docs/stdlib-coverage.md) |
| 4 | 操作结构体的 API 一律写成方法（首参 `T *self`），不写 `f(&v, ...)` | [stdlib.md（API 形态：硬性要求）](../docs/stdlib.md) |
| 5 | 方法名用裸动词，不加 `reader_`/`json_`/`inet_` 接收者前缀 | 同上 |
| 6 | 只有工厂、无接收者算法、一次性便捷入口保留自由函数；跨模块自由函数必须带模块前缀 | 同上 |
| 7 | 不分配、按约定不失败的 API 不返回 `T!error`；会分配或会失败的 API 返回 `T!error`，调用方必须 `try`/`catch` 消费；零分配模块的解析失败用哨兵 + 诊断字段 | [stdlib.md 设计原则](../docs/stdlib.md), [errors.md](../docs/manual/errors.md) |
| 8 | 所有变量定义必须带初始化器（`static` 与 VLA 除外） | [declarations.md C19](../docs/manual/declarations.md) |
| 9 | 对外签名用定宽类型（`u8`…`u64`/`usize`/`i64`），不用裸 `int` 表达存储宽度 | [types.c6](../std/core/types.c6) |
| 10 | 字节视图用 `T[:]`/`Str`/`Span`，不用 `(char *p, int n)` 两个参数 | [slices.md](../docs/manual/slices.md) |
| 11 | 容器必须泛型（`@T`/`@(K,V)`），不得用 `void *` 擦除元素类型 | [generics-design.md](../docs/design/generics-design.md) |
| 12 | 模块私有函数/数据加 `static`；只导出公开 API | 全库现状（340+ 模块） |
| 13 | 魔法数字改成 `enum` 常量；模块错误码用本模块 `enum Error` | [stdlib.md 设计原则 4](../docs/stdlib.md), [grammar.md §8.1](../docs/reference/grammar.md) |
| 14 | 不新增顶层目录；新模块放进现有 9 个领域目录（见 §2.1） | [stdlib.md](../docs/stdlib.md), [stdlib-coverage.md](../docs/stdlib-coverage.md) |

---

## 2. 目录、模块与编译模型

### 2.1 目录（当前 9 个）

| 目录 | 领域 | 代表模块 |
|---|---|---|
| `std/core/` | 定宽类型、错误、内存、数学、位运算、哈希、随机、数值工具 | `types` `err` `mem` `math` `bits` |
| `std/text/` | 字符串视图与缓冲、格式化、UTF-8、ASCII、浮点、表格 | `str` `fmt` `strbuf` `utf8` `num` |
| `std/container/` | 容器与算法：向量、映射、集合、队列、区间、排序、图 | `vec` `map` `set` `span` `sort` `graph` |
| `std/os/` | 流、文件系统、路径、环境变量、时间、子进程、锁、mmap | `io` `fs` `path` `env` `proc` `sync` |
| `std/encoding/` | BaseN、哈希、加密、压缩、UUID、位流、校验和 | `base64` `sha256` `aes` `deflate` `uuid` |
| `std/data/` | JSON/CSV/INI/TOML/XML 等格式与图像/容器/音频元数据 | `json` `csv` `toml` `xml` `png` |
| `std/net/` | TCP/UDP、DNS、HTTP 客户端/服务端、TLS、WebSocket、URL、MIME | `tcp` `httpc` `httpd` `tlsclient` `url` |
| `std/async/` | 异步原语：通道、任务组、限流、取消、基准 | `await` `achan` `agroup` `limiter` |
| `std/analysis/` | 用 C6 写的 C6 分析工具链（lexer/parser/UB 检查） | `lex` `parse` `ub` |

新模块选目录时优先“能力属于谁”，不按实现技术选；跨领域拿不准时先开文档讨论，不要新建目录。

### 2.2 一文件一模块

- `std/container/vec.c6` ↔ `module std.container.vec;`；目录是模块名的一部分，
  移动文件就是重命名模块，必须同步所有 `import`。
- 符号在 C 侧自动带 `std__container__vec__` 前缀；源码里 `import` 后写短名。
- `import` **只重放声明**：被 import 模块的函数体要把它自己的 `.c6` 文件一起编进程序。
  漏了正文会在链接期报 `unresolved reference to 'std__...'`。
- 不要造“公共头文件”。标准库没有 `.h`，纯声明模块（如 `std/core/types.c6`）只允许
  `typedef`/`enum`，不能放函数体。
- 模块依赖必须无环；`std.core.types` / `std.core.err` / `std.container.range` 这类叶子模块
  应尽量保持零依赖。

### 2.3 文件骨架（照 `std/core/types.c6` / `std/text/str.c6` 写）

```
/* std/<dir>/<name>：一句话定位。
 *
 * 用法：
 *     import std.<dir>.<name>;
 *     <最小示例>
 *
 * 设计要点 / 错误码 / 边界说明。
 */
#include <...>                  /* 需要 C 头文件时；必须在 module 之前 */

module std.<dir>.<name>;
import std.core.types;
import ...;

#define S(lit) ...              /* 本模块用 Str 字面量时，自己定义（宏不随 import 传递） */

enum Error { ... };             /* 本模块错误码 */
struct Xxx { ... };

/* 方法：首参 Xxx *self */
int xxx_verb(Xxx *self) { ... }

/* ---- 自测 ---- */
test "..." {
    ...
}
```

### 2.4 依赖方向与错误码号段

- 允许的跨层依赖要在模块头注释里写一句理由（现状确有 `core → text`（测试用 `Str`）、
  `encoding → os.time`（UUID 取时间）等例外）；**不允许环**。
- 运行时依赖边界：`pthread` 只允许出现在 `std/os/sync`、`std/os/thread` 的薄封装里；
  `std/core`、`std/text`、`std/container` 不应依赖进程/网络/线程 API。
  新增 `libc`/`libm` 之外的系统头文件，必须在模块头块说明为什么非用不可。
- **std 模块的错误码号段由编译器管理**：`std.*` 自动落在 `0x6000..0x60FF`，
  **不要写进根目录 `errbase.def`**（写 `std.*` 是 C126）。
  新 std 模块若要在手动构建的 tcc/c6 形态下使用，还需要按 [grammar.md §8.1](../docs/reference/grammar.md)
  在 tcc 的内置号段表里登记（见 [stdlib-coverage.md §5](../docs/stdlib-coverage.md)）。
- 应用模块（`examples/`、用户工程）才用 `errbase.def` 钉号。

---

## 3. 语言特性：必用 / 慎用矩阵

总原则：**问题有语言设施就用；用了就必须服从 §0 的五条不变量。**
下表是“新代码默认写法”，旧模块迁移不在此列。本节片段是节选，省略了文件头与上下文；
完整可编译的用法看 `std/` 同族模块与 `examples/std*.c6`。

| 特性 | 新代码默认 | 典型落点 | 禁止 / 慎用 |
|---|---|---|---|
| 模块 / import | 必须 | 所有文件 | 造公共头文件、循环 import |
| 定宽类型 | 必须 | 对外签名、结构体字段、协议字段 | 用裸 `int` 表示存储宽度 |
| 切片 `T[:]` | 必须 | 一切内存窗口参数/返回 | `(ptr,len)` 双参数、`p[1:2]` |
| 方法 | 必须 | 所有操作结构体的 API | `f(&v, ...)`、带接收者前缀的方法名 |
| `interface` | 新多实现分派优先 | 新模块的 Reader/Writer/Handler 一类抽象 | 为追特性改已有模块；接口环 |
| 泛型 `@T` | 必须 | 通用容器、算法 | `void *` 擦除元素；`Vect<int>` |
| `T!error`/`try`/`catch` | 会失败的必须 | 会分配、会 I/O 的 API | 零分配 API 强行返回 `!error`；丢弃结果 |
| `defer`/`errdefer` | 本帧资源必须 | fd/锁/mmap/arena mark/TLS 上下文 | 用 `goto` 手写多出口清理 |
| 元组 | 有值无错的多返回 | 解析结果、统计量 | 泛型方法返回元组（编译器限制） |
| `foreach` + `has/next` | 必须 | 所有可迭代容器 | 手写 `while (has())`；`void *next()` |
| C6 宏 `expr/stmt` | 零成本小工具优先 | 位运算、对齐、min/max/swap、环形下标 | `#define` 模拟函数；宏体塞大段逻辑 |
| `S()` / 切片字面量 | 必须 | `Str` 字面量、视图构造 | 让人传裸 `strlen` 结果 |
| `f"..."` | 有变量的诊断必须 | 错误消息、日志、test 消息 | 存起来跨帧（用 `@f"..."`）；文件作用域初始化 |
| 函数字面量 / `closure` | 回调优先 | 排序比较、遍历回调 | 零分配/热路径用捕获闭包；跨线程 |
| `enum`（含 `Tag.MEMBER`） | 必须 | 错误码、状态、边界 | 魔法数字；重名裸名 |
| 托管引用 `@T` | 会长的容器 | `Vect/Map/Set/Deque/PQueue` | 值视图；图/IR 的指针环 |
| `async/await/co/task/spawn` | I/O 模块提供 async 版 | 网络、管道、定时 | async 写成方法；与 `-b` 同用 |
| `bf16` | 有明确带宽瓶颈时 | 权重/激活数组 | 金额、时间戳、协议字段 |

### 3.1 声明与类型

- tag 就是类型名：`Str *p`、`Buf@(32) b`，定义处仍写 `struct Str { ... };`。
- 变量必须初始化：`int x = 0;`、`int a[3] = { 0 };`；全局也一样。
- 对外用 `u8/i8/u16/i16/u32/i32/u64/i64/usize/isize/f32/f64/byte/bool`
  （`import std.core.types;`），边界常量用 `Limits`。
- 内存窗口优先切片，零拷贝、带长度、越界有运行时检查：

```c
int a[5] = { 10, 20, 30, 40, 50 };
int[:] s = a;                       /* len 取数组长度 */
int[:] t = a[1:4];                  /* [1,4)，t.len == 3，不复制 */

char buf[16] = { 0 };
char[:] w = (char[:]){ buf, 8 };    /* 已判过 8 的边界时，用切片字面量重建视图 */
```

切片的 `data`/`len` 字段按设计只读；要改视图就重建，不要 `w.len -= 1` 依赖 `const` 警告。

### 3.2 方法与 interface

方法的定义形态只有两种：泛型结构体可在 `struct` 体内写方法体；普通结构体写
“首参是指针的文件作用域函数”。接收者名字用 `self`。

```c
struct Str { char[:] s; };

int count(Str *self) { return self->s.len; }   // Str 的方法：调用写 s->count()
```

`interface` 是胖指针 + 自动 vtable，结构体只要方法齐全就实现接口，没有 `impl` 声明。
**新模块里出现两种以上同形实现、调用方按统一入口分派时，用 interface**，不要再手搓
`void *state + void (*fn)(void *)`；已有模块不强制迁移。

```c
interface Shape {
    int area();
    const char *name();
}

struct Circle { int r; };
int area(Circle *self) { return 3 * self->r * self->r; }

Circle c = { 3 };
Shape s = { 0 };
s = c;                       /* 结构体值隐式转接口值 */
int a = s.area();            /* 走 vtable；接口值不拥有 self，生命周期由调用方保证 */
```

注意：接口里的 `self` 是裸 `void *`，不计数，**经由接口值闭合的引用环编译器查不到**
（[gc.md](../docs/manual/gc.md)）；需要计数/无环的容器不要用接口做字段类型。

### 3.3 泛型

通用容器、按元素类型参数化的算法**必须**用 `@T` / `@(K,V)` 单态化，而不是 `void *`。
容量写进类型用值形参（`Buf@(int N)`）。

```c
struct Vect@T {
    @T data;
    int n;
    int count() { return n; }
};

@Vect@int v = new Vect@int;      /* 含托管字段 → 只能 new，用 @T 持有 */

struct Buf@(int N) {
    char data[N];
    int n;
};
Buf@(32) b = { { 0 }, 0 };       /* 声明带类型和名字，实例只给值 */
```

- 实例化上限：每 TU 1024 个实例、嵌套 64 层、形参 16 个；应用链超过 2 层时用
  `typedef Vect@int IntVect;` 收口。
- 模板体内方法不能返回多参数泛型实例或元组（见 §6.4 已知限制）；需要多值时用 `cur`
  字段或包一层具体结构体。
- 不要用块作用域里的 `struct` tag 当泛型实参，把类型放到文件作用域。

### 3.4 错误与资源（重点）

**会失败的操作**返回 `T!error`：`err(id, msg)` 写错误槽并返回哨兵，调用方必须
`try` 转发或 `catch` 就地消费；编译器强制（C15）。

```c
int!error push(T v)
{
    try reserve(n + 1);      /* 原样转发错误 */
    data[n] = v;
    n++;
    return 0;
}

v->push(10) catch e { return e.id; };   /* catch 体必须以 return/err()/goto 结束 */
int x = (try f());                      /* 要拿成功值参与表达式就加括号 */
```

**零分配、不会失败的模块**（视图、解析器、编解码器）不返回 `!error`，用：

- 越界/查不到：返回 `0`/`-1`，或 `int get(T *out)` 返回 1/0 且不写 `*out`；
- 语法错误：返回哨兵，把原因记在结构体字段（如 `r->err`），提供只读访问；
- “放不下”：返回 `-1` 且**一个字节都不写**（先量再写）。

**资源**：本帧拿到、本帧归还的 fd、锁、`mmap`、arena 标记、TLS 上下文，必须用
`defer` / `errdefer` 管理，禁止用 `goto cleanup` 手写多出口清理。

```c
c->sock = tcp_connect(host, port, 5000);
if (!c->sock.ok())
    return err(TLS_IO, "TCP 连接失败");
errdefer c->sock.close_socket();        /* 只在错误路径关闭 */
return try tls_handshake(c, host, sni, check_cert);
```

- `err()` 只能写成 `return err(...)`，不能当语句丢；
- `catch` 体不能自然落地，必须以 `return` / `return err()` / `goto` 收尾；
- 错误码用模块内 `enum Error`（`OK=0`，业务码 1..0xFFF，名字 `INVAL`/`RANGE`/`NOMEM` 风格）；
  跨模块引用写 `std.core.err.NOMEM` 这种**模块限定**，不要写 `Error.NOMEM` 混用两种消歧；
- `defer`/`errdefer` 是编译期展开：单函数清理点 ≤128、清理体嵌套 ≤8，超了拆函数。

### 3.5 迭代与 `foreach`

容器要能被 `foreach` 吃，就提供 `int has(X *self)` + 元素类型 `next(X *self)`，
再给一个 `iter()` 入口。`has`/`next` 是语言协议，**名字必须字面一致**，不能加前缀。

```c
int has(Range *self) { return self->cur < self->hi; }

int next(Range *self)
{
    int v = self->cur;

    self->cur++;
    return v;
}

foreach (int i = range(0, 10)) { ... }
```

消费方一律写 `foreach`，不要手写 `while (it->has()) { ... it->next(); }`。
注意 `foreach (T v = it)` 操作的是副本；要推进原迭代器写 `foreach (T v = &it)`。
`next()` 不要返回 `void *`（会擦掉元素类型，C99）。

### 3.6 宏与字符串视图

`S()` 把裸字符串字面量变成不含结尾 NUL 的 `char[:]`，是标准库的通用写法。
它是 `#define`，**不随 import 传递**：用到的模块自己在文件头定义一次。

```c
#define S(lit) ((char[:]){ (char *)(lit), (int)(sizeof(lit) - 1) })

Str s = { S("hello") };
```

C6 宏（角色词 `expr` / `stmt` / `ident` / `type`）是比 `#define` 更安全、卫生的零成本工具：
体里局部变量自动改名，实参自动加括号。**新增零成本小工具优先写成 C6 宏**，
不要用 `#define` 模拟函数，也不要把大段逻辑塞进宏。

```c
stmt swap(expr a, expr b) {
    typeof(a) tmp = (a);
    (a) = (b);
    (b) = tmp;
}

expr imax(expr a, expr b) { a > b ? a : b; }
```

宏写在文件作用域；`expr` 体只能是一个表达式，多条语句用 `stmt`；老式 `#macro` 已删除。

### 3.7 f-string：诊断消息的默认写法

`f"..."` 是**零分配的栈缓冲**，类型 `const char *`，可进 freestanding；带变量的错误
消息、日志、test 失败消息默认用它。`@f"..."` 是托管版本，只在结果需要跨帧保留时用。

```c
int n = 42;
const char *msg = f"count={n}";

return err(1, f"count={n}（期望 0）");   /* err 会复制消息，上限 511 字节 */
```

禁止：同一表达式里让两个 `f".."` 同时存活（后者覆盖前者）；用于文件作用域/`static`
初始化式；插值里写 `try`；对结构体/函数/非字符切片插值；格式说明写 `:`（C6 用 `;`）。
`return err(id, f"..")` 会复制，安全；普通函数返回 `f".."` 的指针是借用，调用方不能存。

### 3.8 函数字面量与闭包

无捕获的函数字面量就是裸函数指针，**零分配**，回调 API 直接接受它：

```c
void (*say)(int) = void(int x) { printf("%d\n", x); };
```

需要捕获外层变量的回调用 `closure`：

```c
closure int(int) make_adder(int n)
{
    return int(int x) { return x + n; };   /* n 按值拷进 env */
}
```

**闭包会分配 env + 闭包对象**（[closure-design.md](../docs/design/closure-design.md)），所以：

- 零分配模块、热路径、`async`/`spawn` 任务里**禁止**捕获闭包；
- 已有 `void *state + 函数指针` 的回调不强制迁移；
- 新 API 若无零分配约束，优先让调用方写闭包/函数字面量，少写一个 `state` 参数；
- 闭包不能跨线程/任务，不能 `shared`/`weak`/`own`，不能当函数指针用。

### 3.9 枚举与常量

状态、错误码、边界值用 `enum`，不要魔法数字。同一个模块里两个枚举出现重名成员时，
成员写 `Tag.MEMBER`（如 `Color.RED`），否则裸名会被“毒化”。

```c
enum Color { Color.RED = 1, Color.GREEN = 2 };
enum Limits { U8_MAX = 0xff, I32_MIN = -2147483647 - 1 };
```

跨模块引用错误码写模块限定（`std.core.err.NOMEM`）；`enum` 成员类型是 `int`，
比 `int` 宽的值写成常量表达式。

### 3.10 托管引用 `@T` 与 GC

只有“会自己长大/需要共享所有权”的对象用 `@T` + `new`；值视图（`Str`/`Span`/`Buf`/`Range`）
保持纯值。含托管字段的结构体不能按值拷贝/传参/返回，必须 `new` 出来用 `@T` 持有。

```c
struct Node { int v; own @Node next; };

void f(void)
{
    @Node a = new Node;      /* 计数 1，作用域退出时自动释放 */
    @Node b = new Node;
    a->next = move(b);       /* 独占链：b 的槽交出去 */
}
```

- 反向边写 `weak`，独占子树写 `own`；**环是编译错误**（C66）；
- 图、编译器 IR、网络拓扑一律用“索引 + 调用方数组”的前向星/邻接表，不要 `@T` 指针图
  （参考 `std/container/graph.c6`）；
- 析构写成 `void drop(struct T *self)`，只能由最后一个引用消失时自动调用，不能手调；
- `memcpy`/`memmove` 不能作用于含托管字段的对象；
- 跨线程/任务传托管引用必须是 `shared @T` + `new shared T`；
- `p = NULL` 就是提前放手；`move(p)` 之后、重新赋值之前不能再读 `p`。

### 3.11 async / await / co / task / spawn

I/O 密集的新模块应同时给同步版和 `async` 版，调用方按需要选。

```c
async int add(int a, int b) { return a + b; }

async int worker(void)
{
    await c6_io(fd, C6_CO_EV_READ);   /* 叶子挂起原语 */
    return 0;
}

task t = worker();      /* 调用建任务，不执行函数体 */
t->wait();              /* 驱动到完成 */
```

- **`async` 不能写成方法**。需要句柄时把状态收进 `void *` 第一参数（现有 `std/net/httpsa.c6` 的写法）；
- `spawn` 用于真并发 OS 线程，不能 `spawn` 一个 `async`/变参/`!error` 函数；
- `-b`（边界检查）与 `async` 不能同用（C67），async 模块内部必须自己判界；
- 库里的 `co`/`task` 用法要与 `std/async/` 的框架一致，不要另造调度器。

### 3.12 bf16

`bf16` 是 2 字节存储、表达式中按 `float` 算、写回 RNE 舍入的标量类型。**只在明确以
带宽/存储为瓶颈的数值模块**里用（权重、激活、大批量浮点数据）；金额、时间戳、协议
字段等要求精确的量不要用。

```c
bf16 a = 1.5;                    /* 2 字节存储 */
bf16 arr[3] = { 0, 1.0, 2.0 };
```

需要高精度中间结果时用 `float`/`f64` 算，最后落盘再赋给 `bf16`；每次赋给 `bf16`
都会舍入一次。现有 std 没有使用 `bf16` 的模块，没有落点就不要为用而用。

### 3.13 test 块

每个模块必须带 `test "中文描述" { ... }`。断言没有公共宏，统一“不符就
`return err(序号, "中文说明")`”；同一文件内序号递增、不复用。**测试失败码是文件内序号，
不是模块 API 错误码**，不要混用 `enum Error`。

```c
test "S() 给出不含结尾 NUL 的长度" {
    Str s = { S("hello") };
    Str *p = &s;

    if (p->count() != 5)
        return err(1, "S(\"hello\") 的长度不是 5");
    if (p->at(5) != 0)
        return err(2, "越界没有返回 0");
}
```

新模块建议 2 个 test 块：一个真实规范向量，一个坏输入/边界。依赖宿主的用例（文件系统、
网络、浮点 printf）按 [testing.md](../docs/manual/testing.md) 的 `NATIVE-ONLY` /
`BARE-SKIP` 约定标注，不要默认所有后端都能跑。

---

## 4. API 形态与命名（硬性要求）

以下直接来自 [stdlib.md 的“标准库 API 形态”](../docs/stdlib.md)，评审按此打回：

1. **首参是 `T *`（或 `T` 值）、语义上在操作 `T` 的函数，一律做成方法**；
   调用侧只写 `v.m(...)` / `p->m(...)`。
2. **方法名用裸动词**，不加 `reader_`/`writer_`/`json_`/`inet_` 前缀；同名由接收者 tag 区分
   （`Reader.close` 与 `Writer.close` 可共存）。
3. **只有四类保留自由函数**：工厂/构造（`reader_open`、`arena_make`、`csv_reader`）、
   无接收者的算法/编解码（`path_join`、`b64_encode`、`sort_int`）、一次性便捷入口
   （`sha256`、`hmac_sha256`）、接收者不是首参或需要显式多态（`uuid_v7_at(ms, r)`）。
4. `foreach` 的 `has`/`next` 必须保留字面名。
5. 新增/修改的 `test` 块、`examples/std*.c6`、`docs/stdlib.md` 示例必须用方法语法；
   文档里的函数式调用视为不合格。
6. 方法名不能和字段同名（字段 `n`/`cap` → 方法 `count()`/`capacity()`）。
7. 值容器写 `v.m()`（或 `(&v)->m()`）；`@T` 托管变量写 `v->m()`；泛型体内隐式接收者叫 `self`。
8. **跨模块同名自由函数会真撞车**（普通全局符号被静默合并）：要么做成方法，要么名字带
   模块前缀（`b64_encode`、`ip4_str`、`path_join`）。

参数与返回约定：

| 场景 | 约定 |
|---|---|
| 调用方给缓冲 | 参数 `(dst, cap)`；`cap` 不够返回 `-1` 且不写 |
| “查得到/查不到” | `int get(..., T *out)`：命中 1 并写，未命中 0 且不写 |
| 越界读 | `at(i)` 返回零值；要区分零值就用 `get` |
| 会分配/会失败 | `T!error`，调用方 `try`/`catch` |
| 流式 I/O | 明确写三态：`0`=EOF、`-1`=错、`>0`=字节数（见 `std/os/io.c6`） |
| 字符串返回 | 返回 `Str`/`char[:]` 视图，不返回新分配的 `char *` |

---

## 5. 内存与依赖边界

- **值语义优先**：`Str`、`Span@T`、`Buf@(N)`、`Range` 都是纯值，栈上就够；
  不拥有内存的视图不要在结构体里放托管字段。
- **分配只发生在明确的地方**：会自己长大的容器用 `@T` + `new`；解析器/编解码器用
  `Arena`（借用调用方内存）或调用方给的缓冲；**零分配模块不调用 `malloc`**。
- **失败不写半截**：先算所需长度再写；失败时接收者/输出缓冲保持原样，且自测要钉住这一点。
- **依赖边界**：标准库自身不引第三方库；`pthread` 只在 `std/os/{sync,thread}`；
  `#include <...>` 只在需要 C ABI/系统调用时使用，新增系统头文件要写理由。
  `std/core`、`std/text`、`std/container` 的值模块应保持可在无 OS 环境编译。
- **符号卫生**：导出符号加模块前缀（编译器自动加）；内部件 `static`；不要导出全局变量。
- **不写死数字**：模块数、用例数、test 块数不抄进文档或注释，写“见对应目标输出”。

---

## 6. 验证：改完 `std/` 必须跑什么

### 6.1 构建

```sh
cmake -S . -B build                 # 只构建 c6c（主 CMake 不构建 tcc）
cmake --build build --target c6c    # 最小编译器；产物固定落在 c6c/build/c6c
```

`c6c` 按 `argv[0]` 找 `c6c/lib/rt.c6` 与自带头文件，**不要把产物拷出 `c6c/build/` 再用**。

### 6.2 语法/类型检查（快，默认构建可用）

```sh
cmake --build build --target stdtest
```

注意：这条 target 调用 [`c6c/tests/std-tests.sh`](../c6c/tests/std-tests.sh)，对每个模块执行
`c6c -fsyntax-only`（并行），**它只保证编得过，不执行 test 块**。
“跑 test 块”见 §6.3。

### 6.3 跑 test 块

**(a) 单模块（改哪个跑哪个）**

```sh
# 模块没有 import 依赖时：
./c6c/build/c6c -B tcc -I . -test std/core/types.c6

# 有 import 依赖时：把依赖正文一起放上命令行（顺序照 tests/regression.sh 的 deps 表）
./c6c/build/c6c -B tcc -I . -test std/container/vec.c6 \
    std/container/sort.c6 std/text/str.c6

# 只跑名字匹配的 test 块
./c6c/build/c6c -B tcc -I . -test -test-filter=长度 std/text/str.c6
```

- 工作目录必须是**仓库根**（`-I .` 与相对路径都靠它）；`-B tcc` 只把 `tcc/include`
  加进头文件搜索路径（[cli.md](../docs/reference/cli.md)）。
- 依赖正文的权威清单是 [`tests/regression.sh`](../tests/regression.sh) 的 `stdtest)` 分支
  （`case $f in ... deps=...`）。**新增 import 时必须在该表补一行**，否则全量 test
  会在链接期报 `unresolved reference to 'std__...'`。
- `std/os/{io,fs,walk,lock,mmap,temp}` 的 test 块会写相对 CWD 的 `build/...` 路径，
  在干净树上先 `mkdir -p build`。
- `-test` 输出 `PASS:`/`FAIL:` 与 `N test(s), M failure(s)`，失败数即退出码。

**(b) 全量 test 块**

主 CMake 只注册 c6c 测试（label `c6c` / `perf`，含 `regression-c6c`）与
`bench-http`；tcc 侧的全量回归不再由 CMake 注册。`cmake --build build --target stdtest`
只做全库 `-fsyntax-only`，全量门禁用
`ctest --test-dir build -L c6c -LE perf --output-on-failure` 或
`cmake --build build --target check-all-c6c`。要跑 tcc 侧的全量 test 块，先手动构建
tcc（`cd tcc && make`；产物 `tcc/c6` 不随 CMake 安装/交付），再跑：

```sh
C6_CC=tcc/c6 tests/regression.sh stdtest
make -C tcc/tests/tests2 tests2.all
```

这条用例内部是串行 `for` 循环，逐模块 `-test $f $deps`，超时 1800 s；
它会把产物写进仓库根的 `build/`，不要和别的用例并发跑。

### 6.4 提交前

```sh
cmake --build build --target stdtest        # 全库语法/类型检查
cmake --build build --target check-all-c6c  # c6c 全量门禁（≈4 min，含上面的 stdtest）
```

- `check-all` / `test-all` / `check-std-serial` / `check-aux` 是 tcc 侧旧入口，只打印
  提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf`；**不要**拿它们当门禁，
  默认提交门禁是 `check-all-c6c`。
- 改了 `std/text`、`std/container`、`std/core` 等被大量模块依赖的 API，必须再跑
  全量 test 块（§6.3b，需手动构建 tcc）与对应 `examples/std*.c6`。
- 已知编译器限制（写代码前先避开）：模板体内方法不能返回多参数泛型实例/元组；
  普通结构体不能在 `struct` 体内写方法体；`catch` 体必须以 `return`/`err()`/`goto`
  收尾；`foreach` 体必须是 `{}`；`-b` 与 `async` 互斥；单函数清理点 ≤128。
  完整清单见 [stdlib.md“已知限制”](../docs/stdlib.md) 与 [grammar.md §7/§10](../docs/reference/grammar.md)。

---

## 7. 新增模块清单（缺一不可）

1. **文件**：`std/<dir>/<name>.c6`，`module std.<dir>.<name>;`，头块写定位/用法/取舍/错误码。
2. **API**：按 §4 做成方法；工厂/算法自由函数带模块前缀。
3. **test 块**：≥1（新模块按 2 个：正常规范向量 + 坏输入）。
4. **依赖**：在 `tests/regression.sh` 的 `stdtest)` 分支补 `deps=` 行（有 import 才需要）。
5. **集成示例**：`examples/std<name>.c6`，并在 `tests/regression.sh` 加用例分支；
   用例名同时加入 `C6_STD_TARGETS` 与 `C6_TEST_ALL` 两处清单。
6. **文档**：`docs/stdlib.md` 的目录表/模块表一行、`docs/stdlib-coverage.md` 的矩阵、
   `README.md`、`docs/history/status.md`、`CHANGELOG.md`（按 [stdlib-coverage.md §5](../docs/stdlib-coverage.md)
   的五处文档；数字不要写死）。
7. **错误码**：模块内 `enum Error`；std 号段自动管理，**不写 `errbase.def`**；
   要进手动构建的 tcc/c6 形态再按 grammar §8.1 登记内置表。
8. **验收**：`-test` 单模块 → `stdtest` target → 示例 → `check-all-c6c`；
   改了公共 API 再加全量 test 块（§6.3b，需手动构建 tcc）。

提交信息沿用仓库前缀：`feat(std): ...` / `fix(std): ...` / `docs: ...`，一个提交只做一件事；
不要提交 `c6c/build/`、`build/`、`out/` 里的产物。

---

## 8. 反模式速查

| 不要写 | 改成 |
|---|---|
| `int x;` / `int a[3];` | `int x = 0;` / `int a[3] = { 0 };` |
| `Vec { ... };`（定义处省 `struct`） | `struct Vec { ... };` |
| `Vect<int>` / `struct Vect@int v;` | `Vect@int v;` |
| `void *data` 存任意元素 | `Vect@T` / 泛型参数 |
| `m(&v, ...)` / `reader_count(&r)` | `v.m(...)` / `r->count()` |
| `int parse(char *p, int n)`（跨模块同名） | 做成方法，或 `json_parse` 带模块前缀 |
| `(char *p, int n)` 传内存 | `char[:] s` / `Span@T` |
| `p[1:2]` 切指针 | `(char[:]){ p, n }` 后切 |
| `w.len -= 1` 改切片字段 | 重建视图 `(char[:]){ w.data, n }` |
| 丢弃 `T!error` 返回值 | `try f()` 或 `f() catch e { ... }` |
| `err(1, "x");` 当语句 | `return err(1, "x");` |
| `catch` 体自然落地 | 以 `return`/`return err()`/`goto` 收尾 |
| `goto cleanup` 手写多出口释放 | `defer` / `errdefer` |
| 零分配 API 返回 `int!error` | 返回哨兵 + 诊断字段 |
| 失败时写了半截缓冲 | 先量再写，失败不写 |
| `while (it->has()) { it->next(); }` | `foreach (T v = it) { ... }` |
| `void *next(...)` 迭代器 | 返回元素具体类型 |
| 手搓 `void *state + fn` vtable | 新代码用 `interface` |
| 用 `#define` 模拟函数 | C6 宏 `expr`/`stmt` |
| 宏里写大段逻辑 | 普通函数；宏只做零成本小工具 |
| 两个 `f".."` 同一表达式 | 拆语句或改 `@f".."` |
| `f"{x:>8}"` | `f"{x;8}"` |
| 存 `f".."` 的指针跨帧 | `@f".."` 或复制到 `StrBuf` |
| `struct Node { @Node edges[4]; }` | 索引 + 数组（前向星/邻接表） |
| `memcpy` 含 `@T` 字段的对象 | 类型化拷贝或 `own` |
| `@T` 跨 `spawn`/`async` | `shared @T` + `new shared T` |
| `p->drop()` / `reset()` 手调 | `p = NULL` |
| `bf16` 存金额/时间戳 | `i64`/`Dec`/`f64` |
| 魔法数字 | `enum` 常量 |
| 文档/注释写死模块数、用例数 | “见对应 CMake 目标输出” |

---

## 9. 参考

- 语言手册：[declarations](../docs/manual/declarations.md)、[modules](../docs/manual/modules.md)、
  [methods](../docs/manual/methods.md)、[errors](../docs/manual/errors.md)、[slices](../docs/manual/slices.md)、
  [foreach](../docs/manual/foreach.md)、[macros](../docs/manual/macros.md)、[fstrings](../docs/manual/fstrings.md)、
  [functions（闭包）](../docs/manual/functions.md)、[gc](../docs/manual/gc.md)、[concurrency](../docs/manual/concurrency.md)、
  [tuples](../docs/manual/tuples.md)、[bf16](../docs/manual/bf16.md)、[testing](../docs/manual/testing.md)
- 语法规范：[grammar.md](../docs/reference/grammar.md)（§3 声明、§7 静态约束、§8 重写、§10 未支持写法）
- 诊断编号：[diagnostics.md](../docs/reference/diagnostics.md)（C1–C138）
- 标准库：[stdlib.md](../docs/stdlib.md)（设计原则、API、写法约定、已知限制）、
  [stdlib-coverage.md](../docs/stdlib-coverage.md)（覆盖矩阵、收录标准、新增流程）
- 构建与验收：[cli.md](../docs/reference/cli.md)、[testing.md](../docs/manual/testing.md)、
  [c6c/tests/std-tests.sh](../c6c/tests/std-tests.sh)、[tests/regression.sh](../tests/regression.sh)、
  [cmake/C6CGate.cmake](../cmake/C6CGate.cmake)
- 自举编译器：[c6c/README.md](../c6c/README.md)

---

> 维护本文件时：改一条规则就同步 `docs/stdlib.md` 的对应段落；改命令先改脚本，再改这里；
> 示例必须来自 `docs/manual/` 或 `std/` 里的真实代码，不要手写“看起来像”的语法。
