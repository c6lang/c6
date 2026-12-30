# 测试：test 块与完整回归

> **状态**：现行规范（`C6_EXT` + `.c6` 后缀） · **索引**：[文档索引](../README.md) · **实现状态**：[status.md](../history/status.md)
>
> `test "描述" { ... }` 是语言内建的测试块，`-test` 跑；诊断用 `// EXPECT` 语料；提交前跑 `cmake --build build --target check-all-c6c`（快速门禁 `fast`）。
>
> 相关：用例目录 `tests/`；运行器 `tests/run-tests.sh`、`tests/run-errbase.sh`

---

## test 块

```c
test "add works" {
    if (add(1, 2) != 3)
        return err(1, "1 + 2 != 3");
}
```

```sh
./c6c/build/c6c -test tests/slice.c6               # 运行全部 test 块
./c6c/build/c6c -test -test-filter=切片 tests/slice.c6
```

运行器输出 `PASS:` / `FAIL:` 行与 `N test(s), M failure(s)`，全部通过时退出码为 0。

自举编译器 `c6c` 是同一套开关和输出协议（`PASS:` / `FAIL: 描述: 错误消息` 走
stderr、收尾统计在 stdout 最后一行、失败数当退出码、零块静默退出 0），所以
上面那几条命令把它换上去就行：

```sh
./c6c/build/c6c -test tests/slice.c6
./c6c/build/c6c -test -test-filter=切片 tests/slice.c6
./c6c/build/c6c -test -o /tmp/slice tests/slice.c6 && /tmp/slice   # 只写文件，之后自己跑
```

`-test` 下用户 `main` 不执行；不给 `-o` 时编到临时 ELF 再 `exec`（和 `-run`
同一条路）。只支持 native 后端，`-nostdlib` 会缺报告用的运行时助手。
回归：`cmake --build build --target testflag`。


## 测试

提交前只跑一条命令就够：`cmake --build build --target check-all-c6c`
（c6c 全量门禁；快速检查用 `fast`，或
`ctest --test-dir build -L c6c -LE perf --output-on-failure`），拆开看是下面
「完整回归」里那些目标。

**工具依赖**：运行完整测试与跑分需要 `python3`（CMake 通过
`find_package(Python3 COMPONENTS Interpreter REQUIRED)` 查找）。`c6c/bench/bench.py`
负责性能基线、合成语料生成与 `bench/thresholds.json` 断言，`perf` 标签下的
`bench` / `bench-c6c` 以及 `check-all-c6c` 都会用到；脚本由 CMake 显式传给
Python 解释器，不依赖文件的可执行位。只跑 `test` 块 / `errcheck` 等纯 CTest 用例
不需要 Python；打包 CI 的 `check()` 阶段须保证 `python3` 可用，否则配置阶段就会报错。

主 CMake 只注册 c6c 用例（label `c6c` / `perf`，含 `regression-c6c`）与 `bench-http`；
tcc 侧的 `daily` / `regression` / `std-*` / `fstest-*` 用例不再注册。每个用例由 CTest
注入独立的 `C6_CASE_OUT`（`build/tests/<用例>/`），编译产物、自举文件与临时文件都落在
自己的目录里，因此 c6c 用例可以 `ctest -j N` 全并发。并发度用
`-DC6_CHECK_JOBS=N`（默认 `C6_JOBS`）或 `ctest -j 1` 调整。日志、超时、失败重跑都由
CTest 负责（`build/Testing/Temporary/`、`--output-on-failure`、`--rerun-failed`）。
`check-all` / `test-all` / `check-std-serial` / `check-aux` 这些 tcc 侧旧入口只打印
提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf`。
手动构建 `tcc/c6`（`cd tcc && make`；产物不随 CMake 安装/交付）后，可用
`C6_CC=tcc/c6 tests/regression.sh <用例>` 或 `make -C tcc/tests/tests2 tests2.all` 跑
tcc 侧回归。CMake 是 c6c 的唯一构建入口。

c6 的测试全部在 `tests/` 下，都用 c6 自己的 `test` 块写：

```
tests/
├── run-tests.sh      运行器（cmake --build build --target selftest 调它）
├── run-errbase.sh    errbase.def 的检查（cmake --build build --target errcheck 调它）
├── defer.c6           defer 的时机、顺序与作用域
├── defer_scope.c6     defer 与块作用域、goto 跨作用域的清理
├── defer_reent.c6     递归/重入时的 defer 链
├── defer_thread.c6    线程里的 defer（裸机跑不了，boot/runtests.sh 跳过）
├── err.c6             err / errdefer / 清理顺序
├── err_ids.c6         错误码号段：模块的 enum Error、std 内置号段（tu/err_ids.c6）
├── try.c6             try / catch
├── test-block.c6      test 块与 -test 模式本身
├── macro.c6           expr/stmt/ident/type 宏与名字卫生
├── module.c6          module / import：限定名、带前缀的 C 符号、-emit-header
├── method.c6          结构体方法（含不同类型的同名方法与 libc 方法）
├── interface.c6       结构化接口
├── iface_agg.c6       接口方法签名里的 struct / 元组
├── slice.c6           切片
├── tuple.c6           元组（与 tu/tuple.c 一起跑）
├── tuple_error.c6     元组 / struct 作 !error 的返回类型
├── tuple_async.c6     元组 + async / await
├── tuple_thread.c6    元组 + spawn（OS 线程）
├── typename.c6        裸 tag 类型名（省略 struct / union / enum）
├── enum_scope.c6      枚举成员的限定名 Color.RED
├── foreach.c6         foreach：数组 / 切片 / 区间
├── foreach_head.c6    foreach：`(T v = a)` / `((T i, T v) = a)` / `(T i = lo:hi)`
├── foreach_iter.c6    foreach：has()/next() 迭代器协议
├── fstr.c6            字符串插值 f".." / @f".."
├── fn_lit.c6          函数字面量
├── closure.c6         捕获式闭包（V2）
├── generic.c6         泛型：模板、实例、体内方法、值形参
├── generic_fn.c6      |T| 函数 / typedef 模板
├── generic_scope.c6   模板实例的作用域边界（字段名 vs 同名方法、形参不漏出、跨 TU 弱符号）
├── async.c6           async / await / co / task
├── async_frame.c6     帧住在任务里：&local 跨 await、weak 形参
├── thread.c6          spawn（OS 线程）
├── thread_handle.c6   线程句柄 h->join()/done()/value()
├── task_method.c6     任务句柄 t->wait()/done()/kind()
├── weak.c6            weak 引用
├── gc.c6              托管引用：分配、存储、作用域释放、数组
├── gc_field.c6        字段释放、嵌套结构体、长链迭代释放
├── gc_type.c6         shared / weak / own 的类型语义
├── gc_drop.c6         析构方法 drop（含数组元素与 spawn 线程）
├── gc_thread.c6       shared 跨线程：实参块持有、交接、并发加减
├── gc_async.c6        async 任务的参数/返回值持有 + 销毁挂起任务时回卷
├── gc_own.c6          own 独占链/子树 + move()
├── gc_return.c6       返回托管引用的计数归属（新建/借字段/形参/循环）
├── c6ext/            .c6 后缀自测：不加任何开关，靠扩展名开启扩展
├── tu/               跨翻译单元的第二个 .c6（同名的主文件会一起编译）
├── abi/              ABI 兼容：`.c6`（c6）和 `_plain.c`（纯 C）各编译一个 TU，
│                     链接后运行（`// EXIT <n>` 声明期望的退出码）
├── exit/             退出码（`// EXIT <n>` 声明期望的进程退出码）
└── errors/           编译期诊断（每个片段一个 -D 开关）
```

```sh
cmake --build build --target selftest                       # 跑全部
tests/run-tests.sh                  # 同上
tests/run-tests.sh slice module     # 只跑这几个
tests/run-tests.sh --list           # 列出会跑的文件
```

单个文件也可以直接跑：

```sh
./c6c/build/c6c -test tests/err.c6
./c6c/build/c6c -test tests/slice.c6 tests/tu/slice.c6
./c6c/build/c6c -test -test-filter=切片 tests/slice.c6   # 按描述过滤
```

输出形如：

```
ok   err: 18 test(s), 0 failure(s)
ok   errors/slice: 13 个诊断片段
...
run-tests: 96 通过, 0 失败
```

`-test` 模式下 `main` 可有可无（运行器不调用它）。

## 编译期诊断怎么写

`tests/errors/*.c6` 用 `#if defined <片段名>` 把每个报错场景放在一个片段里，
用注释声明该片段必须产生的诊断，不需要维护行号：

```c
// EXPECT test_void_element: error: '[:]' cannot have a 'void' element type

#if defined test_void_element
void f(void[:] s);
int main(void) { return 0; }
#else
int main(void) { return 0; }      /* 不带 -D 时必须编译并运行通过 */
#endif
```

运行器为每个 `EXPECT` 片段跑一次 `-D<片段>`，检查 stderr 含声明的文本，
再检查不带 `-D` 时该文件能编译并运行通过。

两条额外的约定：

- `tests/tu/<同名>.c6` 存在时会作为**第二个翻译单元**一起编译（跨 TU 的环
  检测这类诊断要两个单元才看得见；`-run` 只接一个源文件，所以这种情况下
  运行器改用编译 + 链接）；
- `// NATIVE-ONLY <片段>` 标记该片段只在本机后端成立，`BACKEND=c99` 时跳过
  （例如跨 TU 环检查 —— C99 后端只输出 C 源码，没有链接期）。

## 完整回归

主 CMake 只注册 c6c 用例（label `c6c` / `perf`，含 `regression-c6c`）与 `bench-http`；
tcc 侧的 `daily` / `regression` / `std-*` / `fstest-*` 用例不再注册。标签、超时、
互斥、日志与 `--rerun-failed` 都由 CTest 负责。下面的 `cmake --build ... --target`
是转发给 `ctest -R` 的兼容入口，语义完全相同；新代码直接用：

```sh
ctest --test-dir build -L c6c -LE perf --output-on-failure
ctest --test-dir build -L perf --output-on-failure
ctest --test-dir build -L regression-c6c -j 8 --output-on-failure
ctest --test-dir build -R '^bench-http$' --output-on-failure
```

```sh
cmake --build build --target fast          # c6c 当编译器的快速门禁（合并树 -j8 暖态 ≈85 s，含外部语料 c-testsuite / 上游 tests1·tests2）
cmake --build build --target check-all-c6c # c6c 当编译器的全量门禁（合并树 -j8 ≈221 s）：上面的 fast + 自举 fixpoint / std / tests / 诊断 / c99test / build-tcc / c6c99selfhost / kernelvmlinux 阶段 B
cmake --build build --target check-all-perf # 全量门禁 + 性能/内存门槛
cmake --build build --target errcheck      # errbase.def：钉号表本身和 C126/C127/C128 真的会报错
cmake --build build --target stdtest       # 标准库 std/ 全部模块的 -fsyntax-only 检查
cmake --build build --target std-demo      # 标准库集成示例（examples/wordcount.c6）
cmake --build build --target std-tour      # 新模块集成示例（examples/stdtour.c6，自带自检）
```

tcc 侧旧入口 `check-all` / `test-all` / `check-std-serial` / `check-aux` /
`test-plain` 只打印提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf`。
手动构建 `tcc/c6`（`cd tcc && make`；产物不随 CMake 安装/交付）后，可用
`C6_CC=tcc/c6 tests/regression.sh <用例>` 或 `make -C tcc/tests/tests2 tests2.all`
跑 tcc 侧回归；上游 `tests1`/`tests2` 语料闸门仍可用 c6c 的 `tests1-check` /
`tests2-check` 目标跑。

自举（编译器编译自己，产物在各用例的 `build/tests/<用例>/selfhost/`，
`cmake --build build --target c6-clean` 会一起删掉）：

```sh
cmake --build build --target selfhost          # c6c 路线：宿主 cc 引导 c6c -> c6c2 -> c6c3，逐字节 fixpoint
cmake --build build --target c6c99selfhost     # public C99 多文件自举：--split-c + 并行编译 stage2/stage3 + fixpoint
```

c6c 的两条自举路线都会把两次编译得到的目标文件/二进制 `cmp` 一遍（bootstrap fixpoint），
再用最终的 stage2/stage3 编译并运行一个小程序：只有逐字节相同、编出来的编译器真能编程序，
自举才算通过。手动 tcc 的 C99 自举步骤见 [c99-backend.md](../reference/c99-backend.md)。

`c6selfcheck` 是"变量必须初始化"那条规则最严格的回归测试，属于 tcc 侧旧用例（主 CMake
不再注册）：手动构建 `tcc/c6` 后，tcc 自己的源码也要满足它——把 `tcc/tcc.c` 拷成 `.c6`，
用 `-DC6_EXT` 编译一遍（原生目标文件 + C99 后端产物；带 `C6_EXT` 才会把扩展实现那半边
也纳入检查），再把编出来的编译器连起来跑 `-v`。两步编译都不许有诊断输出，出现警告即失败。

> 手动 tcc 切模式用 `cd tcc && make`（默认 `EXTRA-DEFS=-DC6_EXT`）或
> `cd tcc && make EXTRA-DEFS=`（上游 plain 模式）；`C6_EXT` 是编译期开关，切模式或换
> `CFLAGS` 后要全量重编（`make clean` / `make distclean`），不要混用带与不带 `C6_EXT`
> 的目标文件。主 CMake 不生成或同步 `tcc/` 的配置。

---

## 单元测试（`tests/unit/`）

`check-all-c6c` 和 `fast` 里的单元级检查只有一条：`unitcheck`，入口是
`tests/unit/run.sh`（`C6C=<被测编译器> ROOT=<仓库根>`）。它跑三块：

1. **编译器内置自测**：`--type-selftest`（类型表的 hash-consing / 补全 / 限定符）
   与 `--ir-selftest`（IR 记录的编解码与指纹）；
2. **IR dump 稳定**：两次 `--ir-demo` 的输出必须逐字节相同（IR 是契约，编码变了
   就是破坏兼容）；
3. **`tests/unit/cases/*.c6`**：每份是一个自断言程序，退出码 0 = 通过。同名
   `.meta` 里写 `backends=native c99 llvm` 时，runner 会把同一份断言在三个后端上
   各跑一遍（C99 要宿主 `cc`、LLVM 要 `clang` + `tcc/libtcc1.a`；后者由 `c6c-tcc-corpus`
   夹具生成，主 CMake 不安装 `libtcc`，缺了就如实 `SKIP`，不会假绿）。

加一条单元测试：把自断言的 `.c6` 放进 `tests/unit/cases/` 就行，**不用改
CMake，也不用改 CI**；要三后端覆盖就再写一个同名 `.meta`：

```sh
# tests/unit/cases/bf16.meta
backends=native c99 llvm
```

```sh
C6C=c6c/build/c6c ROOT=. tests/unit/run.sh     # 本地单跑
cmake --build build --target unitcheck         # CMake 里跑（check-all-c6c / fast 也走它）
```
