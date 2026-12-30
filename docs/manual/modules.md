# 模块：module / import

> **状态**：现行规范（`C6_EXT` + `.c6` 后缀） · **索引**：[文档索引](../README.md) · **实现状态**：[status.md](../history/status.md)
>
> 一个文件一个模块，模块名就是它的路径；`mod.member` 与 `mod__sym` 前缀由这一条决定。
>
> 相关：用例 `tests/module.c6`、`tests/tu/module.c6`

---

## module / import（模块名就是它的路径）

`module` 是唯一的命名空间：一个文件一个模块，模块名就是它在磁盘上的路径。

```c
/* geo/shape.c6 */
module geo.shape;

struct Point { int x, y; };
typedef struct Point Point;
int add(int a, int b) { return a + b; }
int area(Point *p) { return p->x * p->y; }

/* app.c6：import 按 'geo/shape.c6' 这条路径找到它 */
import geo.shape;

int main(void)
{
    Point p = { 3, 4 };
    return add(1, 2) == 3 && area(&p) == 12 ? 0 : 1;
}
```

规则：

- `module NAME;` 必须是文件的第一个声明，一个文件只能声明一次；`main` 不能声明
  在模块里；
- **模块名就是路径**：`import a.b;` 只按 `a/b.c6`（或 `a/b.c`）查找，顺序是
  「当前文件目录 → `-I` 路径 → 当前目录」；找到的文件必须逐段声明成
  `module a.b;`，否则报 `module file declares 'a__zzz', expected 'a__b'`；
- 扁平的 `a.b.c6` / `a__b.c6` **不接受**：它存在时报
  `module 'a.b' must live at 'a/b.c6', not in a flat 'a.b.c6'`。分级路径先在
  每个搜索根里找完，扁平文件才用来报错，所以正确摆放的模块不会被旁边的散落
  文件干扰；
- 找不到模块文件是错误：`cannot find module 'a.b': expected a file at
  'a/b.c6'`（c6c 各模式同一英文文案，退出非 0）；
- `module NAME;` 把文件作用域的声明改成 `NAME__sym`（点号名 `geo.shape` 的前缀是
  `geo__shape__`），块作用域、`static`、`test`、`__` 开头的名字和 `#include` 进来
  的普通 C 文件不受影响；
- 类型也能写全限定名：`geo.shape.Point p;` 解析到 `geo__shape__Point`（模块里的
  typedef 或 struct/union/enum tag 都行，多级名字同理）；只有当前模块或 `import`
  过的名字可以这样写；
- 方法照旧按接收者取名：`int area(Point *p)` 导出 `geo__shape__Point_area`；模块
  文件**不**为方法发原名弱别名，C 侧只看到前缀符号；
- 成员访问与限定名可以混写：`mod.origin.x`、`*&mod.origin.x` 把尾部的 `.x` 交回
  普通成员访问，所以模块里的全局结构体照常逐字段使用；局部变量或字段与模块同名时
  字段优先；未声明的成员报 `'mod.nope' undeclared`；
- `import` 必须出现在使用点之前；c6c 的 import 闭包遇互 import 环用声明守卫去重，
  直接/间接环都不死循环、各模块实现仍各编一次（手动构建的 `tcc/c6` 仍报
  `circular import of module 'x'`）；
- **导入只带声明**：`import a.b;` 只把模块 `a.b` 的导出声明带进当前 TU——函数原型、
  typedef/struct/union/enum/接口声明、`extern` 全局变量（初始化器剥掉）以及接口
  解析所需的 `#define`/`#include`；函数体、`test` 块、`static` 定义、全局存储与
  初始化器都不进入 importer。重复、菱形、环 import 的声明只展开一次；
  `-E`/`-c`/`-fsyntax-only` 都是这个口径，缺源仍报上面的文案；
- **每个模块实现只编一次**：c6c 编可执行文件/`-run`/`-test` 时按实际 import 闭包把
  每个被导入模块的实现作为独立 TU 只解析/发射一次（未在命令行列出也自动补，已列出
  不重复）；模块里的 `test` 块仍恰好运行一次，重复/菱形 import 不重复登记或重复
  打印 test 统计（`tests/module.c6` 只列根、`tests/tu/module.c6` 的模块内 `test`；
  `c6c/tests/import-module.sh` 对三层链/环/重复/diamond 逐条断言）；
- **模块导出符号带前缀**：模块文件作用域的函数、全局变量、方法/接口按
  `模块前缀 + 名字` 导出（`geo__shape__add`、`geo__shape__Point_area`、
  `geo__shape__counter`）；`c6c -c geo/shape.c6` 的 `.o` 直接导出这些带前缀定义，
  且不包含它 import 的依赖实现；importer 的 `-c` 对象只含自己的定义，对导入函数/
  全局是带模块前缀的未定义引用，多个 importer `.o` + module `.o` 一起链接不会
  multiple definition。纯 C 侧按 `geo__shape__*` 声明就能调用（`tests/abi/module.c6`
  + `module_plain.c` 分开 `-c`，两种链接顺序都通过）；
- `--emit-iface=路径`（仅配 `-c`）写出声明式模块接口 `.c6i`（无函数体/test 块/
  static 定义/全局初始化器，带 guard）；`--use-iface` 让 `import a.b;` 真正优先从
  已存在的 `a/b.c6i` 解析声明（`--iface-dir=目录` 是 `.c6i` 的附加搜索目录），
  默认没有 `.c6i` 时由 `.c6` 源按需生成同口径接口；接口同样只含声明，不改变
  “实现每模块一次”；
- `--emit-ctu` 是例外：per-TU C 文本后端为外部 rtos 契约仍把 `import` 文本内联整份
  模块源码，不走上述声明-only / 独立模块 TU 路径；
- C99 `--emit-c`：`--single-c` 沿 import 闭包把每个模块实现按前缀只发一次并运行；
  逐文件模式 `root.c` 只带 import 的声明（带前缀原型/类型/extern），不把模块实现体
  发进 root `.c`、不增加输出文件集合，重复/diamond/环与多 root 产物链接无重复定义；
- `-emit-header FILE`（配合 `-c`）可把模块导出写成普通 C 头文件：
  `./c6c/build/c6c -c -emit-header geo/shape.h -o geo/shape.o geo/shape.c6`
  （手动构建的 `tcc/c6` 也支持同选项：先在 `tcc/` 目录 `make`，再
  `./tcc/c6 -B tcc -c -emit-header geo/shape.h geo/shape.c6`；产物不随 CMake
  安装/交付）。c6c 的头按**实际 `.o` 符号名**写：模块文件（含默认
  `-c`）是 `geo__shape__Point` / `geo__shape__add` / `geo__shape__Point_area` 这类
  带前缀的名字，非模块 TU 才是 `Point` / `add` 短名；切片和元组会生成
  `<模块前缀>slice_N` / `<模块前缀>tuple_N` typedef。纯 C 一侧 `#include` 就能
  调用，不需要知道模块的存在。浮点/按值聚合签名、`__thread`、packed 布局等
  当前会报错而不写头，清单见 [cli.md](../reference/cli.md)；
- 直接编译一个模块文件时**不**检查它放在哪里：路径约束是给消费者（`import`）用的，
  单元测试把文件放在任意位置单独编译仍然成立。
- 回归入口：`c6c/tests/import-module.sh`（CMake target `importcheck`，进 `fast` /
  `check-all-c6c`；CTest `c6c-importcheck`）逐条覆盖声明-only、前缀导出、`-c` 分开
  编译链接、`--use-iface`、C99 逐文件声明与 synthetic import-heavy 的 wait4 峰值
  RSS（旧实现 340616 / 59400 KiB，阈值 120000 / 36864 KiB；缺 python3 时两项 RSS
  记 SKIP 并计数，结构断言仍跑）。

`package`（块形式 `package X { ... }` 与文件级 `package X;`）已经删除：它和
`module` 是同一件事的两套写法，两套前缀规则会漂移。旧代码里的 `package` 仍被
识别，但立刻报 `'package' was removed: write 'module NAME;' as the first
declaration of the file`。迁移方式：把 `package a.b { ... }` 的内容挪进
`a/b.c6`，首行写 `module a.b;`。
