# c6c 的 module / import 设计（v0 草案）

目标：把上游 `tests/module.c6` + `tests/tu/module.c6`、`tests/err_ids.c6` +
`tests/tu/err_ids.c6` 跑通。这两个用例就是这条线的验收。

> **当前实现态（2026-12）**：M1–M6 已全部落地。定义侧统一加模块前缀；导入方支持
> 短名 / 全限定 / 前缀化 C 名三种写法；`import a.b;` 只解析模块导出声明（函数原型、
> 类型/typedef/struct/enum/接口、extern 全局），不把函数体/test 块/static 定义/
> 全局初始化器带进 importer；重复/菱形/环 import 用声明守卫去重（不死循环）。
> native 可执行/`-run`/`-test` 按实际 import 闭包把每个被导入模块实现作为独立 TU
> 只编一次（模块 test 恰一次）；native `-c` 的 importer `.o` 只含自己的定义、对
> 导入符号是带前缀未定义引用，module `.o` 带前缀导出且不含它 import 的依赖实现；
> C99 `--emit-c` 单文件每模块一次、逐文件 root 只带声明（见
> `docs/manual/modules.md` 与 `c6c/tests/import-module.sh`）。下文“只做了限定引用
> 改写 / 定义侧没加前缀 / import 文本内联”的段落是 v0 设计时的旧账，已由现实现
> 取代（仅 `--emit-ctu` 保留文本内联，见 §5）。

## 1. 口径（从两个用例反推出来的规范）

1. **文件作用域的名字加模块前缀。** 有 `module tu.module;` 的文件里，源码写
   短名（`add`），导出符号是 `tu__module__add`。加前缀的对象：函数、全局变量、
   结构体/联合体/枚举的 tag、枚举常量、typedef、模板、方法
   （`Point_area` → `tu__module__Point_area`）、接口名。
2. **模块内部照样用短名。** 同一个文件里 `twice` 调 `add`，不用写限定名。
   所以定义时既要写带前缀的符号，也要留短名映射给本文件的引用。
3. **导入方可以用三种写法**：短名（`add(2,3)`）、全限定
   （`tu.module.add`、`tu.module.Point`）、前缀化 C 名
   （`tu__module__add`、`tu__module__counter`）。三种必须指向同一个对象。
4. **import 只取声明，代码来自定义它的那个翻译单元**。用例是两个 `.c6`
   分别编译再链接，`import` 不得把实现体再生成一遍（否则重复符号）。
   可执行/`-test` 自动按 import 闭包补每个模块的实现 TU 且只编一次；`-c`/`-E`/
   `-fsyntax-only` 的 importer 只带声明、不发射模块实现。
5. **错误号段**：`id = (area << 27) | (slot << 12) | code`，bit31 恒 0。
   * 没有 module 的文件：slot = 0，`err(7,"…")` 的 id 就是 7。
   * 模块自己的号段：area = 0，slot 由编译器分配（同一模块恒定）。
   * `std.core.err` 内置：area = 1，slot = 0x6000。
   * `0` 永远是"没有错误"，不加基址。

## 2. 数据结构

```
/* 一个源文件属于哪个模块（pp 看到该文件的 `module a.b;` 时登记） */
static u32  FILE_MOD[SRC_MAX];      /* 0 = 不属于任何模块，否则是 MODS[] 下标 */
static Mod  MODS[MOD_MAX];
struct Mod {
    const char *path;      /* "tu.module"（点分，规范化后） */
    const char *prefix;    /* "tu__module__"（点换成 __，末尾带 __） */
    u32 slot;              /* 错误号段里的 slot，第一次见到时分配 */
    u32 sym_from;          /* 导出表起点（见下） */
};
```

导出表给"短名解析"用：定义模块成员时同时记 `(mod, 短名) → Sym*`，
导入方查不到裸名时按自己的 `import` 列表逐个查。

```
static u32 IMPORTS[IMP_MAX];        /* 当前 TU 导入的 MODS[] 下标，按导入顺序 */
```

## 3. 名字改写点

| 位置 | 现在 | 要改成 |
| --- | --- | --- |
| `sym_add()` 定义 | 原名 | 当前文件有模块就 `prefix + name`；同时登记短名映射 |
| 裸名查找 `sym_find()` | 只在当前 TU 表里找 | 失败后按 `IMPORTS` 逐个查导出表 |
| 限定引用 `a.b.c`（表达式/类型位置） | 直接拼 `a__b__c` | 先匹配 `import` 里的模块前缀，命中就拼 `prefix + c`；`a.b.C` 是类型时同理 |
| 方法 | `Point_area` | `prefix + "Point_area"` |
| `#include` 进来的普通头文件 | 无前缀 | 无模块 → 不加前缀（保持现状） |

## 4. 实现顺序（每一步都能单独验证；已全部落地）

1. **M1 模块登记**：pp 处理 `module a.b;` 时登记 `FILE_MOD[file]` 与
   `MODS[]`（path/prefix），`import a.b;` 记 `IMPORTS[]`。暂时不改名，
   只保证 `-v` 能打出来、现有用例不回归。
2. **M2 定义侧前缀**：`sym_add` 一条路径上按 `FILE_MOD` 加前缀，并登记短名
   映射；同文件内的裸名引用走短名映射。验证：`tests/tu/module.c6` 单编译
   出来的符号表里是 `tu__module__add`（`nm` 或 `--emit-c` 看）。
3. **M3 裸名解析**：导入方裸名查不到时按 `IMPORTS` 查导出表。
   验证：`tests/module.c6` 的 `add(2,3)`/`Point`/`RED`/`counter` 那几块。
4. **M4 限定名与取地址**：`tu.module.add`、`tu.module.Point`、
   `int (*f)(int,int) = tu.module.add;`。
5. **M5 错误号段**：`err(code,"…")` 与 `enum Error` 成员按
   `(area << 27) | (slot << 12) | code` 加基址，`std.core.err` 内置
   `(1, 0x6000)`，`0` 不加。验证：`tests/err_ids.c6`。
6. **M6 两 TU 链接**：`tests/tu/*.c6` 逐个编译成对象再用链接器合起来，
   确认没有重复符号、`import` 没有把实现体带进来。

## 5. 已知的坑

* ~~`c6_rewrite_modules()`（src/src.c6）把 `import a.b.c;` 改写成
  `#include "a/b/c.c6"`，靠文本包含拿声明~~：**旧实现已替换**。现在 `import`
  走声明式接口（按需从 `.c6` 源生成 / `--use-iface` 解析 `.c6i`），只带声明、
  实现每模块一次；`--emit-ctu` 是唯一保留旧文本内联的例外（外部 rtos 契约）。
* `static` 成员保持内部链接、不加模块前缀；只有模块导出的文件作用域函数/
  全局变量/方法/接口才加前缀。
* `--emit-iface=路径`（仅 `-c`）写纯声明 `.c6i`；`--use-iface` 已在
  `src.c6`/`src_load` 真正接入 import 查找（优先 `.c6i`，`--iface-dir` 附加
  搜索目录），不再依赖 `pm.c6` 把 `.c6i` 影子复制成同名 `.c6` 的旧绕路。
* 模板实例化出来的名字里禁止出现 `.`（`ty_name` 要能用），前缀用 `__`。
* RSS/膨胀回归：`c6c/tests/import-module.sh`（CMake target `importcheck`，CTest
  `c6c-importcheck`）用 synthetic import-heavy fixture 的 Python `wait4`
  `ru_maxrss` 钉住“同一模块不再每个 importer 重复解析/发射”，另断言 `.o`/
  `-E`/C99 产物不含被导入模块的未用实现标记。
