# c6 标准库 `std/`

> **状态**：现行 API · **索引**：[文档索引](README.md) · **用法**：[manual/](manual/) · **诊断/号段**：[reference/grammar.md](reference/grammar.md)（§8.1）
>
> 一句话：`std/` 的设计原则、每个模块的 API、写法约定，以及编译器层面已知限制。

标准库放在仓库根的 `std/` 下，**一个文件一个模块**，模块名就是它的路径：
`std/container/vec.c6` 声明 `module std.container.vec;`，消费侧写 `import std.container.vec;`（编译时把仓库
根放进 `-I`，或就在仓库根下编译）。

文件按领域分七个子目录，**目录是模块名的一部分**（改名就是移动文件，反之亦然）：

| 目录 | 领域 |
| --- | --- |
| `std/core/` | 基础：定宽类型、错误码、内存、数学、位运算、哈希、随机、数值工具（向量/统计/矩阵/插值） |
| `std/text/` | 文本：字符串视图与缓冲、格式化、UTF-8、ASCII、浮点、表格与自然排序 |
| `std/container/` | 容器与算法：向量、跨度、映射、集合、双端队列、优先队列、区间、排序、图、LRU、前缀树 |
| `std/os/` | 操作系统：流、文件系统与目录树、路径、环境变量、时间、命令行参数、子进程、临时文件、文件锁、内存映射 |
| `std/encoding/` | 编解码与压缩：Base64/Base85/十六进制/百分号、MD5/SHA-1/SHA-256/SHA-512、HKDF/PBKDF2、AES/ChaCha20/Poly1305、安全随机、DEFLATE/zlib/gzip/tar、位流、UUID、LZ4/RLE、hexdump、DER/ASN.1、HOTP/TOTP、GIF 的 LZW、RSA/ECDSA/X.509/WebPKI 验签 |
| `std/data/` | 数据格式与媒体：JSON、CSV、INI、TOML、XML、查询串/表单、Bencode、MessagePack、CBOR、PEM、WAV、PNG、ELF、ZIP、BMP/TGA/QOI/PNM 图像 |
| `std/net/` | 网络与 Web：TCP/UDP 套接字、本地套接字、DNS 报文与查询、HTTP 客户端与服务端骨架、路由、静态资源、会话、WebSocket 帧、IP/CIDR、URL、MIME |

```sh
./c6c/build/c6c -I . -I examples -o build/wordcount \
    examples/wordcount.c6 examples/wordcount/text.c6 \
    std/core/types.c6 std/core/err.c6 std/text/str.c6 std/container/sort.c6 \
    std/container/vec.c6 std/container/span.c6 std/text/fmt.c6 std/container/range.c6
```

> `import` 只带来**声明**：模块的函数体要把它自己的 `.c6` 文件一起编进程序。
> 上例里用到 `std/` 下哪个 `.c6` 就编哪个；`cmake --build build --target std-demo` 是这条命令的缩写。
>
> 模块之间有依赖：`std/container/vec.c6` 的 `sort`/`sort_lex` 用 `std/container/sort.c6` 的内核，
> 而 `std/container/sort.c6` 又 `import std.text.str`/`std.core.err`/`std.core.types`——所以用
> `std.container.vec` 时这几份正文都得在命令行上，漏了会报
> `unresolved reference to 'std__container__sort__sort_bytes'`。

**`std/core/`**（基础：类型、错误、内存、数学、位运算、哈希、随机、向量/统计/矩阵/插值）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/core/atomic.c6` | `std.core.atomic` | 原子操作与自旋锁（零分配、不依赖 pthread）：`Atomic`（i64）/`Atomic32`（int）的 `load`/`load_relaxed`、`store`/`store_release`、`add`/`sub`（新值）、`fetch_add`/`fetch_sub`（旧值）、`exchange`、`cas`（相等才换，失败回写当前值）、`and_with`/`or_with`/`xor_with`、`inc`/`dec`；屏障 `fence`/`fence_acquire`/`fence_release`；TAS 自旋锁 `SpinLock` 的 `spin_init`/`lock`/`try_lock`/`unlock`/`is_locked` |
| `std/core/bignum.c6` | `std.core.bignum` | 任意精度整数（1024 位、零分配）：`big_parse`/`big_parse_base`（2..36 进制）/`big_from_i64`/`big_from_u64`、`Big` 的 `add`/`sub`/`mul`/`div`/`mod`/`divmod`（截断除法）/`pow`（u32 指数）、`cmp`/`is_zero`/`is_neg`、`to_i64`/`to_u64`、`format`/`format_base`/`digits`；容量超限、除零、解析失败都给 `err` |
| `std/core/complex.c6` | `std.core.complex` | 复数 `Complex`（f64 实部/虚部）：`cplx`/`cplx_real`/`cplx_i`、`add`/`sub`/`mul`/`div`/`neg`/`conj`/`inv`/`scale`/`normalize`、`abs2`/`abs`（用 `std.core.math` 的 `sqrt`）、`pow_int`（快速幂，负指数取倒数）、`eq`/`near`/`is_finite`/`is_zero`；除零按 IEEE 给 inf/nan |
| `std/core/bits.c6` | `std.core.bits` | 位运算：`popcount32/64`、`parity32`、`clz32/64`、`ctz32/64`（0 输入给 32/64）、`rotl`/`rotr`、`bswap16/32/64`、`bit_get/set/clear/toggle`、`mask_low`/`mask_range`、`sign_extend`、`is_pow2_32/64` |
| `std/core/decimal.c6` | `std.core.decimal` | 十进制定点 `Dec`（i64、单位 1e-9，范围约 ±9.22e9）：`dec_parse`/`dec_from_i64`/`dec_from_f64`/`dec_from_units`、`add`/`sub`/`mul`/`mul_int`/`div`（乘除走 128 位中间值再按 half-up 收尾，不经过 double）、`round`（`DEC_TRUNC`/`DEC_HALF_UP`/`DEC_HALF_EVEN`/`DEC_FLOOR`/`DEC_CEIL`）、`to_i64`/`to_f64`、`format`（恰好 N 位小数）；溢出/除零/解析失败给 `err` |
| `std/core/crc.c6` | `std.core.crc` | 嵌入式校验（逐位、不带表）：CRC-8 的 `crc8_smbus`/`crc8_maxim`、CRC-16 的 `crc16_ccitt`/`crc16_xmodem`/`crc16_modbus`/`crc16_ibm`、`crc32c`；流式原语 `crc8_update`/`crc16_update`/`crc32_update`（poly 正规形式 + `refin`）；`fletcher16`/`lrc8`/`xor8`/`sum8`/`sum16` |
| `std/core/err.c6` | `std.core.err` | 错误码 `enum Error`（`OK`…`BUSY`，16 个）与 `msg()`/`msg_of()`/`is_ok()`；号段固定在 `0x6000` |
| `std/core/fixed.c6` | `std.core.fixed` | 定点：Q16.16 的 `Fix`（`fix_from_raw`/`fix_from_int`/`fix_from_frac`/`fix_from_f64`、`to_f64`/`to_int`/`round`/`floor`/`ceil`/`frac`/`abs`/`neg`、`add`/`sub`/`mul`/`div`/`sqrt`/`lerp`/`clamp`/`cmp`/`sin`/`cos`，溢出饱和）与 Q15 的 `Q15`（`q15_from_int`/`q15_from_f64`/`to_f64`/`mul`/`add_sat`/`sub_sat`） |
| `std/core/hash.c6` | `std.core.hash` | 哈希：FNV-1a 32/64（`fnv1a_bytes`/`fnv1a_cstr`/`fnv1a64_bytes`）、`crc32_bytes`、`adler32_bytes`，以及流式 `Hasher`（`hasher`/`update`/`digest`） |
| `std/core/math.c6` | `std.core.math` | 整数：`min`/`max`/`clamp`/`iabs`/`gcd`/`lcm`/`ipow`/`ipow_u64`/`imul_checked`/`sat_add`/`sat_mul`/`is_pow2`/`next_pow2`/`floor_div`/`mod`；浮点（不链 libm）：`sqrt`/`floor`/`ceil`/`trunc`/`round`/`fabs`/`nearly_eq`/`clamp_f64`/`fact` |
| `std/core/mem.c6` | `std.core.mem` | 借用式内存池 `Arena`（`alloc`/`alloc_array`/`reset`/`room`/`used`）、托管堆薄包装 `alloc_new`/`alloc_new_array`/`dealloc`、按元素的 `copy`/`fill`/`zero`/`swap`/`rotate`/`reverse_bytes`、`align_up`/`align_down`/`is_aligned` |
| `std/core/pool.c6` | `std.core.pool` | 定长块内存池 `Pool`（零分配、O(1)）：`pool_make`/`init`、`alloc`/`free`（拒绝池外/不对齐指针）、`contains`/`count`/`capacity`/`used`/`block_size`/`is_empty`/`is_full`/`reset`；块与基址按 8/16 字节对齐 |
| `std/core/rand.c6` | `std.core.rand` | xorshift64* 伪随机：`rand_seed` + `Rand` 方法 `next_u64`/`next_u32`/`below`（拒绝采样）/`int_range`/`int_range_incl`/`next_f64`/`next_bool`/`fill`/`shuffle`/`shuffle_int` |
| `std/core/rational.c6` | `std.core.rational` | 精确有理数 `Rat`（i64 分子/分母，始终最简、`den > 0`）：`rat_make`/`rat_from_i64`/`rat_parse`（`a/b` 或 `a`）、`add`/`sub`/`mul`/`div`/`inv`/`neg`/`abs`、`cmp`（连分数比较，交叉相乘会溢出也不经过 double）、`to_i64`/`to_f64`、`format`（`n/d`）；加减的中间分子溢出报 `err` |
| `std/core/types.c6` | `std.core.types` | 定宽类型 `u8…u64`/`i8…i64`、`usize`/`isize`、`f32`/`f64`、`byte`、`bool`，以及 `Limits`（`U8_MAX`…`I32_MIN`）/`Bool` 两个枚举 |
| `std/core/geometry.c6` | `std.core.geometry` | 二维/三维向量与矩形（纯值 f64，自由函数）：`Vec2` 的 `vec2`/`vec2_add`/`sub`/`scale`/`dot`/`cross`/`len`/`len_sq`/`norm`/`lerp`/`perp`，`Vec3` 的同一套加 `vec3_cross`，`Rect` 的 `rect`/`rect_area`/`rect_empty`/`rect_center`/`rect_contains`/`rect_intersects`/`rect_intersect`/`rect_union`/`rect_expand`，`clampf`/`deg2rad`/`rad2deg`；零向量单位化给 (0,0)，开方用牛顿迭代不链 libm |
| `std/core/interp.c6` | `std.core.interp` | 插值与缓动（纯函数）：`lerp`/`lerp_clamped`/`inv_lerp`/`remap`/`smoothstep`/`smootherstep`、`ease(kind, t)`（线性/quad/cubic/sine/out_back 共 11 种，端点严格 0→1）、`catmull_rom(p0,p1,p2,p3,t)`；除零与 a==b 时给 0，sin 用 15 阶泰勒不链 libm |
| `std/core/stats.c6` | `std.core.stats` | 描述统计（f64）：`Stats` 的 Welford 流式 `add`/`add_n`/`mean`/`variance`（样本）/`variance_pop`/`stddev`/`min`/`max`/`total`/`count`，一次性 `stats_median`/`stats_quantile`（就地排序 + 线性插值）/`stats_histogram`（左闭右开，右端点进最后一格）/`stats_corr`（Pearson）；空样本全给 0 |
| `std/core/matrix.c6` | `std.core.matrix` | 行主序矩阵（f64，调用方给缓冲）：`mat`/`mat_strided` 工厂 + `Mat` 的 `at`/`set`/`fill`/`identity`/`add`/`sub`/`scale`/`mul`/`transpose`/`trace`/`det(work)`/`solve(b,x,work)`；维度不匹配返回 0，参数错返回 -1，`det`/`solve` 用部分主元高斯消元（scratch 由调用方给） |

**`std/text/`**（文本：字符串视图与缓冲、格式化、UTF-8、ASCII、浮点转换）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/text/ascii.c6` | `std.text.ascii` | ASCII 判别与转换（零分配、零依赖）：`ascii_is_digit`/`is_alpha`/`is_alnum`/`is_space`/`is_print`/`is_punct`/`is_cntrl`、`ascii_digit_value`/`hex_value`/`hex_char`、`ascii_to_lower`/`to_upper`、原地 `ascii_lower`/`upper`、`ascii_cmp_nocase`/`eq_nocase` |
| `std/text/fmt.c6` | `std.text.fmt` | 定长格式化缓冲 `Buf@(N)`：`write_int`/`write_uint`/`write_u64`、`write_hex`/`write_hex64`/`write_bin`、`write_bool`/`write_ptr`、`write_pad`、拼接；数字转换原语 `digits_u32`/`digits_u64`/`digits_hex` 与 `std.text.strbuf` 共用 |
| `std/text/num.c6` | `std.text.num` | 浮点格式化与解析（不链 libm）：`fmt_f64`（固定位）、`fmt_f64_sci`（`%e`）、`fmt_f64_g`（`%g` 语义、去尾零）、`round_to`、`f64_is_nan`/`f64_is_inf`、`parse_f64`/`parse_f64_cstr`（inf/nan、`INVAL`/`PARSE`/`RANGE`） |
| `std/text/str.c6` | `std.text.str` | 字符串视图 `Str`（`char[:]` 的包装，不分配）与字面量宏 `S()`：切分 `split`/`lines`/`join`、查找 `find`/`last_find`/`contains`/`count_char`/`count_sub`、裁剪 `trim`/`trim_left`/`trim_right`、转换 `to_int`/`to_i64`（完整 I64_MIN..I64_MAX 十进制解析，错误码 1/2/3/4 与 `to_int`/`to_u64` 对齐，先判后乘不回绕）/`to_base`/`copy_upper`/`copy_lower`、`cmp`/`cmp_str`/`cmp_cstr`/`eq_ct`（常数时间逐字节比较，长度不等先返回 0）、`replace`/`split_once`、`hash` |
| `std/text/template.c6` | `std.text.template` | `{{name}}` 文本模板（零分配）：`tpl` 工厂、`Template` 的 `render`/`render_len`/`render_opt`/`vars`；名字两侧空白忽略、`{{{{` 输出字面量 `{{`、单独 `}}` 原样、缺变量严格 -1（`render_opt(..., 0)` 给空串）、值不递归展开、`vars` 去重收集名字、放不下不写半截 |
| `std/text/strbuf.c6` | `std.text.strbuf` | 会自己长大的字符缓冲 `StrBuf`（托管引用）：`write`/`write_cstr`/`push`、`write_int`/`write_u64`/`write_hex`、`reserve`/`truncate`/`clear`/`slice`/`cstr`（依赖 `std.text.fmt` 的数字原语） |
| `std/text/utf8.c6` | `std.text.utf8` | UTF-8 解码 `utf8_decode`（返回 1..4，拒绝过长编码/代理区/超范围/截断）、编码 `utf8_encode`、`utf8_valid`/`utf8_count`、`Rune` 与 `utf8_runes()` 迭代器 |
| `std/text/glob.c6` | `std.text.glob` | shell 风格 glob（零分配）：`Glob` 的 `match`/`match_path`/`has_magic`、`glob` 工厂、`*`/`?`/`[a-z]`/`[!…]`/`\` 转义；`match_path` 的 `*`/`?` 不跨 `/` |
| `std/text/semver.c6` | `std.text.semver` | 语义化版本 2.0.0：`semver_parse` 工厂、`Semver` 的 `compare`/`is_prerelease`/`format`；严格前导零/标识校验，构建标识不参与优先级 |
| `std/text/utf16.c6` | `std.text.utf16` | UTF-16 解码/编码/计数：`Utf16` 的 `decode`/`valid`/`count`、`utf16_encode`/`utf16_encoded_len`；代理对、BMP、非法代理与截断（零分配） |
| `std/text/ansi.c6` | `std.text.ansi` | ANSI 转义构造器 `Ansi`：`reset`/`bold`/`fg_basic`/`bg_basic`/`fg`/`bg`/`move`/`up`/`down`/`clear_screen`/`clear_line`/`hide_cursor`/`show_cursor`，满了置 `ok=0` |
| `std/text/natural.c6` | `std.text.natural` | 自然排序与人类可读化：`natural_cmp`/`natural_cmp_ci`（连续数字段按整数比较，前导 0 视为相等，超长数字段不溢出）、`humanize_bytes`/`parse_bytes`（1024 进制 `B/KiB/MiB/GiB/TiB`，一位小数、四舍五入）、`humanize_duration`/`parse_duration`（`1h 2m 3s`/`850ms`/裸数字按秒）、`humanize_int`（千分位，含 I64_MIN）；都写调用方缓冲、放不下不写半截 |
| `std/text/table.c6` | `std.text.table` | 按显示列宽对齐的表格：`table_make`、`Table` 的 `border`/`sep`/`pad` 与 `render`/`table_len`、`TBL_LEFT`/`TBL_RIGHT`/`TBL_CENTER`；列宽用 `std.text.width`（CJK 2 列），无表头/无边框/无竖线/紧贴都支持，先量再写 |
| `std/text/width.c6` | `std.text.width` | 终端显示宽度（Unicode 15.0）：`cp_width`、`text_width`/`text_width_checked`、按列裁剪补齐 `text_prefix_len`/`text_fit`/`text_pad`/`text_clip`；W/F 算 2 列、组合符/格式符 0 列、只在码点边界切 |
| `std/text/regex.c6` | `std.text.regex` | 回溯式正则（零分配、按码点）：`re_compile`/`re_compile_flags`（`RE_ICASE`/`RE_DOTALL`/`RE_MULTILINE`）、`Regex` 的 `find`/`find_from`/`match_at`/`matches`/`full`/`find_all`/`groups`/`is_valid`/`error_pos`、`Match` 的 `span`/`group`；`*`/`+`/`?`/`{m,n}`（懒惰后缀）、捕获与非捕获组、分支、字符类、`\d\w\s\b`、锚点；位置是字节、匹配按码点，容量上限见枚举 |
| `std/text/diff.c6` | `std.text.diff` | 行级差异：`diff_make`（Hirschberg LCS，时间 O(na*nb)、空间 O(nb)，工作区从 `Arena` 分）、`Diff` 的 `write_script`/`write_unified`/`script_len`/`unified_len`/`op_at` 与 `added`/`removed`/`same`；先剥公共前后缀，hunk 按 ctx 合并，放不下不写半截 |
| `std/text/fuzzy.c6` | `std.text.fuzzy` | 模糊匹配（按码点、零分配）：`lev_distance`/`lev_distance_max`/`lev_ratio`（千分比）、`damerau_distance`（OSA，相邻换位算 1）、`subsequence_match`/`subsequence_score`（连续与词首加分）、`fuzzy_best`（候选里挑最近的）；`FUZZY_MAX`=256 码点，超了给 -1 |
| `std/text/wrap.c6` | `std.text.wrap` | 按显示列折行与排版：`wrap_make`/`wrap_indented`、`Wrap` 的 `count`/`write`/`lines`、`text_indent`/`text_indent_len`/`text_center`/`text_center_len`；CJK 2 列、组合符 0 列、CJK 之间可直接断行、超长词按码点硬切（`WRAP_BREAK_LONG`）；先量再写，放不下不写半截 |

**`std/container/`**（容器与算法：向量、跨度、映射、集合、双端队列、优先队列、区间、排序）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/container/deque.c6` | `std.container.deque` | 环形缓冲双端队列 `Deque@T`（托管引用）与 `DIter@T`：`push_back`/`push_front`/`pop_back`/`pop_front`、`first`/`last`/`at`/`get`/`set`/`reserve`/`clear` |
| `std/container/chan.c6` | `std.container.chan` | 有界通道（CSP 风格，缓冲由调用方给）：`chan_init`（`buf`/`cap`/`esize`）、`send`/`recv`（满/空阻塞）、`try_send`/`try_recv`（不阻塞）、`send_ms`/`recv_ms`（限时，1/0/-1）、`close_chan`（幂等，关后 sender 立刻失败、receiver 取完剩余再失败）、`count`/`capacity`/`is_empty`/`is_full`/`is_closed`/`sent_count`/`recv_count`；元素按字节块拷贝（`esize`），int/指针/结构体都能过；正文依赖 `std.os.sync` |
| `std/container/map.c6` | `std.container.map` | 开放寻址哈希表 `Map@(K, V)`、`Entry@(K, V)`、`Iter@(K, V)`：`put`/`get`/`get_or`/`set`/`put_new`/`remove`/`clear` |
| `std/container/pqueue.c6` | `std.container.pqueue` | 二叉堆 `PQueue@T`（托管容器）：`push`/`pop`/`peek`/`push_pop`/`heapify`/`clear`、`count`/`capacity`/`is_empty`/`is_valid`、`init`/`set_cmp`/`set_max`（比较器与 `std.container.sort` 的 `cmp_int`/`cmp_str` 通用） |
| `std/container/range.c6` | `std.container.range` | 能被 `foreach` 吃掉的区间 `Range`/`StepRange` |
| `std/container/set.c6` | `std.container.set` | 哈希集合 `Set@K`（`std.container.map` 的薄包装）与 `SetIter@K`：`add`（1 新增 / 0 已存在）/`remove`/`has`/`count`/`capacity`/`reserve`/`clear`/`iter` |
| `std/container/sort.c6` | `std.container.sort` | 比较器驱动的排序与查找：`sort_bytes`/`sort_int`/`sort_u32`/`sort_f64`（稳定归并 + 小数组插入）、`find_bytes`/`find_int`/`find_u32`、`lower_bound_int`/`upper_bound_int`、`cmp_int`/`cmp_u32`/`cmp_f64`/`cmp_int_desc`、`is_sorted_int` |
| `std/container/bitset.c6` | `std.container.bitset` | 借用调用方 `u64` 缓冲的位集合 `Bitset`：`set`/`clear`/`toggle`/`bit`/`count`/`first_set`/`next_set`、`set_all`/`clear_all`、`union_with`/`intersect_with`/`difference_with`/`toggle_with`/`equals`/`copy_from` |
| `std/container/list.c6` | `std.container.list` | 侵入式双向链表 `List`/`ListNode`：`init`/`push_back`/`push_front`/`pop_front`/`pop_back`/`remove`/`clear`/`contains`、`ListIter` 的 `has`/`next` |
| `std/container/ring.c6` | `std.container.ring` | 借用调用方数组的固定容量环形队列 `Ring`：`ring_make`、`push`（满不覆盖）/`pop`/`peek`/`at`/`clear`、`count`/`capacity`/`is_empty`/`is_full` |
| `std/container/span.c6` | `std.container.span` | 别人内存上的窗口 `Span@T`（纯值，零拷贝） |
| `std/container/graph.c6` | `std.container.graph` | 邻接表图（前向星，借用调用方数组）：`graph_init`/`add_edge`、`Graph` 的 `bfs`（无权最短路）/`dfs`（迭代前序，显式栈）/`toposort`（Kahn，有环返回 0）/`components`（并查集弱连通分量）/`dijkstra`（非负权 + `prev` 回溯链）；队列/栈/工作区都由调用方给 |
| `std/container/lru.c6` | `std.container.lru` | LRU 缓存（链式哈希表 + 双向链表，O(1)）：`lru_init`、`Lru` 的 `get`（命中挪到头部）/`peek`（不动顺序）/`put`（满了淘汰尾部）/`remove`/`clear`/`size`/`capacity`/`is_empty`；`hits`/`misses`/`evicts` 统计；数组全由调用方给 |
| `std/container/strmap.c6` | `std.container.strmap` | 只读字符串键索引 `StrMap`（借用调用方 `char[:]` keys 与 `int` slots，零分配、不复制键，FNV-1a 64 开放寻址 + 线性探测）：`strmap_slots_for(nkeys)` 给 >=2*nkeys 的最小 2 的幂（空表/超限 0）、`build(keys, nkeys, slots, cap)`（重复 key 整表 `INVAL` 失败并复位为未构建、不留半张表）、`get`（命中下标/未命中 -1，探测上限 cap 防坏表死循环）/`count`/`has`/`key_at`；不删除/不扩容/不排序，键字节生命周期由调用方保证 |
| `std/container/region.c6` | `std.container.region` | 半开区间 `[lo, hi)` 集合：`region_init`、`Region` 的 `add`（重叠与相邻合并、失败不改内容）/`contains`（二分）/`overlaps`（相邻不算）/`find_gap`（第一个够长的空隙，带溢出保护）/`total`/`count_region`/`clear`；i64 坐标、允许负数 |
| `std/container/trie.c6` | `std.container.trie` | 字节前缀树（节点池由调用方给）：`trie_init`、`Trie` 的 `put`（新键 1/覆盖 0/池满 -1）/`get`/`has_prefix`/`remove`（只清词尾标记）/`clear`/`size`/`node_count`；键是任意字节序列（含 `\0`，长度显式传） |
| `std/container/vec.c6` | `std.container.vec` | 会长的数组 `Vect@T`（托管引用，`new` 出来）与 `Iter@T`：`push`/`pop`、`insert`/`remove_at`/`truncate`、`first`/`last`、`index_of`/`contains`、`reverse`、`slice`/`extend`、`sort`/`sort_lex`、`each`/`filter`/`fold` |

**`std/os/`**（操作系统：流、文件系统与目录树、路径、环境变量、时间、临时文件、锁、内存映射）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/os/env.c6` | `std.os.env` | 环境变量与命令行（POSIX）：`env_get`/`env_has`/`env_set`/`env_unset`、`env_home`/`env_tmpdir`/`env_path`/`env_user`、`env_get_int`/`env_get_u64`/`env_get_bool`、`env_args`/`env_argc`/`env_arg`/`env_prog` |
| `std/os/fs.c6` | `std.os.fs` | POSIX 文件系统元数据与目录：`StatInfo`、`fs_stat`/`fs_lstat`/`fs_exists`/`fs_is_dir`/`fs_is_file`/`fs_size`、`fs_mkdir`/`fs_mkdir_p`/`fs_remove`/`fs_rmdir`/`fs_rename`、`fs_getcwd`/`fs_chdir`、零分配 `Dir` 遍历、`fs_write_atomic(dir, path, data, mode)`（同目录 `O_EXCL` 临时文件 → 写全 → `fsync(tmp)` → `rename` → `fsync(dir)` 最佳努力；`fsync(tmp)` 失败不 rename 并清临时文件，任何失败路径都不留半成品，空路径/空数据 `INVAL`、路径超长 `RANGE`、IO 失败 `IO`） |
| `std/os/io.c6` | `std.os.io` | 文件与标准流：`Reader`（`read_line`/`read_all`/`read_bytes`/`seek_to`/`tell`/`eof`/`close`）、`Writer`（`write_line`/`write_bytes`/`write_slice`/`flush`/`close`）、零分配的按行迭代 `CFile`（`has`/`next`）；调用一律写 `pr->read_line(...)` |
| `std/os/path.c6` | `std.os.path` | POSIX 路径：`path_base`/`path_dir`/`path_ext`/`path_stem`/`path_is_abs`/`path_has_ext`/`path_split`、`path_join`/`path_normalize`（写调用方缓冲，放不下返回 -1 且不写半截） |
| `std/os/args.c6` | `std.os.args` | 命令行选项解析（零分配、按规格表迭代）：`args_open` + `Args.next(specs, n, &arg)`、`ArgSpec`（长名/短名/`has_value`）、`Arg` 的 `kind`/`spec`/`name`/`value`/`index`、`args_find`、`Args.positional_count`；`--name=value`、`--name value`、`-n value`、`-n=value` 都认，`--` 之后全按位置参数，未知选项/开关带值/缺值分别报 `ARG_EUNKNOWN`/`ARG_EMISSING` |
| `std/os/proc.c6` | `std.os.proc` | 子进程（POSIX、零分配）：`proc_run`（fork+execvp+wait）、`proc_spawn`/`proc_wait`、`proc_run_sh`（`/bin/sh -c`，命令串 4KB 上限）、`proc_which`（带 `/` 直接查，否则按 `PATH`）；`ProcStatus` 拆出 `exited`/`exit_code`/`signaled`/`signal`，命令找不到按 shell 惯例退出码 127 |
| `std/os/sync.c6` | `std.os.sync` | 阻塞式同步原语（pthread 薄封装，值类型）：`Mutex`（`init`/`destroy`/`lock`/`try_lock`/`unlock`）、`Cond`（`wait`/`wait_ms`/`signal`/`broadcast`）、`RWLock`（`rdlock`/`try_rdlock`/`wrlock`/`try_wrlock`/`unlock`）、`Once`（`call(fn)` 只跑一次）、`Semaphore`（`init(v)`/`wait`/`try_wait`/`wait_ms`/`post`/`value`）、`Barrier`（`init(n)`/`wait`）；会失败返回 1/0，限时等待 1/0/-1 |
| `std/os/thread.c6` | `std.os.thread` | 线程身份与线程池：`thread_self`/`thread_equal`、`cpu_count`、`thread_yield`、`thread_set_name`；`ThreadPool` 的 `start(workers, jobs, cap)`（worker 上限 `POOL_MAX`=32）、`submit`（满时背压）/`try_submit`、`wait`（等空闲，之后还能继续投）、`stop`（join 全部 worker、幂等）、`pending`/`running`/`done`/`workers`/`is_started`；任务函数 `void (*fn)(void *)`，worker 是裸 pthread |
| `std/os/tty.c6` | `std.os.tty` | 终端（termios 薄封装，零分配）：`is_tty(fd)`、`size(fd, &rows, &cols)`/`width`/`height`/`set_size`（`TIOCGWINSZ`/`TIOCSWINSZ`）、`TtyMode`（`raw(fd)` 进原始模式、`restore()` 恢复、`is_active()`）；对非终端 `raw` 返回 0，失败不动输出参数 |
| `std/os/signal.c6` | `std.os.signal` | 信号（POSIX 薄封装）：`install(sig, handler)`（`sigaction` + `SA_RESTART`）、`ignore`/`reset`、`block`/`unblock`/`is_blocked`/`is_pending`（`sigprocmask`/`sigpending`）、`send_self`（`raise`）/`send_to`（`kill`）、`signal_name`/`signal_number`（20 个常用信号，带不带 `SIG` 前缀都认）；名字统一成动词，避免和 libc 的 `signal`/`raise`/`kill` 撞名 |
| `std/os/pipe.c6` | `std.os.pipe` | 匿名管道（`pipe(2)`）：`Pipe` 的 `init`/`init_nonblock`、`read_bytes`（`0`=EOF、`-1`=错误）、`read_exact`、`write_bytes`（返回实际字节数）、`set_nonblock`、`close_read`/`close_write`/`close_all`、`read_fd`/`write_fd`/`is_open`、`would_block()`；读写都重试 `EINTR`，fd 带 `FD_CLOEXEC` |
| `std/os/poll.c6` | `std.os.poll` | 多路等待（`poll(2)`）：`PollSet`（`POLL_MAX`=32 个槽，零分配）的 `init`/`add`（同 fd 改事件）/`modify`/`remove_fd`/`find`/`count`/`wait`（`<0` 永远等、`0` 立刻、`>0` 毫秒；返回就绪个数）/`is_ready`/`ready`/`fd_at`/`clear_ready`，单 fd 的 `wait_readable`/`wait_writable`/`wait_any`（1/0/-1）；事件位 `EVENT_READ`/`EVENT_WRITE`/`EVENT_ERROR`/`EVENT_HUP`/`EVENT_INVALID` |
| `std/os/time.c6` | `std.os.time` | `now_ns`/`now_ms`/`now_unix`/`now_unix_ms`、`sleep_ms`/`sleep_ns`、`Duration` 拆分与 `d.format(buf, cap)`、`Civil` 日历换算 `civil_from_unix`/`c.to_unix()`/`c.format(...)`，不依赖 localtime |
| `std/os/walk.c6` | `std.os.walk` | 目录树递归遍历与删除（在 `std.os.fs` 的单层 `Dir` 之上，零分配）：`walk`/`walk_stat`（`WalkOpts` 的 `max_depth`/`follow_links`/`visit_dirs`、`WalkStats` 的文件/目录/字节/链接计数）、回调 `int (*)(path, StatInfo *, depth, ud)` 返回 1 继续 / 0 跳过子树 / -1 中止；`remove_tree` 后序删除；路径 512 字节、深度上限 32 |

| `std/os/sysinfo.c6` | `std.os.sysinfo` | 系统信息：`si_uname` 给 `sysname`/`release`/`machine`/`nodename`/`version`（视图指向模块静态缓冲区）、`si_uptime`（整秒）、`si_loadavg`（1/5/15 分钟，参数可传 0）、`si_ncpu`、`si_pagesize` |
| `std/os/resource.c6` | `std.os.resource` | 资源限制与用量：`rl_get`/`rl_set`（`RL_CPU`/`RL_FSIZE`/`RL_DATA`/`RL_STACK`/`RL_CORE`/`RL_NOFILE`/`RL_AS`/`RL_MEMLOCK`，`RL_INFINITY` 映射无限）、`ru_get(RU_SELF|RU_CHILDREN)` 给毫秒级 CPU 时间、峰值 RSS、缺页、块 IO、上下文切换，`ru_nice` |
| `std/os/user.c6` | `std.os.user` | 用户与组：`user_by_uid`/`user_by_name`/`user_current` 给 `uid`/`gid`/`name`/`dir`/`shell`，`group_by_gid` 给 `gid`/`name`；查不到返回 0、出错 -1；走 libc 的 NSS，裸机不可用 |
| `std/os/pty.c6` | `std.os.pty` | 伪终端：`pty_open` 给一对 master/slave，`pty_spawn(argc, argv)` fork 子进程（`setsid` + `TIOCSCTTY` + dup2 到 0/1/2 + `execvp`），`pty_send`/`pty_recv`（`poll` 带超时，0 超时 / -1 出错）、`pty_size`/`pty_resize`（`TIOCSWINSZ`）、`pty_reap`、`pty_finish`（还活着先 SIGTERM） || `std/os/temp.c6` | `std.os.temp` | 临时文件与目录（`mkstemp`/`mkdtemp` 薄封装，零分配）：`temp_file`/`temp_file_named`（默认前缀 `c6-`、目录空则 `$TMPDIR` 或 `/tmp`）、`temp_dir`/`temp_dir_in`、`TempFile` 的 `ok`/`path`/`fd`/`write_all`/`close_file`/`remove`；创建的文件 0600 且带 `FD_CLOEXEC`，不会自动删除 |
| `std/os/lock.c6` | `std.os.lock` | 文件建议锁（`fcntl` 记录锁）：`lock_open` 工厂 + `FileLock` 的 `ok`/`fd`/`acquire(exclusive, wait_ms)`/`try_acquire`/`release`/`is_held`/`close_file`；`wait_ms < 0` 阻塞、`0` 只试一次、`>0` 按 5ms 重试到超时，返回 1/0/-1；整文件锁，按进程合并（测互斥要开子进程） |
| `std/os/mmap.c6` | `std.os.mmap` | 文件/匿名映射（`mmap(2)`）：`map_file(path, writable)`（可写用 `O_RDWR`+`MAP_SHARED`，否则 `O_RDONLY`+`MAP_PRIVATE`，空文件是坏映射）/`map_anon(len)`（清零）、`Map` 的 `ok`/`data`/`size`/`can_write`/`is_anon`/`fd`/`sync`/`read_at`/`write_at`/`unmap`；`read_at`/`write_at` 做边界检查，`unmap` 可重复 |

**`std/encoding/`**（编解码与压缩：Base64/十六进制/百分号、MD5/SHA-1/SHA-256/SHA-512、HKDF/PBKDF2、AES/ChaCha20/Poly1305、安全随机、DEFLATE/zlib/gzip/tar、位流、UUID、RSA/ECDSA/X.509/WebPKI 验签）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/encoding/base64.c6` | `std.encoding.base64` | Base64（RFC 4648）标准表与 URL 安全表：`b64_encode`/`b64_decode`、`b64url_encode`/`b64url_decode`、显式表与填充的 `b64_encode_ex`/`b64_decode_ex`/`b64_decoded_len`/`b64_encoded_len`、`b64_valid`、就地 `b64_decode_inplace`/`b64url_decode_inplace`（跳过空白、严格填充、放不下不写半截）、严格标准表判据 `b64_strict_valid`（1/0）与 `b64_strict_decoded_len`（合法给 >0 字节数，否则 -1；与 `b64_decoded_len(s,0,1)` 对平）：只认标准表、无空白、拒 URL-safe、len%4==0、尾部 0..2 个 `=` 且尾字符未用低位必须为 0（canonical，`Zg==` 收 `Zh==` 拒），空输入按非法处理 |
| `std/encoding/base32.c6` | `std.encoding.base32` | Base32（RFC 4648）：`b32_encode`/`b32_decode`/`b32hex_encode`/`b32hex_decode`、`b32_encode_ex`/`b32_decode_ex`（显式表与填充策略）、`b32_encoded_len`/`b32_decoded_len`/`b32_valid`；解码跳过空白、接受省略填充与小写，拒绝非零填充位 |
| `std/encoding/base85.c6` | `std.encoding.base85` | Ascii85（Adobe）与 Z85（ZeroMQ）：`a85_encode`/`a85_decode`、`a85_encoded_len`/`a85_decoded_len`/`a85_valid`（`z` 简写、部分组 n+1 字符、解码跳空白、`~>` 终止、溢出/非法字符拒绝）；`z85_encode`/`z85_decode`/`z85_valid`/`z85_encoded_len`/`z85_decoded_len`（长度必须 4/5 的倍数、严格字母表） |
| `std/encoding/base58.c6` | `std.encoding.base58` | Bitcoin Base58：`b58_encode`/`b58_decode`、`b58_encoded_len`（上界）/`b58_max_decoded_len`/`b58_valid`；前导零写 `1`，解码拒绝歧义字符 |
| `std/encoding/varint.c6` | `std.encoding.varint` | LEB128：`uvarint_encode`/`uvarint_decode`、`svarint_encode`/`svarint_decode`、`zigzag_encode`/`zigzag_decode`、`*_encoded_len`；解码返回 1/0/-1（成功/截断/非法） |
| `std/encoding/bitbuf.c6` | `std.encoding.bitbuf` | 位级读写器（零分配、MSB 先）：`bw_open`/`put`/`put_u64`/`put_bit`/`align`/`put_bytes`/`patch`（回填不改游标）、`br_open`/`get`/`get_u64`/`get_bit`/`peek`/`skip`/`align`/`get_bytes`、`bit_count`/`byte_count`/`ok`/`remaining`/`eof` |
| `std/encoding/codec.c6` | `std.encoding.codec` | 文本编码（写调用方缓冲）：Base64 `b64_encode`/`b64_decode`/`*_len`（接受省略填充与空白）、十六进制 `hex_encode`/`hex_decode`/`*_len`、百分号 `pct_encode`/`pct_decode`/`*_len`（`+` 可选） |
| `std/encoding/hexdump.c6` | `std.encoding.hexdump` | hexdump 文本与反向解析：`hex_opts`、`hexdump`/`hexdump_len`（width 1..64、`upper`、`ascii` 列、`base` 偏移；不足一行补空格、不可打印字节写 `.`）、`hexundump`（行首 8 位十六进制 + 空白当偏移，遇到 `|` 跳过 ASCII 列；奇数位/非法字符/放不下返回 -1） |
| `std/encoding/frame.c6` | `std.encoding.frame` | 串行分帧（零分配，写调用方缓冲）：COBS 的 `cobs_max_len`（上界）/`cobs_encoded_len`（精确）/`cobs_encode`/`cobs_decode`/`cobs_encode_frame`/`cobs_decode_frame`，SLIP（RFC 1055）的 `slip_encoded_len`/`slip_encode`/`slip_decode`/`slip_encode_frame`/`slip_decode_frame`；坏 code 字节、截断/非法转义、负载里的分隔符都拒绝，失败时不写半截 |
| `std/encoding/lz4.c6` | `std.encoding.lz4` | LZ4 块压缩/解压（零分配）：`lz4_compress`（调用方给 `int[lz4_table_size()]` 哈希表）/`lz4_decompress`/`lz4_compress_bound`；兼容标准 LZ4 块格式（结尾 5 字节字面量、最后匹配不早于结尾前 12 字节），坏偏移/截断/放不下都返回 -1 |
| `std/encoding/rle.c6` | `std.encoding.rle` | PackBits 游程（`rle_encode`/`rle_decode`/`rle_encoded_len`/`rle_decoded_len`/`rle_bound`，控制字节 0..127 字面量、129..255 重复、128 no-op，单段 ≤128）与一阶差分 `delta_encode`/`delta_decode`（模 256，和 RLE/LZ4 组合用） |
| `std/encoding/sha1.c6` | `std.encoding.sha1` | SHA-1 与 HMAC-SHA1（FIPS 180-4 / RFC 2104，零分配）：`sha1_new`/`init`/`update`/`final`、一次性 `sha1`/`sha1_hex`、`hmac_sha1`/`hmac_sha1_hex`、常数时间 `sha1_eq`；用于协议互操作（WebSocket 握手、git 对象名、HTTP Digest），抗碰撞请用 `std.encoding.sha256` |
| `std/encoding/sha256.c6` | `std.encoding.sha256` | SHA-256 与 HMAC-SHA256（FIPS 180-4 / RFC 2104）：`Sha256` 的 `init`/`update`/`final`、一次性 `sha256`/`sha256_hex`、`hmac_sha256`/`hmac_sha256_hex`、常数时间 `sha256_eq` |
| `std/encoding/md5.c6` | `std.encoding.md5` | MD5（RFC 1321，零分配）：`Md5` 的 `init`/`update`/`final`、一次性 `md5`/`md5_hex`、常数时间 `md5_eq`；小端 32 位字、64 步四轮，T 表按 `sin(i+1)` 生成；**只用于校验和/兼容格式**，碰撞是分钟级的 |
| `std/encoding/sha3.c6` 24 | sha3 2 + str 22 |
| `std/encoding/blake2s.c6` 24 | blake2s 2 + str 22 |
| `std/encoding/crc32c.c6` 24 | crc32c 2 + str 22 |
| `std/encoding/xxhash.c6` 24 | xxhash 2 + str 22 |
| `std/encoding/sha512.c6` | `std.encoding.sha512` | SHA-512 / SHA-384 与 HMAC-SHA-512（FIPS 180-4 / RFC 2104，零分配）：`Sha512` 的 `init`/`init384`/`update`/`final`（128 位长度计数）、一次性 `sha512`/`sha384`/`sha512_hex`/`sha384_hex`、`hmac_sha384`/`hmac_sha512`/`hmac_sha512_hex`、常数时间 `sha512_eq`；80 轮、64 位字，旋转借 `std.core.bits` |

| `std/encoding/sha3.c6` | `std.encoding.sha3` | SHA-3 / SHAKE（Keccak-f1600 海绵，零分配）：`Sha3` 的 `sha3_init(224/256/384/512)`/`sha3_update`/`sha3_final`、`shake_init(128/256)` + `shake_out`（可连续挤任意长度）、一次性 `sha3_hash`；填充 0x06（SHA-3）/0x1F（SHAKE），rate = 200-2·输出字节 |
| `std/encoding/blake2s.c6` | `std.encoding.blake2s` | BLAKE2s（32 位，输出 1~32 字节）：`Blake2s` 的 `blake2s_init(outlen)`/`blake2s_update`/`blake2s_final(dst,outlen)` 与一次性 `blake2s_hash`；参数块只填输出长度（无 key/salt/personal） |
| `std/encoding/crc32c.c6` | `std.encoding.crc32c` | CRC-32C（Castagnoli，反射多项式 0x82F63B78）：一次算完的 `crc32c`/`crc32c_str`，裸寄存器分段的 `crc32c_update`（初值 0xFFFFFFFF、自己末取反）；256 项表惰性生成 |
| `std/encoding/xxhash.c6` | `std.encoding.xxhash` | xxHash：一次性 `xxh32`/`xxh64`（带种子）与流式 `Xxh32`/`Xxh64`（`init`/`update`/`digest`，`digest` 可重复调用）；按官方规格 16/32 字节 stripe + avalanche；不做 XXH3/XXH128 || `std/encoding/punycode.c6` | `std.encoding.punycode` | Punycode（RFC 3492）：`punycode_encode`/`punycode_decode`/`punycode_encoded_len`/`punycode_decoded_len`；IDNA 的 A-label 层 `idna_encode`/`idna_decode`/`idna_encoded_len`/`idna_decoded_len`（`xn--`、Unicode 句点、63/255 字节上限） |
| `std/encoding/uuid.c6` | `std.encoding.uuid` | UUID（RFC 9562/4122）：`uuid_v4`/`Rand` 的 `v4_seeded`、`uuid_v7`/`uuid_v7_at`/`time_v7`、`v5` 与四个预定义命名空间 `uuid_ns_dns`/`uuid_ns_url`/`uuid_ns_oid`/`uuid_ns_x500`、`uuid_parse`、`Uuid` 的 `format`/`format_simple`/`format_upper`、`version`/`variant`/`eq`/`uuid_nil`/`is_nil` |
| `std/encoding/hkdf.c6` | `std.encoding.hkdf` | HKDF（RFC 5869，基于 HMAC-SHA-256，零分配）：`hkdf_extract`/`hkdf_expand`/`hkdf`（一步版）；salt 为空按 32 个零字节、expand 上限 255*32=8160 字节（计数器只有一字节）、`out_len == 0` 是合法空操作；返回 0/-1 |
| `std/encoding/pbkdf2.c6` | `std.encoding.pbkdf2` | PBKDF2-HMAC-SHA-1 / SHA-256（RFC 2898/8018，零分配）：`pbkdf2_sha1`/`pbkdf2_sha256`；每块 `U(1)=HMAC(P, S 拼上 INT(i))`、`U(j)=HMAC(P,U(j-1))`、`T=xor(U(1..iters))`；`iters <= 0`、空输出返回 -1，口令/盐传 0 当空串，输出长度不限（块号按需递增） |
| `std/encoding/aes.c6` | `std.encoding.aes` | AES 分组密码（FIPS 197）：`aes_key(key, 16/24/32)` 工厂 + `Aes` 的 `ok`/`rounds`/`encrypt_block`/`decrypt_block`/`ctr_xor`；10/12/14 轮，S 盒/逆 S 盒/Rcon 由 GF(2^8) 生成，CTR 按整 16 字节大端计数器递增；只给分组原语与未认证的 CTR |
| `std/encoding/chacha20.c6` | `std.encoding.chacha20` | ChaCha20 流密码（RFC 8439）：`chacha20_block(key32, nonce12, counter, out64)`、`chacha20_xor(key32, nonce12, counter, in, n, out)`（允许 `in == out`、跨块自动递增计数器）；12 字节 nonce、32 位计数器，20 轮 = 10 个双轮，旋转借 `std.core.bits` |
| `std/encoding/poly1305.c6` | `std.encoding.poly1305` | Poly1305 一次性 MAC（RFC 8439 §2.5）：`poly1305_init(key32)` 工厂 + `Poly1305` 的 `ok`/`update`/`final`、一次性 `poly1305_mac`；5×26 位肢体做 130 位模运算（u64 乘积、无 128 位整数），key clamp 折进掩码；**同一把 key 只能用一次** |
| `std/encoding/random.c6` | `std.encoding.random` | 操作系统安全随机（`/dev/urandom`）：`rand_bytes`/`rand_u64`/`rand_below(bound, out)`（掩码 + 拒绝采样，不用取模）/`rand_hex(out, bytes)`；每次调用 open/close 设备、不缓存 fd，返回 1/0 |
| `std/encoding/deflate.c6` | `std.encoding.deflate` | DEFLATE（RFC 1951，零分配）：`inflate` 完整支持 stored / 固定 Huffman / 动态 Huffman 三种块（回溯直接读输出缓冲，无额外窗口）、`deflate_stored`（不压缩但一定合法）、`deflate_fixed`（贪心 LZ77 + 固定 Huffman，4096 槽单候选哈希表在栈上）、`deflate_bound`；坏块/截断/放不下返回 -1 |
| `std/encoding/zlib.c6` | `std.encoding.zlib` | zlib 容器（RFC 1950）：`adler32`/`adler32_update`（模 65521）、`zlib_compress`（`78 01` 头 + DEFLATE + Adler-32 大端）、`zlib_decompress`（校验 CM/CINFO/FCHECK/FDICT 与尾部校验和）、`zlib_bound`；不支持预设字典 |
| `std/encoding/gzip.c6` | `std.encoding.gzip` | gzip 容器（RFC 1952）：`gzip_crc32`（IEEE 反射多项式）、`gzip_compress(in,n,out,cap,mtime)`（10 字节头 + DEFLATE + CRC-32/ISIZE 小端）、`gzip_decompress`（跳过 FEXTRA/FNAME/FCOMMENT/FHCRC 并校验页脚）、`gzip_bound`；只读单成员 |
| `std/encoding/tar.c6` | `std.encoding.tar` | tar 归档（ustar，零分配）：`tar_reader` + `TarReader.next`（checksum 校验、prefix/name 拼接、数据视图、截断/非法八进制 -1、`error_at`）、`tar_writer` + `add_file`/`add_dir`/`finish`（八进制字段、512 对齐、结尾两个零块）；不压缩 |
| `std/encoding/asn1.c6` | `std.encoding.asn1` | DER/ASN.1 读取器（零分配）：`asn1`/`asn1_sub` 造读取器，`next`/`peek` 切出 `Asn1Tag`（class/constructed/tag/内容偏移/长度），支持多字节 tag 号与 0x81..0x84 长长度、拒绝不定长与越界；`view`/`asn1_string` 给内容视图，`asn1_int`（1..8 字节二补码）/`asn1_oid`（点分十进制）/`asn1_bits`（跳过 unused 字节）/`asn1_time`（UTCTime/GeneralizedTime 归一成 6 个整数） |
| `std/encoding/otp.c6` | `std.encoding.otp` | 一次性口令（RFC 4226 / 6238，零分配）：`hotp(secret, slen, counter, digits)`、`totp(secret, slen, unix_time, step, digits)`、`otp_format`（定宽补零）、`otp_verify_totp`（前后各 `window` 步、常量时间比较）；HMAC-SHA-1 动态截断，位数 4..9，密钥是原始字节（Base32 先走 `std.encoding.base32`） |
| `std/encoding/lzw.c6` | `std.encoding.lzw` | GIF 变体的 LZW（零分配）：`lzw_gif_decode(src, n, out, cap, min_code)`（LSB 先、clear/eoi、码宽 2..12 位、码值越界/截断/放不下返回 -1）与 `lzw_gif_encode`（贪心最长匹配 + 线性扫字典，字典满时发 clear）；不处理 TIFF/Unix compress 的 MSB 变体 |
| `std/encoding/snappy.c6` | `std.encoding.snappy` | Snappy 块格式（零分配）：`snappy_decode` 认全部四种元素（字面量、三种复制，含重叠复制），严格校验长度前缀/越界/截断；`snappy_encode` 用调用方给的 16 KB 哈希表做贪心匹配（传 0 则退化成整块字面量，仍是合法流）——一次匹配最长 64 字节，够快不追求最好；`snappy_max_encoded` 给 `32 + n + n/6` 上界；不做 framed 分帧与 CRC-32C |
| `std/encoding/hpack.c6` | `std.encoding.hpack` | HPACK 头压缩（RFC 7541，零分配）：`hpack_init`（动态表区 + arena 都由调用方给）工厂 + `Hpack` 的 `err`/`why`/`size`/`count`/`max`/`set_max`，整数 `hpack_int_put`/`hpack_int_get`（1..8 位前缀），字符串 `hpack_str_put` 与 Huffman `hpack_huff_len`/`hpack_huff_encode`/`hpack_huff_decode`（MSB-first、末尾补 1、拒绝 EOS），表 `hpack_static`/`hpack_index`/`hpack_field_size`，整块 `hpack_put_block`/`hpack_decode_block`；编码策略 `HPACK_AUTO`/`HPACK_NO_INDEX`/`HPACK_NEVER`，编码端**不**往动态表里插（解码端按对端的增量索引插），`authorization`/`cookie`/`set-cookie`/`proxy-authorization` 强制 never-indexed，头名自动转小写 |
| `std/encoding/rsa.c6` | `std.encoding.rsa` | RSA 公钥验签（PKCS#1 v1.5 / RSASSA-PSS，SHA-256/384/512，零分配）：`RsaPub` 的 `init(n,e)`/`verify_pkcs1_v15(hash,msg,sig)`/`verify_pkcs1_v15_ws(&work,...)`/`verify_pss(hash,salt,msg,sig)`/`verify_pss_ws(&work,...)`、`RsaWork` 复用工作区、`rsa_hash_len(hash)`（SHA-256/384/512 为 32/48/64，未知 0）、`RsaHash`、`Error`；模长 ≤4096 位，只验签不签名 |
| `std/encoding/ecdsa.c6` | `std.encoding.ecdsa` | ECDSA 公钥验签（P-256/P-384，零分配）：`EcdsaPub` 的 `init(curve,point)`（压缩/未压缩点）/`init_xy`/`verify(&sig,dig)`、`EcdsaSig` 的 `decode_der(curve,der)`/`decode_rs(curve,r,s)`、`EcdsaWork` 复用工作区、`EcdsaCurve`（`ECDSA_P256`/`ECDSA_P384`）、`Error`；只验签，不做签名/ECDH |
| `std/encoding/x509.c6` | `std.encoding.x509` | X.509 v3 DER 解析与单级验签（零分配，区别于 `std.data.x509` 的证书字段读取）：`X509ParsedCert` 的 `parse(der)`/`verify_ws(&issuer.spki,&work)`/`verify`/`verify_issuer(_ws)`/`issuer_matches(&issuer)`/`valid_at(sec)`、`x509_dn_equal(a,b)`；`X509SigAlg`/`X509Spki`/`X509GeneralName`/`X509NcSubtree`/`X509ParsedCert`/`X509Work`、`Error`；支持 RSA PKCS#1 v1.5/PSS 与 ECDSA，不做 PEM/链/CRL/OCSP |
| `std/encoding/webpki.c6` | `std.encoding.webpki` | 离线 WebPKI 证书链校验与 TLS 1.3 CertificateVerify（零分配）：`webpki_work_init(&w)`、`WebpkiWork`、`WebpkiCertList`、`webpki_verify_chain(&chain,&anchors,host,now_ms,&w,&fail_level)`（信任锚、SAN 主机名/IP、有效期、EKU/KU、BasicConstraints/路径长度、NameConstraints、弱算法/关键扩展、环与深度上限）、`webpki_verify_cv`/`webpki_verify_cv_der`（`CvScheme`：`WEBPKI_CV_RSA_PSS_SHA256/384/512` 为 0x0804/0x0805/0x0806、`WEBPKI_CV_ECDSA_P256_SHA256` 0x0403、`WEBPKI_CV_ECDSA_P384_SHA384` 0x0503）、`webpki_reason_text(detail)`、`webpki_dn_equal`、`Error`；不做 CRL/OCSP/CT/证书库 |

**`std/data/`**（数据格式与媒体：JSON、CSV、INI、TOML、XML、Bencode、MessagePack、CBOR、PEM、WAV/PNG/ELF/ZIP、X.509 证书与 JWT，以及 BMP/TGA/QOI/PNM/GIF/TIFF/ICO 图像解码、Snappy 压缩）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/data/csv.c6` | `std.data.csv` | RFC 4180 CSV（零分配）：`CsvReader` 的 `csv_reader`/`next`/`rewind`（引号字段可跨行、CRLF、`""` 转义）、`csv_need_quote`/`csv_write_field`/`csv_write_row`（写调用方缓冲）、`csv_count_fields`/`csv_count_rows` |
| `std/data/ini.c6` | `std.data.ini` | INI 配置的零分配读取：`ini_open`/`next`（字段都是输入上的视图）、`ini_lookup`/`ini_has_section`/`ini_count`、`IniEntry.section`/`key`/`value`/`line`；语法错误给行号 |
| `std/data/props.c6` | `std.data.props` | `.properties` / `.env` 的零分配读取：`props_open` 工厂 + `PropsReader` 的 `next`、`PropEntry` 的 `decode`、`props_decode`/`props_decoded_len`（`\n`/`\uXXXX`/代理对/续行）、`props_lookup`/`props_has`/`props_count`；空键给行号 |
| `std/data/query.c6` | `std.data.query` | URL 查询串 / `application/x-www-form-urlencoded`（零分配）：`query_open` + `QueryReader.next`（跳过空段）、`QueryPair` 的 `name`/`value`/`has_eq`、`query_decode`（`+` → 空格、`%XX`、坏转义 -1）、`query_encode`/`query_encode_len`/`query_build`/`query_build_len`（`+` 表空格、其余 unreserved 原样）、`query_get`/`query_get_nth`/`query_has`（名字解码后比较） |
| `std/data/toml.c6` | `std.data.toml` | TOML 子集零分配读取（事件式）：`toml_open` + `TomlReader.next`（`TOML_TABLE`/`TOML_ARRAY_TABLE`/`TOML_KEY`）、`TomlEntry` 的 `kind`/`section`/`key`/`raw`/`line` 与 `decode`（基本字符串转义与 `\uXXXX`）、`toml_int`（十进制/0x/0o/0b/`_`/符号）、`toml_float`（委托 `std.text.num` 的 `parse_f64`，含 inf/nan）、`toml_bool`、`toml_array_len`/`toml_array_at`；语法错误给行号且能继续读 |
| `std/data/xml.c6` | `std.data.xml` | XML 零分配扫描（事件式，不做 DOM）：`xml_open` + `XmlReader.next`（`XML_START`/`XML_END`/`XML_SELF`/`XML_TEXT`）、`XmlEvent` 的 `name`/`text`/`attrs` 与 `attr_count`/`attr_at`/`attr`、`xml_unescape`（`&amp;` 等 5 个预定义实体 + `&#NNN;`/`&#xHH;`）；跳过注释/处理指令/DOCTYPE，CDATA 当文本，32 层标签配对校验，出错给字节位置 |
| `std/data/json.c6` | `std.data.json` | JSON（RFC 8259）解析与写出，DOM 住在 `std.core.mem` 的 `Arena` 上：`Json`（`JNULL`/`JBOOL`/`JNUM`/`JSTR`/`JARR`/`JOBJ`）、`Arena` 的 `json_parse`/`json_parse_at`、`Json` 的 `get`/`at`/`count`/`key`、`get_str`/`get_num`/`get_bool`、`write`/`write_pretty`/`json_escape`/`json_unescape`（数字保留原文、`\uXXXX` 与代理对解码、深度上限 64）；**本轮新增**：大对象 O(1) 键索引（成员数 ≥ `JSON_IX_MIN`=32 时在 arena 建 `JsonIx`，`Json` 末尾新增 `JsonIx *ix`，`sizeof(Json)` 72→80；`get` 索引命中 O(1) 并逐字节确认，重复键仍取最后一个，无索引/手工节点/失效索引回退倒序线性扫）；单遍容器/字符串解析、与 `parse_f64` 逐位一致的数字快路径、SWAR 扫描/转义与对象 `kids`/`keys` 合并一次分配（失败恢复 arena 并回退旧两遍解析器，错误码/`err_pos`/消息/NOMEM 逐字节一致）；单遍写出 `write_unchecked`/`json_escape_unchecked`/`json_unescape_unchecked`（已知容量足够时用，失败 `dst` 内容未定义；旧 `write`/`json_escape`/`json_unescape` 先量后写契约不变）；当前 75 tests（含 4 块大对象索引回归） |
| `std/data/jtape.c6` | `std.data.jtape` | 零拷贝 tape JSON 解析（严格 RFC 8259，不建 DOM、不复制/解码字符串）：`jtape_parse(Arena*, Str, JtTape*)` 把输入铺成扁平 `JtNode` tape（`start`/`end` 为原文 span，字符串/数字/容器不复制不解码；arena 足够 `28*(len+2)` 走单遍快路径，紧 arena 自动两遍精确分配；失败恢复 arena 游标并复位 `JtTape`）、`JtTape`/`JtNode`、`JT_OK`/`JT_ERR_*`（`JT_ERR_INVAL`/`JT_ERR_PARSE`/`JT_ERR_RANGE`/`JT_ERR_NOMEM`，纯 int 返回码不抛 `T!error`）；访问器 `jtape_count`/`jtape_child`/`jtape_member_key`/`jtape_get`（key 按已解码字节比较、重复键取最后）/`jtape_raw`/`jtape_str`（按 `json_unescape` 口径解码到调用方缓冲）/`jtape_i64`（严格十进制 I64，越界/非整数回 0 且不写 `*out`）；深度上限 64、BOM/空白/数字/转义/代理对严格校验；当前 46 tests。不做 DOM/writer、不分配逐字符串、不校验原始 UTF-8；不替代 `std.data.json` 的既有 DOM 接口（`json` 随机访问 DOM / `jscan` 顶层快扫 / `jtape` 整棵文档零拷贝 span tape） |
| `std/data/jscan.c6` | `std.data.jscan` | 零分配 JSON 结构快扫（不建 DOM，只给原文 span 与标量）：`jscan_skip` 跳过一个值、`jscan_valid` 整串结构检查、`jscan_span` 顶层 key 取值区间、`jscan_decode` 解转义（`\"`/`\\`/`\/`/`\b`/`\f`/`\n`/`\r`/`\t`/`\uXXXX` 与代理对）、`jscan_str` 顶层字符串值解出、`jscan_int` 顶层整数/布尔（`[+-]?digits`，越界钳 I64_MIN/I64_MAX 不回绕，小数/指数/字符串/缺键回 0）、`jscan_at` 数组第 idx 元素 span / 负 idx 取个数；重复键取第一个、key 按原始字节比较、不做完整 RFC 8259 校验（迭代 O(n) 不递归） |
| `std/data/bencode.c6` | `std.data.bencode` | Bencode（BEP 3，零分配）：`benc_writer` + `BencWriter` 的 `write_int`/`write_str`/`write_list`/`write_dict`/`write_end`、`benc_reader` + `BencReader.next` 的标记流（`BENC_INT`/`BENC_STR`/`BENC_LIST`/`BENC_DICT`/`BENC_END`）、`error_at`；整数/长度拒绝前导零与溢出，字典键排序交给调用方 |
| `std/data/msgpack.c6` | `std.data.msgpack` | MessagePack（零分配）：`mp_writer` + `MpWriter` 的 `write_nil`/`write_bool`/`write_uint`/`write_int`/`write_f64`/`write_str`/`write_bin`/`write_array`/`write_map`、`mp_reader` + `MpReader.next` 得到 `MpTag`（类型/值/视图/元素个数）；读端支持定型整数、fixstr/str8/16/32、bin8/16/32、float32/float64，扩展类型与保留码 `c1` 一律 -1 |
| `std/data/protobuf.c6` | `std.data.protobuf` | protobuf 线格式（零分配）：`pb_writer`/`pb_reader` 两个工厂 + `PbWriter` 的 `write_key`/`write_tag_*`/`write_fixed*`/`write_str`/`put`/`mark`/`mark_end`、`PbReader.next` 得到 `PbField`（字段号/线类型/视图/整数）与 `as_*` 访问器、`packed` 迭代器 `PbIter`；`skip` 支持未知字段与 group 配对；配套 `tools/protoc6` 把 `.proto` 生成结构体与 `init`/`size`/`encode`/`decode` |
| `std/data/cbor.c6` | `std.data.cbor` | CBOR（RFC 8949，零分配）：`cbor_writer` + `CborWriter` 的 `write_uint`/`write_int`/`write_bytes`/`write_text`/`write_array`/`write_map`/`write_bool`/`write_null`/`write_f64`、`cbor_reader` + `CborReader.next` 得到 `CborTag`；主类型 0..5 全支持、半/单/双精度都转 f64；不定长、标签（主类型 6）、`f7`/`f8` 一律 -1 |
| `std/data/pem.c6` | `std.data.pem` | PEM（RFC 7468）：`pem_encode`（每行 64 列、先算长度再写）、`pem_reader` + `PemReader.next` 得到 `PemBlock`（`label` + Base64 视图、多块迭代、CRLF/前后噪声容忍）、`PemBlock.decode_der` 走 `std.encoding.base64`；标签 1..48 个可打印 ASCII（不含 `-`、首尾不能是空格） |
| `std/data/wav.c6` | `std.data.wav` | RIFF/WAVE 头解析（零分配）：`wav_parse` 给出格式/声道/采样率/位宽/对齐/`data_offset`/`data_size`，`WavInfo.frames` 按 block_align 算帧数；跳过 LIST/JUNK 等未知块（含奇数长度补齐），fmt 必须在 data 之前，截断/坏 magic 时 `valid=0` |
| `std/data/png.c6` | `std.data.png` | PNG 块遍历（零分配）：`png_reader` 校验 8 字节签名、`next` 切成 `PngChunk`（类型/长度/数据偏移/CRC）、`data` 给数据视图、`png_parse` 解析 IHDR（宽/高/位深/颜色类型/隔行）；CRC 按 IEEE 多项式校验，CRC 错只置 `crc_ok=0` 不中止；`png_decode` 解像素（8 位、非隔行、颜色类型 0/2/3/4/6、五种滤波、tRNS）输出 RGBA8888 |
| `std/data/elf.c6` | `std.data.elf` | ELF 头与节表（零分配）：`elf_parse` 支持 ELF32/64、小端/大端（class/data/version 校验、节表越界拒绝），`elf_reader` + `ElfSection` 的 `next` 逐节给出名字（从 `shstrndx` 字符串表取，超 63 字节截断）/类型/flags/addr/offset/size/link/info/align/entsize |
| `std/data/zip.c6` | `std.data.zip` | ZIP 解析（零分配）：`zip_reader` 从尾部找 EOCD、`next` 走中央目录得到 `ZipEntry`（名字/方法/flags/CRC/压缩前后大小/本地头偏移）、`data` 按本地头取数据（stored 拷贝、deflate 走 `std.encoding.deflate`）并校验 CRC；ZIP64/加密/未知方法返回 -1 |
| `std/data/bmp.c6` | `std.data.bmp` | Windows BMP 解码（零分配）：`bmp_parse` 读 BITMAPINFOHEADER（也接受 V4/V5 头的前 40 字节）、24/32 位真彩与 8 位调色板、自下而上/自上而下、行 4 字节对齐；`bmp_decode` 输出 RGBA8888，压缩方式非 0/16 位/越界一律拒绝 |
| `std/data/tga.c6` | `std.data.tga` | TGA 解码（零分配）：类型 2（未压缩）/10（RLE）真彩、24/32 位、四种原点（`top_origin`/`right_origin`）；`tga_decode` 把 BGR(A) 换回 RGBA8888，RLE 包可跨行，包越界/截断返回 -1 |
| `std/data/qoi.c6` | `std.data.qoi` | QOI 解码与编码（零分配）：`qoi_decode` 支持 INDEX/DIFF/LUMA/RUN/RGB/RGBA 全套操作码并校验头与结束标记；`qoi_encode` 发 RUN/INDEX/RGB/RGBA 四种操作码（不生成 DIFF/LUMA，流合法但略大）；输出都是 RGBA8888 |

| `std/data/pcx.c6` | `std.data.pcx` | PCX（ZSoft PC Paintbrush）：`pcx_info` 读 128 字节头（尺寸/位深/平面/`bytes_per_line`），`pcx_decode` 解 RLE（0xC0 掩码）与三种布局——8 位单平面（末尾 0x0C + 768 字节 VGA 调色板优先，否则用头里 16 色）、24 位三平面、1 位单色；输出 `0xRRGGBBAA` |
| `std/data/hdr.c6` | `std.data.hdr` | Radiance RGBE（`.hdr`）：`hdr_info` 解 `#?RADIANCE` 头与 `-Y h +X w` 分辨率行，`hdr_decode` 出原始 `R G B E` 四字节（新式扫描线 RLE 与老式平铺都认，老式 `1 1 1 count` 重复标记也展开），`hdr_to_rgb` 按 `2^(E-128)*exposure` 夹到 0~255 |
| `std/data/xbm.c6` | `std.data.xbm` | X BitMap（C 源码位图）：从 `#define *_width` / `*_height` 拿尺寸，`xbm_decode` 把花括号里的十进制/十六进制数解成字节（长度必须等于 `ceil(w/8)*h`），`xbm_pixel` 按 X11 位序（每字节低位在左）取像素 |
| `std/data/xpm.c6` | `std.data.xpm` | X PixMap（C 源码彩图）：`xpm_info` 解 `"w h ncolors cpp"`，`xpm_decode` 按 cpp 字节键查颜色表输出 `0xRRGGBBAA`，`xpm_color` 按名字查色；颜色认 `None`（透明）、`#RGB`、`#RRGGBB`、`#RRRRGGGGBBBB`，符号名当不透明黑 |
| `std/data/pnm.c6` | `std.data.pnm` | Netpbm P5/P6 解码（零分配）：`pnm_parse` 支持注释、maxval 1..65535、8/16 位（大端）样本，`pnm_decode` 按 `v*255/maxval` 缩放到 RGBA8888；P1..P4/P7 与多图不支持 |
| `std/data/bdf.c6` | `std.data.bdf` | BDF 位图字体（X11 的 ASCII 字体格式）：`bdf_info` 解 `FONT`/`SIZE`/`FONTBOUNDINGBOX`/`CHARS`，`bdf_char_at`/`bdf_find` 取字符的 `DWIDTH`/`BBX`，`bdf_bitmap` 把十六进制行解成 `ceil(w/8)` 字节 × 行数的位图（高位在左）；复合字形跳过 |
| `std/data/woff.c6` | `std.data.woff` | WOFF 1.0 容器：`woff_info` 解 44 字节头（flavor/长度/表数/`totalSfntSize`/版本/元数据与私有块），`woff_table_at`/`woff_find` 取每表的 `offset`/`compLength`/`origLength`/`origChecksum`；只解容器不解压（`comp_len < orig_len` 的表交给 zlib） |
| `std/data/svg.c6` | `std.data.svg` | SVG 路径数据：`svg_path_count`/`svg_path_at` 把 `d` 规范化为分量绝对坐标的 `M`/`L`/`C`/`Q`/`A`/`Z`（`H`/`V` 并入 `L`，`S`/`T` 做控制点反射，隐式重复按上一命令），`svg_path_bbox` 用控制点凸包给包围盒（只大不小） |
| `std/data/ttf.c6` | `std.data.ttf` | TrueType/OpenType 度量：`ttf_info` 读表目录与 `head`/`hhea`/`maxp`/`cmap`/`hmtx`，`ttf_glyph` 走 format 4 与 format 12 子表（找不到返回 -1），`ttf_advance` 取前进宽度（超过 `numberOfHMetrics` 用最后一个）；不解析轮廓 |
| `std/data/mbr.c6` | `std.data.mbr` | 分区表：`mbr_info`/`mbr_part` 解 512 字节 MBR（4 个 16 字节目录、`0x55AA` 签名、类型 `0xEE` 即 GPT 保护分区），`gpt_info` 解 LBA1 的 `EFI PART` 头（修订/头大小/可用范围/表项数/表项大小），`gpt_entry` 解类型 GUID、首末 LBA 与 UTF-16LE 名字 |
| `std/data/fat.c6` | `std.data.fat` | FAT12/16/32：`fat_info` 按簇数阈值判 FAT 类型（不看类型字符串），给出根目录字节数与数据区起点；`fat_dir_entry` 解 32 字节短目录项（跳过已删除与长文件名项），`fat_dir_find` 按 `NAME.EXT` 大写比较 |
| `std/data/iso.c6` | `std.data.iso` | ISO 9660：`iso_volume` 解逻辑扇区 16 的主卷描述符（卷 ID、双端序的卷空间大小与块大小、根目录记录），`iso_record` 解目录记录（去掉 `;1`、`0x00`/`0x01` 还原 `.`/`..`），`iso_find` 跨逻辑块扫描目录 |
| `std/data/ext2.c6` | `std.data.ext2` | ext2/3/4 布局：`ext2_super` 解偏移 1024 的超级块（`0xEF53`、`1024<<log_block_size`、每组块数/inode 数、卷名、挂载点），`ext2_group` 解 32 字节块组描述符，`ext2_inode` 按「1 起」的 inode 号定位（2 号是根目录） |
| `std/encoding/base91.c6` | `std.encoding.base91` | basE91：`b91_encode`/`b91_decode` 按「13 位吐两字符、低位值 >88 才用 13 位」的规则走；`b91_valid` 检查字符表，`*_len` 给上界；解码忽略空白，表外字符 -1 |
| `std/encoding/uu.c6` | `std.encoding.uu` | uuencode/uudecode：每行 45 字节，行首 `(n&0x3F)+0x20`，3 字节拆 4 个 6 位组（0 写成 `` ` ``）；`uu_encode` 出完整 `begin 644 …`/`end` 块，`uu_encode_named` 自定义名字，`uu_decode` 跳过头部行与换行 |
| `std/encoding/yenc.c6` | `std.encoding.yenc` | yEnc：字节 `+42`，落在 `0x00`/`0x0A`/`0x0D`/`0x3D` 时转义成 `=` + `(值+64)`；`yenc_encode`/`yenc_decode` 走数据部分，`yenc_encode_full` 带 `=ybegin`/`=yend` 并每 128 字节折行，`yenc_field` 取头部 `name=`/`size=` |
| `std/encoding/ebcdic.c6` | `std.encoding.ebcdic` | EBCDIC CP037 与 ASCII 互转：`ebcdic_char`/`ebcdic_ascii` 单字符双向查表（95 个可打印字符），`ebcdic_encode` 表外字符写 `0x6F`（`?`），`ebcdic_decode` 表外字节返回 -1 |
| `std/data/mp3.c6` | `std.data.mp3` | MP3：`mp3_tags` 读 ID3v2 头（`ID3` + synchsafe 长度）与末尾 128 字节的 ID3v1（标题/艺术家/专辑/年份），`mp3_frame_at` 解 MPEG 帧头（版本/层/码率/采样率/声道/帧长），`mp3_first_frame` 跳过 ID3v2 后在 64KB 内找首帧 |
| `std/data/ogg.c6` | `std.data.ogg` | Ogg：`ogg_page` 解 27 字节页头 + 段表（算出数据偏移与整页长度，granule 按 64 位有符号读），`ogg_stream` 从 BOS 页首包识别 Vorbis / Opus / Speex / FLAC / Theora 并取声道与采样率 |
| `std/data/flac.c6` | `std.data.flac` | FLAC：`flac_info` 解析 `fLaC` + STREAMINFO（块/帧大小、20 位采样率、3 位声道-1、5 位位深-1、36 位总样本数、MD5），`flac_block_at` 走元数据块链，`flac_vendor`/`flac_tag_count`/`flac_tag` 读 VORBIS_COMMENT |
| `std/data/midi.c6` | `std.data.midi` | 标准 MIDI 文件：`midi_info` 解 `MThd`（格式/轨数/division，含 SMPTE 分支），`midi_track_at` 按 `MTrk` 取轨，`midi_vlq` 解 1~4 字节变长量，`midi_event_at` 解通道消息 / meta / sysex（running status 不支持） |
| `std/net/smtp.c6` | `std.net.smtp` | SMTP：`smtp_reply` 解三位状态码（`250-` 表示还有后续行、`250 ` 是末行），`smtp_cmd` 拼「动词 + 参数 + CRLF」并拒 CR/LF 注入，`smtp_data` 做 DATA 段的三件事（CRLF 归一、行首点再补点、末尾 `.<CRLF>`） |
| `std/net/ftp.c6` | `std.net.ftp` | FTP：`ftp_reply` 解状态码与多行标志，`ftp_pasv` 从 `227 …(h1,h2,h3,h4,p1,p2)` 拼出地址与端口（`p1*256+p2`），`ftp_cmd` 拼命令，`ftp_list_line` 解类 Unix 长格式、`ftp_mlsd_line` 解 `type=…;size=…; name` |
| `std/net/redis.c6` | `std.net.redis` | RESP：`resp_parse` 解 `+`/`-`/`:`/`$`/`*` 五种类型（给出内容偏移、长度、整段字节数，`$-1`/`*-1` 是 null），`resp_encode_bulk`/`resp_encode_int`/`resp_encode_array_hdr`/`resp_encode_cmd`/`resp_encode_cmds`（切片数组版，保留含 NUL 的任意字节，先量总长再写、容量不够返回 -1 且不改 dst）负责编码；数组只解头；声明长度/个数严格只收 -1 或 0..I32_MAX，全程 i64 边界检查（不再 `(int)` 截断越界），超限返回 -1 |
| `std/net/telnet.c6` | `std.net.telnet` | Telnet：`telnet_parse` 分别返回协商命令（WILL/WONT/DO/DONT/SB…SE）、普通数据字节、`IAC IAC` 转义的 0xFF，`telnet_reply` 按方向给应答（WILL→DO、DO→WILL），`telnet_unescape` 丢协商、还原 0xFF |
| `std/container/fenwick.c6` | `std.container.fenwick` | 树状数组（**方法**：`f.init`/`f.add`/`f.sum`/`f.range`/`f.all`/`f.lower`）：单点加、前缀与区间和、按前缀和二分定位；存储由调用方给（`n+1` 个 `i64`） |
| `std/container/segtree.c6` | `std.container.segtree` | 迭代线段树（2n 数组，**方法**：`t.init`/`t.set`/`t.add`/`t.get`/`t.range`/`t.all`）：按 `SEG_SUM`/`SEG_MIN`/`SEG_MAX` 建树，点赋值/点加/闭区间聚合 |
| `std/container/dsu.c6` | `std.container.dsu` | 并查集（**方法**：`d.init`/`d.find`/`d.merge`/`d.same`/`d.set_size`/`d.count`）：路径减半（迭代）、按大小合并（已同集合返回 -1）；`parent`/`size` 缓冲区由调用方给 |
| `std/container/bloom.c6` | `std.container.bloom` | 布隆过滤器（**方法**：`b.init`/`b.add`/`b.has`/`b.set_bits`/`b.capacity`/`b.fill_ratio`）：FNV-1a 双哈希（`h1 + i*h2`）取模置位，`has` 返回 1 可能在、0 一定不在 |
| `std/text/slug.c6` | `std.text.slug` | URL slug：按 UTF-8 解码，ASCII 小写 + 数字保留、U+00C0..U+00FF 按去音标基字母折叠（`é`→`e`、`ñ`→`n`），其它码点（含 CJK）当分隔且连续分隔只出一个；`slug_valid` 校验合法 slug |
| `std/text/casing.c6` | `std.text.casing` | 命名风格互转：`case_words` 按「非字母数字 / 小写接大写 / 缩略词边界」切词，`case_snake`/`case_kebab`/`case_camel`/`case_pascal`/`case_title` 输出五种风格（数字不单独切） |
| `std/text/roman.c6` | `std.text.roman` | 罗马数字：`roman_from_int`（1..3999，标准减法记法）、`roman_to_int`（大小写都收，且要求「写回来等于原串」才算合法，`IIII`/`VX`/`MMMM` 一律 -1）、`roman_valid` |
| `std/text/phonetic.c6` | `std.text.phonetic` | 发音编码：`soundex` 出经典 4 字符码（`h`/`w` 不打断同码），`metaphone` 是简化版（开端 `KN`/`WR`/`GN`、`PH`→F、`TH`→0、`SH`/`CH`→X、软 `C`/`G`、`X`→KS），`phone_same` 比较两个编码 |
| `std/core/vector.c6` | `std.core.vector` | 矢量：`Vec2`/`Vec3` 值类型 + 加减缩放、点积、`vec2_cross`（返回标量）/`vec3_cross`、长度/距离/归一化（零矢量不返回 NaN）、`lerp`、`vec3_project`、`vec3_angle` |
| `std/core/polynomial.c6` | `std.core.polynomial` | 多项式（系数升幂）：`poly_eval`/`poly_eval_deriv` 走 Horner，`poly_add`/`poly_sub`/`poly_mul`/`poly_deriv` 写到调用方缓冲并去尾零，`poly_roots2` 返回 0/1/2 个实根（`a=0` 退化成一次） |
| `std/core/fft.c6` | `std.core.fft` | 基 2 迭代 FFT：`fft(re, im, n, inverse)` 原地做位反转 + 蝶形，正变换 `exp(-2πik/n)`、逆变换带 `1/n` 归一所以能原样还原；`fft_magnitude`/`fft_power` 出幅度与功率谱，`fft_ok` 判 2 的幂 |
| `std/core/spline.c6` | `std.core.spline` | 曲线插值（标量，逐分量调用）：`bezier2`/`bezier3`/`bezier3_deriv`、`hermite`（两端切线）、`catmull_rom`（过中间两点，切线取 `(p2-p0)/2`）、`spline_segments` 按最大段长算采样段数 |
| `std/os/calendar.c6` | `std.os.calendar` | 公历换算：`days_from_civil`/`civil_from_days`（Hinnant 的移位纪年，含负数天数）、`is_leap`/`days_in_month`、`weekday`（0=周日）、`day_of_year`、`iso_week`（周一为首、含 1 月 4 日那周为第 1 周，可跨年） |
| `std/os/iso8601.c6` | `std.os.iso8601` | ISO 8601：`iso_parse` 认日期/日期时间/小数秒/`Z`/`±HH:MM`/`±HHMM`，`iso_to_epoch` 与 `iso_from_epoch` 按偏移换算 Unix 秒，`iso_format`/`iso_date_format` 负责输出（UTC 出 `Z`） |
| `std/os/duration.c6` | `std.os.duration` | 时长（毫秒）：`dur_parse` 认 `d`/`h`/`m`/`s`/`ms` 连写与小数（`1.5h`）、纯数字按秒、负号；`dur_parse_clock` 认 `H:MM:SS`/`M:SS`；`dur_format` 只输出最大的两个单位 |
| `std/os/cron.c6` | `std.os.cron` | cron 五字段：`cron_parse` 支持 `*`、`*/n`、`a`、`a-b`、`a-b/n`、`n/a`、逗号列表与 `sun`..`sat`，`cron_match` 按「日/周都受限时取或」的惯例判断，`cron_next` 从下一整分钟起最多找 6 年（UTC） |
| `std/net/ntp.c6` | `std.net.ntp` | NTP：`ntp_parse`/`ntp_build` 处理 48 字节头（LI/VN/Mode、Stratum/Poll/Precision、Root Delay/Dispersion、RefID、四个时间戳），`ntp_to_unix`/`unix_to_ntp` 换纪元（差 2208988800 秒），`ntp_offset`/`ntp_delay` 按 RFC 5905 估时钟差与往返时延 |
| `std/net/syslog.c6` | `std.net.syslog` | syslog：`syslog_parse` 同时认 RFC 5424（`<PRI>1 时间 主机 应用 procid msgid 结构数据 消息`）与老式 RFC 3164（`<PRI>MMM dd hh:mm:ss 主机 TAG: 消息`），`syslog_pri` 算 PRI，`syslog_build` 生成 5424 简化报文；字段都是原缓冲区的视图 |
| `std/net/stun.c6` | `std.net.stun` | STUN（RFC 5389）：`stun_parse` 解 20 字节头（类型位交错的方法/类别、魔术字、事务 ID），`stun_attr_at`/`stun_find` 走 TLV 属性（按 4 字节补齐），`stun_xor_addr` 解 XOR-MAPPED-ADDRESS（IPv4），`stun_build`/`stun_make_type` 反向构造 |
| `std/net/tftp.c6` | `std.net.tftp` | TFTP：`tftp_parse` 解 RRQ/WRQ（文件名 + 模式 + 选项区）、DATA（块号 + 数据）、ACK、ERROR、OACK；`tftp_build_rrq`/`tftp_build_wrq`/`tftp_build_data`/`tftp_build_ack`/`tftp_build_error` 负责构造 |
| `std/os/log.c6` | `std.os.log` | 定长环形日志（**方法**：`lg.init`/`lg.add`/`lg.at`/`lg.text`/`lg.dump`/`lg.count`/`lg.count_level`/`lg.dropped`/`lg.filtered`）：按 `LOG_TRACE`..`LOG_FATAL` 过滤，槽位写满后覆盖最旧记录 |
| `std/data/sqlite.c6` | `std.data.sqlite` | SQLite 文件：`sqlite_header` 解 100 字节文件头（页大小/格式版本/payload 分界/库页数/schema/文本编码/user_version/app_id），`sqlite_page` 解 B-tree 页头与单元数，`sqlite_cell` 解单元（payload 长度 + rowid + 本地 payload，溢出页标记），`sqlite_varint` 解 1..9 字节变长整数 |
| `std/net/postgres.c6` | `std.net.postgres` | PostgreSQL v3：`pg_parse` 拆「1 字节类型 + 4 字节长度」的报文，`pg_startup`/`pg_startup_param` 解启动包里的 `键\0值\0` 对，`pg_error_field` 取 ErrorResponse 字段，`pg_build_msg`/`pg_build_query`/`pg_build_password`/`pg_build_startup` 负责构造 |
| `std/net/mysql.c6` | `std.net.mysql` | MySQL：`my_parse` 拆「3 字节小端长度 + 序号 + 正文」的报文，`my_handshake` 解 HandshakeV10（服务端版本/连接 ID/能力位/字符集/20 字节挑战串），`my_lenenc` 解长度编码整数（含 `0xFB` NULL），`my_build_query`/`my_build_auth` 构造 |
| `std/encoding/fnv.c6` | `std.encoding.fnv` | FNV-1/FNV-1a（32/64 位）：一次性接口 `fnv1a32`/`fnv1_32`/`fnv1a64`/`fnv1_64`，流式 `Fnv` 状态 `fnv32_init`/`fnv64_init`/`fnv_update`/`fnv32_digest`/`fnv64_digest`；空输入返回偏移基数 |
| `std/encoding/adler32.c6` | `std.encoding.adler32` | Adler-32：`adler32`（初值 1）、`adler32_update` 流式、`adler32_combine` 把两段相邻数据的校验和合成一段（`len2` 是第二段长度），内部每 5552 字节取模 |
| `std/encoding/murmur3.c6` | `std.encoding.murmur3` | MurmurHash3：`murmur3_32(data, seed)`（x86 32 位，尾部按 3/2/1 字节 + `fmix32`）与 `murmur3_128(data, seed, &h1, &h2)`（x64 128 位，两个状态 + 两次 `fmix64`），`murmur3_32_str` 是 `seed=0` 的别名 |
| `std/encoding/siphash.c6` | `std.encoding.siphash` | SipHash：`siphash24`/`siphash13` 一次性（16 字节密钥）、`SipHash` 流式状态（`siphash_init`/`siphash_update`/`siphash_final`，`rounds` 取 1/2）、`siphash_verify` 做定时安全比较；含官方测试向量 |
| `std/container/treap.c6` | `std.container.treap` | 数组实现的 Treap（随机化 BST map，**方法**：`t.init`/`t.put`/`t.get`/`t.del`/`t.rank`/`t.kth`/`t.size`）：`rank` 是严格小于的键数、`kth` 取第 k 小；节点用下标链接，优先级来自 xorshift |
| `std/container/heap.c6` | `std.container.heap` | 数组二叉堆（i64，**方法**：`h.init`/`h.push`/`h.pop`/`h.peek`/`h.build`/`h.pushpop`/`h.sort`/`h.size`）：最小/最大堆、原地 O(n) 堆化、`pushpop` 用于 top-k、原地排序 |
| `std/container/skiplist.c6` | `std.container.skiplist` | 数组跳表（有序 map，8 层，**方法**：`sl.init`/`sl.put`/`sl.get`/`sl.del`/`sl.first`/`sl.next`/`sl.at`/`sl.size`）：`first`+`next` 升序遍历、`at` 取第 idx 个；`nodes[0]` 是头哨兵 |
| `std/container/counter.c6` | `std.container.counter` | 字符串频次计数器（开放寻址 + 线性探测，**方法**：`c.init`/`c.add`/`c.get`/`c.top`/`c.keys`/`c.sum`/`c.clear`）：`add` 支持负增量、`top` 取出现最多的键；键定长 23 字节，装到 3/4 返回满 |
| `std/encoding/bwt.c6` | `std.encoding.bwt` | Burrows-Wheeler 变换：`bwt_transform` 用「倍增 + 计数排序」排循环移位（O(n log n)），输出末列与主行号；`bwt_inverse` 用 LF 映射 O(n) 还原。临时缓冲是模块静态区（上限 65536，不可重入） |
| `std/encoding/mtf.c6` | `std.encoding.mtf` | Move-To-Front：`mtf_encode` 输出每个字节在 256 项符号表里的位置并把它移到表头，`mtf_decode` 反向；BWT 之后连续重复会变成一串 0 |
| `std/encoding/delta.c6` | `std.encoding.delta` | 差分编码：`delta_encode`/`delta_decode` 按字节差分（模 256），`delta_encode64`/`delta_decode64` 对 `i64` 数组差分（时间戳等单调序列） |
| `std/encoding/huffman.c6` | `std.encoding.huffman` | 规范 Huffman：`huff_lengths` 按频率建树给码长（单符号特判长度 1），`huff_codes` 用 Kraft 等式校验并按 (码长, 符号) 分配规范码，`huff_encode`/`huff_decode` 按高位在前打包与逐位解码 |
| `std/data/srt.c6` | `std.data.srt` | SubRip / WebVTT（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.seek`/`doc.rewind`/`doc.is_vtt`）：`open` 数 cue，`next` 逐条返回 `start_ms`/`end_ms`/文本视图，另给 `srt_parse`（按偏移取一条）、`srt_time_parse`/`srt_time_format`、`srt_format`（生成一条） |
| `std/data/ass.c6` | `std.data.ass` | ASS/SSA（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.title`/`doc.seek`/`doc.rewind`）：解析 `[Script Info]` 的 Title/ScriptType/PlayRes/WrapStyle 与 `[Events]` 的 `Dialogue:`/`Comment:`，Text 取到行尾（允许逗号），时间是 `h:mm:ss.cc` |
| `std/data/lrc.c6` | `std.data.lrc` | LRC 歌词（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.tag`/`doc.doc_title`/`doc.offset`/`doc.rewind`）：解析 `[ti:]`/`[ar:]`/`[al:]`/`[offset:]` 元信息与 `[mm:ss.xx]文本` 歌词行，`offset` 自动加到每条时间上 |
| `std/data/m3u.c6` | `std.data.m3u` | M3U/M3U8 播放列表（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.is_extended`/`doc.is_stream`/`doc.rewind`）：支持 `#EXTM3U`/`#EXTINF`（秒→毫秒、标题）与 `#EXT-X-` 的 HLS 判断；`m3u_build` 生成一条扩展条目 |
| `std/data/netrc.c6` | `std.data.netrc` | `.netrc` 凭据（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：`machine`/`default` 条目 + `login`/`password`/`account` 键值，`macdef` 正文整段跳过，`find` 先精确匹配再退回 `default` |
| `std/data/sshconfig.c6` | `std.data.sshconfig` | OpenSSH 配置（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.match`/`doc.lookup`/`blk.get`/`doc.rewind`）：`Host` 分块 + 键值行，`match` 支持空格分隔的多模式与 `!` 排除、`*`/`?` 通配（`glob_match`），`get`/`lookup` 键名大小写不敏感并去行尾注释 |
| `std/data/keys.c6` | `std.data.keys` | `authorized_keys`/`known_hosts` 行（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`）：解析选项（含双引号内的空格）、类型、base64 blob 与注释，`key_type_bits` 按类型给粗略位数 |
| `std/data/crontab.c6` | `std.data.crontab` | crontab（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.next_var`/`doc.var`/`doc.var_count`/`doc.rewind`）：五段式定时行（字段原样给出）、`@reboot` 等别名（`alias` 置 1）与 `NAME=value` 环境变量（独立游标） |
| `std/core/geo.c6` | `std.core.geo` | 球面坐标（**方法**：`box.contains`/`box.expand`/`box.width`/`box.height`）：`geo_distance` 用 haversine（平均半径 6371008.8 米）、`geo_bearing` 给初始方位角、`geo_destination` 球面正解、`geo_bbox` 给半径包围盒（跨 ±180 时 `min_lon > max_lon`）、`geo_normalize_lon` 折经度 |
| `std/data/geohash.c6` | `std.data.geohash` | Geohash：`geohash_encode`（1..12 位，base32，位从经度开始交替）、`geohash_decode`（格子中心）、`geohash_bbox`（`GeoBox` 边界）、`geohash_neighbor`（按格子大小平移后重编码，跨日界线自动折回）、`geohash_valid`；依赖 `std.core.geo` |
| `std/data/maidenhead.c6` | `std.data.maidenhead` | Maidenhead 网格：`grid_encode`（2/4/6/8 位，字母→数字→小写字母→数字四级）、`grid_decode`（`GeoBox`）、`grid_center`、`grid_valid`；第 1 级 20°×10°、第 3 级 5′×2.5′ |
| `std/data/dms.c6` | `std.data.dms` | 度分秒（**方法**：`d.to_deg`/`d.from_deg`/`d.format`）：`dms_parse` 认 `°`/`'`/`"`、空格、冒号分隔与前后置方向字母，纯十进制也收；`format` 输出 `40°26'46.0"N`（`lat=0` 时输出 E/W） |
| `std/data/ar.c6` | `std.data.ar` | Unix `ar` 归档（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：60 字节成员头，GNU 短名（`name/`）、字符串表长名（`//` + `/123`）与 BSD `#1/N` 都认；符号表成员不出现在 `next` 里 |
| `std/data/coff.c6` | `std.data.coff` | MS COFF 目标文件（**方法**：`doc.open`/`doc.section`/`doc.symbol`/`doc.section_count`/`doc.symbol_count`）：20 字节头 + 40 字节节头 + 18 字节符号表（含字符串表长名与节的 `/123` 形式） |
| `std/data/class.c6` | `std.data.class` | Java `.class`（**方法**：`doc.open`/`doc.next`/`doc.cp_at`/`doc.utf8`/`doc.method`/`doc.count`/`doc.method_count`）：魔数 `CAFEBABE`、常量池（14 种 tag，`Long`/`Double` 占两个槽位）、类头与字段/方法骨架，方法名与描述符经 `utf8` 解析成视图 |
| `std/data/rpm.c6` | `std.data.rpm` | RPM 包（**方法**：`doc.open`/`doc.next`/`doc.get`/`doc.count`/`doc.value`/`doc.int32`/`doc.int16`）：96 字节 lead（魔数 `ED AB EE DB`）+ 主头（`8E AD E8` + 索引表），`tag_name` 给常见 tag 的名字 |
| `std/encoding/luhn.c6` | `std.encoding.luhn` | 校验位：`luhn_check`/`luhn_digit`（跳过分隔符）、`isbn10_check`/`isbn10_digit`（校验位可为 `X`）、`isbn13_check`/`isbn13_digit`、`verhoeff_check`/`verhoeff_digit`（标准 d/p/inv 表） |
| `std/encoding/crc16.c6` | `std.encoding.crc16` | CRC-8 与 CRC-16（**方法**：`c.init`/`c.update`/`c.final`/`c.reset`/`c.bits`）：支持 `CRC8`(0xF4)、`CRC16_CCITT`(0x29B1)、`CRC16_XMODEM`(0x31C3)、`CRC16_MODBUS`(0x4B37)、`CRC16_ARC`(0xBB3D) 五种参数，反射在内部处理，另有一次性接口 |
| `std/encoding/hamming.c6` | `std.encoding.hamming` | 汉明码 (7,4)（**方法**：`b.encode`/`b.syndrome`/`b.fix`/`b.decode`）：4 位数据 → 7 位码，校验子指出出错位置并纠正 1 位；`hamming_encode`/`hamming_decode` 按字节数组处理（每字节两块）并统计纠正位数 |
| `std/encoding/classic.c6` | `std.encoding.classic` | 经典密码：`caesar`（可负位移）、`rot13`、`atbash`、`vigenere`（`decrypt` 开关，key 只取字母）、`xor_cipher`（自逆）、`railfence`/`railfence_decode`；只动 ASCII 字母，其余原样 |
| `std/os/mounts.c6` | `std.os.mounts` | `/proc/mounts` 解析（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：六字段（设备/挂载点/类型/选项/dump/passno），`unescape` 反转义 `\040` 这类八进制转义 |
| `std/os/fstab.c6` | `std.os.fstab` | `/etc/fstab`（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：4~6 字段、`#` 注释，省略的 dump/passno 默认 0，支持 `UUID=`/`LABEL=` 形式的设备 |
| `std/os/osrelease.c6` | `std.os.osrelease` | `/etc/os-release`（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：`KEY=VALUE`、`#` 注释、单双引号自动剥离、键值两端去空白 |
| `std/os/systemd.c6` | `std.os.systemd` | systemd unit 文件（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.sections`/`doc.get`/`doc.rewind`）：`[Section]` 分段 + `Key=Value`，注释 `#`/`;`，值按第一个 `=` 切分（值里可含 `=`），段名键名大小写敏感 |
| `std/core/binio.c6` | `std.core.binio` | 整数读写游标（**方法**：`r.bind`/`r.u8`/`r.u16le`/`r.u24le`/`r.u32le`/`r.u64le`/`r.u16be`/`r.u32be`/`r.u64be`/`r.bytes`/`r.skip`/`r.seek`/`r.remaining`/`r.ok` 与 `w.bind`/`w.put_u8`/`w.put_u16le`/…/`w.put_bytes`/`w.size`/`w.capacity`/`w.ok`）：越界时置 `ok=0` 而不抛错，字节序显式指定 |
| `std/core/bitio.c6` | `std.core.bitio` | 按位读写游标（**方法**：`br.bind`/`br.read`/`br.read1`/`br.align`/`br.remaining`/`br.position`/`br.ok` 与 `bw.bind`/`bw.write`/`bw.write1`/`bw.align`/`bw.size`/`bw.bits_written`/`bw.ok`）：高位在前（MSB-first），`align` 补零/丢弃到字节边界 |
| `std/core/half.c6` | `std.core.half` | 半精度浮点（**方法**：`h.set`/`h.get`/`h.is_nan`/`h.is_inf`）：`double_to_half`/`half_to_double`（含次正规数、±0、±inf、NaN），`double_to_bfloat16`/`bfloat16_to_double`（按 fp32 高 16 位截断） |
| `std/core/align.c6` | `std.core.align` | 对齐工具：`align_up`/`align_down`/`padding_for`（非 2 的幂原样返回）、`is_pow2`/`is_aligned`、`round_up`（任意倍数）、`next_pow2`（溢出返回 0）、`log2_floor` |
| `std/text/sanitize.c6` | `std.text.sanitize` | 文本清洗（**方法**：`o.set_defaults`/`o.apply`）：`SanOpts` 四项开关（去控制符、CRLF→LF、折叠空白、去两端空白），`apply` 返回写入长度；`sanitize` 是默认规则的便捷封装，`is_clean` 判断是否已干净 |
| `std/text/tabs.c6` | `std.text.tabs` | 制表符展开/还原（**方法**：`t.init`/`t.expand`/`t.unexpand`/`t.width`/`t.column`）：按制表位补空格（`w - col%w`），换行清零列号；还原只在行首空白处替换，避免动到单词中间的空格 |
| `std/text/quote.c6` | `std.text.quote` | shell 风格引用（**方法**：`q.init`/`q.quote`/`q.unquote`）：需要时用单引号包裹、内部 `'` 写成 `'\''`，`style=1` 无条件加引号；`needs` 判断是否需要引用，`unquote` 认单/双引号与反斜杠转义 |
| `std/text/nato.c6` | `std.text.nato` | NATO/ICAO 拼读（**方法**：`o.set_defaults`/`o.spell`/`o.decode`）：字母表 26 词 + 数字（`digits=1` 时拼），`decode` 大小写不敏感、`Xray`/`X-ray` 都认，无法识别的词跳过；`word`/`lookup` 给单词级接口 |
| `std/core/color.c6` | `std.core.color` | 颜色（**方法**：`c.hex`/`c.hsl`/`c.hsv`/`c.lerp`/`c.luminance`/`c.contrast`/`c.to_rgba`）：RGBA 构造器、`from_hex` 认 `#RGB`/`#RRGGBB`/`#RRGGBBAA`/`0x` 前缀、HSL/HSV 双向、线性混合、sRGB 相对亮度与 WCAG 对比度；不用 libm |
| `std/data/palette.c6` | `std.data.palette` | 调色板（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.is_gpl`/`doc.rewind`）：GIMP `.gpl`（`R G B<TAB>名字`、`Name:`/`Columns:` 头、`#` 注释）与 `#RRGGBB[ 名字]` 简单列表两种格式 |
| `std/text/colorname.c6` | `std.text.colorname` | 命名颜色：`lookup`（大小写/空格/连字符不敏感）、`name_of`（完全相等才给名）、`nearest`（RGB 距离平方最近，给名字与颜色）、`color_count`/`color_at` 遍历表；表收 40 个常用 CSS 颜色 |
| `std/core/units.c6` | `std.core.units` | 单位换算（**方法**：`c.init`/`c.to`）：长度（m/km/cm/mm/in/ft/yd/mi/nmi）、质量（g/kg/t/lb/oz）、温度（C/F/K，走公式而非倍率）、字节（B/KB/MB/GB 与 KiB/MiB/GiB），`parse_unit` 认常见写法并区分大小写不敏感 |
| `std/container/stack.c6` | `std.container.stack` | `i64` 栈（**方法**：`s.bind`/`s.push`/`s.pop`/`s.peek`/`s.size`/`s.capacity`/`s.is_empty`/`s.is_full`/`s.clear`）：纯视图、缓冲区由调用方给，满时 `push` 返回 0 不覆盖 |
| `std/container/queue.c6` | `std.container.queue` | 环形 FIFO（**方法**：`q.bind`/`q.push`/`q.pop`/`q.peek`/`q.size`/`q.is_full`/`q.clear`）：`(head + n) % cap` 处理回绕，满时拒绝入队 |
| `std/container/slots.c6` | `std.container.slots` | 位图槽位分配器（**方法**：`s.bind`/`s.alloc`/`s.free_slot`/`s.is_used`/`s.alloc_contig`/`s.used`/`s.total`/`s.free_count`/`s.clear`）：一个 bit 一个槽位，`alloc_contig(k)` 找连续空位，越界 `is_used` 当占用（防止误用） |
| `std/container/bag.c6` | `std.container.bag` | `i64` 多重集合（**方法**：`b.bind`/`b.add`/`b.remove`/`b.count_of`/`b.total`/`b.distinct`/`b.max`/`b.clear`）：开放寻址 + 线性探测，删到 0 留墓碑（`used = 2`）不破坏同簇查找，装载率 3/4 后拒绝新键 |
| `std/core/histogram.c6` | `std.core.histogram` | 等宽直方图（**方法**：`h.init`/`h.add`/`h.bin_of`/`h.count`/`h.total`/`h.mode`/`h.mean`/`h.step`/`h.bins`/`h.max_count`/`h.clear`）：越界值夹到首尾箱，`mean` 用箱中心估计，`mode` 给计数最大的箱区间 |
| `std/core/moving.c6` | `std.core.moving` | 滑动窗口统计（**方法**：`m.init`/`m.push`/`m.sma`/`m.ema_push`/`m.ema`/`m.last`/`m.count`/`m.capacity`/`m.reset`）：环形缓冲 + 常驻 `sum` 实现 O(1) SMA，EMA 独立累加器（`alpha` 夹到 0..1，首样本即初值） |
| `std/core/series.c6` | `std.core.series` | 序列统计（**方法**：`s.bind`/`s.mean`/`s.variance`/`s.stddev`/`s.minimum`/`s.maximum`/`s.cov`/`s.corr`/`s.summarize`/`s.count`）：样本方差（n-1），Pearson 相关，长度不等时按前 n 个**配对**（均值也只取这 n 个） |
| `std/core/quantile.c6` | `std.core.quantile` | 分位数（**方法**：`q.compute`）：`sort_asc` 插入排序（小数据集），`quantile`/`median` 用线性插值（与 NumPy 默认一致）并**就地排序**，`Quartiles` 一次给 p25/p50/p75/iqr，`values_in` 数区间内样本 |
| `std/text/kmp.c6` | `std.text.kmp` | KMP 子串查找（**方法**：`k.init`/`k.find`/`k.count`/`k.match_at`/`k.pattern_len`/`k.fail_len`）：失败函数由调用方给数组，`find` 返回首次出现下标，`count` 数**可重叠**出现次数，O(n+m) |
| `std/text/bmh.c6` | `std.text.bmh` | Boyer-Moore-Horspool（**方法**：`h.init`/`h.find`/`h.count`/`h.skip_of`/`h.pattern_len`）：256 项坏字符表内嵌在结构里，`count` 按**不重叠**计，`skip_of` 便于观察跳跃步长 |
| `std/text/suffix.c6` | `std.text.suffix` | 后缀数组（**方法**：`x.build`/`x.at`/`x.search`/`x.lcp`/`x.count`）：插入排序构造（O(n²) 最坏，适合几千字节），`search` 二分后在同一前缀段里取**最早**出现，`lcp` 用 Kasai 算法 |
| `std/text/wordplay.c6` | `std.text.wordplay` | 文字游戏：`is_palindrome`（忽略标点与大小写）、`longest_palindrome`（中心扩展，`*start` 给起点）、`count_palindromes`、`reverse_words`；`Ana` 结构存 26 字母计数指纹（**方法**：`a.build`/`a.same`/`a.canonical`/`a.count`/`a.letters`）判异位词 |
| `std/data/aiff.c6` | `std.data.aiff` | AIFF/AIFF-C（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`/`doc.ssnd_data_off`/`doc.ssnd_size`）：`FORM`+块遍历（偶数对齐），`COMM` 给声道/帧数/位深与 **80 位扩展浮点**采样率，`SSND` 定位采样数据起点 |
| `std/data/au.c6` | `std.data.au` | Sun/NeXT `.au`（**方法**：`a.parse`/`a.encoding_name`/`a.bytes_per_sample`）：24 字节大端头（魔数 `.snd`、数据偏移、编码、采样率、声道），编码 1..7 与 27（μ-law/A-law/PCM/浮点） |
| `std/data/voc.c6` | `std.data.voc` | Creative Voice（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`/`doc.rate`）：`Creative Voice File\x1A` 头 + 块遍历（1 字节类型 + 3 字节长度），采样率从块 1（8 位率）或块 9（32 位率）解出 |
| `std/data/ircam.c6` | `std.data.ircam` | IRCAM/Berkeley `SF`（**方法**：`m.parse`/`m.encoding_name`/`m.bytes_per_sample`）：`0x0001A364` 魔数 + 单精度浮点采样率 + 声道 + 编码，可选 `info` 文本块决定数据偏移 |
| `std/net/irc.c6` | `std.net.irc` | IRC 消息（RFC 1459/2812）：`irc_parse` 拆 `:prefix command params :trailing`、`irc_build` 拼行（自动 `\r\n`）、`irc_numeric` 判三位数字命令、`irc_prefix_nick` 取 nick；不做 IRCv3 tag |
| `std/net/gopher.c6` | `std.net.gopher` | Gopher 菜单（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.rewind`）：`类型+显示名\t选择串\t主机\t端口` 四段，残缺行跳过，点行结束；`type_name`/`is_text`/`is_dir`/`is_binary` 判类型，`i` 类型标 `clean_display` |
| `std/net/whois.c6` | `std.net.whois` | WHOIS 应答字段（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.find`/`doc.get`/`doc.rewind`）：只认「键: 值」行（注释 `%`/`#`、续行、空行跳过），键名比较大小写不敏感，值里的冒号按第一个切 |
| `std/net/ident.c6` | `std.net.ident` | ident（RFC 1413）：`ident_parse_query`/`ident_parse_reply` 解析端口对与 `USERID`/`ERROR` 应答（`ERROR` 允许只有说明段），`ident_build_query`/`ident_build_reply`/`ident_build_error` 构造 |
| `std/text/rst.c6` | `std.text.rst` | reStructuredText 结构（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`/`doc.heading_level`）：标题（文字+下划线，层级按下划线字符首次出现顺序编号）、`.. name:: arg` 指令、无序/编号列表、合并的段落；`rst_kind_name` 给种类名 |
| `std/text/org.c6` | `std.text.org` | Org-mode 结构（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`）：`*` 标题层级、`TODO`/`DONE`/`WAITING`/`CANCELLED` 关键字拆出、尾部 `:a:b:` 标签拆到 `tags`、`#+KEY: value` 指令、列表与段落；`org_link` 取 `[[url][desc]]` |
| `std/text/tex.c6` | `std.text.tex` | LaTeX 结构（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`）：`\section` 家族七级、`\begin`/`\end` 环境、其它命令，`%` 注释忽略；`tex_escape`/`tex_unescape` 转义 `\ { } $ & # ^ _ % ~` |
| `std/text/pod.c6` | `std.text.pod` | Perl POD（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`）：`=head1..4`、`=item`、`=over`/`=back`、`=begin`/`=end`、`=cut` 与普通段落；`pod_strip` 去掉 `B<>`/`I<>`/`C<>`/`L<>` 并解 `E<lt>` 等实体，`pod_heading` 判级别 |
| `std/text/words.c6` | `std.text.words` | 切词（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`/`doc.keep_joiner`）：连续字母数字下划线算一个词，`'`/`-` 默认是分隔符、`keep_joiner(1)` 时算词内字符（词尾连接符去掉）；`word_eq` 忽略大小写比较，`word_count`/`average_len` 是便捷统计 |
| `std/text/sentences.c6` | `std.text.sentences` | 切句（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.rewind`）：`.`/`!`/`?` 后跟空白或结尾断句、换行也断句、连续标点并在句尾；不处理缩写（文档写明） |
| `std/text/ngram.c6` | `std.text.ngram` | 字符 n-gram（**方法**：`g.init`/`g.add`/`g.at`/`g.count`/`g.freq`/`g.unique`/`g.clear`）：池由调用方给（`cap` 个槽位、每个 `n` 字节），`add` 含重叠、池满即停，`freq` 支持大小写折叠 |
| `std/text/readability.c6` | `std.text.readability` | 可读性（**方法**：`st.analyze`/`st.flesch`/`st.fk`/`st.grade`/`st.words`/`st.sentences`/`st.syllables`/`st.complex_words`）：元音组启发式估音节（哑 e 与 `-le` 特判），Flesch 与 Flesch-Kincaid 公式，`grade()` 四舍五入并夹到 0..20 |
| `std/data/dotenv.c6` | `std.data.dotenv` | `.env` 解析（**方法**：`env.open`/`env.next`/`env.count`/`env.find`/`env.get`/`env.rewind`）：`export` 前缀、单/双引号（成对才去）、无引号值的 ` #` 注释、键名大小写敏感；`env_unescape` 解 `\n`/`\t`/`\"`/`\\` |
| `std/data/hosts.c6` | `std.data.hosts` | `/etc/hosts`（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.lookup`/`doc.rewind`）：`地址 主机名 [别名…]`，`#` 注释与空行跳过，只有地址的行忽略；`lookup` 在所有别名里大小写不敏感查找 |
| `std/data/resolvconf.c6` | `std.data.resolvconf` | `/etc/resolv.conf`（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.nameservers`/`doc.search_list`/`doc.first_nameserver`/`doc.rewind`）：按首个词分类 `nameserver`/`search`/`domain`/`options`/其它，`#` 与 `;` 都是注释 |
| `std/data/knownhosts.c6` | `std.data.knownhosts` | SSH `known_hosts`（**方法**：`doc.open`/`doc.next`/`doc.count`/`doc.match`/`doc.hashed_count`/`doc.rewind`）：主机列表（逗号分隔）/密钥类型/base64/注释，`@cert-authority`/`@revoked` 标记拆到 `marker`，`|1|…` 哈希条目置 `hashed` 并在 `match` 时跳过 |
| `std/text/aho.c6` | `std.text.aho` | Aho-Corasick 多模式匹配（**方法**：`a.build`/`a.scan`/`a.node_count`/`a.pattern_count`）：节点数组由调用方给（孩子+兄弟链+失败指针），一次扫描报出所有模式的**所有**出现（`hit.id`/`hit.start`/`hit.len`），兄弟链线性查找、`count_id` 按模式统计 |
| `std/text/rabin.c6` | `std.text.rabin` | Rabin-Karp（**方法**：`r.init`/`r.find`/`r.count`/`r.hash_of`/`r.pattern_len`）：64 位溢出当模、基数 257，滑动窗口 O(n+m)，哈希相等后再逐字节确认，`count` 数可重叠出现 |
| `std/container/interval.c6` | `std.container.interval` | 闭区间集合（**方法**：`s.init`/`s.add`/`s.contains`/`s.overlaps`/`s.count`/`s.length`/`s.at`/`s.remove`/`s.clear`）：插入即合并（重叠与相邻都并），`contains` 二分，`remove` 能挖洞拆段，段数/长度用 `i64` |
| `std/text/align.c6` | `std.text.align` | Needleman-Wunsch 全局比对（**方法**：`al.setup`/`al.run`）：DP 表由调用方给，回溯出两条带 `-` 的等长序列，`AlignResult` 给总分与匹配/替换/空位列数；平分优先「对角→上→左」 |
| `std/core/future.c6` | `std.core.future` | 单线程 Future/Promise（**方法**：`f.init`/`f.resolve`/`f.reject`/`f.then`/`f.state`/`f.is_done`/`f.value`/`f.code`/`f.all`/`f.any`）：三态（挂起/就绪/失败）、首次 resolve 定终态、`then` 注册单个完成回调（已完成则立刻调用）、`all`/`any` 轮询式组合 |
| `std/core/timer.c6` | `std.core.timer` | 定时器小顶堆（**方法**：`t.init`/`t.add`/`t.cancel`/`t.fire`/`t.next_deadline`/`t.count`/`t.clear`）：时间是调用方给的整数毫秒（可用假时钟测），`add` 返回递增 id，`fire(now)` 按截止时间升序触发、回调里可继续 add |
| `std/core/task.c6` | `std.core.task` | 协作式任务调度（**方法**：`s.init`/`s.spawn`/`s.step_all`/`s.run`/`s.cancel`/`s.active`/`s.rounds`/`s.clear`）：任务即 `int step(void *)`（1 继续、0 完成），每轮各走一步，`step_all` 避开系统 `poll(2)` 符号 |
| `std/os/reactor.c6` | `std.os.reactor` | poll 事件循环（**方法**：`r.init`/`r.on`/`r.off`/`r.after`/`r.cancel_timer`/`r.run_once`/`r.stop`/`r.resume`/`r.io_count`/`r.dispatches`）：fd 注册表 + 定时器堆，`run_once(now, max_wait)` 用最近定时器算 poll 超时，返回派发次数；单线程无锁 |
| `std/core/executor.c6` | `std.core.executor` | 事件循环执行器（**方法**：`e.init`/`e.spawn`/`e.after`/`e.on`/`e.off`/`e.tick`/`e.run`/`e.stop`/`e.resume`）：把 `PollSet` + 定时器堆 + 协作任务绑在一起，`tick(now, wait)` 依次做「定时器 → fd → 任务」并返回处理的事件数 |
| `std/os/asio.c6` | `std.os.asio` | 异步按行读（**方法**：`a.init`/`a.watch`/`a.pump`/`a.next_line`/`a.drain`/`a.pending`/`a.is_eof`）：reactor 可读事件里读一次并切行交回调（`char[:]`，去掉 `\r\n`），无回调时把行留给 `next_line` |
| `std/core/retry.c6` | `std.core.retry` | 重试退避策略（**方法**：`r.init`/`r.fail`/`r.due`/`r.next_at`/`r.delay_for`/`r.succeed`/`r.reset`/`r.attempts`/`r.gave_up`）：`base × 2^(n-1)` 封顶 `max`，`fail(now)` 返回等待毫秒并臂上下次，次数用完返回 -1 |
| `std/core/awaitgroup.c6` | `std.core.awaitgroup` | 异步完成计数组（**方法**：`g.init`/`g.add`/`g.done`/`g.fail`/`g.bind`/`g.unbind`/`g.remaining`/`g.total`/`g.is_done`/`g.failed`/`g.code`/`g.reset`）：归零时把绑定的 `Future` 结算（值 = 总数，有失败则 reject 第一个错误码） |
| `std/core/solve.c6` | `std.core.solve` | 一元方程求根（**方法**：`s.setup`/`s.bisect`/`s.newton`/`s.secant`/`s.root`/`s.residual`/`s.iters`/`s.error`）：二分（要异号区间）、牛顿（中心差分数值导数）、割线；返回 1 收敛 / 0 迭代用完 / -1 参数错 |
| `std/core/ode.c6` | `std.core.ode` | 常微分方程组定步长积分（**方法**：`o.setup`/`o.step`/`o.integrate`/`o.integrate_with`/`o.at`/`o.time_of`/`o.steps`/`o.evaluations`）：Euler/中点/RK4，状态与 `5n` 工作缓冲都由调用方给 |
| `std/core/optimize.c6` | `std.core.optimize` | 一维极小（**方法**：`o.setup`/`o.golden`/`o.ternary`/`o.grid`/`o.best_x`/`o.best_value`/`o.iters`）：黄金分割、三分法、网格扫描 + 相邻格细化 |
| `std/core/least.c6` | `std.core.least` | 最小二乘拟合（**方法**：`f.line`/`f.poly`/`f.value_at`/`f.coef`/`f.rss`/`f.r2`/`f.degree`/`f.npoints`）：正规方程 + 部分主元高斯消元，次数 ≤ 7，给残差平方和与决定系数 |
| `std/core/lu.c6` | `std.core.lu` | LU 分解（**方法**：`f.init`/`f.solve`/`f.det`/`f.inverse`/`f.lu`/`f.pivots`/`f.dim`/`f.sign`/`f.singular`）：部分主元的 PLU，一次分解多次求解/求逆/行列式；奇异时 `init` 返回 0 且 `solve` 给 -1 |
| `std/core/eigen.c6` | `std.core.eigen` | 对称矩阵特征分解（**方法**：`e.init`/`e.jacobi`/`e.sorted`/`e.value`/`e.vector_at`/`e.power`/`e.sweeps`/`e.converged`）：Jacobi 旋转求全部特征值与特征向量，幂法求主特征值；`jacobi` 会就地旋转 `a`，之后再幂法要另建实例 |
| `std/core/tridiag.c6` | `std.core.tridiag` | 三对角求解（**方法**：`t.init`/`t.solve`/`t.det`/`t.diag_at`/`t.dim`/`t.degenerate`）：Thomas 算法 O(n)，前代系数算一次可反复回代，行列式 = 前代主元之积 |
| `std/core/sparse.c6` | `std.core.sparse` | CSR 稀疏矩阵（**方法**：`s.init`/`s.begin`/`s.add`/`s.finish`/`s.dense`/`s.get`/`s.spmv`/`s.spmv_t`/`s.transpose`/`s.row_nnz`/`s.row_sum`/`s.nnz`/`s.rows`/`s.cols`）：构建期行号不能倒退，`dense` 从稠密矩阵建，转置写进另外三块缓冲 |
| `std/text/inverted.c6` | `std.text.inverted` | 倒排索引（**方法**：`ix.init`/`ix.add_doc`/`ix.search`/`ix.df`/`ix.tf`/`ix.and_query`/`ix.slot`/`ix.terms`/`ix.postings`/`ix.clear`）：词槽 + 头插倒排表（doc/tf/next），`and_query` 先挑 df 最小的词驱动再用 tf 过滤 |
| `std/text/bm25.c6` | `std.text.bm25` | BM25 打分（**方法**：`m.setup`/`m.add_doc`/`m.finish`/`m.idf`/`m.score`/`m.docs`/`m.avgdl`/`m.reset`）：`k1`/`b` 可调，IDF 用 `ln(1+(N-df+.5)/(df+.5))`，检查过「tf 越大越高、文档越长越低、df 越大越低」 |
| `std/text/keyword.c6` | `std.text.keyword` | 词频关键词（**方法**：`k.init`/`k.add`/`k.add_text`/`k.top`/`k.count_of`/`k.unique`/`k.total`/`k.word_at`/`k.reset`）：内置英文停用词表 + 最小词长过滤，`top` 按次数降序、同次数按首次出现顺序 |
| `std/text/stem.c6` | `std.text.stem` | 轻量词干化（**方法**：`s.init`/`s.stem`/`s.result`/`s.rules`）：复数 → `-ed`/`-ing` → `-ly` → `-ness`/`-ment`/`-ful`/`-less` → `-er`/`-est` → 词尾 `-e`，只在剩余部分含元音时去后缀 |
| `std/container/mst.c6` | `std.container.mst` | 最小生成树（**方法**：`m.kruskal`/`m.prim`/`m.edge_at`/`m.count`/`m.total`/`m.vertices`/`m.components`/`m.connected`）：Kruskal 用稳定插入排序 + 并查集（按秩合并），Prim 用邻接矩阵贪心（只支持正权，`0` 表示无边） |
| `std/container/flow.c6` | `std.container.flow` | 最大流（**方法**：`f.setup`/`f.add_edge`/`f.max_flow`/`f.flow_on`/`f.residual`/`f.value`/`f.reset_flow`）：残余容量矩阵 + BFS 最短增广路（Edmonds-Karp），可反复求解、可读任意边的净流量 |
| `std/container/scc.c6` | `std.container.scc` | 强连通分量（**方法**：`s.tarjan`/`s.comp_of`/`s.size`/`s.count`）：CSR 输入（`ptr` + `adj`），Tarjan 一次 DFS 求 `low/index` 与栈，分量编号按弹出顺序（汇在前）；递归实现，`work` 是 `5n` |
| `std/container/match.c6` | `std.container.match` | 二分图最大匹配（**方法**：`m.setup`/`m.kuhn`/`m.pair_left`/`m.pair_right`/`m.size`/`m.perfect`/`m.left`/`m.right`）：Kuhn 增广路（DFS，允许抢已匹配右顶点），`work` 是 `nleft + 2·nright` |
| `std/async/co.c6` | `std.async.co` | co 运行器（**方法**：`c.start`/`c.join`/`c.cancel`/`c.on_done`/`c.done`/`c.resumes`/`c.error`）：协程体 `int body(void *self, CoAwait *aw)` 返回 1 表示「等 `aw`」，三种挂起点 `co_wait_value`/`co_wait_future`/`co_wait_sleep`；恢复走执行器的零延迟定时器（不递归） |
| `std/async/await.c6` | `std.async.await` | async/await 宏（在 co 之上）：`AW_BEGIN(s)` / `AW_SLEEP(s,aw,ms)` / `AW_WAIT(s,aw,f)` / `AW_YIELD(s,aw,v)` / `AW_END(s)` / `AW_IN(aw)`，靠 `pc` + `__LINE__` 把状态机藏进宏里，代码保持线性 |
| `std/async/scope.c6` | `std.async.scope` | 结构化并发（**方法**：`sc.init`/`sc.spawn`/`sc.cancel`/`sc.fail`/`sc.join`/`sc.running`/`sc.completed`/`sc.spawned`/`sc.reset`）：一批子协程同生共死，`fail(code)` 立刻取消其余，最后一个收尾时 `join` 的 Future 结算（正常给完成数、失败给错误码、取消给 -1） |
| `std/async/limiter.c6` | `std.async.limiter` | 并发额度（**方法**：`l.init`/`l.acquire`/`l.try_acquire`/`l.release`/`l.used`/`l.waiting`/`l.queued_at`/`l.granted`/`l.denied`/`l.reset`）：最多 N 个在飞，超出排队，释放时把额度**转交**给队头（占用数不变） |
| `std/core/hull.c6` | `std.core.hull` | 二维凸包（**方法**：`h.convex`/`h.size`/`h.point_at`/`h.area`/`h.perimeter`/`h.contains`）：Andrew 单调链，排序缓冲与凸包缓冲**分开**（上凸壳那一趟会往前写，复用同一块会把还没读的点覆盖）；顶点逆时针、去共线点 |
| `std/core/polygon.c6` | `std.core.polygon` | 简单多边形（**方法**：`p.init`/`p.count`/`p.at`/`p.edge`/`p.signed_area`/`p.area`/`p.perimeter`/`p.is_convex`/`p.is_clockwise`/`p.contains`/`p.centroid`/`p.bbox`）：射线法判点内（边界算包含），面积加权形心，首尾重复点自动去掉 |
| `std/core/segment.c6` | `std.core.segment` | 线段工具（**方法**：`s.intersect`/`s.length`/`s.midpoint`/`s.distance_to_point`/`s.project`/`s.contains_point`/`s.bbox`/`s.dx`/`s.dy`）：跨立实验 + 共线特判，`intersect` 返回 0/1/2（不相交/单点/共线重叠，重叠给中点） |
| `std/core/closest.c6` | `std.core.closest` | 平面最近点对（**方法**：`c.compute`/`c.brute`/`c.distance`/`c.index_a`/`c.index_b`/`c.found`/`c.points`）：分治 O(n log n)（条带按 y 插入排序、每点最多看 7 个后继），`brute` 是 O(n²) 对拍版 |
| `std/async/aio.c6` | `std.async.aio` | **语言级 async 的 I/O 原语**：`async int aio_wait/aio_read/aio_read_exact/aio_write_all/aio_read_line/aio_read_line_x`，体内全部是 `await c6_io(fd, ev)`；`async` 函数**不能**是方法（编译器限制：`'async' functions cannot be methods`），所以句柄类参数统一写成 `void *` |
| `std/async/achan.c6` | `std.async.achan` | **async 通道**：`AChan`（方法 `init`/`init_pair`/`close_chan`/`rfd`/`wfd`/`maxmsg`/`sent`/`recv_count`/`bytes`）+ `async int achan_send(void *, …)`/`achan_recv(void *, …)`；pipe 上的「4 字节大端长度 + 载荷」帧，单帧上限 4000（留在 `PIPE_BUF` 内，多写方也原子），单消费者 |
| `std/async/art.c6` | `std.async.art` | **运行时驱动**：`Rt`（方法 `wait`/`run`/`destroy`/`state`/`kind`/`waits`/`runs`/`destroys`/`last_rc`/`ok`/`event_read`/`event_write`）把 `__c6_co_wait`/`__c6_co_run`/`__c6_co_destroy`/`__c6_co_state` 包成方法并记统计；`state` 在任务结束后变 -1 |
| `std/async/apump.c6` | `std.async.apump` | **流式转发**：`async int apump_fd/apump_n/apump_lines/apump_chan`（fd→fd 到 EOF、限量、按行补 `\n`、`AChan`→fd），由 aio 与 achan 组合而成，参数错一律 -1 |
| `std/data/obj.c6` | `std.data.obj` | Wavefront OBJ 网格（**方法**：`d.load`/`d.next_vertex`/`d.next_face`/`d.vertex`/`d.face`/`d.restart`/`d.count_vertices`/`d.count_faces`/`d.count_normals`/`d.count_uvs`/`d.bbox`/`d.line_count`）：游标式逐条取顶点/面，面索引支持 `1`、`1/1`、`1/1/1` 与负数（相对）写法，返回 0 基下标 |
| `std/data/stl.c6` | `std.data.stl` | STL 三角网格（**方法**：`s.load`/`s.next`/`s.triangle`/`s.restart`/`s.count`/`s.is_binary`/`s.bbox`/`s.volume`/`s.area`）：二进制（80 字节头 + 50 字节/面）与 ASCII 自动识别，`StlTri` 给法向 + 三个顶点，体积用散度定理 |
| `std/data/ply.c6` | `std.data.ply` | ASCII PLY 网格（**方法**：`d.load`/`d.next_vertex`/`d.next_face`/`d.vertex`/`d.face`/`d.restart`/`d.count_vertices`/`d.count_faces`/`d.prop_count`/`d.xyz_columns`/`d.is_ascii`）：头里的 `element`/`property` 真解析，`x`/`y`/`z` 可以不在前三列，面是「先个数再下标」的 list |
| `std/data/mtl.c6` | `std.data.mtl` | Wavefront MTL 材质库（**方法**：`m.load`/`m.next`/`m.find`/`m.restart`/`m.count`/`m.index_of`）：`MtlMat` 收 `Kd`/`Ks`/`Ke`/`Ns`/`Ni`/`d`/`map_Kd`，没写的键给默认值，`find` 按名字查 |
| `std/net/tlskdf.c6` | `std.net.tlskdf` | **TLS 1.3 密钥调度**（SHA-256，RFC 8446 §7.1）：自由函数 `expand_label`/`derive_secret`/`traffic_key`/`traffic_iv` + `Tls13` 方法（`ks.handshake`/`ks.client_key`/`ks.client_iv`/`ks.server_key`/`ks.server_iv`/`ks.app_client_key`/`ks.app_client_iv`/`ks.app_server_key`/`ks.app_server_iv`/`ks.verify_data`/`ks.is_ready`）；自测对照独立参考实现算出的向量（`early_secret` 与 RFC 8448 一致） |
| `std/net/tlsrec.c6` | `std.net.tlsrec` | **TLS 1.3 记录层**（`TLS_CHACHA20_POLY1305_SHA256`）：`TlsRec` 方法 `init`/`set_key`/`clear_key`/`encode`/`decode`/`reset_seq`/`seq_of`/`records`/`is_keyed`；外层 type 恒 23、内层 type 贴在明文尾，nonce = iv ⊕ seq，AAD = 5 字节记录头，tag 不对不推进序号 |
| `std/net/https.c6` | `std.net.https` | **同步 HTTP/1.1(S) 客户端**：`Https` 方法 `attach`/`use_tls`/`request`/`status`/`header`/`body`/`body_len`/`close_conn`/`secure`/`requests`；读写阻塞在 `read`/`write`，加密模式自动按记录切块 |
| `std/net/httpsa.c6` | `std.net.httpsa` | **异步 HTTP/1.1(S) 客户端**（语言级 `async`/`await`/`c6_io`）：`HAsync` 方法 `attach`/`use_tls`/`status`/`header`/`body`/`body_len`/`close_conn`/`secure`/`requests` + async 函数 `httpsa_get`/`httpsa_post`/`httpsa_request`/`httpsa_send`/`httpsa_recv`（句柄参数 `void *`，因为 async 不能当方法）；`co` 可批量挂起多路 |
| `std/async/abench.c6` | `std.async.abench` | **语言级 async 的性能指标**：`Bench` 方法 `begin`/`add`/`fail`/`finish`/`ops`/`fail_count`/`elapsed_ns`/`ns_per_op`/`ops_per_sec`/`report`/`is_running` + 三个测量入口 `b.run_null(iters)`（任务创建+驱动+回收）/`b.run_io(iters, rfd, wfd)`（一次挂起+恢复）/`b.run_co(iters, rfd, wfd)`（co 批量调度） |
| `std/async/abudget.c6` | `std.async.abudget` | **时间预算 / 让出**：`Budget` 方法 `start`/`stop`/`left_ms`/`used_ms`/`used_ns`/`expired`/`limited`/`limit_of`/`is_running`，async 函数 `ayield`（让出一次）、`aspin(&b, n)`（连让 n 次）；合作式框架里「超时」只能是协程自己在安全点检查 |
| `std/async/agroup.c6` | `std.async.agroup` | **任务组**：`AGroup` 方法 `reset`/`add(task)`/`join`/`count`/`joined`/`fails`/`capacity`/`full`/`at`，句柄收成 `void *`（不同 async 函数的任务类型不同），`join()` 按加入顺序驱动并汇总结束码 |
| `std/async/apool.c6` | `std.async.apool` | **并发额度池**：`APool` 方法 `init`/`acquire`/`release`/`active`/`limit`/`peak`/`acquired`/`denied`/`full`/`reset`；纯计数（不建任务、不排队、不驱动），拒绝时记 `denied` |
| `std/async/acancel.c6` | `std.async.acancel` | **协作取消**：`ACancel` 方法 `reset`/`set(reason)`/`is_set`/`poll`/`reason`/`check_count`/`step_count`/`link`/`unlink` + `async int astep(&c, n)`（n 步可取消工作，取消即在安全点返回已走步数）；原因码 `ACANCEL_TIMEOUT`/`ACANCEL_MANUAL`/`ACANCEL_UPSTREAM` |



























| `std/data/x509.c6` | `std.data.x509` | X.509 v3 证书解析（零分配，只读）：`x509_parse` 借 `std.encoding.asn1` 拆 `tbsCertificate`/`signatureAlgorithm`/`signatureValue`，给出 `version`/`serial`（十六进制）/`sig_alg`（点分 OID）/`issuer` 与 `subject` 的 CN·O·C/`not_before`·`not_after`（6 个整数）/`spki` 视图/`key_bits`（RSA 模数位数）/`sig` 视图；不验签、不验链、不处理 PEM，坏结构返回 `valid=0` |
| `std/data/jwt.c6` | `std.data.jwt` | JWS 紧凑格式（JWT）解析与 HMAC 验签/签发（零分配）：`jwt_verify(token, n, key, klen, hdrbuf, hcap, paybuf, pcap)` 解出 `Jwt`（`header`/`payload` 视图 + `alg`），支持 HS256/HS384/HS512，签名按常量时间比较；`jwt_sign_hs256(payload, key, out)` 固定 header `{"alg":"HS256","typ":"JWT"}` 三段式 HMAC-SHA256 签发（成功返回长度并补 NUL，容量不够/空指针/超 `JWT_SIGN_PAYLOAD_MAX` 2048 字节一律 -1 且不改 out）；`alg=none`、RS/ES/PS 与签名长度不符一律拒绝；不解析 JSON、不校验 `exp`/`nbf` |

| `std/data/gif.c6` | `std.data.gif` | GIF87a/89a 解码（零分配）：`gif_info` 给画布尺寸/全局调色板/帧数/背景色，`gif_frame`/`gif_decode` 按索引取帧并解成 RGBA8888；支持全局/局部调色板、图形控制扩展（透明色/延迟/处置方式）、隔行扫描（4 遍重排）、多帧；不合成画布、不处理处置方式 |
| `std/data/tiff.c6` | `std.data.tiff` | 基线 TIFF 解码（零分配）：`tiff_info` 读 IFD（尺寸/样本数/位深/压缩/光度/条带数），`tiff_decode` 逐条带解压成 RGBA；支持 II/MM 字节序、STRIP 组织、8 位、chunky、压缩 none/Deflate(zlib)/PackBits、RGB 与 BlackIsZero/WhiteIsZero 灰度、1/3/4 样本；LZW/JPEG/16 位/分平面/分块不支持 |
| `std/data/ico.c6` | `std.data.ico` | Windows 图标（零分配）：`ico_info`/`ico_entry` 读 ICONDIR 与目录项（宽高/位深/字节数/偏移/是否 PNG），`ico_decode` 解 32/24/8/4/1 位 DIB（自下而上 + AND 掩码透明 + 32 位 alpha 全 0 按不透明）或内嵌 PNG（交给 `png_decode`）；.cur 与 RLE/16 位 DIB 不支持 |
| `std/data/html.c6` | `std.data.html` | HTML 分词器（零分配，不建 DOM）：`html_open`/`next` 吐文本/开始/结束/注释/DOCTYPE/CDATA 六种 token，`html_attr`/`html_attr_at` 按需扫属性区（属性区只记偏移，token 可拷），`html_unescape` 解 `&amp;` 等命名实体与 `&#nn;`/`&#xnn;` 数字实体；`script`/`style`/`textarea`/`title` 的内容按原文吐出（里面的 `<` 不算标签）；不给层级与选择器 |
| `std/data/yaml.c6` | `std.data.yaml` | YAML 1.2 常用子集（零分配，扁平事件）：`yaml_open`/`next` 吐出 `键: 值`、`- 值`、`- 键: 值` 三种事件，`depth` 让调用方自己还原层级；支持注释、单/双引号（`yaml_unquote` 解 `\n \t \r \0 \" \\` 与 `''`）、文档分隔符；不支持流式 `{}`/`[]`、锚点、标签、块标量 `|`/`>`、制表符缩进 |
| `std/data/vcf.c6` | `std.data.vcf` | vCard 读取（零分配，两段式）：`vcard_unfold` 去掉折行写进调用方缓冲，`vcard_parse` 取 FN/N/ORG/TITLE/TEL/EMAIL/UID/URL 与属性总数，必须成对 `BEGIN:VCARD`/`END:VCARD`；参数忽略，不做 quoted-printable/Base64 |
| `std/data/ics.c6` | `std.data.ics` | iCalendar 的 VEVENT 读取（零分配，两段式）：`ics_unfold` 摊平折行，`ics_open`/`next` 每个 `BEGIN:VEVENT` 返回一个 `IcsEvent`（UID/SUMMARY/LOCATION/DTSTART/DTEND/DTSTAMP/DESCRIPTION），参数（`TZID`/`VALUE=DATE`）忽略、值原样给出，不做时区换算 |

| `std/data/cpio.c6` | `std.data.cpio` | cpio 归档读取（newc `070701` / crc `070702`，零分配）：110 字节 ASCII 十六进制头 + 名字 + 数据，`cpio_open`/`next` 逐项给 `mode`/`size`/`name`/`data_off`，`cpio_find` 按名字线性找；`TRAILER!!!` 返回 0；odc 与旧二进制格式不支持 |
| `std/data/pe.c6` | `std.data.pe` | Windows PE/COFF 头（零分配）：`pe_info` 走 DOS 头 → `e_lfanew` → `PE\0\0` → COFF → 可选头，认 PE32 与 PE32+（`image_base` 宽度不同）；`pe_section` 给节名/虚拟地址/大小/文件偏移/标志，`pe_rva_to_off` 按节做 RVA 映射（只有虚拟大小的 `.bss` 返回 0），`pe_machine_name`/`pe_subsystem_name` 给常见名字 |
| `std/data/macho.c6` | `std.data.macho` | Mach-O 头（零分配）：thin 的 32/64 位小端映像（`FEEDFACE`/`FEEDFACF`）与 universal（`CAFEBABE`）外壳；`macho_info` 解 CPU/文件类型/命令数/节数并抓 `LC_UUID` 与 `LC_MAIN` 入口偏移，`macho_section` 把各段里的节摊平按序号取，`macho_arch` 给 fat 的每个架构偏移/大小；大端映像不支持 |
| `std/data/wasm.c6` | `std.data.wasm` | WebAssembly 二进制结构（零分配）：`wasm_open` 校验 `\0asm` 与版本 1，`wasm_reader`/`next` 逐节给 id/偏移/长度；`wasm_leb_u32` 解 u32 LEB128，`wasm_count` 给 import/function/export/code 等节的元素个数，`wasm_export_at` 按序号取导出项（名字/种类/索引），`wasm_section_name` 给节名；不解析函数体、不做类型检查 |
**`std/net/`**（网络与 Web：IP/CIDR、URL、MIME、UDP/本地套接字、DNS 查询、SSE/SOCKS5/MQTT 报文、HTTP 客户端与服务端）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `std/net/inet.c6` | `std.net.inet` | IP 地址与 CIDR（零分配）：`inet_parse`/`inet_parse_v4`/`inet_parse_v6`，`Ip`/`Ipv4`/`Ipv6` 的 `format`（IPv6 按 RFC 5952 压缩）、`inet_parse_cidr`/`cidr_contains`/`cidr_mask`/`inet_v4_mask`、`is_private`/`is_loopback`/`is_link_local`/`is_multicast`/`is_unspecified`、`inet_parse_port` |
| `std/net/mime.c6` | `std.net.mime` | 扩展名 ↔ MIME 类型、分类与魔数嗅探（零分配）：`mime_of_ext`/`mime_of_path`/`mime_ext_of`/`mime_ext_at`/`mime_type_at`/`mime_count`、`mime_is_text`/`is_image`/`is_audio`/`is_video`/`is_font`、`mime_charset`、`mime_sniff`、`mime_default` |
| `std/net/http.c6` | `std.net.http` | HTTP/1.x 零分配解析：`http_parse_request`/`http_parse_response` 得到 `HttpMessage`，`HttpMessage` 的 `header`/`header_at`/`header_count`/`body`/`content_length`/`is_request`/`is_response`，`http_status_text`；头字段名大小写不敏感，不接受 obs-fold |
| `std/net/cookie.c6` | `std.net.cookie` | Cookie / Set-Cookie 零分配解析：`cookie_parse_set`/`cookie_parse_pair` 得到 `Cookie`，`Cookie` 的 `attribute`/`has_attribute`/`path`/`domain`/`expires`/`same_site`/`max_age`/`is_secure`/`is_http_only`、`cookie_write_pair` |
| `std/net/multipart.c6` | `std.net.multipart` | `multipart/form-data` 零分配解析（RFC 7578）：`mp_open`/`mp_open_boundary` 工厂 + `Multipart` 的 `next`/`count`、`Part` 的 `headers`/`disposition`/`name`/`filename`/`content_type`/`body`/`index`、`mp_header`/`mp_param`；伪分隔符当 preamble、无头 part、CRLF/LF 都认 |
| `std/net/dns.c6` | `std.net.dns` | DNS 报文（RFC 1035，零分配）：`dns_header`（id/flags/计数/rcode）、`dns_question`/`dns_rr`（压缩指针只允许向前指、最多 64 跳；`*next` 顺序遍历）、`dns_a`/`dns_aaaa`/`dns_cname`、`dns_build_query`（点分名字 → 查询报文）、`dns_type_name`/`dns_rcode_name`；不做 EDNS0/DoT/名字转义 |
| `std/net/tcp.c6` | `std.net.tcp` | TCP 套接字（POSIX 薄封装）：`tcp_listen`（port 0 = 内核挑）、`tcp_connect`（`timeout_ms >= 0` 用非阻塞 connect + `poll`）、`accept_client`、`Tcp` 的 `write_bytes`/`write_all`/`read_bytes`/`read_all`/`set_timeout`/`set_nodelay`/`shutdown_write`/`close_socket`/`port`/`ok`；getaddrinfo 解析主机（IPv4/IPv6/localhost），失败 `fd = -1` |
| `std/net/ws.c6` | `std.net.ws` | WebSocket（RFC 6455，零分配）：`ws_accept`（`base64(SHA1(key+GUID))`）、`ws_encode`/`ws_parse`/`ws_decode`（FIN/opcode、7/16/64 位长度、客户端掩码、u32 掩码键）、`ws_encode_len`、`WsFrame`；不重组分片（FIN 原样给出） |
| `std/net/url.c6` | `std.net.url` | URL（RFC 3986）解析与相对解析：`url_parse` 工厂 + `Url` 的 `effective_port`/`is_absolute`/`has_host`、`url_resolve`（§5.2 全算法）、查询参数 `next_pair`/`Pair`、百分号 `url_encode`/`url_encode_component`/`url_decode`/`url_decode_at`/`url_encoded_len`/`url_decoded_len` |
| `std/net/udp.c6` | `std.net.udp` | UDP 套接字（POSIX 薄封装，零分配）：`udp_bind`/`udp_connect`/`udp_bad` 工厂 + `Udp` 的 `send_to`/`send_bytes`/`recv_bytes`/`recv_from`/`set_timeout`/`set_broadcast`/`port`/`ok`/`close_socket`、`UdpAddr`（`ip`/`port`）；`recv_*` 返回字节数（超时 -1、空报文 0），缓冲区小就按 `cap` 截断并返回实际写入长度；`udp_bind` 的 port 0 由内核挑 |
| `std/net/uds.c6` | `std.net.uds` | AF_UNIX 本地套接字：`uds_pair`（`socketpair`）/`uds_listen(path, backlog)`/`uds_connect(path, timeout_ms)` 工厂 + `Uds` 的 `write_bytes`/`write_all`/`read_bytes`/`read_all`/`set_timeout`/`shutdown_write`/`close_socket`/`ok`、`UdsPair` 的 `ok_pair`/`close_pair`；`read_*` 到对端关闭返回 0；超时长连接沿用 `std.net.tcp` 的非阻塞 connect + `poll`；路径 socket 的 `unlink` 交给调用方 |
| `std/net/resolver.c6` | `std.net.resolver` | DNS 查询客户端（在 `std.net.dns` 报文层与 `std.net.udp` 传输层之上，零分配）：`resolver_open`（读 `/etc/resolv.conf`，没有就用 127.0.0.1:53）/`resolver_from_server` 工厂 + `Resolver` 的 `resolve_a`/`resolve_aaaa`/`resolve_ip`/`set_timeout`/`ok`、`parse_reply`（校验 id/TC/rcode 并提取 A/AAAA）；`resolver_conf_parse`/`resolver_conf_file` 单独暴露（能解内存里的 conf 文本），`ipv4_format`/`ipv6_format` 输出点分/压缩形式；一次一查，不做重试、EDNS0、DoT |
| `std/net/httpc.c6` | `std.net.httpc` | HTTP/1.1 客户端（在 `std.net.tcp`/`std.net.url` 之上，零分配）：`build_request`（先量再写，容量不够返回 -1 且 `dst` 一个字节不动）、`fetch`（连接、发送、收到完整响应、解析一次到位）、`parse_response`（1 完整 / 0 还不够 / -1 坏报文）、`Response` 的 `is_ok`/`header`/`header_int` 与字段 `status`/`reason`/`body`/`chunked`/`content_length`/`needs_close`；请求自动补 `Host`/`User-Agent`/`Accept`/`Connection: close`/`Content-Length`（调用方自己给了就不重复），响应支持 chunked 解码（含扩展与 trailer）；只做 `http://`，不跟重定向、不做 100-continue |
| `std/net/httpd.c6` | `std.net.httpd` | HTTP/1.1 服务端骨架（`std.net.http` + `std.net.tcp`，零分配）：`httpd_listen`/`accept_conn` 工厂 + `Server` 的 `port`/`set_timeout`/`close_socket`/`serve_once(handler, ud)`、`Conn` 的 `read_request`（1/0/-1，body 只按 `Content-Length`）/`begin`/`send_body`/`respond`/`respond_text`、`Request` 的 `method`/`target`/`path`/`query`/`body`/`header`；一次连接一个请求（响应带 `Connection: close`），chunked 请求与 absolute-form 一律 400，处理器返回 0 时回 404 |
| `std/net/router.c6` | `std.net.router` | 方法与路径路由表（零分配、固定 32 条）：`Router` 的 `add(method, pattern, id)`/`match`/`count`/`clear` + `Match` 的 `param`/`has`/`rest`/`wildcard`/`id`；`:name` 捕获一段（最多 4 个参数）、`*`/`*name` 捕获剩余全部且只能在末尾、方法大小写不敏感且 `"*"` 匹配任意方法、先注册先赢、按 `/` 严格切段（`/a/` 不等于 `/a`） |
| `std/net/assets.c6` | `std.net.assets` | 静态资源（在 `std.net.httpd` + `std.net.mime` 之上，零分配）：`assets_root(dir)` 工厂 + `Assets` 的 `resolve`（1 找到/0 不存在/-1 拒绝）/`serve`（200/403/404/500，8 KiB 流式写出）/`set_index`/`set_follow_links`/`ok`、`content_type_of`；先百分号解码再拒绝 `..` 段与 NUL，归一后必须仍在 root 下，默认 `lstat` 拒符号链接 |
| `std/net/session.c6` | `std.net.session` | 内存会话（零分配、固定 16 槽）：`session_store`/`session_store_ttl` 工厂 + `Store` 的 `create`/`find`/`destroy`/`destroy_all`/`expire`/`cookie`/`from_cookie` + `Session` 的 `id`/`get`/`set`/`has`/`remove`/`clear`/`valid`；32 位十六进制 id 来自 `std.core.rand`（非密码学）、数据是 256 字节里的 `key=value\n` 行、cookie 名固定 `sid`（`Path=/; HttpOnly; SameSite=Lax; Max-Age=...`） |
| `std/net/sse.c6` | `std.net.sse` | Server-Sent Events 流解析（零分配）：`sse_open`/`next` 按空行派发事件，`event`/`data`/`id`/`retry` 四个字段，多行 `data` 用 `\n` 拼进调用方缓冲；注释行忽略、BOM 跳过、`\n`/`\r\n`/`\r` 都认；EOF 前没空行收尾的半截事件按规范丢弃 |
| `std/net/socks5.c6` | `std.net.socks5` | SOCKS5（RFC 1928/1929）报文编解码（零分配，不含套接字）：`socks5_greeting`/`socks5_userpass`/`socks5_request` 造报文（`Socks5Addr` 支持 IPv4/IPv6/域名），`socks5_parse_method`/`socks5_parse_userpass`/`socks5_parse_reply`/`socks5_parse_addr` 解析，半包返回 0、坏包 -1；不做域名解析与 UDP 封装 |
| `std/net/mqtt.c6` | `std.net.mqtt` | MQTT 3.1.1 报文编解码（零分配，不含套接字）：`mqtt_parse_header` 给整包长度与视图（半包 0、坏包 -1），`mqtt_build_connect`/`mqtt_build_publish`/`mqtt_build_subscribe`/`mqtt_build_id`/`mqtt_build_empty` 造报文，`mqtt_parse_publish`/`mqtt_parse_connack`/`mqtt_parse_suback`/`mqtt_parse_id` 解析，`mqtt_topic_matches` 做 `+`/`#` 通配；`mqtt_varint`/`mqtt_varint_len` 处理剩余长度变长整数 |
| `std/net/http2.c6` | `std.net.http2` | HTTP/2 帧层（RFC 9113，零分配）：`h2_frame_write`/`h2_frame_head`（半包 0 / 完整 1 / 坏帧 -1）、`h2_head_write`、`h2_payload_off`（跳过 PADDED / PRIORITY 前缀）、`h2_preface_check`（24 字节 preface，短的给 0）、SETTINGS 的 `h2_settings_write`/`h2_settings_parse`/`h2_setting_find`、`h2_window_write`/`h2_window_parse`、`h2_rst_write`/`h2_rst_parse`、`h2_ping_write`/`h2_ping_parse`（8 字节负载）、`h2_goaway_write`/`h2_goaway_parse`；`H2Pipe` 把 `attach`/`send`/`recv`/`payload`/`discard`/`write` 收成一套同步读写；枚举 `H2Type`/`H2Flag`/`H2Error`/`H2SettingId`，`H2Frame`/`H2Setting`；不做优先级树与推送 |
| `std/net/http2c.c6` | `std.net.http2c` | h2c（明文 HTTP/2）客户端（在 `std.net.http2` + `std.encoding.hpack` + `std.net.tcp` 之上，零分配）：`h2c_connect`/`h2c_attach` 工厂 + `H2Client` 的 `ok`/`err`/`why`/`requests`/`next_stream`，`h2c_request`（任意方法 + 额外头 + body）与 `h2c_get`，`H2Response` 的 `status`/`body`/`hdrs` + `h2c_header`；连上先发 preface + SETTINGS 并等对端 SETTINGS 落地，SETTINGS/PING 自动应答、DATA 自动还 WINDOW_UPDATE、GOAWAY/RST_STREAM 让本次请求失败；一条连接串行发请求、流号 1/3/5…，CONTINUATION 与填充都拼装，请求体必须放得进首窗 |
| `std/net/http2d.c6` | `std.net.http2d` | h2c（明文 HTTP/2）服务端骨架（零分配）：`h2d_listen`/`h2d_accept` 工厂 + `Server` 的 `ok`/`port`/`set_timeout`/`close_socket`、`Conn` 的 `next_request`（1 拿到 / 0 对端收工 / -1 错）/`respond`/`respond_text`/`requests`/`err`/`why`/`close_conn`，`Request` 的 `method`/`scheme`/`authority`/`path`/`body`/`fields`/`stream`；连接第一件事必须是 preface（HTTP/1 报文判协议错），一条连接一次一个流（并发的流回 `RST_STREAM(REFUSED_STREAM)`），响应体必须放得进当前窗口；不做 h2 over TLS 的 ALPN 协商与推送 |
**集成示例**（`main` 只能写在模块外的文件里）

| 文件 | 模块 | 内容 |
| --- | --- | --- |
| `examples/wordcount.c6` | （无模块） | 把上面几块拼起来的示例程序：入口 `main` 只能写在**不属于任何模块**的文件里 |
| `examples/stdtour.c6` | （无模块） | 新模块的拼装示例（`cmake --build build --target std-tour`）：strbuf/path/hash/bits/utf8/deque 各一节，自带自检 |
| `examples/stdkit.c6` | （无模块） | 第三批模块的拼装示例（`cmake --build build --target std-kit`）：ascii/num/codec/rand/fs/set 各一节，自带自检 |
| `examples/stdbox.c6` | （无模块） | 第四批模块的拼装示例（`cmake --build build --target std-box`）：json/sha256/csv/env 各一节，自带自检 |
| `examples/stdweb.c6` | （无模块） | 第五批模块的拼装示例（`cmake --build build --target std-web`）：base64/url/uuid/mime 各一节，自带自检 |
| `examples/stdnet.c6` | （无模块） | 第六批模块的拼装示例（`cmake --build build --target std-net`）：inet/bitbuf/pqueue/ini 各一节，自带自检 |
| `examples/stdmore.c6` | （无模块） | 第七批模块的拼装示例（`cmake --build build --target std-more`）：bitset/glob/base32/http 各一节，自带自检 |
| `examples/stdnext.c6` | （无模块） | 第八批模块的拼装示例（`cmake --build build --target std-next`）：base58/varint/semver/cookie 各一节，自带自检 |
| `examples/stdnode.c6` | （无模块） | 第九批模块的拼装示例（`cmake --build build --target std-node`）：list/ring/utf16/ansi 各一节，自带自检 |
| `examples/stdform.c6` | （无模块） | 第十批模块的拼装示例（`cmake --build build --target std-form`）：props/multipart/punycode/width 各一节，自带自检 |
| `examples/stdembed.c6` | （无模块） | 第十一批（嵌入式基础）的拼装示例（`cmake --build build --target std-embed`）：fixed/crc/pool/frame 各一节，串成「采样 → 定点 → 分帧 → 校验 → 池」链路，自带自检 |
| `examples/stdtext.c6` | （无模块） | 第十二批（文本算法）的拼装示例（`cmake --build build --target std-text`）：regex 拆日志、fuzzy 命令补全、wrap 帮助折行、diff 配置对比，自带自检 |
| `examples/stdnum.c6` | （无模块） | 第十三批（数值类型）的拼装示例（`cmake --build build --target std-num`）：bignum 阶乘与进制、decimal 金额税额、rational 调和级数、complex 乘法与模，自带自检 |
| `examples/stdpack.c6` | （无模块） | 第十四批（压缩与文本编码）的拼装示例（`cmake --build build --target std-pack`）：lz4 压缩遥测帧、rle+delta 压采样、base85 转文本、hexdump 文本化，自带自检 |
| `examples/stdconf.c6` | （无模块） | 第十五批（配置与文档格式）的拼装示例（`cmake --build build --target std-conf`）：toml 读配置、xml 扫文档、query 解析/构建查询串、template 生成报告，自带自检 |
| `examples/stdcli.c6` | （无模块） | 第十六批（命令行工具基础）的拼装示例（`cmake --build build --target std-cli`）：args 解析参数、natural 排序与人类可读化、table 排版、proc 跑子进程，自带自检 |
| `examples/stdwire.c6` | （无模块） | 第十七批（网络协议基础）的拼装示例（`cmake --build build --target std-wire`）：sha1 向量、ws 握手/分帧、dns 查询与响应、loopback TCP 往返，自带自检 |
| `examples/stdalgo.c6` | （无模块） | 第十八批（算法与容器）的拼装示例（`cmake --build build --target std-algo`）：依赖拓扑排序 + 最短路、LRU 缓存、命令前缀树、地址区间，自带自检 |
| `examples/stdthread.c6` | （无模块） | 第十九批（并发与同步）的拼装示例（`cmake --build build --target std-thread`）：原子计数 + 自旋锁、互斥锁 + 条件变量握手、线程池跑任务、通道收发，自带自检 |
| `examples/stdterm.c6` | （无模块） | 第二十批（终端与进程控制）的拼装示例（`cmake --build build --target std-term`）：伪终端检测/窗口大小/原始模式、信号处理与屏蔽、管道读写与 EOF、poll 多路等待，自带自检 |
| `examples/stdclient.c6` | （无模块） | 第二十一批（网络客户端）的拼装示例（`cmake --build build --target std-client`）：UDP 绑定/连接/空报文/超时、UDS socketpair 与路径 socket、resolv.conf 解析 + 本地 DNS 子进程上的一次 A 查询、本地 HTTP 子进程上的一次 chunked GET，自带自检 |
| `examples/stdserve.c6` | （无模块） | 第二十二批（Web 服务端）的拼装示例（`cmake --build build --target std-serve`）：httpd 收请求、router 分发（参数/通配符）、assets 发静态文件（含 403 越界）、session 的 Set-Cookie 往返，客户端用 `std.net.httpc` 打回本地服务端子进程，自带自检 |
| `examples/stdcrypto.c6` | （无模块） | 第二十三批（消息摘要与密钥派生）的拼装示例（`cmake --build build --target std-crypto`）：md5 的 RFC 1321 向量与流式喂入、sha512/sha384 与 HMAC-SHA-512、HKDF 的 RFC 5869 用例、PBKDF2 的 RFC 6070 用例，最后用 HMAC-SHA-256 演示 token 签发/篡改检测，自带自检 |
| `examples/stdfsx.c6` | （无模块） | 第二十四批（文件系统进阶）的拼装示例（`cmake --build build --target std-fsx`）：临时文件/目录、匿名与文件映射（改字节后 sync 回盘）、目录树统计与删树、跨进程抢锁与超时等待，自带自检 |
| `examples/stdcipher.c6` | （无模块） | 第二十五批（对称加密基础）的拼装示例（`cmake --build build --target std-cipher`）：AES 的 FIPS 197 三组向量与 SP 800-38A CTR、ChaCha20 的 RFC 8439 块/加密向量、Poly1305 的 RFC 向量与流式喂入、`/dev/urandom` 随机，最后做一次 ChaCha20+Poly1305 的 encrypt-then-MAC 与篡改检测 |
| `examples/stddata.c6` | （无模块） | 第二十六批（数据格式）的拼装示例（`cmake --build build --target std-data`）：同一份嵌套数据走 bencode/msgpack/cbor 三种编码并核对规范字节，再用 PEM 封装一段 DER 并多块拆封 |
| `examples/stdprotobuf.c6` | （无模块） | protobuf 这条线的拼装示例（`cmake --build build --target std-protobuf`）：手写 tag 核对规范向量（`08 96 01` / `12 07 testing`）、用 `protoc6` 生成的编解码走一本通讯录（嵌套/map/oneof/optional）、未知字段与 group 跳过、坏输入拒绝 |
| `examples/stdcalc.c6` | （无模块） | 第二十七批（数值工具）的拼装示例（`cmake --build build --target std-calc`）：Welford 统计与分位数/直方图/相关、2x2 乘法与 3x3 行列式和线性方程组、3-4-5 向量与矩形交并、lerp/remap/缓动/Catmull-Rom |
| `examples/stdarch.c6` | （无模块） | 第二十八批（压缩与归档）的拼装示例（`cmake --build build --target std-arch`）：deflate 的 fixed/stored 往返、zlib 头与 Adler-32、gzip 头与 CRC-32/ISIZE、tar 两个文件的读写，最后把 tar 再用 gzip 压成 `.tar.gz` 并解压重读 |
| `examples/stdbin.c6` | （无模块） | 第二十九批（二进制文件格式）的拼装示例（`cmake --build build --target std-bin`）：解析 48 字节 WAV、遍历 70 字节 PNG 并把 IDAT 交给 zlib 解出像素、读 320 字节 ELF64 的节名、解 225 字节 ZIP 的 stored/deflate 两个条目 |
| `examples/stdimg.c6` | （无模块） | 第三十批（图像解码）的拼装示例（`cmake --build build --target std-img`）：同一张 2x2 图分别用 BMP（24 位自下而上）、TGA（RLE）、QOI（RGB 流）、PNM（P6）解成 RGBA 后逐像素比对，再用 QOI 编码器写回解一遍 |
| `examples/stdenc.c6` | （无模块） | 第三十一批（编码与凭据）的拼装示例（`cmake --build build --target std-enc`）：手写 DER 逐层读 INTEGER/OID/UTF8String/UTCTime、解析一张 829 字节自签证书、HS256 令牌验签与改字节/换密钥的拒绝、RFC 4226 与 RFC 6238 的 OTP 向量与时间窗口 |
| `examples/stdgfx.c6` | （无模块） | 第三十二批（图像与 LZW）的拼装示例（`cmake --build build --target std-gfx`）：LZW 编码→解码往返、3x2 透明 GIF、4x3 未压缩 RGB TIFF、同一张图的 32 位 DIB 与 PNG 两个 ICO 负载（结果必须逐字节一致），最后把 ICO 里那段 PNG 单独交给 `png_decode` |
| `examples/stddoc.c6` | （无模块） | 第三十三批（结构化文本格式）的拼装示例（`cmake --build build --target std-doc`）：HTML 分词后数标签/取 `href`/看 `script` 原文/解实体，遍历一份 YAML 配置把缩进还原成层级并解引号，展开一张折行的 vCard，读一份含两个事件的 iCalendar |
| `examples/stdproto.c6` | （无模块） | 第三十四批（网络协议编解码）的拼装示例（`cmake --build build --target std-proto`）：解析 SSE 事件流（含多行 data）、构造 SOCKS5 问候与域名 CONNECT 并解应答、构造/解析 MQTT CONNECT 与 PUBLISH 并做主题通配、Snappy 压缩往返 |
| `examples/stdexec.c6` | （无模块） | 第三十五批（二进制容器格式）的拼装示例（`cmake --build build --target std-exec`）：内存里现场拼出 cpio 归档（目录+文件+收尾）、PE32+ 映像（节表 + RVA 映射）、Mach-O 64 位映像（`LC_SEGMENT_64` + `LC_MAIN`）与 wasm 模块（导出表），再逐个解析 |
| `examples/stdser.c6` | （无模块） | 第三十六批（序列化与标记）的拼装示例（`cmake --build build --target std-ser`）：现场拼 BSON 与 UBJSON 文档、解一段 plistlib 生成的二进制 plist（58 字节）、把一段 Markdown 渲染成 HTML |
| `examples/stdsys.c6` | （无模块） | 第三十七批（系统视图）的拼装示例（`cmake --build build --target std-sys`）：打印 uname/负载/运行时长/CPU/页大小、rlimit/rusage、当前用户与主组，再用伪终端跑 `sh -c` 并抓它的输出 |
| `examples/stdhash.c6` | （无模块） | 第三十八批（哈希与校验）的拼装示例（`cmake --build build --target std-hash`）：SHA-3-256/SHAKE128、BLAKE2s-256/128、CRC-32C、XXH32/XXH64 的已知向量与流式一致性 |
| `examples/stdlegacy.c6` | （无模块） | 第三十九批（老图形格式）的拼装示例（`cmake --build build --target std-legacy`）：现场拼 PCX（调色板 + RLE）、Radiance HDR（RGBE + 色调映射）、XBM、XPM 四种老格式再解析 |
| `examples/stdfont.c6` | （无模块） | 第四十批（字体与矢量）的拼装示例（`cmake --build build --target std-font`）：现场拼 BDF 字体、WOFF 容器、SVG 路径与最小 TrueType，各自解析一遍 |
| `examples/stddisk.c6` | （无模块） | 第四十一批（分区与文件系统）的拼装示例（`cmake --build build --target std-disk`）：现场拼 MBR+GPT、FAT16 BPB 与目录、ISO 9660 卷与目录记录、ext2 超级块与 inode |
| `examples/stdtranscode.c6` | （无模块） | 第四十二批（老式文本编码）的拼装示例（`cmake --build build --target std-transcode`）：basE91、uuencode、yEnc、EBCDIC 各编码一遍再解回原文 |
| `examples/stdaudio.c6` | （无模块） | 第四十三批（音频容器）的拼装示例（`cmake --build build --target std-audio`）：MP3 标签与帧头、Ogg 页与 Opus 头、FLAC 的 STREAMINFO/VORBIS_COMMENT、MIDI 轨事件 |
| `examples/stdproto2.c6` | （无模块） | 第四十四批（文本行协议）的拼装示例（`cmake --build build --target std-proto2`）：SMTP 应答/命令/DATA 点填充、FTP 应答/PASV/列表行、RESP 编解码、Telnet IAC 协商与去转义 |
| `examples/stdstruct.c6` | （无模块） | 第四十五批（基础数据结构）的拼装示例（`cmake --build build --target std-ds`）：树状数组、线段树、并查集、布隆过滤器各跑一遍 |
| `examples/stdwords.c6` | （无模块） | 第四十六批（文本变换）的拼装示例（`cmake --build build --target std-words`）：slug 化、五种命名风格、罗马数字全范围往返、Soundex/Metaphone |
| `examples/stdnumeric.c6` | （无模块） | 第四十七批（数值工具）的拼装示例（`cmake --build build --target std-math2`）：矢量运算、多项式求值/求导/求根、FFT 往返与单频频谱、样条采样；链接带 `-lm` |
| `examples/stdtime.c6` | （无模块） | 第四十八批（时间工具）的拼装示例（`cmake --build build --target std-time`）：日历换算、ISO 8601 解析/格式化、时长解析/格式化、cron 匹配与下次运行 |
| `examples/stdpacket.c6` | （无模块） | 第四十九批（网络报文）的拼装示例（`cmake --build build --target std-packet`）：NTP 时间戳与偏移、syslog 两种 RFC、STUN 属性与 XOR 地址、TFTP 四种报文 |
| `examples/stddb.c6` | （无模块） | 第五十批（日志与数据库）的拼装示例（`cmake --build build --target std-db`）：环形日志过滤与 dump、SQLite 文件头/页/单元、PostgreSQL 报文与启动包、MySQL 握手与 COM_QUERY |
| `examples/stdhash2.c6` | （无模块） | 第五十一批（非加密散列补齐）的拼装示例（`cmake --build build --target std-hash2`）：FNV（一次性 + 流式）、Adler-32（合并）、MurmurHash3 32/128、SipHash 2-4/1-3 |
| `examples/stdordered.c6` | （无模块） | 第五十二批（有序容器）的拼装示例（`cmake --build build --target std-ordered`）：Treap 排名/第 k 小、堆 top-k 与排序、跳表有序遍历、频次计数器 |
| `examples/stdcmp.c6` | （无模块） | 第五十三批（变换式压缩积木）的拼装示例（`cmake --build build --target std-bwt`）：BWT↔逆变换、MTF、差分（字节与时间戳）、规范 Huffman 往返 |
| `examples/stdsubs.c6` | （无模块） | 第五十四批（字幕与播放列表）的拼装示例（`cmake --build build --target std-subs`）：四种文本格式都用游标方法（`doc.open`/`doc.next`/`doc.count`/`doc.seek`）演示 |
| `examples/stdcreds.c6` | （无模块） | 第五十五批（凭据与配置）的拼装示例（`cmake --build build --target std-creds`）：netrc 查找、ssh 主机匹配与选项、公钥行、crontab 定时行与环境变量，全部方法调用 |
| `examples/stdgeo.c6` | （无模块） | 第五十六批（地理编码）的拼装示例（`cmake --build build --target std-geo`）：球面距离/方位/包围盒（方法）、Geohash、Maidenhead 网格、度分秒格式化；链接带 `-lm` |
| `examples/stdpkg.c6` | （无模块） | 第五十七批（目标文件与包）的拼装示例（`cmake --build build --target std-pkg`）：ar 成员与按名查找、COFF 节、Java class 常量池与方法、RPM 头取值 |
| `examples/stdcheck.c6` | （无模块） | 第五十八批（校验与纠错）的拼装示例（`cmake --build build --target std-check`）：Luhn/ISBN/Verhoeff 校验位、CRC-8/16 流式与方法、汉明纠 1 位错、经典密码往返 |
| `examples/stdlinux.c6` | （无模块） | 第五十九批（Linux 配置文本）的拼装示例（`cmake --build build --target std-linux`）：/proc/mounts 反转义、fstab 查找、os-release 取值、unit 文件分段取值 |
| `examples/stdbin2.c6` | （无模块） | 第六十批（二进制与数值工具）的拼装示例（`cmake --build build --target std-bin2`）：LE/BE 读写、按位打包、fp16/bf16 转换、对齐工具；链接带 `-lm` |
| `examples/stdclean.c6` | （无模块） | 第六十一批（文本清洗与标注）的拼装示例（`cmake --build build --target std-clean`）：SanOpts 清洗、TabStops 展开/还原、Quoter 引用往返、NatoOpts 拼读解码 |
| `examples/stdcolor.c6` | （无模块） | 第六十二批（颜色与单位）的拼装示例（`cmake --build build --target std-color`）：颜色 hex/HSL/混合/对比度、GIMP 调色板、命名颜色与最近匹配、单位换算 |
| `examples/stdcontainers.c6` | （无模块） | 第六十三批（基础容器补充）的拼装示例（`cmake --build build --target std-cont`）：栈做括号匹配、队列验回绕、槽位分配与复用、多重集合计数与最多次数 |
| `examples/stdstats2.c6` | （无模块） | 第六十四批（统计小工具）的拼装示例（`cmake --build build --target std-stats`）：直方图分箱与众数箱、SMA/EMA、序列均值/标准差/相关、分位数与四分位；链接带 `-lm` |
| `examples/stdsearch.c6` | （无模块） | 第六十五批（字符串算法）的拼装示例（`cmake --build build --target std-search`）：KMP/BMH 查找与计数、后缀数组检索与 LCP、回文与异位词 |
| `examples/stdlegacy2.c6` | （无模块） | 第六十六批（老音频格式头）的拼装示例（`cmake --build build --target std-audio2`）：AIFF 块与 80 位采样率、AU 编码、VOC 块遍历、IRCAM 浮点采样率 |
| `examples/stdnet2.c6` | （无模块） | 第六十七批（小型文本协议）的拼装示例（`cmake --build build --target std-proto3`）：IRC 消息解析与构造、Gopher 菜单遍历、WHOIS 字段取值、ident 端口对与应答 |
| `examples/stdmarkup.c6` | （无模块） | 第六十八批（轻量标记语言）的拼装示例（`cmake --build build --target std-markup`）：reST 结构、Org 的 TODO/标签/链接、LaTeX 章节与转义、POD 段落与 strip |
| `examples/stdtextan.c6` | （无模块） | 第六十九批（文本分析）的拼装示例（`cmake --build build --target std-textan`）：切词统计、切句、字符三元组频次、Flesch 可读性与年级 |
| `examples/stdcfg.c6` | （无模块） | 第七十批（系统配置文件）的拼装示例（`cmake --build build --target std-cfg2`）：`.env` 取值、`hosts` 别名查找、`resolv.conf` 统计、`known_hosts` 匹配 |
| `examples/stdmatch.c6` | （无模块） | 第七十一批（匹配与对齐）的拼装示例（`cmake --build build --target std-match`）：多模式扫描、滚动哈希查找、区间集合合并/挖洞、GATTACA 序列比对 |
| `examples/stdasync.c6` | （无模块） | 第七十二批（异步编程基础）的拼装示例（`cmake --build build --target std-async`）：Future 回调与 all/any、定时器堆、协作式任务、poll 事件循环 + 定时器 |
| `examples/stdasync2.c6` | （无模块） | 第七十三批（async 之上再盖一层）的拼装示例（`cmake --build build --target std-async2`）：事件循环 tick、按行异步读、退避重试、完成计数组 |
| `examples/stdmath3.c6` | （无模块） | 第七十四批（数值方法与拟合）的拼装示例（`cmake --build build --target std-math3`）：三种求根、RK4/Euler 对比、黄金分割/三分/网格求极小、直线与二次最小二乘 |
| `examples/stdlinalg.c6` | （无模块） | 第七十五批（线性代数）的拼装示例（`cmake --build build --target std-linalg`）：LU 求解/求逆/行列式、Jacobi 特征值与幂法、8 阶 Poisson 三对角、CSR 的 SpMV 与转置 |
| `examples/stdsearch2.c6` | （无模块） | 第七十六批（检索与关键词）的拼装示例（`cmake --build build --target std-search2`）：倒排索引单词/AND 查询、BM25 长短文档对比、词频 Top-3、词干化五例 |
| `examples/stdgraph2.c6` | （无模块） | 第七十七批（图算法进阶）的拼装示例（`cmake --build build --target std-graph2`）：Kruskal/Prim 互验、CLRS 最大流、Tarjan 分量、Kuhn 匹配 |
| `examples/stdasync3.c6` | （无模块） | 第七十八批（co / async-await 框架）的拼装示例（`cmake --build build --target std-async3`）：三种挂起点、宏式线性 await、结构化并发（含失败传播）、并发额度转交 |
| `examples/stdgeo2.c6` | （无模块） | 第七十九批（计算几何）的拼装示例（`cmake --build build --target std-geo2`）：凸包面积/周长/点内、凹多边形形心与边游标、线段相交/共线重叠/投影、最近点对分治 vs 暴力 |
| `examples/stdasync4.c6` | （无模块） | 第八十批（语言级 async）的拼装示例（`cmake --build build --target std-async4`）：`async`/`await` 的行读写、`AChan` 收发、`apump_fd` 转发、`Rt.wait`/`Rt.run` 驱动 |
| `examples/stdmesh.c6` | （无模块） | 第八十一批（三维网格）的拼装示例（`cmake --build build --target std-mesh`）：OBJ 四面体（顶点/面游标 + 包围盒）、STL ASCII 与二进制（面积）、PLY 四边形面、MTL 材质查表 |
| `examples/stdhttps.c6` | （无模块） | 第八十二批的拼装示例（`cmake --build build --target std-https`）：密钥调度对参考值、同步/异步 HTTPS 明文与加密往返、以及 async 框架开销指标 |
| `examples/stdasync5.c6` | （无模块） | 第八十三批的拼装示例（`cmake --build build --target std-async5`）：额度、任务组、预算、协作取消四个横切面各一节，最后打框架开销指标 |
| `examples/stdub.c6` | （无模块） | 第八十四批（静态分析三件套）的拼装示例（`cmake --build build --target std-ub`）：先用 `std.analysis.pp` 展开宏/`#include "..."`/角色宏（`-I DIR` 给搜索目录，系统头 `<...>` 保持 opaque），再用 lex/parse/ub 分析一段 9 处 UB 的演示源码，按 `文件:行:列: 一定/可能 [UB-XXX] 标题` 打印（位置经 `pp_locate` 映射回**原始**文件与行列，命中处出自宏时附一行「经宏 | NAME 定义于 file:line」），每条附「修法」与可直接粘贴的「代码」；`--strict` 下预处理错误也算失败（rc=2） |
| `examples/stdsec.c6` | （无模块） | 第八十五批（密钥交换 + 安全策略）的拼装示例（`cmake --build build --target std-sec`）：X25519 握手、HSTS 策略库、robots 许可、base45 指纹各一节，最后串成一条「响应头 → 策略 → 许可 → 指纹」的流水线（75 条检查） |
| `examples/stdmw.c6` | （无模块） | 第八十六批（服务端中间件语义）的拼装示例（`cmake --build build --target std-mw`）：限流、缓存、邮件编码、模糊匹配各一节，最后串成「限流 → 缓存 → 回源」的请求路径（60 条检查） |
| `examples/stdproto4.c6` | （无模块） | 第八十七批（发现与配置协议）的拼装示例（`cmake --build build --target std-proto4`）：CoAP/DHCP/SSDP 三个报文层各一节 + 文本折叠，最后串成「发现 → 取数 → 写日志」（56 条检查） |
| `examples/stdops.c6` | （无模块） | 第八十八批（网络运维 + 媒体清单）的拼装示例（`cmake --build build --target std-ops`）：NetFlow/WoL/WebVTT/DNS 区域各一节，最后串成「找主机 → 唤醒 → 记流 → 出字幕」（62 条检查） |
| `examples/stddocs.c6` | （无模块） | 第八十九批（文档与邮件）的拼装示例（`cmake --build build --target std-docs`）：单复数 / mbox / KDL / RTF 各一节，最后串成「配置 + 邮件 + 数量 + 正文」（48 条检查） |
| `examples/stdmgmt.c6` | （无模块） | 第九十批（网络管理与可观测）的拼装示例（`cmake --build build --target std-mgmt`）：Prometheus / Gemini / SNMP / NNTP 各一节，最后串成健康检查并输出暴露格式（53 条检查） |
| `examples/stdutil.c6` | （无模块） | 第九十一批（网段/字节序/排序键/断词）的拼装示例（`cmake --build build --target std-util`）：四个模块各一节，最后串成「主机清单 → 归组 → 排序 → 折行」（45 条检查） |
| `examples/stdh2.c6` | （无模块） | 第九十二批（HTTP/2）的拼装示例（`cmake --build build --target std-h2`）：HPACK / 帧层各一节，`fork` 起 h2c 服务端让 h2c 客户端在同一条连接上打三条流，最后验 HTTP/1 报文被 preface 拒绝（49 条检查） |
| `examples/stdquic.c6` | （无模块） | 第九十四批（QUIC 与 HTTP/3）的拼装示例（`ctest --test-dir build -R '^std-quic$'`）：变长整数与帧、流与流控、一条 1-RTT 连接、一次 HTTP/3 GET、按 CID 分流共五节（72 条检查） |
| `examples/stdwebpki.c6` | （无模块） | 第九十五批（RSA / ECDSA / X.509 / WebPKI）的拼装示例（`ctest --test-dir build -R '^std-webpki$'`）：RSA PKCS#1/PSS、ECDSA P-256、X.509 v3 解析与单级验签、WebPKI 离线链、TLS 1.3 CertificateVerify 共五节（30 条检查） |

| `std/data/bson.c6` | `std.data.bson` | BSON（MongoDB 的二进制 JSON，零分配）：`bson_open` 校验总长度与结尾 `0x00`，`next` 逐元素给类型/名字/值视图；标量访问器 `bson_string`/`bson_int64`（int32 做符号扩展）/`bson_double`/`bson_bool`/`bson_binary`/`bson_objectid`；`bson_subdoc` 进子文档与数组，`bson_find` 按名字找。unknown/regex/code/decimal128 等未支持类型按坏数据（-1） |
| `std/data/ubjson.c6` | `std.data.ubjson` | UBJSON（零分配，扁平事件流）：`ubj_open` + `next` 吐标量与 `UBJ_ARRAY`/`UBJ_OBJECT`/`UBJ_KEY`/`UBJ_END`；解 `Z N T F i U I l L d D H C S`，支持 `$`（统一类型）与 `#`（计数）优化容器，计数读满自动闭合；深度上限 16、计数上限 1e6 |
| `std/data/plist.c6` | `std.data.plist` | Apple **二进制**属性列表 `bplist00`（零分配）：`plist_open` 读 32 字节尾部（`offset_size`/`ref_size`/对象数/根/偏移表），`plist_root`/`plist_count`/`plist_at`/`plist_key`/`plist_get` 走引用号；标量 `plist_string`/`plist_int`/`plist_double`/`plist_bool`/`plist_data`/`plist_date`/`plist_utf16`/`plist_uid`。文本（XML）plist 请用 `std.data.xml` |
| `std/analysis/ast.c6` | `std.analysis.ast` | 可复用的 c6 AST（C99 子集 + c6 全部扩展），c6→C99 转换器与 UB 分析器的公共语法树基础：`AstType`（`AT_*` 24 种，含 `@T`/`T[:]`/元组/闭包/泛型实例/`typeof`）、`AstExpr`（`AE_*` 32 种 + `AST_OP_*` 全套运算符）、`AstStmt`（`AS_*` 28 种，含 `defer`/`errdefer`/`try`/`catch`/`foreach`/`co`/`spawn`/`task`/解构）、`AstDecl`（`AD_*` 12 种，含 struct 内联方法、enum、interface、test、宏）与 `AstParam`/`AstField`/`AstEnumItem`/`AstGenParam`/`AstGenArg`/`AstMacroParam`/`AstFStrPart`；**零堆分配**、无全局可变状态、不依赖 lex/parse（只 import types/mem/str）；`ast_program`/`ast_unit`/`ast_builder` 三工厂 + `AstBuilder` 上的 `t_*`/`e_*`/`s_*`/`d_*` 便捷构造（分配失败返回 0 并置 `oom`，不崩）；`unit_add_decl`/`block_add`/`func_add_param`/`struct_add_field`/`struct_add_method`/`enum_add_item`/`call_add_arg`/`init_add_elem`/`fstring_add_part`/`tuple_add_elem`/`generic_add_arg`/`unit_add_import`/`program_add_unit` 都是 O(1) 追加且 NULL 安全；`ast_*_kind_name`/`ast_op_name` 名字表（未知 `?`）；`ast_dump(u, buf, cap)` 出稳定 S 表达式（先量再写，放不下返回 -1 且不写半截，深度上限 256） |
| `std/analysis/lex.c6` | `std.analysis.lex` | 流式 C6 分词器（零分配、可回溯）：`lx_open`/`lx_open_cstr` 建 `Lexer`（**纯值**，整个结构体赋值就是快照/回滚），`lx_next` 依次给 `IDENT`/`KEYWORD`/`NUM`/`FLOAT`/`STR`/`CHAR`/`PUNCT`/`EOF`，`lx_peek(n)` 前瞻；`Token` 带 `line`/`col`/`ival`/`base`/`uns`/`nlong`，关键字单独编号（`kw`）避免逐字串比；`tok_is`/`tok_is_kw`/`tok_str_body` 做判断，坏字符只记 `nerr` 不中断 |
| `std/analysis/parse.c6` | `std.analysis.parse` | 递归下降解析器（全部节点在调用方 `Arena`）：用 `std.analysis.ast` 的 `AstBuilder` 构建完整 `AstUnit`/`AstProgram`（`parse_unit`/`parse_ast`），同时保留语义视图 `Program`/`Func`/`Sym`/`Type`（`parse_program`/`parse_program_file`）供 UB 分析器使用；覆盖 c6 全部声明/类型/语句/表达式（struct 内联方法与泛型、interface、enum、typedef、宏声明、函数字面量与闭包、f-string、指定初始化、元组解构、`defer`/`errdefer`/`try`/`catch`/`foreach`、`co`/`spawn`/`task`/`thread`、`asm`、`async`/`await`、`sizeof`/`alignof` 等）；**类型/布局/对齐/严格别名层（x86-64 SysV）**：`Type` 带 `size`/`align`/`is_signed`/`is_const`/`is_volatile`/`is_enum`/`is_packed`/`is_union`/`is_func`/`is_closure`/`is_tuple`/`is_slice`/`is_managed`/`fields`/`nfields`/`underlying`/`array_known`，`TypeField` 带 `offset`/`bit_offset`/`bit_width`/`is_bitfield`；struct/union 按 SysV 规则算 padding、位域（同 `bits` 相邻打包、零宽强制对齐、packed 按位紧排）、`__attribute__((packed))`/`((aligned(N)))`、数组/tuple/嵌套匿名聚合/typedef/typeof/泛型实例（`Vect@int` 按实参签名缓存）/enum（默认 int 4/4，值超 int 取 long 8/8）布局；标准别名 `u8`…`u64`/`i8`…`i64`/`f32`/`f64`/`usize`/`isize`/`size_t`/`ssize_t`/`byte` 无 typedef 也能解析；`node_const_int` 折叠 `sizeof`/`_Alignof`/enum/typedef/算术/强转；公开类型 API `type_align_of`/`type_size_of`/`type_find_field`/`type_field_offset`/`type_is_compatible`/`type_alias_compatible`（C99 6.5p7：同类型/对应有符号无符号/字符类型/聚合递归含兼容成员/union 成员/一侧 `void*`）/`type_is_char`/`type_is_integer`/`type_is_pointer`/`type_is_scalar`/`type_is_aggregate`/`type_is_void`/`type_is_float`/`type_can_align`；辅助 `parse_type_of`/`parse_decl_type`/`parse_decl_sym`/`parse_func_param`/`parse_local_find`/`node_const_int`/`parse_errors`；`#include`/`#define` 等预处理行由词法层原样跳过不展开（`__attribute__` 跳过、`_Generic` 保留为未知节点，不记解析错误）；**真正认不出来的构造只记账不炸**（`Program.nerr` + `errl/errc` 前 32 条），调用方据此报「这块没检查」 |
| `std/analysis/ub.c6` | `std.analysis.ub` | 未定义行为检查引擎（基于 `std.analysis.cfg` 的精确 CFG 数据流，遍历 `std.analysis.ast` 的 `AstExpr`/`AstStmt`，语义视图仍取 `std.analysis.parse`）：`ub_open`/`ub_set_program`/`ub_run`/`ub_findings`，27 类检查（除零、`INT_MIN/-1`、常量溢出、移位、数组与堆越界、空指针解引用、释放后使用/重复释放、返回局部地址、读未初始化堆、零长数组、`memcpy` 重叠、空指针实参、释放非堆指针、数据竞争、未对齐指针访问 `UB-ALIGN`、严格别名违规 `UB-STRICTALIAS`、指针算术越出对象 `UB-PTRARITH`、不同对象指针比较 `UB-PTRCMP`、调用空函数指针 `UB-NULLCALL`、函数指针类型不兼容 `UB-CALLTYPE`、未初始化栈读取 `UB-UNINIT-STACK`、写只读段 `UB-RODATA`、局部地址悬垂 `UB-DANGLE`、非 void 函数缺返回 `UB-NORETURN`、无序列点重复修改 `UB-UNSEQ`、审计模式下逐条报说不准的访问）；对每个函数 `cfg_build` 建图后按基本块工作表前向迭代到不动点（入口状态=参数/全局，块内顺序执行检查与转移，沿边传状态；`CFG_E_TRUE`/`FALSE`/`CASE` 边做条件/区间/switch case 细化；回边迭代 + 状态 join 取包络/降级，64 轮/12000 步上限超限保守降 unknown；收敛后统一落 Finding 避免暂态误报）；`switch` 穿透/`break`、`goto`、`while(1)` 不可达、嵌套循环 `break`/`continue`、`defer`/`errdefer`/`try`/`err`/`catch` 清理边都由 CFG 精确驱动（`defer` 在 `return`/`break`/`goto` 退出都执行，`errdefer` 只在错误路径执行）；会做字段敏感 points-to 别名（`q = p`、`q = p + 1`、结构体字段 `s.f`、数组元素 `a[i]`、`*pp`）、跨函数升级为**全程序 L1**（建调用图：直接调用 + 函数指针按 points-to 目标集合，Tarjan 求 SCC 后按环迭代到不动点；每个函数出一份可组合摘要：参数状态转移、全局/静态读写、字段与堆对象路径、返回值与出参写入、释放集合），调用点把实参的 points-to/别名/符号大小/区间绑进摘要键做**上下文敏感**套用、把被调对全局/出参/字段路径的作用写回调用方——`drop3→drop2→drop1→free` 多层链、大函数、递归/互递归释放、全局指针与结构体字段指针跨函数释放都追得到（证明不了的进 `ub_unproven`/`-S` 报），跨函数内联按语句预算控制（不再限制「≤48 条语句 / 深度 3」）、循环变量的常量范围（`for (i < 7) a[i]`）、`strcpy` 字面量长度和 `*(a + k)` 判越界，认 `realloc` 接手后其全部别名作废（按 points-to 反查，含 NULL 回退分支）、支持 `malloc(n)`/`malloc(4*n)` 这类符号大小与区间越界，并在全局变量地址进线程入口时报「可能的数据竞争」，还识别 `if (p)` / `p && …` / `if (!p) return;` 这些守卫，每条给「一定/可能」两档可信度与**具体修法**（`Fix.text` + 可直接粘贴的 `Fix.code`），支持 `// c6ub-ignore` 抑制，同一行同类只报一遍；`ub_accesses()`/`ub_unproven()` 给出「分析了多少处访问、其中多少处说不准」（说不准的交给 `c6 -b` 运行时兜）；`UbOpts.audit_unproven` 打开后每处说不准的访问都报成 `UB-UNAUDITED`（`/// c6ub-proven` 可标审计过） |
| `std/analysis/cfg.c6` | `std.analysis.cfg` | 精确控制流图（CFG）构建器，补齐 UB 诚实清单 L7（`switch` 穿透、无限循环、`goto` 跨作用域）的基础设施缺口：`cfg_build(arena, body)` 从 `AstStmt` 函数体建图（零堆分配、无全局可变状态、只依赖 ast/mem/str），`Cfg` 持 entry/exit 与块表；`CfgBlock` 带 `succ`/`pred`/`stmts`/`reachable`/`is_cleanup`/`code_count`，`CfgEdge` 用 `CfgEdgeKind`（`CFG_E_NORMAL`/`TRUE`/`FALSE`/`CASE`/`DEFAULT`/`BREAK`/`CONTINUE`/`GOTO`/`RETURN`/`ERROR`/`CLEANUP_NORMAL`/`CLEANUP_ERR`/`FALLTHROUGH`/`ENTRY`/`EXIT`）并带 `cond`/`is_err`/`implicit`；精确处理 `if/else`、`while`、`do`、`for`、`switch`（case 多值/范围、显式 fallthrough、break、无 default 隐式兜底、嵌套块内 case 归最近 switch）、`goto`/label（前向/后向/跨块/跨作用域/多 label 合并/重复 label 不崩）、`break`/`continue` 绑最近循环或 switch、`return`、`defer`/`errdefer` LIFO 清理链（正常只跑 defer、错误跑 defer+errdefer）、`try`/`err`/`catch` 错误边、`err(...)` 错误边；查询助手 `cfg_block_count`/`cfg_edge_count`/`cfg_reachable_count`/`cfg_block_at`/`cfg_find_block`/`cfg_succ_count`/`cfg_pred_count`/`cfg_succ_at`/`cfg_pred_at`/`cfg_find_edge`/`cfg_dominates`/`cfg_edge_kind_name`；未解析 goto/break/continue 只计数不崩（`n_unresolved_*`），空体/空块给 entry->exit；`AE_COND`/`try`/`catch` 等按文件头约定简化，`&&`/`||` 不切块 |
| `std/analysis/emitc.c6` | `std.analysis.emitc` | 可读 C99 发射器（AST→C，零分配、两趟先量后写、确定性输出、不内联运行时 preamble）：`EmitOpts`（`single_file`/`line_markers`/`indent_width`/`emit_runtime`）、`EmitC` 状态、`emitc_open`/`emitc_unit`/`emitc_program`/`emitc_finish`/`emitc_errors`；保留源码标识符（仅 C 关键字追加 `_`、保留前缀加 `c6u_`），真实 C 类型（定宽→`<stdint.h>`、`bool`→`<stdbool.h>`、切片→`struct c6_slice_<elem>{data,len}`、struct/union/enum/typedef 原样、函数原型/定义带形参名），完整 C99 优先级最小括号，结构化 `if/else`/`while`/`do`/`for`/`switch`/`goto`/`label`，初始化器与指定初始化，`/* path:line */` 与可选 `#line`；`module`/`import` 发注释，`test` 默认不输出，`defer`/`errdefer` 注释+内联体；已落地 c6 扩展：切片 `T[:]`、`foreach`、方法、元组、`defer`/`errdefer`、`T!error`/`try`/`catch`/`iserr`、f-string、简单 struct 泛型单态化、接口/vtable 分派与简单捕获闭包（函数指针转闭包、标量/结构体/切片/状态捕获、返回闭包；变参/可失败/嵌套/托管捕获等按 `em_todo` 显式报未支持并计入 `nerr`）；`emitc_program` 单文件合并时跨 unit 去重函数原型与类型名 |
| `std/analysis/pp.c6` | `std.analysis.pp` | c6 预处理器与宏展开器（零堆分配、无全局可变状态、只 import types/mem/str，核心展开不碰真实文件系统）：`PpOpts`（`incdirs`/`n_incdirs`/`max_include_depth`/`max_expansions`/`max_output`/`keep_line`/`expand_system`/`missing_include_opaque`）、`PpFile`/`PpFiles` + `pp_files_init`/`pp_add_file` 虚拟文件表、`pp_opts_default`/`pp_expand(a, path, src, opts, files)` 入口、`PpResult`（`text`/`map`/`nerr`/`errl`/`errc`/`nerrl`/`nfiles`/`nexpr`）与 `pp_locate(r, out_line, out_col, PpLoc*)`（输出位置→源文件/行/列；宏展开定位到调用点并带宏名、`macro_line`、`def_file`）；指令支持 `#include`（当前目录→`incdirs`→虚拟表，缺失记 nerr 或 opaque，`<x>` 默认 opaque 保留原行）、`#pragma once`/include guard/深度上限、`#define` 对象/函数/变参、`#undef`、`#if/#ifdef/#ifndef/#elif/#else/#endif`（整数表达式、`defined`、算术/位/逻辑/比较/三元/括号、未知标识符按 0、跳过分支不展开）、`#line`、`#error`、行续接与注释/字符串/字符字面量；宏展开支持实参替换、`#` 字符串化、`##` 拼接（含空变参吞逗号）、`__LINE__`/`__FILE__`、hideset 递归保护、跨行调用、重扫与展开/输出上限；角色宏 `expr`/`stmt`/`ident`/`type`（`expr` 实参加括号并展开成 `( … )`、`stmt` 展开成 `{ … }`、局部变量卫生重命名 `<宏名>__<变量名>__h<展开号>`、`__local` 保留原名、`#`/`##` 只允许 `ident` 实参）；错误统一记 `nerr`/`errl`/`errc`（前 32 条）不崩 |
| `std/text/markdown.c6` | `std.text.markdown` | Markdown（CommonMark 常用子集）→ HTML，零分配，结果写调用方缓冲区：`markdown_render` 支持 ATX 标题、段落、围栏代码（带语言名给 `class="language-xx"`）、引用、无序/有序列表、分隔线；`markdown_inline` 支持 `` `code` ``、粗体、斜体、`[文字](链接)`、`<http://…>` 自动链接、反斜杠转义，正文 `& < > "` 会转义；不做嵌套列表/表格/HTML 透传 |
`std/` 下每个 `.c6` 都自带 `test` 块，`cmake --build build --target stdtest` 逐个跑，输出形如（数字会随模块增加变化，
以实际输出为准）：

```
std/analysis/ast.c6        39 test(s), 0 failure(s)
std/analysis/lex.c6        32 test(s), 0 failure(s)
std/analysis/parse.c6      58 test(s), 0 failure(s)
std/analysis/ub.c6         153 test(s), 0 failure(s)
std/analysis/cfg.c6        44 test(s), 0 failure(s)
std/analysis/emitc.c6      44 test(s), 0 failure(s)
std/analysis/pp.c6         44 test(s), 0 failure(s)
std/container/bitset.c6    11 test(s), 0 failure(s)
std/container/deque.c6     9 test(s), 0 failure(s)
std/container/list.c6      4 test(s), 0 failure(s)
std/container/map.c6       9 test(s), 0 failure(s)
std/container/pqueue.c6    38 test(s), 0 failure(s)
std/container/range.c6     6 test(s), 0 failure(s)
std/container/ring.c6      2 test(s), 0 failure(s)
std/container/set.c6       17 test(s), 0 failure(s)
std/container/sort.c6      30 test(s), 0 failure(s)
std/container/span.c6      6 test(s), 0 failure(s)
std/container/vec.c6       42 test(s), 0 failure(s)
std/core/bits.c6           6 test(s), 0 failure(s)
std/core/crc.c6            3 test(s), 0 failure(s)
std/core/err.c6            3 test(s), 0 failure(s)
std/core/fixed.c6          4 test(s), 0 failure(s)
std/core/hash.c6           7 test(s), 0 failure(s)
std/core/math.c6           6 test(s), 0 failure(s)
std/core/geometry.c6      2 test(s), 0 failure(s)
std/core/interp.c6        2 test(s), 0 failure(s)
std/core/stats.c6         3 test(s), 0 failure(s)
std/core/matrix.c6        3 test(s), 0 failure(s)
std/core/mem.c6            7 test(s), 0 failure(s)
std/core/pool.c6           2 test(s), 0 failure(s)
std/core/rand.c6           9 test(s), 0 failure(s)
std/core/types.c6          4 test(s), 0 failure(s)
std/data/csv.c6            41 test(s), 0 failure(s)
std/data/bencode.c6        24 test(s), 0 failure(s)
std/data/msgpack.c6        24 test(s), 0 failure(s)
std/data/cbor.c6           24 test(s), 0 failure(s)
std/data/pem.c6            32 test(s), 0 failure(s)
std/data/wav.c6            2 test(s), 0 failure(s)
std/data/png.c6           33 test(s), 0 failure(s)
std/data/elf.c6            2 test(s), 0 failure(s)
std/data/zip.c6            7 test(s), 0 failure(s)
std/data/bmp.c6            2 test(s), 0 failure(s)
std/data/tga.c6            2 test(s), 0 failure(s)
std/data/qoi.c6            2 test(s), 0 failure(s)
std/data/pcx.c6            24 test(s), 0 failure(s)
std/data/hdr.c6            24 test(s), 0 failure(s)
std/data/xbm.c6            24 test(s), 0 failure(s)
std/data/xpm.c6            24 test(s), 0 failure(s)
std/data/bdf.c6            24 test(s), 0 failure(s)
std/data/woff.c6           24 test(s), 0 failure(s)
std/data/svg.c6            24 test(s), 0 failure(s)
std/data/ttf.c6            24 test(s), 0 failure(s)
std/data/mbr.c6            24 test(s), 0 failure(s)
std/data/fat.c6            24 test(s), 0 failure(s)
std/data/iso.c6            24 test(s), 0 failure(s)
std/data/ext2.c6           24 test(s), 0 failure(s)
std/encoding/base91.c6     24 test(s), 0 failure(s)
std/encoding/uu.c6         24 test(s), 0 failure(s)
std/encoding/yenc.c6       24 test(s), 0 failure(s)
std/encoding/ebcdic.c6     24 test(s), 0 failure(s)
std/data/mp3.c6            24 test(s), 0 failure(s)
std/data/ogg.c6            24 test(s), 0 failure(s)
std/data/flac.c6           24 test(s), 0 failure(s)
std/data/midi.c6           24 test(s), 0 failure(s)
std/net/smtp.c6            24 test(s), 0 failure(s)
std/net/ftp.c6             24 test(s), 0 failure(s)
std/net/redis.c6           24 test(s), 0 failure(s)
std/net/telnet.c6          24 test(s), 0 failure(s)
std/container/fenwick.c6   2 test(s), 0 failure(s)
std/container/segtree.c6   2 test(s), 0 failure(s)
std/container/dsu.c6       2 test(s), 0 failure(s)
std/container/bloom.c6     24 test(s), 0 failure(s)
std/text/slug.c6           24 test(s), 0 failure(s)
std/text/casing.c6         24 test(s), 0 failure(s)
std/text/roman.c6          24 test(s), 0 failure(s)
std/text/phonetic.c6       24 test(s), 0 failure(s)
std/core/vector.c6         2 test(s), 0 failure(s)
std/core/polynomial.c6     2 test(s), 0 failure(s)
std/core/fft.c6            2 test(s), 0 failure(s)
std/core/spline.c6         2 test(s), 0 failure(s)
std/os/calendar.c6         2 test(s), 0 failure(s)
std/os/iso8601.c6          26 test(s), 0 failure(s)
std/os/duration.c6         2 test(s), 0 failure(s)
std/os/cron.c6             26 test(s), 0 failure(s)
std/net/ntp.c6             24 test(s), 0 failure(s)
std/net/syslog.c6          24 test(s), 0 failure(s)
std/net/stun.c6            24 test(s), 0 failure(s)
std/net/tftp.c6            24 test(s), 0 failure(s)
std/os/log.c6              24 test(s), 0 failure(s)
std/data/sqlite.c6         25 test(s), 0 failure(s)
std/net/postgres.c6        24 test(s), 0 failure(s)
std/net/mysql.c6           24 test(s), 0 failure(s)
std/encoding/fnv.c6        24 test(s), 0 failure(s)
std/encoding/adler32.c6    24 test(s), 0 failure(s)
std/encoding/murmur3.c6    24 test(s), 0 failure(s)
std/encoding/siphash.c6    24 test(s), 0 failure(s)
std/container/treap.c6     2 test(s), 0 failure(s)
std/container/heap.c6      2 test(s), 0 failure(s)
std/container/skiplist.c6  2 test(s), 0 failure(s)
std/container/counter.c6   24 test(s), 0 failure(s)
std/encoding/bwt.c6        24 test(s), 0 failure(s)
std/encoding/mtf.c6        24 test(s), 0 failure(s)
std/encoding/delta.c6      24 test(s), 0 failure(s)
std/encoding/huffman.c6    24 test(s), 0 failure(s)
std/data/srt.c6            26 test(s), 0 failure(s)
std/data/ass.c6            25 test(s), 0 failure(s)
std/data/lrc.c6            24 test(s), 0 failure(s)
std/data/m3u.c6            24 test(s), 0 failure(s)
std/data/netrc.c6          24 test(s), 0 failure(s)
std/data/sshconfig.c6      24 test(s), 0 failure(s)
std/data/keys.c6           24 test(s), 0 failure(s)
std/data/crontab.c6        24 test(s), 0 failure(s)
std/core/geo.c6            2 test(s), 0 failure(s)
std/data/geohash.c6        26 test(s), 0 failure(s)
std/data/maidenhead.c6     26 test(s), 0 failure(s)
std/data/dms.c6            24 test(s), 0 failure(s)
std/data/ar.c6             24 test(s), 0 failure(s)
std/data/coff.c6           24 test(s), 0 failure(s)
std/data/class.c6          24 test(s), 0 failure(s)
std/data/rpm.c6            24 test(s), 0 failure(s)
std/encoding/luhn.c6       24 test(s), 0 failure(s)
std/encoding/crc16.c6      24 test(s), 0 failure(s)
std/encoding/hamming.c6    24 test(s), 0 failure(s)
std/encoding/classic.c6    24 test(s), 0 failure(s)
std/os/mounts.c6           24 test(s), 0 failure(s)
std/os/fstab.c6            24 test(s), 0 failure(s)
std/os/osrelease.c6        24 test(s), 0 failure(s)
std/os/systemd.c6          24 test(s), 0 failure(s)
std/core/binio.c6          24 test(s), 0 failure(s)
std/core/bitio.c6          24 test(s), 0 failure(s)
std/core/half.c6           24 test(s), 0 failure(s)
std/core/align.c6          24 test(s), 0 failure(s)
std/text/sanitize.c6       24 test(s), 0 failure(s)
std/text/tabs.c6           24 test(s), 0 failure(s)
std/text/quote.c6          24 test(s), 0 failure(s)
std/text/nato.c6           24 test(s), 0 failure(s)
std/core/color.c6          24 test(s), 0 failure(s)
std/data/palette.c6        26 test(s), 0 failure(s)
std/text/colorname.c6      26 test(s), 0 failure(s)
std/core/units.c6          24 test(s), 0 failure(s)
std/container/stack.c6     24 test(s), 0 failure(s)
std/container/queue.c6     24 test(s), 0 failure(s)
std/container/slots.c6     24 test(s), 0 failure(s)
std/container/bag.c6       24 test(s), 0 failure(s)
std/core/histogram.c6      24 test(s), 0 failure(s)
std/core/moving.c6         24 test(s), 0 failure(s)
std/core/series.c6         24 test(s), 0 failure(s)
std/core/quantile.c6       24 test(s), 0 failure(s)
std/text/kmp.c6            24 test(s), 0 failure(s)
std/text/bmh.c6            24 test(s), 0 failure(s)
std/text/suffix.c6         24 test(s), 0 failure(s)
std/text/wordplay.c6       24 test(s), 0 failure(s)
std/data/aiff.c6           24 test(s), 0 failure(s)
std/data/au.c6             23 test(s), 0 failure(s)
std/data/voc.c6            23 test(s), 0 failure(s)
std/data/ircam.c6          23 test(s), 0 failure(s)
std/net/irc.c6             24 test(s), 0 failure(s)
std/net/gopher.c6          24 test(s), 0 failure(s)
std/net/whois.c6           24 test(s), 0 failure(s)
std/net/ident.c6           24 test(s), 0 failure(s)
std/text/rst.c6            24 test(s), 0 failure(s)
std/text/org.c6            24 test(s), 0 failure(s)
std/text/tex.c6            24 test(s), 0 failure(s)
std/text/pod.c6            24 test(s), 0 failure(s)
std/text/words.c6          24 test(s), 0 failure(s)
std/text/sentences.c6      24 test(s), 0 failure(s)
std/text/ngram.c6          24 test(s), 0 failure(s)
std/text/readability.c6    28 test(s), 0 failure(s)
std/data/dotenv.c6         24 test(s), 0 failure(s)
std/data/hosts.c6          24 test(s), 0 failure(s)
std/data/resolvconf.c6     24 test(s), 0 failure(s)
std/data/knownhosts.c6     24 test(s), 0 failure(s)
std/text/aho.c6            24 test(s), 0 failure(s)
std/text/rabin.c6          24 test(s), 0 failure(s)
std/container/interval.c6  24 test(s), 0 failure(s)
std/text/align.c6          24 test(s), 0 failure(s)
std/core/future.c6         24 test(s), 0 failure(s)
std/core/timer.c6          24 test(s), 0 failure(s)
std/core/task.c6           24 test(s), 0 failure(s)
std/os/reactor.c6          31 test(s), 0 failure(s)
std/core/executor.c6       35 test(s), 0 failure(s)
std/os/asio.c6             33 test(s), 0 failure(s)
std/core/retry.c6          24 test(s), 0 failure(s)
std/core/awaitgroup.c6     26 test(s), 0 failure(s)
std/core/solve.c6          24 test(s), 0 failure(s)
std/core/ode.c6            24 test(s), 0 failure(s)
std/core/optimize.c6       24 test(s), 0 failure(s)
std/core/least.c6          24 test(s), 0 failure(s)
std/core/lu.c6             24 test(s), 0 failure(s)
std/core/eigen.c6          24 test(s), 0 failure(s)
std/core/tridiag.c6        24 test(s), 0 failure(s)
std/core/sparse.c6         24 test(s), 0 failure(s)
std/text/inverted.c6       24 test(s), 0 failure(s)
std/text/bm25.c6           24 test(s), 0 failure(s)
std/text/keyword.c6        24 test(s), 0 failure(s)
std/text/stem.c6           24 test(s), 0 failure(s)
std/container/mst.c6       24 test(s), 0 failure(s)
std/container/flow.c6      24 test(s), 0 failure(s)
std/container/scc.c6       24 test(s), 0 failure(s)
std/container/match.c6     24 test(s), 0 failure(s)
std/async/co.c6            39 test(s), 0 failure(s)
std/async/await.c6         41 test(s), 0 failure(s)
std/async/scope.c6         41 test(s), 0 failure(s)
std/async/limiter.c6       24 test(s), 0 failure(s)
std/core/hull.c6           24 test(s), 0 failure(s)
std/core/polygon.c6        24 test(s), 0 failure(s)
std/core/segment.c6        24 test(s), 0 failure(s)
std/core/closest.c6        24 test(s), 0 failure(s)
std/async/aio.c6           25 test(s), 0 failure(s)
std/async/achan.c6         27 test(s), 0 failure(s)
std/async/art.c6           27 test(s), 0 failure(s)
std/async/apump.c6         29 test(s), 0 failure(s)
std/data/obj.c6            25 test(s), 0 failure(s)
std/data/stl.c6            24 test(s), 0 failure(s)
std/data/ply.c6            24 test(s), 0 failure(s)
std/data/mtl.c6            24 test(s), 0 failure(s)
std/net/tlskdf.c6          49 test(s), 0 failure(s)
std/net/tlsrec.c6          34 test(s), 0 failure(s)
std/net/https.c6           36 test(s), 0 failure(s)
std/net/httpsa.c6          36 test(s), 0 failure(s)
std/async/abench.c6        31 test(s), 0 failure(s)
std/async/abudget.c6       31 test(s), 0 failure(s)
std/async/agroup.c6        27 test(s), 0 failure(s)
std/async/apool.c6         27 test(s), 0 failure(s)
std/async/acancel.c6       24 test(s), 0 failure(s)
std/data/pnm.c6            2 test(s), 0 failure(s)
std/data/x509.c6          26 test(s), 0 failure(s)
std/data/jwt.c6            58 test(s), 0 failure(s)
std/data/gif.c6             5 test(s), 0 failure(s)
std/data/tiff.c6           11 test(s), 0 failure(s)
std/data/ico.c6            35 test(s), 0 failure(s)
std/data/cpio.c6           24 test(s), 0 failure(s)
std/data/pe.c6             24 test(s), 0 failure(s)
std/data/macho.c6          24 test(s), 0 failure(s)
std/data/wasm.c6           24 test(s), 0 failure(s)
std/data/bson.c6           24 test(s), 0 failure(s)
std/data/ubjson.c6         24 test(s), 0 failure(s)
std/data/plist.c6          24 test(s), 0 failure(s)
std/text/markdown.c6       25 test(s), 0 failure(s)
std/data/html.c6           24 test(s), 0 failure(s)
std/data/yaml.c6           24 test(s), 0 failure(s)
std/data/vcf.c6            24 test(s), 0 failure(s)
std/data/ics.c6            24 test(s), 0 failure(s)
std/data/ini.c6            6 test(s), 0 failure(s)
std/data/json.c6           60 test(s), 0 failure(s)
std/data/props.c6          4 test(s), 0 failure(s)
std/encoding/base32.c6     5 test(s), 0 failure(s)
std/encoding/base58.c6     3 test(s), 0 failure(s)
std/encoding/base64.c6     8 test(s), 0 failure(s)
std/encoding/bitbuf.c6     7 test(s), 0 failure(s)
std/encoding/codec.c6      7 test(s), 0 failure(s)
std/encoding/frame.c6      4 test(s), 0 failure(s)
std/encoding/punycode.c6   11 test(s), 0 failure(s)
std/encoding/sha256.c6     23 test(s), 0 failure(s)
std/encoding/md5.c6         9 test(s), 0 failure(s)
std/encoding/sha512.c6      9 test(s), 0 failure(s)
std/encoding/sha3.c6       24 test(s), 0 failure(s)
std/encoding/blake2s.c6    24 test(s), 0 failure(s)
std/encoding/crc32c.c6     24 test(s), 0 failure(s)
std/encoding/xxhash.c6     24 test(s), 0 failure(s)
std/encoding/hkdf.c6       28 test(s), 0 failure(s)
std/encoding/pbkdf2.c6     33 test(s), 0 failure(s)
std/encoding/aes.c6         2 test(s), 0 failure(s)
std/encoding/chacha20.c6    8 test(s), 0 failure(s)
std/encoding/poly1305.c6    2 test(s), 0 failure(s)
std/encoding/random.c6      3 test(s), 0 failure(s)
std/encoding/deflate.c6     2 test(s), 0 failure(s)
std/encoding/zlib.c6        4 test(s), 0 failure(s)
std/encoding/gzip.c6        7 test(s), 0 failure(s)
std/encoding/tar.c6        24 test(s), 0 failure(s)
std/encoding/asn1.c6       24 test(s), 0 failure(s)
std/encoding/otp.c6        13 test(s), 0 failure(s)
std/encoding/lzw.c6         2 test(s), 0 failure(s)
std/encoding/snappy.c6      2 test(s), 0 failure(s)
std/encoding/uuid.c6       24 test(s), 0 failure(s)
std/encoding/varint.c6     4 test(s), 0 failure(s)
std/encoding/hpack.c6     26 test(s), 0 failure(s)
std/net/cookie.c6          4 test(s), 0 failure(s)
std/net/http.c6            5 test(s), 0 failure(s)
std/net/inet.c6            8 test(s), 0 failure(s)
std/net/mime.c6            37 test(s), 0 failure(s)
std/net/multipart.c6       4 test(s), 0 failure(s)
std/net/url.c6             32 test(s), 0 failure(s)
std/net/udp.c6             3 test(s), 0 failure(s)
std/net/uds.c6             2 test(s), 0 failure(s)
std/net/resolver.c6       36 test(s), 0 failure(s)
std/net/httpc.c6          39 test(s), 0 failure(s)
std/net/httpd.c6         33 test(s), 0 failure(s)
std/net/router.c6         3 test(s), 0 failure(s)
std/net/assets.c6        75 test(s), 0 failure(s)
std/net/session.c6       45 test(s), 0 failure(s)
std/net/sse.c6           24 test(s), 0 failure(s)
std/net/socks5.c6        35 test(s), 0 failure(s)
std/net/mqtt.c6          25 test(s), 0 failure(s)
std/net/http2.c6          3 test(s), 0 failure(s)
std/net/http2c.c6        36 test(s), 0 failure(s)
std/net/http2d.c6        35 test(s), 0 failure(s)
std/os/env.c6              39 test(s), 0 failure(s)
std/os/fs.c6               7 test(s), 0 failure(s)
std/os/io.c6               5 test(s), 0 failure(s)
std/os/path.c6             30 test(s), 0 failure(s)
std/os/time.c6             7 test(s), 0 failure(s)
std/os/walk.c6            43 test(s), 0 failure(s)
std/os/sysinfo.c6          24 test(s), 0 failure(s)
std/os/resource.c6         24 test(s), 0 failure(s)
std/os/user.c6             24 test(s), 0 failure(s)
std/os/pty.c6              24 test(s), 0 failure(s)
std/os/temp.c6             3 test(s), 0 failure(s)
std/os/lock.c6             9 test(s), 0 failure(s)
std/os/mmap.c6             2 test(s), 0 failure(s)
std/text/ansi.c6           4 test(s), 0 failure(s)
std/text/ascii.c6          5 test(s), 0 failure(s)
std/text/fmt.c6            10 test(s), 0 failure(s)
std/text/glob.c6           6 test(s), 0 failure(s)
std/text/num.c6            11 test(s), 0 failure(s)
std/text/semver.c6         4 test(s), 0 failure(s)
std/text/strbuf.c6         18 test(s), 0 failure(s)
std/text/str.c6            22 test(s), 0 failure(s)
std/text/utf16.c6          4 test(s), 0 failure(s)
std/text/utf8.c6           7 test(s), 0 failure(s)
std/text/width.c6          10 test(s), 0 failure(s)
```

`-test` 的计数是命令行上**所有 TU** 的 `test` 块之和，所以带依赖跑的行会把自己
和依赖的块一起算进去，于是比模块本身的块数多：

| 行 | 构成 |
| --- | --- |
| `std/container/sort.c6` 30 | str 22 + sort 8 |
| `std/container/vec.c6` 42 | str 22 + sort 8 + vec 12 |
| `std/os/path.c6` 30 | str 22 + path 8（path 只借 `Str` 这个类型，函数体不依赖 str 的代码） |
| `std/text/strbuf.c6` 18 | fmt 10 + strbuf 8 |
| `std/container/set.c6` 17 | map 9 + set 8 |
| `std/data/json.c6` 60 | json 17 + str 22 + num 11 + mem 7 + err 3 |
| `std/data/csv.c6` 41 | csv 19 + str 22（csv 只借 `Str` 类型，函数体不依赖 str 的代码） |
| `std/data/bencode.c6` 24 | bencode 2 + str 22（只借 `Str` 类型，正文不调用 str） |
| `std/data/msgpack.c6` 24 | msgpack 2 + str 22（同上） |
| `std/data/cbor.c6` 24 | cbor 2 + str 22（同上） |
| `std/data/pem.c6` 32 | pem 2 + base64 8 + str 22（Base64 解码用 base64 的正文） |
| `std/data/wav.c6` 2 | 自成一体 |
| `std/data/png.c6` 33 | png 4 + crc 3 + str 22 + zlib 4（`png_decode` 借 zlib 解 IDAT） |
| `std/data/elf.c6` 2 | 自成一体（名字拷贝用 memcpy，不借 str） |
| `std/data/zip.c6` 7 | zip 2 + deflate 2 + crc 3（deflate 解条目、crc 校验内容） |
| `std/data/bmp.c6` 2 | 自成一体 |
| `std/data/tga.c6` 2 | 自成一体 |
| `std/data/qoi.c6` 2 | 自成一体 |
| `std/data/pnm.c6` 2 | 自成一体 |
| `std/data/x509.c6` 26 | x509 2 + asn1 24（DER 读取器来自 std.encoding.asn1） |
| `std/data/jwt.c6` 58 | jwt 2 + base64 8 + sha256 23 + sha512 9 + bits 6 + str 22（HMAC 直接调 sha256/sha512） |
| `std/data/gif.c6` 5 | gif 3 + lzw 2（LZW 是跨 TU 调用） |
| `std/data/tiff.c6` 11 | tiff 3 + zlib 4 + deflate 2 + rle 2（Deflate 走 zlib、PackBits 走 rle） |
| `std/data/ico.c6` 35 | ico 2 + png 33（PNG 负载交给 png_decode） |
| `std/data/cpio.c6` 24 | cpio 2 + str 22 |
| `std/data/pe.c6` 24 | pe 2 + str 22 |
| `std/data/macho.c6` 24 | macho 2 + str 22 |
| `std/data/wasm.c6` 24 | wasm 2 + str 22 |
| `std/data/bson.c6` 24 | bson 2 + str 22 |
| `std/data/ubjson.c6` 24 | ubjson 2 + str 22 |
| `std/data/plist.c6` 24 | plist 2 + str 22 |
| `std/text/markdown.c6` 25 | markdown 3 + str 22 |
| `std/data/html.c6` 24 | html 2 + str 22 |
| `std/data/yaml.c6` 24 | yaml 2 + str 22 |
| `std/data/vcf.c6` 24 | vcf 2 + str 22 |
| `std/data/ics.c6` 24 | ics 2 + str 22 |
| `std/os/env.c6` 39 | env 14 + str 22 + err 3（env 用到 `str()`） |
| `std/encoding/sha256.c6` 23 | sha256 17 + bits 6（`rotr32` 是跨 TU 调用） |
| `std/encoding/md5.c6` 9 | md5 3 + bits 6（`rotr32` 是跨 TU 调用） |
| `std/encoding/sha512.c6` 9 | sha512 3 + bits 6（`rotr64` 是跨 TU 调用） |
| `std/encoding/hkdf.c6` 28 | hkdf 2 + sha256 17 + bits 6 + err 3（HMAC 直接调 sha256） |
| `std/encoding/pbkdf2.c6` 33 | pbkdf2 3 + sha1 4 + sha256 17 + bits 6 + err 3 |
| `std/encoding/chacha20.c6` 8 | chacha20 2 + bits 6（`rotl32` 是跨 TU 调用） |
| `std/encoding/zlib.c6` 4 | zlib 2 + deflate 2（压缩/解压都走 deflate 的正文） |
| `std/encoding/gzip.c6` 7 | gzip 2 + deflate 2 + crc 3（CRC-32 来自 std.core.crc） |
| `std/encoding/deflate.c6` 2 | 自成一体（Huffman 表与位读写都在模块里） |
| `std/encoding/tar.c6` 24 | tar 2 + str 22（只借 `Str` 类型，正文不调 str） |
| `std/encoding/asn1.c6` 24 | asn1 2 + str 22 |
| `std/encoding/otp.c6` 13 | otp 3 + sha1 6 + bits 6（HMAC-SHA-1 是跨 TU 调用） |
| `std/encoding/lzw.c6` 2 | 自成一体 |
| `std/encoding/snappy.c6` 2 | 自成一体 |
| `std/encoding/aes.c6` 2 | 自成一体（S 盒直接写在模块里） |
| `std/encoding/poly1305.c6` 2 | 自成一体（130 位模运算只用 u64） |
| `std/encoding/random.c6` 3 | 自成一体（只读 /dev/urandom） |
| `std/net/url.c6` 32 | url 10 + str 22（url 只借 `Str` 类型，正文不调用 str） |
| `std/net/mime.c6` 37 | mime 7 + str 22 + path 8（取扩展名要 `std.os.path` 的正文） |
| `std/encoding/uuid.c6` 24 | uuid 8 + rand 9 + time 7（v4/v7 要随机源，v7 要墙钟） |
| `std/container/pqueue.c6` 38 | pqueue 8 + sort 30（比较器来自 `std.container.sort`；`cmp_str` 又拉上 `std.text.str`，但那样跑才有 str 的块参与） |
| `std/container/bitset.c6` 11 | bitset 5 + bits 6（`popcount64`/`ctz64` 是跨 TU 调用） |
| `std/text/width.c6` 10 | utf8 7 + width 3（判宽要 `utf8_decode`） |
| `std/encoding/punycode.c6` 11 | utf8 7 + punycode 4（编码/解码都走 `utf8_decode`） |
| `std/container/chan.c6` 10 | chan 4 + sync 6（Mutex/Cond 的正文来自 `std.os.sync`） |
| `std/core/geometry.c6` 2 | 自成一体（只用 f64 运算） |
| `std/core/interp.c6` 2 | 自成一体（sin 用泰勒级数） |
| `std/core/stats.c6` 3 | 自成一体（Welford + 插入排序） |
| `std/core/matrix.c6` 3 | 自成一体（高斯消元） |
| `std/os/walk.c6` 43 | walk 3 + fs 7 + path 8 + str 22 + err 3（遍历用 `Dir`，拼路径用 path） |
| `std/os/sysinfo.c6` 24 | sysinfo 2 + str 22 |
| `std/os/resource.c6` 24 | resource 2 + str 22 |
| `std/os/user.c6` 24 | user 2 + str 22 |
| `std/os/pty.c6` 24 | pty 2 + str 22 |
| `std/os/lock.c6` 9 | lock 2 + time 7（超时等待要 `sleep_ms`） |
| `std/os/temp.c6` 3 | 只借 `Str` 类型，正文不依赖别的模块 |
| `std/os/mmap.c6` 2 | 自成一体（只用 mmap/msync/munmap） |
| `std/net/resolver.c6` 36 | resolver 3 + dns 3 + udp 3 + io 5 + str 22（报文格式来自 dns、收发来自 udp，conf 读文件要 io） |
| `std/net/httpc.c6` 39 | httpc 4 + tcp 3 + url 10 + str 22（连接用 tcp、拆 URL 用 url） |
| `std/net/httpd.c6` 33 | httpd 3 + http 5 + tcp 3 + str 22（报文解析来自 http、连接来自 tcp） |
| `std/net/assets.c6` 75 | assets 2 + httpd 33 + mime 37 + url 10 + fs 7 + io 5 + path 30 + str 22 + err 3（拼起来跑，块数会重复计） |
| `std/net/session.c6` 45 | session 3 + rand 9 + time 7 + cookie 4 + str 22（id 用 rand、过期用 time、cookie 用 cookie） |
| `std/net/sse.c6` 24 | sse 2 + str 22 |
| `std/net/socks5.c6` 35 | socks5 2 + inet 8 + str 22 + err 3（地址构造走 inet_parse） |
| `std/net/mqtt.c6` 25 | mqtt 3 + str 22 |
| `std/encoding/hpack.c6` 26 | hpack 4 + str 22（只借 `Str` 类型；静态表与 Huffman 表都在模块里） |
| `std/net/http2.c6` 3 | 自成一体（帧层只用 `Str` 类型，读写走 libc） |
| `std/net/http2c.c6` 36 | http2c 4 + http2 3 + hpack 4 + tcp 3 + str 22（连接用 tcp、头压缩用 hpack、帧用 http2） |
| `std/net/http2d.c6` 35 | http2d 3 + http2 3 + hpack 4 + tcp 3 + str 22（同上，两端共用一个帧层） |

`std/core/bits`、`std/core/crc`、`std/core/fixed`、`std/core/pool`、`std/core/hash`、`std/text/utf8`、`std/container/deque`、`std/text/ascii`、`std/text/num`、
`std/encoding/codec`、`std/encoding/frame`、`std/core/rand`、`std/os/fs`、`std/encoding/base64`、`std/text/glob`、`std/encoding/base32`、`std/encoding/base58`、`std/encoding/varint`、`std/text/semver`、`std/net/cookie`、`std/net/inet`、`std/net/http`、`std/encoding/bitbuf`、`std/container/list`、`std/container/ring`、`std/text/utf16`、`std/text/ansi`、
`std/data/props`、`std/net/multipart`、`std/net/udp`、`std/net/uds`、`std/net/router`
自成一体，单独跑就是自己的块数（props/multipart 只借 `Str` 这个类型）；`std/data/csv`、`std/net/url`、`std/data/ini` 只有声明依赖
`std.text.str`（正文不调用），`std/net/mime` 的正文必须带 `std/os/path`，`std/encoding/sha256` 的正文
必须带 `std/core/bits`，`std/os/env` 的正文必须带 `std/text/str`，`std/encoding/uuid` 的正文必须带
`std/core/rand` 与 `std/os/time`，`std/container/pqueue` 的正文必须带 `std/container/sort`，`std/text/width` 与
`std/encoding/punycode` 的正文必须带 `std/text/utf8`，`std/net/resolver` 的正文必须带
`std/net/dns`、`std/net/udp`、`std/os/io`、`std/text/str`，`std/net/httpc` 的正文必须带
`std/net/tcp`、`std/net/url`、`std/text/str`，`std/net/httpd` 的正文必须带
`std/net/http`、`std/net/tcp`、`std/text/str`，`std/net/assets` 还要 `std/net/mime`、
`std/net/url`、`std/os/fs`、`std/os/io`、`std/os/path`、`std/core/err`，`std/net/session`
要 `std/core/rand`、`std/os/time`、`std/net/cookie`，`std/encoding/md5`、
`std/encoding/sha512` 的正文必须带 `std/core/bits`，`std/encoding/hkdf` 要
`std/encoding/sha256`（连带 bits/err），`std/encoding/pbkdf2` 要 SHA-1、SHA-256 两个哈希，`std/os/walk` 要
`std/os/fs`、`std/os/path`、`std/text/str`、`std/core/err`，`std/os/lock` 要
`std/os/time`，`std/os/temp` 与 `std/os/mmap` 自成一体（temp 只借 `Str` 类型），
`std/encoding/aes`、`std/encoding/poly1305`、`std/encoding/random` 也自成一体，
`std/encoding/chacha20` 的正文必须带 `std/core/bits`（`rotl32`），`std/data/pem`
要 `std/encoding/base64`，bencode/msgpack/cbor 只借 `Str` 类型（正文不调 str），
`std/core/geometry`、`std/core/interp`、`std/core/stats`、`std/core/matrix` 都自成一体，
`std/encoding/deflate` 也自成一体，`std/encoding/zlib` 要 deflate，`gzip` 要
deflate + `std/core/crc`，`tar` 只借 `Str` 类型；`std/data/png` 只借 `Str`
类型与 `crc`，`std/data/zip` 要 deflate + crc，`wav`/`elf`/`bmp`/`tga`/`qoi`/
`pnm` 自成一体；`std/data/x509` 要 asn1，`std/data/jwt` 要 base64 + sha256 +
sha512，`std/encoding/asn1` 只借 `Str` 类型，`std/encoding/otp` 要 sha1；
`std/data/gif` 要 lzw，`std/data/tiff` 要 zlib + rle，`std/data/ico` 要 png
（PNG 负载），`std/encoding/lzw` 自成一体；`std/data/html` / `yaml` / `vcf` /
`ics` / `cpio` / `pe` / `macho` / `wasm` 这几个只借 `Str`。

## 设计原则

**1. 值语义优先，分配只发生在明确的地方。**
`Str`、`Span@T`、`Buf@(N)`、`Range` 都是纯值：没有指针、没有托管字段，
可以按值声明、按值传参、放进别的结构里，栈上就够。要「会自己长大」的
东西（`Vect@T`、`Map@(K, V)`）才用托管引用 `@T` + `new`——它们的生命周期
和释放由引用计数来管，调用方不用写 `free`。

**2. 不分配的东西不该失败，会失败的写 `T!error`。**
`span->at(i)` 越界返回 `0`/不写；`vec->push(v)` 可能没有内存，于是返回
`int!error`，调用方必须 `try` 或 `catch` 消费（编译器强制，见
`docs/reference/grammar.md` C15）。这条分工让「几乎不会失败」的路径保持零开销，
同时不会悄悄丢掉失败。

**3. 容量由调用方给。**
`Buf@(N)` 的容量是类型的一部分，`Span@T` 不拥有内存，`Vect` 的扩容策略
（翻倍）写在库里。C 的调用方本来就清楚上限在哪，把上限写进类型比运行时
动态增长更容易推理，也更省。

**4. 名字跟语言一致。**
容器方法一律 `count()`（不叫 `len()`：字段已经叫 `len`/`n` 的不能同名）、
`is_empty()`、`at()`/`get()`/`set()`、`push()`/`pop()`。错误码用
`enum Error`，名字是 `INVAL`/`RANGE`/`NOMEM` 这种 C 风格的短名。

## 用法

### 定宽类型与错误码

```c
import std.core.types;
import std.core.err;

u32 bytes = 0;
i64 total = 0;

if (!is_ok(code))
    printf("错误：%s\n", msg_of(code));       /* 或 msg(code) */
```

`std.core.err.Error` 是普通枚举，模块外写 `std.core.err.NOMEM`，模块内写 `NOMEM`。
std 模块的号段内置在编译器里（`std.core.err` = `0x6000`），所以 `std.core.err.NOMEM`
的真实值是 `0x0E000003`：

```
id = (area << 27) | (slot << 12) | code     // area=1(std), slot=0x6000, code=3
```

这个号在**任何**程序里都一样，不需要 `errbase.def`，也永远不参与自动池的
哈希与撞号检查；std 模块的号段表见 [grammar.md](reference/grammar.md) §8.1。

### `Vect@T`：托管容器

```c
import std.container.vec;

@Vect@int v = new Vect@int;              /* 托管字段 -> 必须 new */

v->push(10) catch e { return e.id; };    /* 普通函数里：取出错误码 */
if (v->count() != 1) ...
int first = v->at(0);                    /* 越界给 0；要判断用 get() */
foreach (int x = v->iter()) {
    printf("%d\n", x);
}
```

`Vect@T` 有托管字段 `@T data`，所以**不能**按值声明（`Vect@int v;` 编不过），
必须 `new` 出来、用 `@Vect@int` 持有；方法用 `v->m()`。
`at()` 不失败也不报错（越界给零值），要区分「0」和「越界」用
`get(i, &out)`，它的返回值告诉你有没有取到。

改内容用 `insert(i, v)`（`i` 可以等于 `count()`，等价于 `push`）、
`remove_at(i)`（删掉给 1，越界给 0）、`truncate(k)`（只留前 k 个，容量不动）、
`reverse()`、`extend(slice)`；看内容用 `first(&out)`/`last(&out)`（空容器给 0）、
`index_of(v)`（按字节比较，找不到给 -1）、`contains(v)`、`slice()`（当前内容的
`T[:]`，只读它，别拿它扩容后继续用）。

### `Span@T`：不拥有内存的窗口

```c
import std.container.span;

int a[5] = { 1, 2, 3, 4, 5 };
Span@int s = { a };                      /* 聚合初始化：视图就是数组本身 */
Span@int *p = &s;                        /* 值容器，方法要走指针 */

int n = p->count();                      /* 5 */
Span@int t = p->sub(1, 3);               /* { 2, 3, 4 }，不复制 */
printf("%d\n", (&t)->at(0));
```

`Span` 是纯值（一个切片），所以能按值声明；但方法接收者是指针，
值容器调用写 `(&s)->m()`。`sub()`/`drop()`/`take()` 只调整边界，零拷贝。

### `Bitset`：借用 `u64` 缓冲的位集合

```c
import std.container.bitset;

u64 words[2] = { 0 };                    /* 70 位只需要 2 个 u64 */
Bitset b = bitset_make(words, 70);       /* 不分配，视图借用 words */
b.set(0) catch e { return e.id; };
b.set(69) catch e { return e.id; };

b.count();          /* 2 */
b.bit(69);          /* 1 */
b.first_set();      /* 0 */
b.next_set(1);      /* 69 */
b.set_all();  b.clear_all();
b.union_with(&other) catch e { return e.id; };
```

`Bitset` 只包一个 `u64 *` 和位数，和 `Span` 一样是纯值视图：`words` 必须比它活得久。
写操作（`set`/`clear`/`toggle`）越界返回 `INVAL`，读操作（`bit`/`next_set`/`first_set`）
越界给 0 / -1；最后一个字里超出 `size()` 的位始终是 0，所以 `count()`、`equals()` 和
集合运算都不需要再掩码。集合运算要求两边 `size()` 相同，失败时不改接收者。

### `List`：侵入式双向链表

```c
import std.container.list;

List l = { 0 };
ListNode a = { 0 }, b = { 0 };
a.data = "a";  b.data = "b";
l.push_back(&a);  l.push_back(&b);
l.count();                 /* 2 */
l.first()->data;           /* "a" */
l.pop_front();             /* &a */
```

链表不拥有节点：`ListNode` 由调用方声明，`List` 只维护 `head`/`tail`/`n`，
push/pop/remove 只改指针、不分配。`clear` 把节点全部摘下（next/prev 置 0）但不动
`data`；`remove` 先 O(n) 确认节点在本链表里，避免误删别的链。一个节点同一时刻
只能属于一个链表，已经链在别处的节点再 push 会让原链断掉，库不检测。
`ListIter` 提供 `has`/`next`，可以手写遍历。

### `Ring`：固定容量环形队列

```c
import std.container.ring;

void *slots[4] = { 0 };
Ring r = ring_make(slots, 4);
r.push(&a);  r.push(&b);
r.pop(&out);               /* 1, out == &a */
r.peek(&out);              /* 看最旧，不出队 */
r.at(0, &out);             /* 从旧到新取第 0 个 */
```

和 `Span`/`Bitset` 一样是纯值视图：借用调用方数组，不分配。满了 `push` 返回 0，
**不覆盖旧值**；要覆盖先 `pop` 或查 `is_full()`。`pop`/`peek`/`at` 用输出参数返回
`void *`，所以元素本身是 0 也能和「空」区分。

### `Map@(K, V)`：开放寻址哈希表

```c
import std.container.map;

@Map@(int, int) m = new Map@(int, int);

m->put(1, 100) catch e { return e.id; };
int out = 0;
if (m->get(1, &out) == 0) ...            /* 0 = 没有这个键 */
m->put(1, 200) catch e { return e.id; };  /* 覆盖，不增加条目 */
m->has(1);
m->remove(1);                            /* 留墓碑，之后还能插同一个键 */

Iter@(int, int) iv = { m, 0, { 0, 0 } }; /* 迭代器是纯值：聚合初始化 */
Iter@(int, int) *it = &iv;
while (it->has()) {
    int v = it->next();
    int k = it->cur.key;                 /* next() 填好的那一格 */
}
```

键按**字节**求哈希（FNV-1a），相等也按字节比较：键是 `int`、指针或者不含
填充的小结构体都对；含指针/填充的大结构体要自己保证字节可比。
`Map` 没有 `iter()` 方法——模板体内的方法还不能返回多参数泛型实例，
迭代器直接聚合初始化（原因见下面「已知限制」）。

扩容重建时**只搬 `SLOT_LIVE` 的条目**：墓碑是 `SLOT_DEAD`（值为 2），把它写成
`if (!of[i]) continue;` 会把死键连同旧值一起「复活」，重建之后 `count` 少一、
已删除的键又出现。这个坑是写 `std/container/set` 时踩到的（Set 的 add/remove 会留下墓碑，
再插入就触发扩容），`std/container/map.c6` 的用例「墓碑不会在扩容时复活」钉住了它。

### `Str`：字符串视图

```c
import std.text.str;

Str s = str(c_string);                   /* 要 strlen() */
Str t = { S("hello") };                  /* 字面量：长度不含结尾 NUL */
Str *p = &t;

p->count();  p->is_empty();
p->eq(S("hello"))  p->cmp(other.s)        /* 比 Slice，参数写 .s */
p->find(S("ll"))  p->find_char('l')       /* 找不到给 -1 */
p->starts_with(S("he"))  p->ends_with(S("lo"))
Str head = p->take(2);  Str tail = p->drop(2);  Str mid = p->sub(1, 3);
Str trimmed = p->trim();
int v = 0;
p->to_int(&v) catch e { return err(e.id, e.msg); };   /* 失败给 1..4 的码 */
p->copy_to(buf, sizeof buf);                   /* 空间不够返回 -1，不写半截 */
```

`S()` 存在的理由：裸字面量转 `char[:]` 会把结尾的 NUL 也算进长度
（`"hello"` 得到 6）。`S(lit)` 用 `sizeof(lit) - 1` 给出真实字符数。

切分与拼接（都只动视图，不分配）：

```c
foreach (Str tok = p->split(',')) { ... }    /* 空字段被跳过："a,,b" 给 a、b */
foreach (Str line = p->lines()) { ... }      /* 去掉 '\n'，CRLF 的 '\r' 也去掉 */
Str parts[2] = { { S("a") }, { S("bb") } };
join(parts, 2, '-', buf, sizeof buf);        /* "a-bb"；空间不够给 -1，不写半截 */
```

其余：`contains()` / `last_find()` / `last_find_char()` / `count_char()` /
`count_sub()` / `trim_left()` / `trim_right()` / `hash()`（FNV-1a，和 `std.container.map`
按字节求哈希是同一套）。大小写转换不能改原内存，所以写成
`copy_upper(dst, cap)` / `copy_lower(dst, cap)`：成功返回长度，空间不够给 -1。

解析与剥离（都只动视图）：

```c
u64 n = 0ull;
p->to_u64(&n) catch e { return err(e.id, e.msg); };  /* 1 空 2 非数字 3 越界 4 没数字 */
Str rest = { S("") };
if (p->strip_prefix(S("src/"), &rest)) { ... }       /* 命中给 1，没命中不动 *rest */
p->strip_suffix(S(".c6"), &rest);                     /* 对称 */
foreach (Str w = p->fields()) { ... }                 /* 按空白切分，连续空白只算一个 */
```

`to_u64` 先判 `(U64_MAX - d) / 10` 再乘，所以溢出不会悄悄回绕；`-1` 报码 2
（无符号不接受负号），`+` 前缀可以。`fields()` 跳过空字段，`"  a  b "` 给
`a`、`b`。

### `glob`：shell 风格模式匹配

```c
import std.text.glob;

Str pat = { S("src/*.c6") };
Str path = { S("src/main.c6") };
Glob g = glob(pat);

g.match(path);        /* 1：* 可以跨 / */
g.match_path(path);   /* 1：* 和 ? 不跨 / */
g.has_magic();        /* 1 */
glob_match(pat, path);   /* 一次性入口 */
```

支持 `*`、`?`、`[abc]`、`[a-z]`、`[!a-z]`（`^` 同义）和 `\` 转义；大小写敏感，
不做 locale。没有 `**` 的特殊语义，两个星号等价于一个。坏字符类（没有结尾 `]`）
退回字面量 `[`，不报错——glob 是匹配器，不是语法检查器；要判断有没有通配符用
`has_magic()`。

### `semver`：语义化版本 2.0.0

```c
import std.text.semver;

Str raw = { S("1.2.3-rc.1+build.7") };
Semver v = semver_parse(raw);

v.ok;  v.major;  v.minor;  v.patch;
v.pre;  v.build;                 /* 输入上的视图 */
v.is_prerelease();               /* 1 */
v.compare(&other);               /* -1 / 0 / 1 */
v.format(buf, sizeof buf);       /* "1.2.3-rc.1+build.7" */
```

严格按 semver.org：数字标识不能有前导零，预发布/构建标识非空且只含
`[0-9A-Za-z-]`；预发布里纯数字标识按数值比较、数字小于非数字，构建标识不参与
优先级。解析失败时 `ok == 0`，`err` 是 `PARSE` 或 `INVAL`。

### `utf16`：UTF-16 解码与编码

```c
import std.text.utf16;

u16 units[5] = { 'h', 'i', 0xd83d, 0xde00, '!' };  /* "hi😀!" */
Utf16 s = utf16((u16[:]){ units, 5 });
int pos = 0;
u32 cp = 0;

s.valid();                 /* 1 */
s.count();                 /* 4 */
s.decode(&pos, &cp);       /* 1, 'h' */
pos = 2;
s.decode(&pos, &cp);       /* 1, U+1F600, pos == 4 */

u16 out[2] = { 0 };
utf16_encode(0x1f600u, out, 2);   /* 2, { 0xd83d, 0xde00 } */
```

按 UTF-16 代码单元处理：代理对解码成一个码点，落单代理或高代理后接非低代理返回
-1，代理对中间截断返回 0；`count` 遇非法序列给 -1。编码只接受 <= U+10FFFF 且不在
代理区的码点，失败不写任何单元。不做 BOM，也不换字节序（`u16` 是宿主端序）。

### `ansi`：ANSI 转义构造器

```c
import std.text.ansi;

char buf[64] = { 0 };
Ansi a = ansi_make(buf, sizeof buf);

a.reset();          /* ESC[0m */
a.bold();           /* ESC[1m */
a.fg_basic(1);      /* ESC[31m */
a.move(2, 3);       /* ESC[2;3H */
a.fg(196);          /* ESC[38;5;196m */
puts(a.cstr());     /* 末尾补 NUL，可直接输出 */
```

只拼字节，不判断终端、不写 stdout；`cstr()` 在末尾补 NUL（需要多一格）。缓冲
放不下时把 `ok` 置 0，后续写入全部忽略；失败时可能留下半条序列，所以先看 `ok`
再用。`fg_basic`/`bg_basic` 是 8 色，`fg`/`bg` 是 256 色；光标移动的 row/col 从 1 起。

### `Buf@(N)`：定长格式化

```c
import std.text.fmt;

Buf@(64) b = { { 0 }, 0 };               /* 纯值：char 数组 + 长度 */
Buf@(64) *o = &b;

o->write(S("n=")) catch e { return 1; };
o->write_int(-42) catch e { return 1; };
o->write_pad(7, 3, '0') catch e { return 1; };   /* "007" */
puts(o->cstr());                         /* 以 NUL 结尾 */
o->slice();                              /* 当前内容的切片 */
o->clear();  o->room();  o->cap();  o->count();
```

容量 N 里始终留一格给结尾 NUL：最多装 `N-1` 个字符。空间不够时返回
`T!error` 且**不写半截**（长度和内容都不动）。

数字转换的脏活被抽成了三个文件作用域原语：`digits_u32`、`digits_u64`、
`digits_hex`——往调用方给的缓冲里写十进制/十六进制，返回长度，放不下返回
`-1` 且一个字节都不写。`Buf@(N)` 的 `write_*` 和 `std.text.strbuf` 都建在它们
上面，所以两条路径的格式永远一致。`write_hex` 收 `u32`，要写满 64 位十六进制
用 `write_hex64`（两个入口都只是 `digits_hex` 的薄包装）。曾经把 `write_hex`
直接加宽到 `u64` 会挂住编译器，现在**复现不出来**了（见下面的「已知限制」），
保留一个 `u32` 入口只是不想为改签名动 API。

### `StrBuf`：会自己长大的字符串

```c
import std.text.strbuf;

@StrBuf b = new StrBuf;                  /* 托管引用：含 @char 字段，必须 new */
b->write(S("n=")) catch e { return 1; }; /* 失败不改内容 */
b->write_int(-42) catch e { return 1; };
b->write_hex(0xdeadbeefu) catch e { return 1; };
b->push('\n') catch e { return 1; };
puts(b->cstr());                         /* 总是以 NUL 结尾 */
b->count();  b->capacity();  b->room();  b->is_empty();
b->slice();                              /* 当前内容的切片 */
b->truncate(3);  b->clear();             /* 只改长度，容量留着 */
b->reserve(4096) catch e { return 1; };  /* 翻倍策略写在库里 */

/* 方法名就是 write / count / cstr …；普通结构体（体内写不了方法体）的方法
   写在体外，模块里的裸名弱别名带模块前缀，不会和别的模块抢符号 */
```

和 `Buf@(N)` 的分工：上限是常量（协议头、日志行）就用 `Buf@(N)`，纯值、零
分配；长度事先不知道才用 `StrBuf`。扩容从 64 起翻倍，超过 `0x3fffffff` 直接
报 `NOMEM`（不先分配再失败）。

### `path_*`：POSIX 路径拆装

```c
import std.os.path;
import std.text.str;                          /* 只为 Str 这个类型 */

Str p = { S("docs/stdlib.md") };
Str d = path_dir(p.s);                   /* "docs" */
Str b = path_base(p.s);                  /* "stdlib.md" */
Str e = path_ext(p.s);                   /* ".md" */
Str s = path_stem(p.s);                  /* "stdlib" */

char buf[64] = { 0 };
path_join(d.s, b.s, buf, sizeof buf);    /* 14，"docs/stdlib.md" */
path_normalize(S("./docs//stdlib.md"), buf, sizeof buf);
```

规则：只认 `/`（没有盘符），尾部斜杠先删；`dir` 没有斜杠时给 `"."`（POSIX
`dirname` 的约定，配合 `join` 的特判能还原原路径）；`.bashrc`、`b.` 都算
没有扩展名。`path_normalize` 折叠重复斜杠和 `"."`，但**保留 `".."`**——词法
消 `".."` 会穿过符号链接改变语义，这个决定不能由库替调用方做。所有函数都
不分配：拆出来的 `Str` 是指向调用方内存的视图，拼装写进调用方的缓冲，放不
下返回 `-1` 且不写半截。

### `hash` / `bits` / `utf8`：三块零分配的底层

```c
import std.core.hash;
import std.core.bits;
import std.text.utf8;

u32 h = fnv1a_cstr("docs/stdlib.md");    /* 与 Str::hash、std.container.map 同算法 */
u32 c = crc32_bytes("123456789", 9);     /* 0xCBF43926 */
u64 h64 = fnv1a64_bytes(p, n);

Hasher st = hasher();                    /* 流式：分几段喂结果一样 */
st.update(s1.data, (usize)s1.len);
u32 d = st.digest();

popcount32(0xf0f0f0f0u);  clz32(1u);  ctz32(8u);   /* 0 输入给 32/64 */
rotl32(v, 1);  bswap32(v);  mask_range(4, 8);
is_pow2_32(1024u);

u32 cp = 0;
int n2 = utf8_decode(S("héllo"), 1, &cp);          /* 2，cp = 0xe9 */
utf8_encode(0x4e16, buf, sizeof buf);              /* 3 字节；非法码点给 -1 */
utf8_valid(S("..."));  utf8_count(S("..."));       /* 校验 / rune 计数 */
foreach (Rune r = utf8_runes(S("héllo"))) { ... }  /* r.cp / r.pos / r.size / r.ok */
```

`utf8_decode` 返回 1..4（占用字节数），拒绝过长编码、代理区、`> U+10FFFF`
和截断序列，坏字节只前进 1 个字节；`utf8_encode` 先校验码点，失败时**不写
任何内容**。`crc32` 是逐位实现（没有 256 项的表），`adler32` 也是纯算术，
两者都不链 `zlib`。

### `Deque@T`：环形缓冲双端队列

```c
import std.container.deque;

@Deque@int d = new Deque@int;
d->push_back(2) catch e { return e.id; };
d->push_front(1) catch e { return e.id; };
int v = 0;
d->pop_front(&v);                        /* 1 */
d->pop_back(&v);                         /* 2 */
d->at(0);  d->get(0, &v);  d->set(0, 7);
d->first(&v);  d->last(&v);
foreach (int x = d->iter()) { ... }
```

元素放在 `@T` 托管的环形数组里，逻辑下标是 `(head + i) % cap`；扩容后按逻辑
顺序摊平（`head = 0`）。和 `Vect` 的分工：要连续内存（排序、切片、按字节搬）
用 `Vect`，要两端进出用 `Deque`——`push_front` 在数组上只能是 O(n)，环形下标
才是它存在的理由。`push_*`/`reserve` 会分配，返回 `int!error`；`pop_*` 空容器
给 0 且不写 `*out`；`at(i)` 是前置条件，要检查就用 `get`。

### `ascii`：字节判别与大小写

```c
import std.text.ascii;

ascii_is_digit('7');  ascii_is_alpha('A');  ascii_is_space('\t');
ascii_hex_value('F');            /* 15；非法给 -1 */
ascii_to_lower('Q');             /* 'q' */
ascii_cmp_nocase(S("Hello"), S("hello"));   /* 0 */

char buf[8] = "aBc";
ascii_upper(buf, 3);             /* 原地 -> "ABC" */
```

参数收 `int` 而不是 `char`：`fgetc()` 的 EOF(-1) 和带符号 char 的负值都安全，
`c < 0 || c > 127` 一律判为「不是」，转换函数原样返回。只认 ASCII、不看
locale——多字节是 `std.text.utf8` 的事。`ascii_upper`/`ascii_lower` 是这一层唯一的
「写」函数，原地改调用方缓冲；要不改原内存的大小写转换用 `std.text.str` 的
`copy_upper`/`copy_lower`。

### `num`：浮点的格式化与解析

```c
import std.text.num;

char buf[64] = { 0 };
fmt_f64(3.14159, buf, sizeof buf, 2);        /* "3.14" */
fmt_f64_sci(12345.678, buf, sizeof buf, 2);  /* "1.23e+04" */
fmt_f64_g(1.0, buf, sizeof buf, 6);          /* "1"（%g 去掉尾零） */
fmt_f64_g(0.00001234, buf, sizeof buf, 6);   /* "1.234e-05" */

f64 v = 0.0;
parse_f64(S("3.25"), &v) catch e { return e.id; };
```

这一层是给「没有 printf 的 freestanding 目标」和「不想依赖 libc 浮点格式」
的场合准备的，语义全部钉死：

* `fmt_f64` 是固定小数位（`prec` 0..9，超出夹住），`|x| >= 1e18` 返回 -1；
* `fmt_f64_sci` 是 `d.dddde±XX`，指数至少两位，和 C 的 `%e` 一致；
* `fmt_f64_g` 在「指数 < -4 或 >= 有效位数」时用科学计数，否则固定，并去掉
  尾零：`1.0` → `"1"`、`100.0` → `"100"`；
* 三个函数都是**四舍五入（.5 远离零）**；二进制表示本身的误差照实反映
  （`1.005` 实际略小于 1.005，所以两位给 `"1.00"`）；
* 放不下返回 -1 且一个字节都不写；`nan`/`inf`/`-inf` 是固定拼写；
* `parse_f64` 空/全空白 → `INVAL`、语法错 → `PARSE`、溢出 → `RANGE`，下溢
  给 0；`inf`/`infinity`/`nan` 大小写不敏感。它不是「正确舍入」实现：最多
  累积 19 位有效数字，常见输入（15 位以内）与 libc 一致。

### `codec`：Base64 / 十六进制 / 百分号

```c
import std.encoding.codec;

char b64[32] = { 0 };
b64_encode(S("foobar"), b64, sizeof b64);        /* 8，"Zm9vYmFy" */
b64_decode(S("Zm9vYmFy"), buf, sizeof buf);      /* 6，"foobar" */

char hex[16] = { 0 };
hex_encode(S("\xde\xad"), hex, sizeof hex, 1);   /* 4，"DEAD" */
hex_decode(S("DEAD"), out, sizeof out);          /* 2 */

char pct[32] = { 0 };
pct_encode(S("a b/c"), pct, sizeof pct, (char *)"/");  /* 7，"a%20b/c" */
pct_decode(S("a+b"), out, sizeof out, 1);        /* plus -> 空格 */
```

和 `std.os.path`/`std.text.fmt` 同一个约定：**不分配**，写调用方缓冲，放不下返回 -1
且一个字节都不写。解码器先完整校验一遍再写第二遍，非法输入不会留下半截：
Base64 接受省略填充和 ASCII 空白，拒绝 `% 4 == 1`、非法字符、`=` 在中间；
十六进制要求偶数个字符、不跳空白；百分号拒绝截断的 `%X`。`*_encoded_len`/
`*_decoded_len` 可以先问长度。

### `rand`：确定性伪随机

```c
import std.core.rand;
import std.os.time;

Rand r = rand_seed(now_ns());           /* 纯值，可重放：同一个种子同一串数 */
u64 x = r.next_u64();                   /* 下一个 64 位 */
int d6 = r.int_range_incl(1, 6);        /* [1, 6] */
u64 b = r.below(100);                   /* [0, 100)，拒绝采样，无余数偏置 */
f64 p = r.next_f64();                   /* [0, 1) */

int a[10] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 };
r.shuffle_int((int[:]){ a, 10 });
```

算法是 xorshift64*（只用 u64 的异或/移位/乘），种子 0 换成非零常量（全零状态
是吸收态）。**不是密码学随机数**：密钥、令牌、盐不要用它。`shuffle` 按
字节交换，任意元素宽度都能用（`elem` 给 `sizeof`）。已知序列钉在
`std/core/rand.c6` 的 `test` 块里。

### `fs`：文件系统元数据与目录

```c
import std.os.fs;

StatInfo st = { 0 };
fs_stat("docs/stdlib.md", &st) catch e { return e.id; };
st.is_file;  st.size;  st.mtime;

fs_mkdir_p("build/out/a", 0755) catch e { return e.id; };

Dir d = dir_open("std");
Dir *pd = &d;
char name[256] = { 0 };
int is_dir = 0;
while (pd->next(name, sizeof name, &is_dir) > 0) { ... }
pd->close();
```

`std.os.io` 管内容、`std.os.fs` 管元数据和目录。`errno` 被翻译成 `std.core.err` 的码：
不存在 → `NO_ENT`、已存在 → `EXIST`、参数/不是目录/没权限 → `INVAL`、其余 →
`IO`。`next` 返回 1 取到、0 结束、-1 出错、**-2 名字比 cap 长**（不截断，
让调用方加大 buffer）；"."/".." 照常返回。`is_dir` 取自 `dirent.d_type`，
`DT_UNKNOWN` 时给 0。这一层依赖 POSIX，freestanding 目标用不了（io 至少只要
stdio）。

### `set`：哈希集合

```c
import std.container.set;

@Set@int s = new Set@int;
s->add(7) catch e { return e.id; };   /* 返回值：1 本次新增、0 已经存在 */
s->has(7);  s->remove(7);  s->count();
foreach (int k = s->iter()) { ... }
```

键的要求和 `std.container.map` 完全一致（按 `sizeof(K)` 个字节做 FNV-1a、memcmp 判等），
`Set` 就是 `@Map@(K, int)` 的薄包装——所以**用 Set 的程序要把 `std/container/map.c6` 的
正文一起编**。`add` 会分配、返回 `int!error`（失败不改集合）；`remove`/`has`
不失败；`iter()` 借用集合，改集合之前先迭代完。

### `json`：arena 上的 DOM

```c
import std.data.json;
import std.core.mem;
import std.text.str;

#define S(lit) ((char[:]){ (char *)(lit), (int)(sizeof(lit) - 1) })

char pool[4096] = { 0 };                     /* DOM 住在这块内存里，不 malloc */
Arena a = arena_make(pool, (int)sizeof pool);
Str text = { S("{\"n\": 3, \"ok\": true}") };  /* char[:] 不会隐式转成 Str */
Json root = a.json_parse(text) catch e { return e.id; };
Json *p = &root;

Json *n = p->get("n");                  /* 找不到 / 不是对象给 0 */
int ok = p->get_bool("ok", 0);
f64 v = p->get_num("n", 0.0);
char out[64] = { 0 };
p->write(out, sizeof out);               /* {"n":3,"ok":true} */
```

`Json` 是纯值结构体，解析出来的整棵树都由传进去的 `Arena` 分配：`reset` 一次
全部释放，不碰 `malloc`、不引入托管引用（所以 `std.data.json` 在 freestanding 目标
也能用，只要 `std.core.mem` 的 alloc 还在）。字符串值解码进 arena，键和值都是指向
arena 的 `Str` 视图；`json_parse` 失败时消息是静态描述，要定位就换
`a.json_parse_at(text, &pos)`（多一个 `int *err_pos`，写字节偏移）。

语义钉死的几处：

* **严格 RFC 8259**：数字只认 `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`
  （`+1`、`.5`、`01`、`1.`、`nan` 都拒绝）；字符串里未转义的控制字符报
  `PARSE`；`\uXXXX` 解码成 UTF-8，代理对合并、落单代理报 `PARSE`；顶层任意
  值；允许开头一个 UTF-8 BOM；尾随垃圾报 `PARSE`。
* **数字不丢精度**：`JNUM` 同时保留 `raw`（输入原文）与 `num`（f64）。写出时
  优先 `raw`，所以 `9007199254740993` 原样往返；没有 `raw` 的（用户自己构造的
  节点）用 `std.text.num` 的 `fmt_f64_g` 现算（有效位数按十进制指数收敛到 11–17 位，
  `inf`/`nan` 写成 `null`，因为 JSON 没有这两个字面量）。
* **递归上限 64 层**，超过给 `RANGE`；空输入/只有空白给 `INVAL`；arena 满给
  `NOMEM`。
* `get` 对重复键返回**最后**一个；`count`/`at`/`key` 只在
  对应容器上有效。
* 写函数都是「先算长度再写」：容量不够返回 -1 且一个字节都不写；
  `write_pretty(..., indent)` 每层缩进 `indent` 个空格（`<= 0` 当 2）。

### `sha256`

```c
import std.encoding.sha256;

u8 dig[32] = { 0 };
char hex[65] = { 0 };
Sha256 st = { { 0 }, 0, { 0 }, 0 };

sha256("abc", 3, dig);                       /* 一次性 */
sha256_hex("abc", 3, hex);                   /* "ba7816bf…15ad"，小写 + NUL */

st.init();                            /* 流式：任意切分结果相同 */
st.update("a", 1);
st.update("bc", 2);
st.final(dig);

hmac_sha256(key, klen, msg, mlen, dig);      /* RFC 2104 */
sha256_eq(dig, other32);                     /* 常数时间比较，1/0 */
```

FIPS 180-4 的纯实现：只用 `memcpy`/`memset`，不分配、不链 libm、不碰宿主加密
库。`update` 支持 1 字节一喂和任意块边界（63/64/65 都测过），
`final` 之后想复用就再 `init`。HMAC 的 key 超过 64 字节先哈希，ipad/opad
在栈上算。已知向量（空串、`"abc"`、两块的 NIST 串、一百万 `a`，以及 RFC 4231
的 HMAC 用例 1/2/6）全部钉在 `std/encoding/sha256.c6` 的 `test` 块里。

### `csv`

```c
import std.data.csv;
import std.text.str;

Str text = { S("name,qty\nbolt,12\n\"M6, hex\",3\n") };
CsvReader r = csv_reader(text);               /* 纯值：按值声明、按值传 */
CsvReader *p = &r;
Str f = { { (char *)0, 0 } };

while (p->next(&f) > 0) {                 /* 1 有字段、0 结束、-1 格式错 */
    /* f 是输入里的视图；p->row / p->col / p->at_eol 告诉你位置 */
    if (p->at_eol)
        putchar('\n');
}
if (p->error)
    printf("csv: %d\n", p->error);             /* 本模块的码，不是 std.core.err 的 */

char line[64] = { 0 };
Str row[2] = { { S("M6, hex") }, { S("3") } };
csv_write_row(row, 2, line, sizeof line, 1);  /* "M6, hex",3 + CRLF */
```

零分配读取器 + 写调用方缓冲，规则是 RFC 4180 加一点宽容：`"` 开头的字段可以
跨行（`\n` 合法），内部的 `""` 表示一个引号；引号字段结束后只允许 `,`、行尾或
EOF，否则 `PARSE`；行分隔符 `\n`/`\r\n`/`\r` 都认；空输入立刻结束；空行是
**一条记录、一个空字段**（RFC 的语义），末尾换行不再多造一条记录；未加引号的
字段里出现 `"` 按普通字节处理。

视图给的是「引号内的原始字节」：`"a""b"` 给 4 字节 `a""b`，因为把 `""` 折成
一个 `"` 要改长度、只能复制。要真值就展开到自己的缓冲（`csv_unquote`，长度先问
`csv_unquoted_len`）；不含 `""` 的字段——绝大多数——视图就是真值。
`csv_count_fields`/`csv_count_rows` 用同一套规则数数，格式错返回 -1。写侧只有
「含 `,`/`"`/CR/LF」才加引号，容量不够返回 -1 且不写半截。

`p->error` 里存的是**本模块**的码（`std.data.csv.PARSE` / `std.data.csv.INVAL`），不是
`std.core.err` 的码，所以别直接丢给 `std.core.err.msg()`。

### `env`：环境变量与命令行

```c
import std.os.env;

int main(int argc, char **argv)
{
    env_args(argc, argv);                     /* 入口喂一次，之后都能用 */
    printf("%d 个参数，程序名 %.*s\n", env_argc(),
           env_prog().s.len, env_prog().s.data);

    Str home = env_home();                    /* HOME，缺省 "" */
    Str tmp = env_tmpdir();                   /* TMPDIR，缺省 "/tmp" */
    int port = env_get_int("PORT", 8080);     /* 不存在/语法错给默认值 */
    int debug = env_get_bool("DEBUG", 0);     /* 1/true/yes/on */

    env_set("MODE", "dev") catch e { return e.id; };
    env_unset("MODE") catch e { return e.id; };
    ...
}
```

`import` 只带来声明，模块拿不到真实 `argc/argv`，所以入口要调一次
`env_args`；`env_arg(i)` 越界给空串。`env_get`/`env_home` 这些返回的是
`environ` 里的**视图**（不复制、不分配），下一次 `env_set`/`env_unset` 之后
就失效，要留住就自己拷走。这一层依赖 POSIX 的 `setenv`/`environ`，
freestanding 目标用不了。数值解析是严格的十进制（可选正负号、忽略前后空白、
溢出给默认值），布尔认 `1/true/yes/on` 与 `0/false/no/off`（大小写不敏感）。

### `base64`：标准表与 URL 安全表

```c
import std.encoding.base64;

char enc[64] = { 0 };
char dec[64] = { 0 };

b64_encode(S("foobar"), enc, sizeof enc);        /* 8，"Zm9vYmFy" */
b64url_encode(S("\xfb\xff"), enc, sizeof enc);   /* 3，"-_8"（不带填充） */
b64_decode(S("Zm9vYmFy"), dec, sizeof dec);      /* 6，"foobar" */
b64url_decode(S("-_8"), dec, sizeof dec);        /* 2 */

b64_encoded_len(6, 1);                           /* 8：先问长度再给缓冲 */
b64_decoded_len(S("Zm9vYmFy"), 0, 1);            /* 6；非法输入给 -1 */
```

`std.encoding.codec` 里那份 Base64 是**宽容**口径（跳过空白、接受省略填充）。这一层是给
协议实现用的，表和填充都是**显式参数**，因为 JWT/JWKS 与 HTTP 头的要求不一样：

* `url` 参数：0 = 标准表（`+` `/`），1 = URL 安全表（`-` `_`）；两张表**互不混用**；
* `pad` 参数：1 = 输出填充 / 要求填充，0 = 不输出 / 不要求。

```c
b64_encode_ex(S("f"), enc, sizeof enc, 0, 0);    /* 2，"Zg"——不带 `=` */
b64_decode_ex(S("Zg"), dec, sizeof dec, 0, 0);   /* 1：pad = 0 时才接受省略 */
b64_decode(S("Zg"), dec, sizeof dec);            /* -1：pad = 1 缺填充就报错 */
b64url_decode(S("Zg=="), dec, sizeof dec);       /* -1：URL 变体下 `=` 是非法字符 */
```

**编码不写结尾 NUL**（和 `std.encoding.codec` 一致，长度就是返回值）；要当 C 字符串用就多给
一格。`*_decode_inplace` 是例外：它在同一块内存上解码，**会补一个 NUL**（否则输入
剩下的编码字符会留在结果尾巴上）。解码一律先完整校验再写第二遍，非法输入与「放
不下」都不留半截结果。

### `base32`：标准表与 base32hex

```c
import std.encoding.base32;

char out[32] = { 0 };
char back[32] = { 0 };

b32_encode(S("foobar"), out, sizeof out);          /* 16, "MZXW6YTBOI======" */
b32_decode(S("MZXW6YTBOI"), back, sizeof back);    /* 6, "foobar"：默认宽容 */
b32hex_encode(S("foo"), out, sizeof out);          /* 8, "CPNMU===" */
b32_decode_ex(S("MY"), back, sizeof back, 0, 1);   /* -1：严格要求填充 */
```

和 `base64` 同一口径：不分配，写调用方缓冲，放不下返回 -1 且不写半截；解码先完整
校验再写第二遍。`pad = 1` 编码补 `=`、解码要求填充；`pad = 0` 编码不补、解码两种
都收。解码一律跳过 ASCII 空白，接受小写，拒绝非零填充位和凑不出整字节的长度。

### `base58`：Bitcoin 风格的大数编码

```c
import std.encoding.base58;

char out[64] = { 0 };
char back[64] = { 0 };

b58_encode(S("hello world"), out, sizeof out);   /* 15, "StV1DL6CwTryKyV" */
b58_decode(S("StV1DL6CwTryKyV"), back, sizeof back); /* 11, "hello world" */
b58_encode(S("\0\0\1"), out, sizeof out);          /* 3, "112"（前导零写 1） */
```

字母表是 Bitcoin 的 `123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz`，
去掉了 `0/O/I/l`。编码把输入当大端整数反复除以 58，前导零字节写成前导 `1`；
解码拒绝字母表外的字符。`b58_encoded_len` 是上界（精确长度要真做一遍大数除法），
按 `b58_max_decoded_len` 给解码缓冲即可；两个方向都是放不下返回 -1 且不写半截。

### `varint`：LEB128 与 zigzag

```c
import std.encoding.varint;

char buf[10] = { 0 };
u64 v = 0;
i64 sv = 0;
int pos = 0;

int n = uvarint_encode(300, buf, sizeof buf);     /* 2, { 0xac, 0x02 } */
uvarint_decode((char[:]){ buf, n }, &pos, &v);    /* 1, v == 300, pos == 2 */

n = svarint_encode(-1234567890123ll, buf, sizeof buf);
pos = 0;
svarint_decode((char[:]){ buf, n }, &pos, &sv);   /* zigzag：小负数也短 */
```

无符号数最多 10 字节；解码返回 1（成功）、0（输入截断）、-1（非法/溢出/参数错），
只有成功才更新 `*pos` 与 `*out`。`zigzag_encode`/`zigzag_decode` 把有符号数映射到
无符号（0→0、-1→1、1→2、-2→3）。

### `url`：RFC 3986 的分解、相对解析与百分号

```c
import std.net.url;

Url u = url_parse(S("https://user:pw@example.com:8443/a/b?q=1&r=2#frag"));
u.ok;  u.scheme;  u.userinfo;  u.host;  u.port;  u.path;  u.query;  u.fragment;
u.effective_port();            /* 8443；没写端口时按 scheme 给 80/443/21/23 */

char out[256] = { 0 };
url_resolve(S("http://a/b/c/d;p?q"), S("../g"), out, sizeof out);   /* "http://a/b/g" */

Pair p = { { { (char *)0, 0 } }, { { (char *)0, 0 } } };
int at = 0;
while (u.query.next_pair(&at, &p))
    printf("%.*s = %.*s\n", p.key.s.len, p.key.s.data,
           p.value.s.len, p.value.s.data);
```

`Url` 的每个字段都是**指向输入串的视图**（不分配），没出现的组件是 `{ 0, 0 }`。
所以「空 query（`?`）」与「没有 query」在视图层面合并——不做 URL 规范化比较。

* `url_parse` 按 §3 分解：scheme 必须字母开头且全由字母/数字/`+`-`.` 组成；
  authority 里**最后一个** `@` 才是 userinfo 的边界；`[::1]` 里的冒号不算端口
  分隔符；端口只认十进制且 ≤ 65535，非法时 `ok = 0` 但**保留原文**；
* `url_resolve` 是 §5.2 的完整算法（`remove_dot_segments` 逐条照抄），RFC §5.4 的
  23 条 normal + abnormal 用例全钉在自测里。结果先在栈上拼好，**最后一步才写
  `dst`**，所以「放不下」返回 -1 时调用方缓冲一个字节都没动；
* `url_encode` 保留 `/`（整条路径），`url_encode_component` 连 `/` 也编（单个参数）；
  编码与 `url_decode` 都**不写结尾 NUL**；解码时**非法转义原样保留**（URL 里的 `%`
  不总是转义），`+` 要不要当空格由 `url_decode_at(..., plus)` 显式指定；
* `Url u = { 0 };` 这种全零初始化是支持的：「有没有显式端口」看 `port_str`，不看
  `port >= 0`。

### `http`：HTTP/1.x 请求与响应解析

```c
import std.net.http;

Str raw = { S("POST /api HTTP/1.1\r\nHost: example.com\r\n"
              "Content-Length: 2\r\n\r\nhi") };
Str host = { S("host") };
HttpMessage req = http_parse_request(raw);

req.ok;                 /* 1 */
req.method;             /* "POST" */
req.target;             /* "/api" */
req.header(host);       /* "example.com"，名字大小写不敏感 */
req.header_count();     /* 2 */
req.content_length();   /* 2 */
req.body();             /* "hi" 的视图 */
```

解析是**零分配**的：起始行、每个头字段和 body 都是输入上的视图；只处理已经收完的
字节，不碰 socket。起始行和头字段接受 CRLF 也接受裸 LF；请求行是
`METHOD SP target SP HTTP/x.y`，状态行是 `HTTP/x.y SP 3 位状态码 SP reason`。
头字段名必须是 token，值去掉首尾 SP/HTAB，不接受 obs-fold（以空格/HTAB 开头的
续行）。失败时 `ok == 0`，`err` 是 `PARSE` 或 `INVAL`。`content_length()` 只做
十进制语法解析，不按它截断 `body()`。

### `cookie`：Cookie 与 Set-Cookie

```c
import std.net.cookie;

Str raw = { S("sid=abc123; Path=/app; Max-Age=3600; Secure; "
              "HttpOnly; SameSite=Lax") };
Cookie c = cookie_parse_set(raw);

c.name;  c.value;                /* "sid", "abc123" */
c.path();                        /* "/app" */
c.is_secure();  c.is_http_only();/* 1, 1 */
c.same_site();                   /* "Lax" */
int age = 0;
c.max_age(&age);                 /* 1, age == 3600 */

Str name = { 0 }, value = { 0 };
cookie_parse_pair(S("a=b; c=d"), &name, &value);   /* 1, "a", "b" */
cookie_write_pair(c.name, c.value, buf, sizeof buf); /* "sid=abc123" */
```

属性名大小写不敏感，`Secure`/`HttpOnly` 这类没有值的旗标也算存在；`attribute()`
可以取任意属性。所有字段都是输入上的视图，不分配。这一层不处理引号里的分号
（`value="a;b"` 会被当成两段）——需要完整 RFC 6265 引号语法时先自己拆好。

### `uuid`：v4 / v5 / v7

```c
import std.encoding.uuid;

Uuid a = uuid_v4();                            /* 随机 */
Uuid b = uuid_v7();                            /* 时间排序：前 48 位是 Unix 毫秒 */
Uuid ns = uuid_ns_dns();
Uuid c = ns.v5(S("www.example.com"));   /* 2ed6657d-e927-568b-95e1-2665a8aea6a2 */

char buf[40] = { 0 };
a.format(buf, sizeof buf);                 /* 36 字符 + NUL */
a.format_simple(buf, sizeof buf);       /* 32 字符，不带连字符 */
Uuid back = { { 0 } };
uuid_parse(S("6ba7b810-9dad-11d1-80b4-00c04fd430c8"), &back);   /* 1 */

c.version();      /* 5 */
c.variant();      /* 1 = RFC 4122 */
b.time_v7();      /* 版本 7 里那 48 位毫秒时间戳 */
```

`Uuid` 是 16 字节的**纯值**（`struct Uuid { u8 b[16]; }`），可放进别的结构体、按
字节比较。三个生成器的取舍：

| 生成器 | 随机源 | 用途 |
| --- | --- | --- |
| `uuid_v4` | 时钟 + 栈地址播种的 `std.core.rand` | 通用唯一标识；**不是密码学随机** |
| `uuid_v7` | Unix 毫秒 + 随机位 | 数据库主键之类「想按时间聚簇」的场合（同毫秒内不保证严格单调） |
| `v5` | 无（SHA-1 散列） | 同一命名空间 + 名字永远给同一个 UUID；SHA-1 只在文件内部实现，不链加密库 |

要可重现的用例用 `r.v4_seeded()` / `uuid_v7_at(ms, &r)`。`uuid_parse` 接受
36 字符、32 字符、带 `urn:uuid:` 前缀与 `{}` 包装的形式，大小写不敏感；坏输入返回 0
且**不动 `*out`**。

### `mime`：扩展名 ↔ 类型、分类与魔数

```c
import std.net.mime;

Str t = mime_of_path(S("site/index.HTML"));   /* "text/html"（大小写不敏感） */
Str u = mime_of_ext(S(".png"));               /* "image/png"，带不带点都收 */
Str d = mime_of_path(S("noext"));             /* "application/octet-stream" */
Str e = mime_ext_of(S("image/jpeg"));         /* "jpg"（反向查表取第一个命中） */

mime_is_text(t);        /* 1：text/*、JSON/XML/YAML/TOML 与 +xml/+json 后缀 */
mime_is_image(t);       /* 1 */
mime_charset(t);        /* "utf-8"；二进制类给空串 */

Str s = mime_sniff(bytes);                    /* 按魔数给类型；认不出给空 */
```

查不到就给 `application/octet-stream`（HTTP 的 Content-Type 需要一个能用的值），
不是空串。反向查表是**多对一**的（`jpg`/`jpeg` 都是 `image/jpeg`），所以
`mime_ext_of` 给的是表里第一个命中的扩展名，别当「唯一规范扩展名」用。

`mime_sniff` 只看**魔数**（PNG/JPEG/GIF/PDF/ZIP/gzip/xz/7z/bzip2/RIFF 的
WEBP-WAVE-AVI/OGG/FLAC/ID3/MP4/wasm/ELF/BMP），不做全文启发式：认不出的
（包括纯文本）返回空，要用扩展名兜底就自己接 `mime_of_path`。

### `inet`：地址、CIDR 与端口

```c
import std.net.inet;

Ip a = { 0 };
char buf[64] = { 0 };

inet_parse(S("192.168.0.1"), &a);          /* 1；a.family = IP_V4 */
inet_parse(S("2001:db8::1"), &a);          /* 1；a.family = IP_V6 */
a.format(buf, sizeof buf);          /* "2001:db8::1" */

Ip net = { 0 };
int prefix = 0;
Ip host = { 0 };

inet_parse_cidr(S("10.0.0.0/8"), &net, &prefix);      /* 1，prefix = 8 */
inet_parse(S("10.1.2.3"), &host);
net.cidr_contains(prefix, &host);              /* 1 */

u16 port = 0;
inet_parse_port(S("8443"), &port);                    /* 1 */
```

`Ip` 是纯值（`int family` + 16 字节），v4 用前 4 字节，所以同一个类型能装两种
地址、也能互相比较（`eq` 要求族相同）。

解析的严格性是**刻意的**，为的是让「看起来像地址但其实不是」的东西尽早露出来：

* **IPv4** 四段、每段 0..255、**拒绝前导零**（`010.0.0.1` 有八进制歧义，
  `inet_pton` 也拒）、不跳过空白（要就自己先 `trim`）；
* **IPv6** 每组 1..4 个十六进制位、`::` 至多一次、末尾可内嵌点分 IPv4（占两组）；
  输出按 **RFC 5952**：最长零段压成 `::`（同长取第一个、单组零不压）、小写、
  无前导零，IPv4-mapped 一律写 `::ffff:a.b.c.d`；
* **端口**是纯十进制 0..65535（`65536`/`-1`/` 80`/`080` 都拒）。

分类函数按族各看各的号段，**v4-mapped 的 v6 先折回 v4** 再判——`::ffff:127.0.0.1`
算回环、`::ffff:10.0.0.1` 算私网，这是调用方最可能期待的行为。

格式化一律「先量长度再落笔」：放不下返回 -1，`dst` 一个字节都不动。

### `bitbuf`：位级读写

```c
import std.encoding.bitbuf;

char buf[16] = { 0 };
BitWriter w = bw_open(buf, (int)sizeof buf);

w.put(2, 3)   catch e { return e.id; };   /* 版本 3 位 */
w.put(0x1f, 5) catch e { return e.id; };  /* 标志 5 位 */
w.put(300, 16) catch e { return e.id; };  /* 长度 16 位 */
w.put_bytes(S("hi")) catch e { return e.id; };
w.bit_count();                                   /* 40 */

BitReader r = br_open((char[:]){ buf, w.byte_count() });
u32 ver = 0;
r.get(3, &ver) catch e { return e.id; };  /* ver = 2 */
```

* **位序是 MSB-first**（同一字节里先出现的是高位）——Deflate/JPEG 之外的格式
  基本都这样；要 LSB-first 请在调用方自己翻位；
* 写侧零分配，缓冲是调用方的：`bw_open` 不碰它，第一次写某字节时才把那一格
  清 0，所以没写到的地方保持原样；
* **越界是错误而不是截断**：写侧 `FULL`、读侧 `SHORT`，两种情况都**不动游标**、
  也不写半截（一次调用要么整段成功要么整段失败）；
* `w->patch(at, v, n)` 在字节对齐处回填 8/16/32 位**且不移动游标**，
  用于「长度先留空、写完再补」；`align`/`align` 补/跳 0 到字节边界；
* `put_bytes`/`get_bytes` 要求已经在字节边界上，否则 `INVAL`（半个字节的
  读写在协议里没有意义）；
* `n == 0` 是合法空操作，`n` 超过 32/64 是 `INVAL`。

错误码记在 `w.err`/`r.err` 里（第一个错误的 id），`ok`/`r.err` 可以事后查。

### `pqueue`：二叉堆

```c
import std.container.pqueue;
import std.container.sort;                       /* cmp_int */

@PQueue@int q = new PQueue@int;
q->init(&cmp_int, 0);                  /* 0 = 小顶堆，1 = 大顶堆 */

q->push(5) catch e { return e.id; };
q->push(1) catch e { return e.id; };

int top = 0;
q->peek(&top);                         /* 1，top = 1 */
q->pop(&top);                          /* 1，top = 1 */
```

和 `std.container.vec` 同族：托管容器、只能 `new`、方法接收者是指针。比较器是 **qsort
风格** `int (*cmp)(const void *, const void *)`，和 `std.container.sort` 的 `cmp_int`/
`cmp_u32`/`cmp_str` 直接通用（`vec->sort` 也是这套）。**没设比较器时按字节序**
（`memcmp`）比，和 `sort_lex` 同口径：纯无符号小整数够用，负数会排到正数后面。

| 方法 | 说明 |
| --- | --- |
| `push(v)` | 压入，摊销 O(log n)；分配失败给 `std.core.err.NOMEM` |
| `pop(&out)` / `peek(&out)` | 弹顶/看顶；堆空返回 0（不是错误） |
| `push_pop(v, &out)` | 弹顶再压入，一次 sift，top-k 的标准写法 |
| `heapify()` | 用现有 `data[0..n)` 重建堆（整段读入之后） |
| `is_valid()` | 堆序检查，测试/断言用 |

top-k 的惯用法（留最大的 3 个）：小顶堆 + 满了就 `push_pop`——堆顶是当前
「入选里最小的」，新值比它大才替换。

### `ini`：INI 配置

```c
import std.data.ini;

char *text = "[db]\nhost = localhost\nport = 5432\n";
char[:] t = { text, (int)strlen(text) };

IniReader r = ini_open(t);
IniEntry e = { { { (char *)0, 0 } }, { { (char *)0, 0 } }, \
               { { (char *)0, 0 } }, 0 };
while (r.next(&e) == 1) {
    /* e.section / e.key / e.value 都是输入上的视图，e.line 是行号 */
}

Str host = { { (char *)0, 0 } };
ini_lookup(t, S("db"), S("host"), &host);      /* 1 */
```

和 `std.data.csv` 一个思路：**不分配、不复制**，字段都是指向输入文本的视图，所以输入
必须活到用完为止。语法有意做小：

* 行分隔 `\n`（`\r\n` 也认）；空行忽略；trim 之后以 `#` 或 `;` 开头的行是
  **整行注释**——行内的 `#` 不是注释（值里可以有 URL 片段）；
* `[section]` 切节，节名 trim，同名节等于合并；第一节之前的键属于**根区**
  （`section` 是空视图）；
* `key = value` 用**第一个** `=` 分隔，两侧 trim，所以值里可以再出现 `=`；
  值可以为空（`k =`），键不能为空；
* 其它非空行都是**语法错误**：`next` 返回 -1，行号在 `r.err`（1 起），
  之后可以继续读下一行；`ini_lookup`/`ini_has_section`/`ini_count` 遇到坏行
  直接放弃（`ini_count` 给 -1），不假装读到了后面的键；
* 键或节重复时 `ini_lookup` 给**最后一个**（「后写覆盖先写」）。

不做类型转换、不处理转义、不合并续行、不解析引号——拿到 `Str` 之后用
`std.text.str` 的 `to_int`/`trim` 等自己处理。

### `props`：`.properties` / `.env` 配置

```c
import std.data.props;

PropsReader r = props_open(S("name = demo\nexport PORT=8080\npaths = a:b\\\n        c\n"));
PropEntry e = { { { (char *)0, 0 } }, { { (char *)0, 0 } }, 0 };
while (r.next(&e) == 1) {
    char buf[64] = { 0 };
    int n = e.decode((char[:]){ buf, (int)sizeof buf });   /* 转义在这一步才解 */
}

Str v = { { (char *)0, 0 } };
props_lookup(S("PORT = 8080\n"), S("PORT"), &v);   /* 原始值视图；重复键给最后一个 */
```

* 分隔符认 `=`、`:`、空白三种（`a=1`、`a: 1`、`a 1` 都是 `a` → `1`）；键前的
  `export ` 跳过；trim 之后以 `#`/`!` 开头的行是注释；值可以为空，键不能为空。
* `key`/`value` 都是输入上的视图，**转义保持原样**：`\n` `\r` `\t` `\f` `\\`
  `\:` `\=` `\#` `\!` `\ `、`\uXXXX`（代理对合并）、行尾 `\<换行>` 续行，全在
  `props_decode` / `e.decode(buf)` 里处理。未知转义丢掉反斜杠（和 Java 一致），
  坏的 `\u` 给 -1，缓冲放不下一个字节都不写。
* 续行的 `value` 视图跨过 `\` 与换行（原始区间），解码时连同续行开头的空白一起
  去掉；所以整段输入必须活到用完。
* 语法错误（空键、`=v`）让 `next` 返回 -1，行号在 `r.err`（1 起），之后可以继续
  读下一行；`props_lookup`/`props_count` 遇到坏行给 0/-1。

### `multipart`：`multipart/form-data`

```c
import std.net.multipart;

Multipart m = mp_open(body, http_msg.header(S("Content-Type")));
/* 或者已经有 boundary：mp_open_boundary(body, S("----X")) */
Part p = { { { (char *)0, 0 } }, { { (char *)0, 0 } }, { { (char *)0, 0 } },
           { { (char *)0, 0 } }, { { (char *)0, 0 } }, { (char *)0, 0 }, 0 };
while (m.next(&p) == 1) {
    /* p.name / p.filename / p.content_type 是视图；p.body 是 char[:] */
}
m.count();          /* 不改变解析器状态 */
```

* `boundary` 从 Content-Type 的 `; boundary=...` 取（`mp_param` 认引号，引号里的
  `;` 不切）；`ok = 0` 表示没有可用 boundary，`next`/`count` 返回 -1。
* 第一个分隔符之前的 preamble、`--boundary--` 之后的 epilogue 都跳过；分隔符必须
  在 body 开头或 `\n` 之后，且后面只能跟 CRLF/LF 或 `--`——`--bX` 这种伪分隔符
  当普通 preamble 内容，不会让解析失败。
* 头块到空行为止（`\r\n\r\n` 或 `\n\n`），头字段名大小写不敏感；头块缺失时正文
  从分隔符后开始（紧邻的那个空行仍然不算正文）；正文到下一个分隔符前的 CRLF/LF
  为止。
* 零分配：不做 URL 解码、不落盘、不处理嵌套 multipart（`multipart/mixed` 的正文
  原样给出，需要时递归 `mp_open`）。`mp_param`/`mp_header` 可以单独用来解析任何
  `a; k=v; k2="v2"` 形状的头字段。

### `punycode`：Punycode 与 IDNA 的 `xn--`

```c
import std.encoding.punycode;

char out[64] = { 0 };
punycode_encode(S("münchen"), (char[:]){ out, (int)sizeof out });     /* 10, "mnchen-3ya" */
idna_encode(S("中文.cn"), (char[:]){ out, (int)sizeof out });          /* 14, "xn--fiq228c.cn" */
idna_decode(S("xn--fiq228c.cn"), (char[:]){ out, (int)sizeof out });   /* 9, "中文.cn" */
```

* 两层分开：`punycode_*` 是 RFC 3492 的 Bootstring，纯 ASCII 输入也带结尾的 `-`
  （`abc` → `abc-`，协议原文）；`idna_*` 按 `.`（也认 U+3002/U+FF0E/U+FF61）切
  标签，只把含非 ASCII 的标签编成 `xn--...`，纯 ASCII 标签原样拷贝，并检查标签
  63 字节 / 整条域名 255 字节的上限。
* `*_len` 给**精确**长度（不是上界）；写调用方缓冲，放不下返回 -1 且一个字节都
  不写。
* 不做 Unicode 归一化、不做大小写折叠（没有大小写表）：`MÜNCHEN.de` 不会得到
  `münchen.de` 的编码，要 IDNA2003 的映射请先把输入归一。
* 解码严格：基本码点必须 < 0x80、数字只认 `a-z`/`0-9`、拒绝代理区与
  > U+10FFFF 的码点，delta/w 的乘加都做溢出检查。`idna_decode` 只接受 ASCII 的
  A-label 输入。

### `width`：终端显示宽度

```c
import std.text.width;

text_width(S("中文🙂"));        /* 2 + 2 + 2 = 6 列 */
char cell[16] = { 0 };
text_pad(S("abc"), (char[:]){ cell, (int)sizeof cell }, 5);            /* 5, "abc  " */
text_clip(S("中文字符"), (char[:]){ cell, (int)sizeof cell }, 5);       /* 6, "中..." */
int bytes = text_prefix_len(S("a中b"), 2);                             /* 1, 只留 'a' */
```

* 判据是 Unicode 15.0 的 EastAsianWidth（W/F 算 2 列）与通用类别（Mn/Me/Cf 算
  0 列，另加谚文中/终声 U+1160..U+11FF）；两张有序区间表二分查找，零分配。
* Ambiguous（A）按 1 列算（非 CJK locale 的惯例）。**不做字素簇/ZWJ 序列合并**，
  逐码点相加：常见情形是对的，但 emoji 家庭这类序列在终端里可能更窄，精确排版
  别只靠它。
* `text_width` 从不失败：非法 UTF-8 字节按 1 列、控制字符 0 列；要严格判定用
  `text_width_checked`（两种情况都报 -1）。
* `text_prefix_len`/`text_fit`/`text_pad`/`text_clip` 只在码点边界切，不会留下
  半个 UTF-8 序列；`text_pad` 宽了先截、窄了补空格到恰好 N 列，`text_clip` 截断时
  补 `...`（总宽度仍 ≤ N）。都写调用方缓冲，放不下返回 -1 且不写。

### `regex`：回溯式正则

```c
import std.text.regex;

Regex re = re_compile(S("^(\\S+) (ERROR|WARN): (.*)$"));
Match m = { 0 };
if (re.find(line, &m)) {
    char[:] level = m.group(line, 2);
    char[:] msg = m.group(line, 3);
    printf("%.*s %.*s\n", level.len, level.data, msg.len, msg.data);
}
```

* 支持：字面量（UTF-8 按码点）、`.`、`[...]`/`[^...]`/`[a-z]`、`*` `+` `?`
  `{m}` `{m,}` `{m,n}`（后缀 `?` 懒惰）、`(...)` 捕获组、`(?:...)`、`|`、
  `^` `$`、`\d \D \w \W \s \S \b \B`、`\n \t \r \f \v \0 \xHH` 与标点
  转义。**不支持**反向引用、前后瞻、命名组、`[[:alpha:]]`、`\p{..}`。
* **位置是字节、匹配按码点**：`Match.start`/`end` 和 `group` 都是字节偏移，正好
  切 `char[:]`；`.` 吃一个码点。`\d \w \s \b` 按 ASCII 判定，`RE_ICASE` 只折 ASCII。
* 量词默认贪婪；`find` 从第一个能匹配的位置开始，`full` 等价于 `^(?:pat)$`
  （会为「吃到文本结尾」回溯），`find_all` 遇到空匹配也会前进一个码点。
* 容量上限写在枚举里：64 个节点、8 个字符类（每类 16 段区间）、9 个捕获组、
  `{m,n}` 的 n ≤ 255；匹配深度 4096，超了 `Match.aborted` 置 1、`find` 返回 0。
* 单字符量词（`.*`、`[a-z]+`、`\d{2,4}`）和「定长链 + 一层捕获组」的组量词
  （`(ab)*`）走迭代快路径，是线性的；分支/嵌套组上的量词才是经典回溯。

### `diff`：行级差异与 unified 输出

```c
import std.core.mem;
import std.text.diff;

char work[16384] = { 0 };
Arena ar = arena_make(work, (int)sizeof work);
Diff d = diff_make(&ar, old_text, new_text);
char out[1024] = { 0 };
int n = d.write_unified((char[:]){ out, (int)sizeof out }, 3);   // ctx=3
```

* Hirschberg LCS：时间 O(na*nb)、额外空间 O(nb)（两行 DP + 匹配表），先剥公共
  前后缀，所以「长文件里改几行」接近线性。工作区全部从 `Arena` 分，不 malloc。
* 行切分：`\n` 结尾算一行，最后一行没有 `\n` 也算一行，空文本 0 行；`\r` 算行内容。
* 输出：`write_script`（` `/`-`/`+` 前缀）与 `write_unified`（`@@ -a,b +c,d @@`，
  不含 `---`/`+++`，相邻 hunk 按 `ctx` 合并）；`script_len`/`unified_len` 给精确
  长度，都是先量再写、放不下返回 -1 且不写半截；`op_at` 逐条取编辑动作。
* 工作区不够时 `err = DIFF_ENOMEM`，之后所有写接口返回 -1。

### `fuzzy`：编辑距离、相似度与子序列

```c
import std.text.fuzzy;

lev_distance(S("kitten"), S("sitting"));        /* 3 */
lev_ratio(S("install"), S("instal"));           /* 857（千分比） */
damerau_distance(S("ab"), S("ba"));             /* 1（相邻换位） */
fuzzy_best(S("instal"), cands, n, 2);           /* 最近的候选下标 */
```

* 全部**按码点**（`中文` 对 `中问` 是 1，不是 3），坏 UTF-8 字节算一个字符。
* `lev_distance` 是 Levenshtein；`damerau_distance` 是 OSA（相邻换位算 1，不做
  完整 Damerau）；`lev_ratio` = `(maxlen - dist) * 1000 / maxlen`。
* `lev_distance_max` 只看「超过阈值没有」：长度差先挡一道，超过给 `maxd+1`。
* `subsequence_match`/`subsequence_score` 是 fzf 式判据与打分（ASCII 大小写不敏感，
  连续命中 +4、词首命中 +6、跳过字符扣分）；`fuzzy_best` 用它做「did you mean」。
* `FUZZY_MAX` = 256 码点：超了返回 -1（栈上两张码点表 + 两三行 DP，约 5KB）。

### `wrap`：按显示列折行、缩进与居中

```c
import std.text.wrap;

Wrap w = wrap_indented(40, 2, 6);      /* 40 列，首行缩进 2、续行 6 */
char out[512] = { 0 };
int n = w.write(text, (char[:]){ out, (int)sizeof out });
```

* 宽度是**显示列**（`std.text.width` 的 `cp_width`）：CJK/全角 2 列、组合符 0 列。
* 空白分隔词（同一行压成一个空格）；**CJK 字符之间可以直接断行**；超长词默认按
  码点硬切（`WRAP_BREAK_LONG`），清掉这个开关就整段溢出、下一段再换行。
* 输入空行原样保留，`\r\n` 按 `\n` 处理；输出每行都以 `\n` 结尾，空输入 0 字节。
* `count`/`lines` 与 `write` 共用一套渲染，长度精确；`write` 放不下返回 -1 且不写
  半截。`text_indent`/`text_center` 是整段缩进与居中（各有 `*_len` 版本）。

### 嵌入式基础：`crc` / `fixed` / `pool` / `frame`

四个模块都只依赖 `std.core.types`，不分配、不链 libm、不碰 `pthread`，所以
freestanding / 裸机程序可以直接用（见 [manual/freestanding.md](manual/freestanding.md)）。
它们对应无 FPU、无堆、只有一条 UART 的板子上最常见的四件事：校验、定点、固定块
内存、串行分帧。

```c
import std.core.crc;
import std.core.fixed;
import std.core.pool;
import std.encoding.frame;

struct Sample { int id; Fix temp; };

u8 req[8] = { 0x01, 0x03, 0x00, 0x00, 0x00, 0x0a };
u16 c = crc16_modbus(req, 6);               /* 0xcdc5：线上低字节先发 */
u8 rom[8] = { 0x28, 0xff, 0x64, 0x1e, 0x5d, 0x16, 0x04, 0x27 };
u8 romcrc = crc8_maxim(rom, 7);             /* 0x27：1-Wire ROM 的 CRC */
u16 f = fletcher16("abcde", 5);             /* 0xc8f0 */
u8 l = lrc8(req, 6);                        /* 0xf2：Modbus ASCII 的尾字节 */

Fix t = fix_from_frac(235, 10);             /* 23.5 */
Fix doubled = t.mul(fix_from_int(2));       /* 47.0 */
int rounded = t.round();                    /* 24 */
Fix two = fix_from_int(2);
Fix root = two.sqrt();                      /* 1.4142… */
Fix half = fix_from_frac(1, 2);
Fix s = half.sin();                         /* 0.4794… */
Q15 q = q15_from_f64(0.5);
Q15 sq = q.mul(q);                          /* 0.25 */

u8 store[256] = { 0 };
Pool p = pool_make(store, (int)sizeof store, (int)sizeof(struct Sample));
struct Sample *s0 = p.alloc();              /* 块里直接放结构体 */
p.free(s0);                                 /* O(1)，按 LIFO 复用 */
p.reset();                                  /* 整池收回 */

u8 payload[7] = { 0x11, 0x00, 0xc0, 0xdb, 0x41, 0x00, 0x7f };
u8 wire[32] = { 0 };
u8 back[16] = { 0 };
int n = cobs_encode_frame(payload, 7, wire, (int)sizeof wire);   /* 结尾补 0 */
int m = cobs_decode_frame(wire, n, back, (int)sizeof back);
n = slip_encode_frame(payload, 7, wire, (int)sizeof wire);       /* END…END */
m = slip_decode_frame(wire, n, back, (int)sizeof back);
```

* `crc`：CRC 目录里的 check 值（`"123456789"`）钉在 `test` 块里；`poly` 一律写
  正规形式，`refin` 决定内部是否反射，init/xorout 由具名包装加。CRC-32/IEEE
  仍在 `std.core.hash` 的 `crc32_bytes`，这里补的是嵌入式链路上的短校验。逐位
  算、不建 256 项表——小 MCU 上省 512 字节 `.rodata` 比省这点 CPU 值钱。
* `fixed`：Q16.16 的 `raw` 字段可以直接读写/比较；乘除法的中间结果走 `i64`，
  四舍五入（.5 远离 0），溢出**饱和**；`div` 除数为 0、`sqrt` 负数都给 0。
  `sin`/`cos` 是 Taylor 到 x^9（先规约到 [-π/2, π/2]），误差 < 1e-5。Q15 的
  1.0 = 32767、-1.0 = -32768，`mul`/`add_sat`/`sub_sat` 饱和。
* `pool`：块大小和基址向上对齐到 16 字节（32 位上 8 字节），但块起点不保证是
  `block_size()` 的整数倍；`free` 只做范围和步长检查，**不检测重复释放**（那要
  O(n) 扫链表）；坏参数得到容量 0 的池。
* `frame`：`cobs_max_len(n)` 是上界、`cobs_encoded_len(src, n)` 是精确长度；
  COBS 的 0 只能当分隔符（解码时负载里出现 0 就报错）。SLIP 按 RFC 1055 转义
  `0xC0`/`0xDB`，`slip_decode_frame` 允许首尾各省略一个 END。两侧都是「先量
  再写」，缓冲不够返回 -1 且一个字节都不写；解码先扫一遍校验格式，失败时目标
  缓冲不变。

### `bignum`：任意精度整数

```c
import std.core.bignum;

Big a = big_parse(S("123456789012345678901234567890"));
Big b = big_from_i64(7);
Big q = { 0 }, r = { 0 };
if (a.divmod(b, &q, &r)) {          /* q*7 + r == a */
    char out[64] = { 0 };
    q.format((char[:]){ out, (int)sizeof out });   /* 十进制 */
}
```

* 表示是「符号 + 32 个 32 位 limb」（小端），容量 **1024 位**（十进制约 308 位）。
  够 RSA-1024、阶乘、大数进制转换；要更大就改 `BIG_LIMBS` 重新编译（值类型，没有堆）。
* **截断除法**：`divmod` 的商向零取整、余数同被除数符号（和 C 的 `/`、`%` 一致），
  除数为 0 返回 0；`div`/`mod` 是它的两个便捷入口。
* 超出 1024 位（加法最高进位、乘法结果、幂、解析的数字）一律 `err = 1`，并随结果
  传播；`cmp` 只看值，`is_err` 要单独查。
* 进制 2..36，输出小写、输入大小写都收；`format`/`format_base` 先写临时缓冲，
  放不下返回 -1 且不写半截。

### `decimal`：十进制定点

```c
import std.core.decimal;

Dec price = dec_parse(S("19.99"));
Dec sub = price.mul(dec_from_i64(3));          /* 59.97 */
Dec tax = sub.mul(dec_parse(S("0.065")));      /* 3.89805 */
tax = tax.round(2, DEC_HALF_UP);               /* 3.90 */
```

* 一个 i64，单位 1e-9：范围约 ±9.22e9、9 位小数。金额、单价、税额、汇率用它对，
  不要拿二进制浮点凑（`0.1 + 0.2` 就是精确的 `0.3`）。
* **乘除先算 128 位中间值再除 1e9**，最后按 half-up 收尾——tcc 没有 `__int128`，
  模块里自带 `u128_mul`/`u128_div`（两个 64 位半宽拆开做），所以没有二进制误差。
* `round(places, mode)` 是十进制舍位（0..9 位），`mode` 是 `DEC_TRUNC`/`DEC_HALF_UP`/
  `DEC_HALF_EVEN`/`DEC_FLOOR`/`DEC_CEIL`；`to_i64` 用同一套模式取整。
* `parse` 收 `[+-]digits[.digits]`，小数超过 9 位报错（不悄悄截断）；`format`
  输出恰好 N 位小数；溢出/除零/解析失败都给 `err`。`to_f64`/`dec_from_f64` 会有
  二进制误差，只在对外交换时用。

### `rational`：精确分数

```c
import std.core.rational;

Rat h = rat_zero();
for (k = 1; k <= 10; k++)
    h = h.add(rat_make(1, k));       /* 7381/2520 */
```

* 值总是最简形式（`den > 0`、`gcd == 1`、零是 `0/1`），所以相等的有理数表示唯一。
* 加减乘除都先约分再乘，尽量把溢出推后；**加减的中间分子**放不进 i64 时报 `err`
  （即使约分后结果放得下）——没有 128 位整数的代价，极端大数请用 bignum/decimal。
* `cmp` 用连分数比较：交叉相乘会溢出的两个数（`MAX/2` 对 `MAX/1`）也能比出正确
  结果，不经过 double。`to_i64` 向零截断，`to_f64` 是近似。

### `complex`：复数

```c
import std.core.complex;

Complex z = cplx(3.0, 4.0);
f64 m = z.abs();                     /* 5 */
Complex w = z.mul(cplx(1.0, -2.0));  /* 11 - 2i */
```

* 只做四则 + 模 + 共轭 + 归一化 + 整数幂；`abs` 用 `std.core.math` 里自实现的
  `sqrt`，不链 libm。
* 除零按 IEEE 给 `inf`/`nan`（和浮点一致），要判定用 `is_finite()`；`eq` 是逐位
  精确比较，浮点运算之后请用 `near(o, eps)`。
* **没有** `arg`/`exp`/`log`/`sin`：这些要 `atan2`/`exp`，标准库目前不提供。

### `lz4`：LZ4 块压缩/解压

```c
import std.encoding.lz4;

int table[lz4_table_size()];          /* 1024 个 int，约 4KB，调用方给 */
char packed[4096] = { 0 };
int n = lz4_compress(src, src_len, packed, (int)sizeof packed, table,
                     lz4_table_size());
char back[4096] = { 0 };
int m = lz4_decompress(packed, n, back, (int)sizeof back);
```

* 实现的是 **LZ4 块格式**（不是带帧头/校验和的 frame 格式），和上游
  `LZ4_compress_default` 兼容：test 块里有手写的标准块向量，也和独立的参考实现
  做了双向交叉验证。
* 零分配：哈希表是调用方的 `int[lz4_table_size()]`，输出写调用方缓冲；压缩前按
  `lz4_compress_bound(n)` 检查容量，放不下返回 -1 且一个字节都不写。
* 压缩器遵守 LZ4 的两条格式承诺：最后 5 字节一定是字面量、最后一个匹配不早于
  结尾前 12 字节。
* 解码是流式校验：偏移为 0 / 越过已产出的数据、扩展长度被截断、输出放不下都返回
  -1；失败时目标缓冲内容未定义（已写了一部分），要保留原内容请先解到临时缓冲。
* 空输入的编码是 1 个字节（`0x00`），解码回 0 字节。

### `rle`：PackBits 游程与一阶差分

```c
import std.encoding.rle;

char packed[256] = { 0 };
int n = rle_encode(src, src_len, packed, (int)sizeof packed);
char diffs[256] = { 0 };
delta_encode(samples, n, diffs, (int)sizeof diffs);
```

* PackBits（Apple/TIFF）：控制字节 `0..127` 表示后面跟 `c+1` 个字面量，`129..255`
  表示后面那 1 个字节重复 `257-c` 次，`128` 是空操作；单段最多 128 字节。
* `delta_encode`/`delta_decode` 是一阶差分（模 256）：缓变的 ADC/计数器差分后
  全是小值，再交给 RLE 或 LZ4 能压得更狠；两者严格互逆。
* `rle_bound` 是上界、`rle_encoded_len` 是精确长度，先量再写；解码先校验截断，
  坏数据/放不下返回 -1。

### `base85`：Ascii85 与 Z85

```c
import std.encoding.base85;

char buf[64] = { 0 };
int n = a85_encode(S("hello"), buf, (int)sizeof buf);   /* "BOu!rDZ" */
a85_decode((char[:]){ buf, n }, out, (int)sizeof out);
```

* 两种都是 4 字节 → 5 个字符（85^5 > 2^32）。
* **Ascii85**（Adobe）：字母表 `!`..`u`；4 个零字节写成 `z`；结尾不足 4 字节输出
  n+1 个字符；解码跳过空白、遇到 `~>` 停止（`<~` 开头由调用方剥掉）。部分组补齐
  用 `u`，数值超过 32 位视为非法。
* **Z85**（ZeroMQ）：字母表 `0-9a-zA-Z.-:+=^!/*?&<>()[]{}@%$#`；编码长度必须是
  4 的倍数、解码长度必须是 5 的倍数，没有 `z` 简写、不跳空白。
* 都写调用方缓冲，放不下返回 -1 且不写半截。

### `hexdump`：十六进制文本化与反向解析

```c
import std.encoding.hexdump;

HexOpts o = hex_opts();          /* 16 字节一行、小写、带 ASCII 列、偏移 0 */
char text[256] = { 0 };
int n = hexdump(src, src_len, (char[:]){ text, (int)sizeof text }, o);
hexundump((char[:]){ text, n }, back, (int)sizeof back);
```

* 固定布局：8 位偏移（`base + 行号 * width`，32 位取模）+ 2 空格 + 每字节 3 字符
  （第 8 字节后多一个分组空格）+ ` |ASCII 列|`；不足一行补空格，不可打印字节写 `.`。
* `width` 允许 1..64（0 表示默认 16）；`upper` 大写十六进制；`ascii = 0` 去掉
  ASCII 列；`base` 是首行偏移。
* `hexundump` 只认数据：行首恰好 8 个十六进制数字 **且后面跟空白** 才当偏移丢掉
  （所以 `DeAdBeEf` 这种纯数据行不会被误吞），遇到 `|` 或行尾就丢掉本行剩余部分。
* `hexdump` 先按 `hexdump_len` 算长度，放不下返回 -1 且不写半截。

### `toml`：TOML 读取器

```c
import std.data.toml;

Str doc = { S("title = \"demo\"\n[server]\nhost = \"localhost\"\nport = 8080\n") };
TomlReader r = toml_open(doc);
TomlEntry e = { 0 };
while (r.next(&e) == 1) {
    if (e.kind == TOML_KEY && e.section.s.len == 6) {
        char host[32] = { 0 };
        if (e.key.s.len == 4 && memcmp(e.key.s.data, "host", 4) == 0)
            e.decode((char[:]){ host, (int)sizeof host });
    }
}
```

* 事件式、零分配：`e.section`/`e.key`/`e.raw` 都是输入上的视图；`e.decode` 才把
  基本字符串的转义（`\n`、`\uXXXX`…）写进调用方缓冲，字面量字符串（`'...'`）
  不转义。
* 数字/布尔/数组各走各的：`toml_int`（十进制、`0x`/`0o`/`0b`、`_`、`+/-`，溢出
  返回 0）、`toml_float`（去掉 `_` 交给 `std.text.num` 的 `parse_f64`，`inf`/`nan`
  自己处理）、`toml_bool`（只认小写）、`toml_array_len`/`toml_array_at`（数组可
  跨行、元素保留原文）。
* 表 `[a.b]` 与表数组 `[[a.b]]` 都会更新 `section`；**不支持**多行字符串、内联表
  的类型化、点号键和日期时间语义（后两者按原文保留）。
* 语法错误（缺 `=`、表头/字符串没闭合、空键/空值）`next` 返回 -1，行号进 `r.err`；
  坏行会被跳过，所以错误之后还能继续读。

### `xml`：XML 扫描器

```c
import std.data.xml;

XmlReader r = xml_open(S("<doc><a x=\"1\">hi</a><b/></doc>"));
XmlEvent e = { 0 };
while (r.next(&e) == 1) {
    if (e.kind == XML_START) {
        Str v = { { (char *)0, 0 } };
        if (e.attr(S("x"), &v)) { /* v 是引号里的原文 */ }
    }
}
```

* 四种事件：开始标签、结束标签、自闭合标签、文本；注释/处理指令/DOCTYPE 跳过，
  CDATA 当作文本吐出。
* 属性在事件上按需解析：`attr_count`、`attr_at(i, &attr)`、`attr(name, &value)`；
  属性值保留原文（`&amp;` 不在这里解），要解用 `xml_unescape`（5 个预定义实体 +
  `&#NNN;`/`&#xHH;`，坏引用返回 -1）。
* **做**标签配对校验：32 层的名字栈，`</a>` 必须和最近的开始标签同名；读完还有
  未闭合元素也算错。出错时 `next` 返回 -1，`r.err` 是出错字节偏移 + 1。
* 不做命名空间、DTD/自定义实体、编码转换；元素名按 UTF-8 字节扫描（宽松）。

### `query`：查询串 / 表单编码

```c
import std.data.query;

QueryReader r = query_open(S("q=hello+world&page=2"));
QueryPair p = { 0 };
while (r.next(&p) == 1) { /* p.name / p.value 是原文视图 */ }

char buf[32] = { 0 };
query_get(S("q=hello+world"), S("q"), (char[:]){ buf, (int)sizeof buf });  /* "hello world" */
```

* 语义是 `application/x-www-form-urlencoded`：参数之间 `&`、只按**第一个** `=`
  切、空段忽略、没有 `=` 的段 `has_eq = 0`。`+` 表示空格，和 `std.net.url` 的
  百分号编解码**不同**，所以单独一个模块。
* 解析零分配（`name`/`value` 保留 `%XX` 与 `+`）；`query_decode` 解码（坏转义
  返回 -1），`query_encode` 编码（空格写 `+`、其余按 unreserved 原样、其它写大写
  `%XX`）。
* `query_get`/`query_get_nth` 先解码名字再比较，值解码后写调用方缓冲；名字最长
  255 字节（内部临时缓冲），超了按未找到处理。
* `query_build` 按 `a=b&c=d` 构建，先量再写，放不下不写半截。

### `template`：`{{name}}` 模板

```c
import std.text.template;

Var v[2] = { { S("name"), S("World") }, { S("n"), S("3") } };
Template t = tpl(S("Hello {{name}}, {{ n }} messages"));
char out[128] = { 0 };
int n = t.render(v, 2, (char[:]){ out, (int)sizeof out });
```

* `{{name}}` 两侧空白忽略；`{{{{` 输出字面量 `{{`，单独的 `}}` 原样输出；值里的
  内容不递归展开、不做 HTML 转义。
* 缺变量：`render`/`render_len` 严格返回 -1；`render_opt(..., strict = 0)` 用空串
  代替。`{{` 没闭合或名字为空都返回 -1。
* `vars(out, cap)` 去重收集模板里出现过的名字（按出现顺序，不依赖额外存储）；
  返回总数，`cap = 0` 可用来量个数。
* 先量再写，放不下返回 -1 且不写半截。

### `args`：命令行选项解析

```c
import std.os.args;

ArgSpec specs[2] = { { { S("--verbose") }, 'v', 0 },
                     { { S("--port") },    'p', 1 } };
Args a = args_open(argc, argv);
Arg arg = { 0 };
while (a.next(specs, 2, &arg) == 1) {
    if (arg.kind == ARG_VALUE)   /* arg.value（Str）是值 */
        ;
    else if (arg.kind == ARG_FLAG)
        ;
    else                         /* ARG_POSITIONAL：arg.name 是参数本身 */
        ;
}
```

* 为什么要有规格表：`--port 8080` 和 `--flag file` 字面上分不清谁吃值，所以
  先声明 `has_value`，解析器按声明消费。
* `--name=value`、`--name value`、`-n value`、`-n=value` 都认；`-abc` 合并写法
  **不支持**（报 `ARG_EUNKNOWN`）；`--` 之后全部按位置参数；单个 `-` 也是位置参数。
* `arg.name` 是实际写的形式（`-p` 或 `--port`），`arg.spec` 是规格表下标（位置
  参数是 -1），`arg.index` 是 argv 下标。
* 选项与位置参数可以任意穿插（GNU 风格）；错误码 `ARG_EUNKNOWN`/`ARG_EMISSING`
  在 `a.err` 里，游标停在出错位置。

### `table`：对齐表格

```c
import std.text.table;

char[:] head[2] = { S("name"), S("qty") };
char[:] cells[4] = { S("a"), S("12"), S("bb"), S("3") };
int align[2] = { TBL_LEFT, TBL_RIGHT };
Table t = table_make(2);
char out[256] = { 0 };
t.render(head, cells, 2, align, (char[:]){ out, (int)sizeof out });
```

```
+------+-----+
| name | qty |
+------+-----+
| a    |  12 |
| bb   |   3 |
+------+-----+
```

* 列宽按**显示列数**（`std.text.width`：CJK 2 列、组合符 0 列），中英混排能对齐。
* `Table` 字段：`border`（外框与横线，默认 1）、`sep`（列间 `|`，默认 1）、
  `pad`（格子左右空格数，默认 1；只在有边框时生效）。
* `headers` 可为 0（无表头）；`cells` 是 `nrows*ncols` 个切片（行优先）；
  `aligns` 可为 0（全左对齐）或 ncols 个 `TBL_LEFT`/`TBL_RIGHT`/`TBL_CENTER`。
* `table_len` 与 `render` 同一套逻辑，先量再写；放不下返回 -1 且不写半截。

### `natural`：自然排序与人类可读化

```c
import std.text.natural;

natural_cmp(S("file2"), S("file10"));      /* -1：数字段按整数比 */
humanize_bytes(1536, out);                 /* "1.5 KiB" */
humanize_duration(3723000, out);           /* "1h 2m 3s" */
humanize_int(-1234567, out);               /* "-1,234,567" */
```

* `natural_cmp` 把连续数字当成整数比较（前导 0 不改变大小），数字段相等就继续
  比剩余部分；`natural_cmp_ci` 是 ASCII 大小写不敏感版。
* 字节数用 1024 进制、单位 `B/KiB/MiB/GiB/TiB`，非 B 带一位小数（四舍五入）；
  `parse_bytes` 反向解析（`1.5 KiB`、`2MiB`、`512`、`1k`，大小写不敏感）。
* 时长收毫秒，输出 `1h 2m 3s` / `850ms` / `0ms` / `-1s`；`parse_duration` 收
  `1h30m`、`500ms`、`2s`、`1h 2m 3s`，**裸数字按秒**。
* 所有格式化函数都写调用方缓冲、放不下返回 -1 且不写半截。

### `proc`：子进程

```c
import std.os.proc;

char *argv[3] = { (char *)"sh", (char *)"-c", (char *)"exit 7" };
ProcStatus st = { 0 };
if (proc_run(3, argv, &st) && st.exited)
    printf("%d\n", st.exit_code);         /* 7 */
```

* `proc_run`/`proc_run_sh` 返回 1 表示子进程被完整 wait 到（不管退出码多少）；
  fork/wait 失败返回 0。退出状态在 `ProcStatus`：`exited`+`exit_code` 或
  `signaled`+`signal`。
* 命令找不到时子进程 `_exit(127)`，所以看到的是 `exited` 且 `exit_code == 127`。
* `proc_spawn` + `proc_wait` 是「不等待」的拆开版；`proc_which` 在 `PATH` 里找
  可执行文件（名字带 `/` 就直接检查），找到把路径写调用方缓冲。
* 不做重定向/管道/超时/Windows；`proc_run_sh` 的命令串上限 4KB（栈缓冲，不分配）。

### `sha1`：SHA-1 与 HMAC-SHA1

```c
import std.encoding.sha1;

Sha1 s = sha1_new();
s.update("abc", 3);
u8 d[20] = { 0 };
s.final(d);                          /* a9993e36... */
char hex[41] = { 0 };
sha1_hex("abc", 3, (char[:]){ hex, (int)sizeof hex });
```

* 流式接口 `sha1_new`/`init`/`update`/`final`（`final` 之后要重用就 `init`）；
  一次性 `sha1`/`sha1_hex`；HMAC 的 `hmac_sha1`/`hmac_sha1_hex`（长 key 先摘要）；
  `sha1_eq` 是常数时间比较（20 字节）。
* SHA-1 在密码学上已经不安全（碰撞可构造），这里是为了**协议互操作**：
  WebSocket 握手、git 对象名、HTTP Digest 等。要抗碰撞用 `std.encoding.sha256`。
* 零分配、不链 libc 加密库；hex 是小写 40 字符。

### `ws`：WebSocket 帧与握手

```c
import std.net.ws;

char accept[28] = { 0 };
ws_accept(S("dGhlIHNhbXBsZSBub25jZQ=="), (char[:]){ accept, (int)sizeof accept });
/* "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" */

char frame[64] = { 0 };
int n = ws_encode(WS_TEXT, 1, "Hello", 5, 0x37fa213du,
                  (char[:]){ frame, (int)sizeof frame });
WsFrame f = { 0 };
char payload[64] = { 0 };
int m = ws_decode(frame, n, &f, (char[:]){ payload, (int)sizeof payload });
```

* 握手：`ws_accept` = `base64(SHA1(key + GUID))`，依赖 sha1 与 base64。
* 帧：`ws_encode`（FIN/opcode、7/16/64 位长度、`mask` 非 0 时掩码）/
  `ws_parse`（只解析头：1 完整、0 还不够、-1 坏帧）/`ws_decode`（整帧并去掩码）。
* `mask` 是 u32，编码按大端写 4 字节掩码键、解码按同样顺序还原；掩码键要随机
  （可以用 `std.core.rand`）。
* 不做分片重组：FIN=0 的帧也按单帧解出来，`fin` 原样给出，分片由调用方自己拼。

### `dns`：DNS 报文

```c
import std.net.dns;

char q[128] = { 0 };
int n = dns_build_query("example.com", DNS_A, 0x1234,
                        (char[:]){ q, (int)sizeof q });

DnsHeader h = { 0 };
dns_header(resp, rn, &h);
char name[128] = { 0 };
DnsRR rr = { 0 };
int next = 0;
dns_rr(resp, rn, off, &rr, (char[:]){ name, (int)sizeof name }, &next);
u32 ip = 0;
dns_a(resp, rn, &rr, &ip);
```

* 解析：`dns_header` 拆 12 字节头；`dns_question`/`dns_rr` 按偏移读一条记录，
  名字支持**压缩指针**（只允许向前指、最多 64 跳防环），解码成点分字符串；
  `*next` 是下一条的偏移，顺着 ancount 遍历即可。
* 记录取值：`dns_a`（4 字节）、`dns_aaaa`（16 字节）、`dns_cname`（CNAME/NS/PTR
  的目标名字）。
* 构建：`dns_build_query` 生成 RD=1、一个问题、class IN 的标准查询。
* 不做 EDNS0、DoT、DNS over TCP 的两字节长度前缀、名字里的转义。

### `tcp`：TCP 套接字

```c
import std.net.tcp;

Tcp srv = tcp_listen("127.0.0.1", 0, 4);      /* 0 = 内核挑端口 */
int port = srv.port();
Tcp cli = tcp_connect("127.0.0.1", port, 1000);
Tcp peer = srv.accept_client();
peer.write_all("hi", 2);
char buf[8] = { 0 };
cli.read_all(buf, 2);
cli.close_socket();
```

* 工厂 `tcp_listen`/`tcp_connect`/`accept_client` 返回 `Tcp`，失败时 `fd = -1`，
  用 `ok()` 判断；其它方法对无效 fd 返回 -1/0，不会崩。
* `tcp_connect` 的 `timeout_ms >= 0` 用非阻塞 connect + `poll` 实现超时；
  `< 0` 是普通阻塞 connect。
* `read_bytes` 返回 0 表示对端关闭（EOF）、-1 表示错误/超时；`write_bytes` 可能
  只发一部分，要发完整用 `write_all`；`read_all` 读满 n 字节。
* `set_timeout`（SO_RCVTIMEO/SO_SNDTIMEO）、`set_nodelay`、`shutdown_write`（半关闭）、
  `close_socket`（重复调用安全）。
* 名字避开 libc 的 `send`/`recv`/`close`/`accept`（同名会与系统头冲突）。
* 不做 TLS；DNS 报文用 `std.net.dns`，WebSocket 分帧用 `std.net.ws`。

### `graph`：邻接表图算法

```c
import std.container.graph;

int head[5] = { 0 }, next[8] = { 0 }, to[8] = { 0 }, w[8] = { 0 };
Graph g = { 0 };
graph_init(&g, 5, head, next, to, w, 8);
g.add_edge(0, 1, 4);

int dist[5] = { 0 }, prev[5] = { 0 }, heap[5] = { 0 }, pos[5] = { 0 };
g.dijkstra(0, dist, heap, pos, prev);
```

* 表示是**前向星**：每个顶点一条边的链表（`head[u]` → `next[e]`），`add_edge`
  是 O(1)，遍历邻居顺着链表走。所有数组都由调用方给。
* `bfs`：无权最短路（每条边算 1），不可达是 `GRAPH_INF`；`dfs`：迭代前序
  （显式栈，避免深图递归爆栈）。
* `toposort`：Kahn 算法，有环返回 0；`components`：并查集算弱连通分量。
* `dijkstra`：非负权最短路 + `prev` 回溯链（负权返回 -1）；堆和 `pos` 是
  调用方给的 n 个 int 工作区。
* 队列/栈/工作区放不下时返回 -1。

### `lru`：LRU 缓存

```c
import std.container.lru;

u64 keys[4]; int vals[4], prev[4], next[4], hnext[4], ht[8];
Lru l = { 0 };
lru_init(&l, 4, 8, keys, vals, prev, next, hnext, ht);
l.put(42, 7);
int v = 0;
l.get(42, &v);          /* 命中，顺手挪到最近使用 */
```

* 哈希表（链式）+ 双向链表：`get`/`put`/`remove` 都是 O(1)；`put` 满了淘汰
  最旧的（`evicts` 加一）。
* `peek` 只看不动顺序、也不计命中；`get` 未命中 `misses` 加一。
* `lru_init` 要求 `cap >= 1`、`htsize` 是 2 的幂且 `htsize >= 2*cap`。
* 统计字段 `hits`/`misses`/`evicts` 直接读；键是 u64、值是 int。

### `trie`：字节前缀树

```c
import std.container.trie;

TrieNode pool[64] = { 0 };
Trie t = { 0 };
trie_init(&t, pool, 64);
t.put("git", 3, 1);
t.put("git add", 7, 2);
t.has_prefix("git ", 4);        /* 1 */
```

* 节点是「边上的字节 + 子节点链（first/next 兄弟）」，键可以是任意字节序列
  （含 `\0`，长度显式传），所以也能当二进制前缀索引用。
* `put`：新键 1、覆盖 0、节点池满 -1（不写坏已有结构）；`remove` 只清词尾标记，
  不回收共享节点；`has_prefix` 判「有没有以它开头的键」。
* `size` 是不同键数、`node_count` 是已用节点数。

### `region`：区间集合

```c
import std.container.region;

i64 lo[8] = { 0 }, hi[8] = { 0 };
Region r = { 0 };
region_init(&r, lo, hi, 8);
r.add(0, 10);
r.add(10, 20);                  /* 相邻，合并成 [0, 20) */
r.contains(19);                 /* 1；contains(20) 是 0 */
```

* 按 `lo` 升序保存**互不重叠**的半开区间；`add` 会合并重叠与相邻的段，失败
  （放不下/`hi <= lo`）不改动已有内容。
* `contains` 二分查找；`overlaps` 只看真正相交（相邻不算）。
* `find_gap(from, len)` 找第一个 `[g, g+len)` 完全落在空隙里且 `g >= from` 的
  位置（带 `from + len` 溢出保护）。
* 坐标是 i64、允许负数；`total` 是所有段长度之和。

### `atomic`：原子操作与自旋锁

```c
import std.core.atomic;

Atomic hits = { 0 };
hits.inc();
i64 n = hits.load();
i64 old = hits.exchange(0);
i64 want = 0;
hits.cas(&want, 1);              /* 等于 want 才换 */

SpinLock gate = { 0 };
gate.lock();
defer gate.unlock();
```

* `Atomic`（i64）与 `Atomic32`（int）方法相同：`load`/`load_relaxed`、`store`/`store_release`、
  `add`/`sub`（返回**新值**）、`fetch_add`/`fetch_sub`（返回**旧值**）、`exchange`（旧值）、
  `cas(expected*, desired)`（相等才换，1/0，失败时把当前值回写到 `*expected`）、
  `and_with`/`or_with`/`xor_with`、`inc`/`dec`。
* 默认内存序是 seq_cst；`fence()`/`fence_acquire()`/`fence_release()` 是显式屏障
  （保守实现成全屏障，tcc 还没有 `__atomic_thread_fence`，库用一个 seq_cst 的 RMW 表达）。
* 字段 `v` 是普通整数，只通过方法读写（`{ 0 }` 清零）；直接赋值不参与原子序。
* `SpinLock` 是 TAS 自旋锁：只适合很短、不会阻塞的临界区；长临界区用
  `std.os.sync` 的 `Mutex`（会让出 CPU）。
* 走编译器内建，不依赖 pthread；32 位目标上的 64 位原子可能落到 libatomic，
  这类目标用 `Atomic32`。

### `sync`：互斥锁、条件变量与信号量

```c
import std.os.sync;

Mutex m = { 0 };
m.lock();
defer m.unlock();

Cond cv = { 0 };
m.lock();
while (!ready)                   /* 被唤醒不等于条件成立 */
    cv.wait(&m);
m.unlock();
```

* `Mutex`：`init`/`destroy`、`lock`/`try_lock`/`unlock`。`{ 0 }` 在 Linux 上就是
  `PTHREAD_MUTEX_INITIALIZER`，`init()` 是显式（可移植）写法。
* `Cond`：`wait(&m)`（进来时 `m` 必须已加锁，返回时重新持有）、`wait_ms(&m, ms)`
  （1 等到 / 0 超时 / -1 出错）、`signal`/`broadcast`。
* `RWLock`：`rdlock`/`try_rdlock`/`wrlock`/`try_wrlock`/`unlock`（读锁写锁都用 `unlock`）。
* `Once`：`init()` + `call(fn)`：只有第一个线程跑 `fn`，其余等它跑完；
  `pthread_once` 不能重置，`init` 只能在 `call` 之前用一次。
* `Semaphore`：`init(v)`、`wait`/`try_wait`/`wait_ms`、`post`、`value`。
* `Barrier`：`init(n)` + `wait()`：返回 1 的那个线程是「串行的那个」，其余 0。
* 会失败的操作返回 1/0；老系统链接要加 `-lpthread`，无 libc 的 freestanding
  目标不能用这个模块。

### `thread`：线程身份与线程池

```c
import std.os.thread;

printf("cpu=%d\n", cpu_count());
thread_set_name("worker");

ThreadJob jobs[16] = { 0 };
ThreadPool pool = { 0 };
pool.start(4, jobs, 16);         /* 4 个 worker、队列容量 16 */
pool.submit(&work, &data);       /* 队列满了会等 */
pool.wait();                     /* 等队列清空、worker 全闲 */
pool.stop();
```

* `thread_self()` 是当前线程的 id（`pthread_t` 转 u64，只用于比较/日志）、
  `thread_equal(a, b)`、`cpu_count()`（取不到给 1）、`thread_yield()`、
  `thread_set_name(name)`（Linux 上最多 15 字节，只对当前线程生效）。
* `ThreadPool`：`start(workers, jobs, cap)`（`workers` 上限 `POOL_MAX`=32，任务队列
  由调用方给）、`submit`（满时阻塞，背压）/`try_submit`（满返回 0）、
  `wait()`（只保证「现在闲」，之后还能继续投）、`stop()`（不再接任务并 join
  全部 worker，重复调用安全）、`pending`/`running`/`done`/`workers`/`is_started`。
* 任务函数是 `void (*fn)(void *)`，`arg` 原样传给它；worker 是 `pthread_create`
  起的裸线程，**不走** `spawn` 的回收链，所以 `stop()` 必须自己 join。

### `chan`：有界通道

```c
import std.container.chan;

char buf[16 * sizeof(int)] = { 0 };
Chan ch = { 0 };
chan_init(&ch, buf, 16, sizeof(int));

ch.send(&v);                     /* 满了就等 */
ch.recv(&out);                   /* 空了就等 */
ch.close_chan();                 /* 收完剩下的之后 recv 返回 0 */
```

* 元素是**字节块**（`esize` 指定一个元素多少字节），`send`/`recv` 各拿一个指针，
  拷进去的是值；`int`、指针、结构体都能过通道。
* `send` 满则阻塞、`recv` 空则阻塞；`try_send`/`try_recv` 不阻塞；`send_ms`/
  `recv_ms` 限时（1 成功 / 0 超时 / -1 已关）。
* `close_chan()` 幂等：关闭后 sender 立刻拿到 0（`send_ms` 是 -1），receiver 把
  缓冲里剩下的取完之后 `recv` 返回 0（`recv_ms` 是 -1）。
* 状态查询 `count`/`capacity`/`is_empty`/`is_full`/`is_closed`，累计统计
  `sent_count`/`recv_count`。
* 正文依赖 `std.os.sync`（Mutex + 两个 Cond），编程序时那份 `.c6` 也要在命令行上。

### `tty`：终端检测、窗口大小与原始模式

```c
import std.os.tty;

if (is_tty(0)) {
    int rows = 0, cols = 0;
    size(0, &rows, &cols);           /* TIOCGWINSZ */
}

TtyMode mode = { 0 };
mode.raw(0);                         /* 关掉行缓冲/回显/信号键 */
defer mode.restore();
```

* `is_tty(fd)`（`isatty`）；`size(fd, &rows, &cols)`/`width`/`height`（取不到给 0，
  失败不动输出参数）；`set_size(fd, rows, cols)` 用 `TIOCSWINSZ`（伪终端/测试）。
* `TtyMode`：`raw(fd)` 保存整个 `termios` 再 `cfmakeraw` + `tcsetattr`，返回 1/0；
  `restore()` 恢复（重复恢复返回 0）；`is_active()`。对非终端 `raw` 失败且不改状态。
* 进程被信号打断时终端不会自动恢复：`raw` 之后请 `defer restore()`；装了信号
  处理的话在 `errdefer` 里也恢复一次。
* 只做本地终端；伪终端分配（`posix_openpt` 等）直接调 libc。

### `signal`：处理函数、屏蔽与发送

```c
import std.os.signal;

install(SIGINT, &on_ctrl_c);         /* SA_RESTART */
ignore(SIGPIPE);
block(SIGUSR1);
unblock(SIGUSR1);
send_self(SIGUSR1);                  /* raise */
```

* `install(sig, fn)`（`sigaction` + `SA_RESTART`：慢系统调用自动重来）、`ignore`、
  `reset`（恢复默认动作——**之后再收到就按系统默认处理**）。
* `block`/`unblock`/`is_blocked`/`is_pending` 改/查**当前线程**的屏蔽字：屏蔽期间
  发的信号挂起，解除时补投。
* `send_self(sig)` 是 `raise`、`send_to(pid, sig)` 是 `kill`（`pid>0` 单个、`0`
  同进程组、`-1` 所有有权限的）。
* `signal_name(sig)`/`signal_number("SIGTERM")` 名字↔编号，带不带 `SIG` 都认，
  未知给 0。
* 处理函数里只做异步信号安全的事：置 `volatile` 标志，不 `printf`、不分配、不加锁。

### `pipe`：匿名管道

```c
import std.os.pipe;

Pipe p = { 0 };
p.init();                            /* init_nonblock() 非阻塞 */
p.write_bytes("hello", 5);
p.close_write();                     /* 读端取完之后看到 EOF */
char buf[32] = { 0 };
int n = p.read_bytes(buf, sizeof(buf));
p.close_all();
```

* `read_bytes`：`>0` 字节数、`0` EOF、`-1` 错误（非阻塞下紧跟 `would_block()`
  判断是不是 EAGAIN）；`read_exact` 读满 `len` 或到 EOF。
* `write_bytes` 返回实际写进去的字节数（管道满/非阻塞时可能小于 `len`），`-1`
  一个都没写进去；管道缓冲（Linux 64 KiB）满了写端会阻塞。
* `close_read`/`close_write`/`close_all`，重复关返回 0；**写端不关，read 永远
  等不到 EOF**。`read_fd`/`write_fd`/`is_open` 查状态。
* 管道没有消息边界；要边界用 `std.container.chan` 或自己加长度前缀。

### `poll`：同时等多个 fd

```c
import std.os.poll;

if (wait_readable(fd, 1000))         /* 1 就绪 / 0 超时 / -1 出错 */
    ;

PollSet set = { 0 };
set.add(fd_a, EVENT_READ);
set.add(fd_b, EVENT_READ | EVENT_HUP);
if (set.wait(500) > 0) {
    int i = 0;
    for (i = 0; i < set.count(); i++)
        if (set.is_ready(i)) { ... }
}
```

* `PollSet` 里是 `POLL_MAX`（32）个 `struct pollfd`，不分配；`add` 同一个 fd 第二次
  是改事件（返回原槽位），满了返回 -1；`modify`/`remove_fd`/`find`/`count`/`fd_at`。
* `wait(timeout_ms)`：`<0` 永远等、`0` 立刻、`>0` 毫秒；返回就绪个数（0 超时、
  -1 出错），被信号打断会重试；`is_ready(i)`/`ready(i)` 看结果，`clear_ready()` 清。
* `EVENT_HUP`/`EVENT_ERROR` 也算就绪：对端关掉时给 `EVENT_HUP`（还有数据会同时给
  `EVENT_READ`），接着 `read` 就是 EOF。
* 单 fd：`wait_readable`/`wait_writable`/`wait_any(fd, events, ms)` 返回 1/0/-1。
* 只等不读写：就绪之后该 `read`/`write`（`std.os.io`、`std.os.pipe`、`std.net.tcp`）。

### `Range`：能被 `foreach` 吃掉

```c
import std.container.range;

foreach (int i = range(0, 10)) { ... }          /* 0..9 */
foreach (int i = range_incl(1, 4)) { ... }      /* 1..4 */
foreach (int i = step_range(0, 10, 3)) { ... }  /* 0,3,6,9 */
foreach (int i = step_range(5, -1, -2)) { ... } /* 5,3,1 */
```

`foreach` 体必须是 `{ }` 块（协议在方法体里展开）。区间是纯值，可以按值
传参、手工 `(&r)->has()` / `(&r)->next()` 推进。

### 集成示例：`examples/wordcount.c6`

```sh
cmake --build build --target std-demo
```

输出：

```
单词最多的行有 5 个单词
单词 12，数字 12，字符 61，最长单词 10
只取前两行：4 / 5 个单词
0..9 里有 5 个偶数
```

它同时用到 `std.core.types`、`std.core.err`、`std.text.str`、`std.container.vec`、`std.container.span`、
`std.text.fmt`、`std.container.range` 和自己写的模块 `wordcount.text`
（`examples/wordcount/text.c6`，说明模块边界怎么划、`-I` 怎么给）。`std.container.vec`
的排序内核来自 `std.container.sort`——`import` 只带声明，所以 `std/container/sort.c6` 的正文也
必须一起编（背后一共 8 个 `std` 模块）。

### 集成示例：`examples/stdtour.c6`

```sh
cmake --build build --target std-tour
```

```
stdtour: 标准库新模块一日游
strbuf  -42 deadbeef             std/container/vec.c6 ...
path    docs + stdlib.md = stdlib [.md]
hash    fnv32=9cccb87e fnv64=b142c6921124ac1e crc32=123456789->cbf43926
bits    0x0101010101010101 parity=0
utf8    14 bytes / 9 runes, first=19990
deque   窗口=[3 4 5 6] 加上 1 2 后 sum=21
stdtour: 73 check(s), 0 failure(s)
```

六个新模块各一节，每节都带自检（失败打 `FAIL`，最后按失败数决定退出码），
所以它既是演示也是集成用例：strbuf 拼串、path 拆装、hash 已知向量、bits
位运算、utf8 的合法/非法输入、deque 滚动窗口。

### 集成示例：`examples/stdkit.c6`

```sh
cmake --build build --target std-kit
```

```
stdkit: 标准库第三批一日游
stdkit: 70 check(s), 0 failure(s)
```

第三批的六个模块各一节：ascii 分类与忽略大小写比较、num 的 `%f`/`%e`/`%g`
和解析往返、codec 的 Base64 已知向量与非法输入、rand 的可重放/区间/shuffle、
fs 的 mkdir_p → 写文件 → stat → 目录遍历 → rename → 清理、set 的增删改查与
迭代器。示例里 `set` 依赖 `std/container/map.c6` 的正文，所以 `STDKIT_SRCS` 把它列在
`std/container/set.c6` 前面。

### 集成示例：`examples/stdbox.c6`

```sh
cmake --build build --target std-box
```

```
stdbox: 标准库第四批一日游
stdbox: 59 check(s), 0 failure(s)
```

第四批的四个模块各一节：env 的 set/get/unset、数值与布尔解析、`argc/argv`；
csv 的引号字段、跨行字段、CRLF、列求和、写引号字段与整行；json 的嵌套取值、
数组下标、`2^53+1` 的原文保真、紧凑/缩进写出、转义往返、语法错报 `PARSE`；
sha256 的空串与 `"abc"` 向量、分片与一次性一致、RFC 4231 的 HMAC、对 JSON 文本
求摘要。`STDBOX_SRCS` 里 `std/data/json.c6` 要带上 `std/core/mem.c6`、`std/text/str.c6`、
`std/text/num.c6` 的正文，`std/encoding/sha256.c6` 要带上 `std/core/bits.c6`（`rotr32` 是跨 TU
调用）。

## 写法约定（照着写就不会踩坑）

### 标准库 API 形态：硬性要求

新增或改造 `std/` 模块时，**能用结构体方法表达的 API 必须写成方法**：

1. 第一个参数是 `T *`（或 `T` 值）、语义上在操作 `T` 的函数，一律按方法注册；
   调用侧只写 `v.m(...)` / `p->m(...)`，不写 `m(&v, ...)` / `m(p, ...)`。
2. 方法名用裸动词，不加 `reader_`/`writer_`/`json_`/`inet_` 之类的接收者前缀；
   同名由接收者 tag 区分（`Reader.close` / `Writer.close`、`BitWriter.align` /
   `BitReader.align`）。
3. 只有下面这些情况保留自由函数：
   - 工厂/构造：`reader_open`、`arena_make`、`csv_reader`、`ini_open`、`bw_open`；
   - 没有接收者的算法/编解码：`path_join`、`b64_encode`、`fnv1a_bytes`、`sort_int`；
   - 一次性便捷入口：`sha256`、`sha256_hex`、`hmac_sha256`；
   - 接收者不是第一个参数，或需要显式多态的：`uuid_v7_at(ms, r)`。
4. `foreach` 迭代器的 `has`/`next` 是语言协议，必须保留字面名，不受第 2 条影响。
5. 新增/修改的 `test` 块、`examples/std*.c6` 和 `docs/stdlib.md` 示例必须用方法
   语法；评审时把 `m(&v, ...)`、带接收者前缀的方法名、文档里的函数式调用视为
   不合格。

* **普通结构体的方法就是「第一个参数是结构体指针」的文件作用域函数**：
  `int count(Str *self)`；泛型结构体才能在 `struct` 体内写方法体
  （`struct Split { int has() { ... } }` 会被拒：`a function cannot be defined
  inside a struct`）。
* **普通结构体的方法名直接用动词，不加接收者前缀**（`read_line`、`flush`、
  `write`、`alloc`、`below`、`update`、`next`、`format`）。体内写不了方法体，
  方法写成体外函数；`std` 的每个文件都是 module，裸名弱别名带模块前缀，不会
  进全局命名空间，同一模块里不同结构体的同名方法也按 `<Tag>_<name>` 区分
  （`Reader.close` 与 `Writer.close` 可以共存）。调用侧统一写
  `pr->read_line(...)` / `v.write(...)`；工厂和一次性函数仍是自由函数
  （`reader_open`、`rand_seed`、`bw_open`）。
* **跨模块同名函数会真撞车（踩过一次）**：方法（首参是结构体指针）编成
  `<Tag>_<name>` 的弱符号，两个模块都叫 `close` 也没事；但**首参不是结构体指针
  的自由函数是普通全局符号**——两个模块都导出 `parse(buf, len, &msg)` 时，
  链接器只留先到的那一个，调用处顶多给一句 `incompatible pointer type` 警告，
  跑起来就是错的。所以要么把首参改成结构体指针（也就是做成方法，推荐），要么
  名字带模块前缀（`b64_encode`、`ip4_str`）。
* **例外：`foreach` 的迭代器协议只认字面上的 `has()` / `next()`**
  （`tcc/tccgen.c` 的 `c6_iter_proto_of` 用 `tok_alloc_const("has"/"next")`
  找方法），所以 `Split`/`Lines`/`Fields`/`Range`/`StepRange`/`CFile` 之外的
  迭代器不能把这两个方法改名；名字必须是字面上的 `has`/`next`，否则
  `foreach` 会报「no 'has'/'next' iterator」。同名的 `has`/`next` 分属不同
  tag 时弱别名只保留一个，但方法调用（`it->has()`）按接收者解析，不受影响。
* 值容器调方法写 `v.m()`（或 `(&v)->m()`）；`@T` 托管的变量直接 `v->m()`。
* 泛型体内方法的隐式接收者叫 **`self`**（不是 `this`）。
* 方法名不能和字段同名（`int len;` + `int len()` → `field not found`）。
* `S()` 这类宏**不随 `import` 传递**：谁的代码里用，谁自己定义一次。
* `S("...")` 不能直接当初始化表达式，写成 `Str s = { S("hi") };`。
* 在 `T!error` 函数里转发错误用 `try f(...)`；`catch e { return e.id; }`
  会把 `e.id` 当成**成功**的返回值（`return` 只填值，不填错误槽）。
* `catch` 体必须以 `return`/`return err()`/`goto` 结束；想在普通函数里取出错误码，
  就 `catch e { id = e.id; goto done; }`。
* `foreach` 体必须是 `{ }`；`has()`/`next()` 必须带函数体。
* 泛型实参不要用块作用域里的 `struct` tag，把类型放到文件作用域。
* **切片的字段按设计是只读的**：切片是 `struct { T *const data; const size_t
  len; }`，`char[:] p; p.len -= 1;` 会得到一条 `assignment of read-only
  location` 警告——而且**照样会改**（tcc 对 `const` 只警告），所以别依赖它。
  要改视图就按视图重建：`(char[:]){ p.data, n }`（`std/os/path.c6` 的
  `strip_trailing`）。
* `catch` 体里不能只写普通语句（必须 `return`/`err()`/`goto` 收尾），所以
  「失败了记一笔再继续跑」这种写法要包一层：`static int put_int(StrBuf *b,
  int v) { b->write_int(v) catch e { return -1; }; return 0; }`，调用方
  `check(put_int(b, -42) == 0, "...")`（见 `examples/stdtour.c6`）。
* 在 `T!error` 函数里转发错误用 `try f(...)`；要拿它的**返回值**参与判断就写
  `(try f(...))`：`if ((try s->add(7)) != 0)`。`catch` 只交出错误，拿不到成功值。
* 在**导入方**的文件作用域写 `static int f(Set@int *s) { return s->has(7); }`
  会得到 `assignment makes integer from pointer` 警告——跨 TU 用实例类型时方法
  的返回类型没被正确解析（能跑，但别依赖）。把这段逻辑放回定义模块，或在导入方
  用局部 `@Set@int` 变量直接调方法（`examples/stdkit.c6` 的 `tour_set` 这么绕）。
* `#include` 要写在 `module` 前面；`main` 不能出现在模块里。

## 已知限制（编译器层面，标准库已绕开）

用标准库时可能碰到的、来自编译器而不是库本身的限制：

| 限制 | 现状 / 绕法 |
| --- | --- |
| 模板体内方法不能返回**多参数泛型实例**或**元组**（`Entry@(K,V) next()`、`(K,V) next()` → `declaration expected`） | 返回单参数类型或标量，多出来的东西走 `cur` 字段（`Map` 的迭代器就是这么做的），或者干脆不提供工厂方法 |
| 泛型**值形参**的模板写 `struct Buf@(int N)`、实例写 `Buf@(8)`（`Buf@(int, 8)` 会被当成两个实参） | 记住「声明带类型和名字，实例只给值」 |
| **普通**（非泛型）结构体不能在 `struct` 体内写方法体（`a function cannot be defined inside a struct`） | 方法写成「第一个参数是结构体指针」的文件作用域函数，调用写 `v.m()`（或 `(&v)->m()`） |
| 文件作用域里写「参数/返回类型带实例类型」的辅助函数，会让**导入这个模块的每个 TU** 都提前实例化该类型 | 别这么写；需要时把逻辑放进 `test` 块或用标量参数（`std/text/fmt.c6` 的测试用 `goto` 取错误码）。在导入方写 `static int f(Set@int *s)` 再调 `s->has()` 还会得到 pointer/integer 警告（返回值类型没解析对），见上面「写法约定」 |
| ~~往 `Buf@(N)` 里加若干形状相同的方法会挂~~（曾经的 `skip(')')` → `end_macro()` 死循环） | **已消失**：同形状方法（`char tmp[16]` + 进/移位 + `(char)` 强转）加到五个也编得过、跑得通，`std/text/fmt` 的 `write_u64`/`write_hex`/`write_bin`/`write_bool`/`write_ptr` 就是照这个形状补的（`tccpp.c` 的宏重放改写之后不再复现） |
| ~~把 `Buf@(N)` 的 `write_hex` 形参从 `u32` 加宽到 `u64` 会**挂住编译器**~~（当时 `-c` 无输出直到超时，退出码 124） | **现在复现不出来**：当前 `std/text/fmt.c6` 的 body、旧版 body、带 `(char)` 强转的写法都在 1 秒内编过，`-test` 也是 10 个块全过。`write_hex(u32)`/`write_hex64(u64)` 双入口保留只是为了不动 API |

这些限制在 `docs/reference/grammar.md`（约束表 C1xx）和 `docs/design/plan.md` 里有对应的
条目；标准库的写法就是它们当前的「推荐用法」。

### 集成示例：`examples/stdmore.c6`

```sh
cmake --build build --target std-more
```

```
stdmore: 标准库第七批（bitset / glob / base32 / http）
stdmore: 28 check(s), 0 failure(s)
```

四个模块各一节：bitset 的置位/计数/按位遍历/末字掩码、glob 的 `*`/`?` 与路径
模式、base32 的 RFC 向量与非法输入、http 的请求/响应/头字段/body。它和
`stdtest` 一样，把「模块正文要单独列在命令行上」这件事钉在回归脚本的用例里。

### 集成示例：`examples/stdnext.c6`

```sh
cmake --build build --target std-next
```

```
stdnext: 标准库第八批（base58 / varint / semver / cookie）
stdnext: 23 check(s), 0 failure(s)
```

四节分别是 base58 的已知向量/前导零、varint 的 300/负数往返、semver 的经典优先级
序列、cookie 的属性与 Max-Age。和 `stdmore` 一样，回归脚本里显式列出模块正文。

### 集成示例：`examples/stdnode.c6`

```sh
cmake --build build --target std-node
```

```
stdnode: 标准库第九批（list / ring / utf16 / ansi）
stdnode: 17 check(s), 0 failure(s)
```

四节分别是侵入式链表的 push/迭代/remove、环形队列的回绕、UTF-16 代理对与非法
代理、ANSI SGR/256 色/光标移动。回归脚本里照旧显式列出四个模块正文。

### 集成示例：`examples/stdform.c6`

```sh
cmake --build build --target std-form
```

```
stdform: 标准库第十批（props / multipart / punycode / width）
stdform: 26 check(s), 0 failure(s)
```

四节讲同一条链路：props 读 `.env` 配置（三种分隔符、`export`、续行、`\u` 解码、
空键报错）→ multipart 收表单（文本字段与文件字段、头字段名大小写不敏感）→
punycode 把 `münchen.de`/`中文.cn` 转成 A-label 再转回来 → width 按列宽裁剪、
补齐、做宽字符列对齐。回归脚本里照旧显式列出四个模块正文，外加
`std/text/utf8.c6`（width/punycode 用它的 `utf8_decode`；`Str` 类型只靠 `import`
带来的声明，不需要 str 的正文）。

### 集成示例：`examples/stdembed.c6`

```sh
cmake --build build --target std-embed
```

```
stdembed: 标准库第十一批（crc / fixed / pool / frame）
stdembed: 30 check(s), 0 failure(s)
```

四节串成一条遥测链路：fixed 把采样值变成 Q16.16/Q15（乘除、开方、sin、饱和）→
crc 算 Modbus 请求的 CRC-16、1-Wire ROM 的 CRC-8、CRC-32C 与 Fletcher/LRC/NMEA
异或 → pool 用固定块收样本（结构体直接放进块、释放后按 LIFO 复用）→ frame 把
负载编码成 COBS 帧和 SLIP 帧再解回来（含「输出缓冲不够时一个字节都不写」与
「负载里未转义的 END 要报错」）。回归脚本里显式列出四个模块正文，它们都只
依赖 `std/core/types.c6`。

### 集成示例：`examples/stdtext.c6`

```sh
cmake --build build --target std-text
```

```
stdtext: 标准库第十二批（regex / diff / fuzzy / wrap）
stdtext: 35 check(s), 0 failure(s)
```

四节：regex 用 `^(\\S+) (ERROR|WARN|INFO): (.*)$` 把四条日志拆成时间/级别/消息并
数 ERROR，再用 `\\d+` 的 `find_all` 扫 `a1 bb22 ccc333` 的三段数字，最后钉住
「少右括号」的编译错误位置；fuzzy 对 7 条子命令做「instal → install」的建议、
kitten/sitting 的编辑距离、换位距离、千分比与子序列打分（`updt` 最像 `update`）；
wrap 把中英混排的帮助文本折成 34 列（首行缩进 2、续行 6），逐行验宽度 ≤ 34，
再用 `text_center` 居中标题；diff 给两份 4 行配置的 `@@ -1,4 +1,4 @@`（ctx=1），
并验「放不下返回 -1」。回归脚本里显式列出八个模块正文（regex/fuzzy 依赖
`std/text/utf8.c6`，wrap 再依赖 `std/text/width.c6`，diff 依赖 `std/core/mem.c6`）。

### 集成示例：`examples/stdnum.c6`

```sh
cmake --build build --target std-num
```

```
stdnum: 标准库第十三批（bignum / decimal / rational / complex）
stdnum: 21 check(s), 0 failure(s)
```

四节：「大整数」算 30!（33 位）与 2^100，用 `divmod` 验 `30! / 29! == 30`，再做
`deadbeef` 的十六进制解析/输出与 1024 位溢出；「十进制」算 `19.99 * 3` 的小计、
6.5% 税额按分四舍五入、合计，并钉住 `0.1 + 0.2 == 0.3` 与 `1/3` 的 9 位结果；
「有理数」累加调和级数 `H_10 = 7381/2520`（再转 f64 复核），并比较交叉相乘会溢出的
两个大分数；「复数」算 `(3+4i)(1-2i) = 11-2i`、`|3+4i| = 5`、`(3+4i)^2`、共轭乘积
与除零的 IEEE 行为。回归脚本里显式列出六个模块正文（complex 依赖 `std/core/math.c6`）。

### 集成示例：`examples/stdpack.c6`

```sh
cmake --build build --target std-pack
```

```
stdpack: 标准库第十四批（lz4 / rle / base85 / hexdump）
lz4: 1024 -> 34 字节（3%）
rle: 256 字节采样 -> 差分 256 -> RLE 6 字节
---- hexdump(width=8, base=0x1000) ----
00001000  68 65 78 64 75 6d 70 20  |hexdump |
00001008  72 6f 63 6b 73 21 68 65  |rocks!he|
00001010  78 64 75 6d              |xdum    |
stdpack: 24 check(s), 0 failure(s)
```

四节：「压缩」把 1024 字节的重复遥测帧压到 34 字节再解回来（并验偏移 0 的坏块被
拒绝）；「游程」对 256 个缓变采样先差分再 RLE（6 字节），再解回原采样（并验截断
的字面量被拒绝）；「文本编码」钉住 Ascii85 的 `hello → BOu!rDZ` 与 Z85 的标准向量
`HelloWorld`，再做 37 字节任意二进制的往返；「十六进制」按 8 字节一行、偏移从
0x1000 起排版并反向解析，另验纯 hex 输入与大写/无 ASCII 列。回归脚本里显式列出
六个模块正文（四个模块都只依赖 `std/core/types.c6`）。

### 集成示例：`examples/stdconf.c6`

```sh
cmake --build build --target std-conf
```

```
stdconf: 标准库第十五批（toml / xml / query / template）
toml: 6 条，title=demo host=localhost port=8080
xml: 1 个开始 item、1 个自闭合、2 段文本
query: q=hello world
query: 构建 = q=hello+world&page=3
template: [demo] localhost:8080 (debug=off)
stdconf: 19 check(s), 0 failure(s)
```

四节：「配置」读一段带注释、表、数组、布尔与整数的 TOML，用 `decode`/`toml_int`/
`toml_bool`/`toml_array_at` 取出 title/host/port/ports/debug；「文档」扫一段带属性、
自闭合元素与实体的 XML，用 `attr` 取 id、用 `xml_unescape` 把 `&amp;` 解回来；
「查询串」从 `q=hello+world&page=2&tag=%E4%B8%AD` 里取解码后的值，再把两个参数重新
构建成 `q=hello+world&page=3`；「模板」把前面拿到的值填进
`[{{title}}] {{host}}:{{port}} (debug={{debug}})`，并验严格/宽松两种缺变量行为。
回归脚本里显式列出九个模块正文（toml 依赖 str+num+err，其余只依赖 str）。

### 集成示例：`examples/stdcli.c6`

```sh
cmake --build build --target std-cli
```

```
stdcli: 标准库第十六批（args / table / natural / proc）
args: 1 个开关、2 个选项、3 个位置参数（port=8080）
natural: file1 < file2 < file10 < file20
natural: 1536 字节 = 1.5 KiB
natural: 3723000ms = 1h 2m 3s
table:
+--------+---------+
| file   |    size |
+--------+---------+
| file1  | 1.5 KiB |
| file2  | 1.0 MiB |
| file10 |   512 B |
+--------+---------+
proc: sh -c exit 5 -> exited=1 code=5
proc: which sh = /usr/bin/sh
stdcli: 17 check(s), 0 failure(s)
```

四节：「参数」用规格表解析 `-v --port 8080 --name=demo a.txt b.txt -- -x`（并验
未知选项报错）；「自然」用 `natural_cmp` 给 file1/file2/file10/file20 排序，再把
1536 字节、3723000ms、1234567 格式化成人类可读；「表格」把文件名与大小排成对齐的
两列表（右对齐），并验长度与内容；「子进程」跑 `sh -c "exit 5"` 看退出码、验
`kill -TERM $$` 的信号终止，最后在 PATH 里找 `sh`。回归脚本里显式列出九个模块
正文（args 依赖 str、table 依赖 width+utf8，natural 与 proc 只依赖 types）。

### 集成示例：`examples/stdwire.c6`

```sh
cmake --build build --target std-wire
```

```
stdwire: 标准库第十七批（sha1 / ws / dns / tcp）
sha1: sha1(abc) = a9993e364706816aba3e25717850c26c9cd0d89d
ws: accept = s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
ws: 帧 11 字节，解出 "Hello"
dns: example.com A 93.184.216.34 ttl=300
tcp: 监听端口 35579
tcp: 往返 4 字节
stdwire: 19 check(s), 0 failure(s)
```

四节：「摘要」钉住 `abc` 的 SHA-1 与 RFC 2202 的 HMAC 向量；「握手/分帧」用
RFC 6455 的 `Sec-WebSocket-Accept` 向量，再编码一帧带掩码的文本并解回来；
「DNS」构建 example.com 的 A 查询，再解一段带压缩指针的响应（地址、TTL）；
「TCP」在 127.0.0.1:0 上监听、连接、接受、双向收发，并验超时返回 -1、对端关闭
返回 0。回归脚本里显式列出八个模块正文（ws 依赖 sha1+base64+err，其余只依赖
types）。

### 集成示例：`examples/stdalgo.c6`

```sh
cmake --build build --target std-algo
```

```
stdalgo: 标准库第十八批（graph / lru / trie / region）
graph: 拓扑序 0 2 1 3 4
graph: 到 1/2/3 的最短距离 = 3/1/4（经 2,1）
lru: size=3 hits=4 misses=2 evicts=1
trie: 5 个命令、18 个节点；"git " 前缀命中
region: 1 段、共 0x3000 字节，空隙在 0x2000
stdalgo: 26 check(s), 0 failure(s)
```

四节：「图」给一条构建依赖链做拓扑排序（并验每条边都满足顺序），再在带权图上
跑 Dijkstra（距离 3/1/4 与前驱链）；「LRU」容量 3，命中/未命中/淘汰后检查统计；
「前缀树」放 5 条命令，查 `git`/`git commit` 与 `"git "` 前缀，再删 `go` 确认
`gofmt` 还在；「区间」加两段地址、查半开区间的边界、找 0x2000 处的空隙，再把
两段桥接成一段。回归脚本里显式列出六个模块正文（四个模块都只依赖
`std/core/types.c6`）。

### 集成示例：`examples/stdthread.c6`

```sh
cmake --build build --target std-thread
```

```
stdthread: 标准库第十九批（atomic / sync / thread / chan）
atomic: 计数=20000，自旋锁求和=2000
sync: 计数=2000，信号量=1
thread: 4 个 worker 跑完 4 个任务，1..400 的和=80200
chan: 100 个元素全部过通道，和=5050
stdthread: 29 check(s), 0 failure(s)
```

四节：「原子」四个线程各 `inc` 5000 次（必须正好 20000），再用 `SpinLock` 护住
普通变量做 2000 次自增；「同步」两把锁保护计数、条件变量握手（worker 先在锁里
置 ready 并 signal，主线程等到之后置 go 再 signal 让它继续）、读写锁的
「有读者时拿不到写锁」、信号量的 P/V 计数；「线程池」4 个 worker 分四段算
1..400 的和（80200），查完成计数与 `stop` 之后不再接活；「通道」容量 4 的通道
上一个生产者发 1..100、一个消费者求和（5050），关掉通道后消费者退出。
回归脚本里显式列出六个模块正文（chan 依赖 sync，其余各自只依赖 types）。

### 集成示例：`examples/stdterm.c6`

```sh
cmake --build build --target std-term
```

```
stdterm: 标准库第二十批（tty / signal / pipe / poll）
tty: 伪终端 40x120，原始模式写入/读取/恢复都对
signal: SIGUSR1 收到 2 次，屏蔽期间挂起后补投
pipe: 5 字节往返、EOF、非阻塞 EAGAIN 都对
poll: 2 个 fd 里第 2 个先就绪，单 fd 超时正常
stdterm: 45 check(s), 0 failure(s)
```

四节：「终端」`posix_openpt` 开一对伪终端，`set_size(40, 120)` 之后读回、`width`/
`height` 对得上，`raw` 之后从主端写两个字节、从端立刻读到，再 `restore`（环境
没有 `/dev/pts` 时只跳过这一节，管道不是终端那两条照样跑）；「信号」装上
`SIGUSR1` 处理函数收一次、`ignore(SIGUSR2)` 不跑处理函数、屏蔽 `SIGUSR1` 之后
发信号只挂起不投递、`unblock` 补投一次、名字↔编号互转；「管道」写 5 字节读回来、
关写端读到 EOF、非阻塞下 `EAGAIN`；「轮询」两个管道 fd 都没数据时 `wait(0)`
返回 0，往第二个写一个字节之后 `wait(200)` 只有一个就绪、`ready(1)` 带
`EVENT_READ`，单 fd 的 `wait_readable` 超时/就绪都对。回归脚本里显式列出六个
模块正文（tty/signal/pipe/poll 都只依赖 `std/core/types.c6`）。

### 集成示例：`examples/stdclient.c6`

```sh
cmake --build build --target std-client
```

```
stdclient: 标准库第二十一批（udp / uds / resolver / httpc）
udp: 127.0.0.1:38150 收发 4 字节，空报文与超时都对
uds: socketpair 2 字节、EOF=0；路径 build/stdclient.sock 也通了
resolver: example.com -> 93.184.216.34（ttl=60）
httpc: http://127.0.0.1:45043/hello -> 200 OK，chunked body = "hello, world"（12 字节）
stdclient: 36 check(s), 0 failure(s)
```

（端口由内核挑，每次不同。）四节：「UDP」绑一个 socket、连上去发 4 字节、
`recv_from` 连来源地址一起拿回来，再发一条 0 字节报文确认空报文不是错误，最后
把超时压到 80ms 确认没人发时 `recv_bytes` 给 -1；「UDS」`socketpair` 双向收发，
`shutdown_write` 之后对端读到 0（EOF），再在 `build/stdclient.sock` 上走一遍
`uds_listen`/`uds_connect`/`accept_client`；「resolver」先用
`resolver_conf_parse` 解一段 `nameserver` 文本，再 `fork` 一个子进程当本地 DNS
服务器（收到查询就把问题段原样复制、填上 `ancount = 1` 和一条 A 记录
93.184.216.34 发回去），父进程用 `resolver_from_server` 指过去查
`example.com`，`ipv4_format` 打出来再 `waitpid`；「httpc」再 `fork` 一个子进程
当本地 HTTP 服务器（读一个请求、回一段 chunked 响应），父进程用 `fetch` 发
`GET /hello`，检查状态码、`res.chunked`、body 拼接结果、头字段大小写不敏感和
「chunked 响应没有 `Content-Length`」。两个子进程都在 127.0.0.1 上，所以整份
示例离线可跑；回归脚本里显式列出十二个模块正文（udp/uds 只依赖
`std/core/types.c6`，resolver 要 dns/udp/io/str，httpc 要 tcp/url/str）。

### 集成示例：`examples/stdserve.c6`

```sh
cmake --build build --target std-serve
```

```
stdserve: 标准库第二十二批（httpd / router / assets / session）
stdserve: 5 条路由 / 静态文件（含 403）/ 会话 Cookie 都通了
stdserve: 28 check(s), 0 failure(s)
```

四节拼成一个小应用：`Router` 注册 `/`、`/hello/:name`、`/files/*path`、`/login`、
`/me` 五条路由，`Assets` 指向 `build/stdserve-root`，`Store` 是默认 30 分钟的
会话表；`fork` 出来的子进程连跑 7 个请求就退出，父进程用 `std.net.httpc` 依次
发：参数路由（`hello, ada`）、`a.txt`（`Content-Type: text/plain`）、目录
（落到 `index.html`）、`..%2f` 编码越界（403）、`/login`（拿到 `Set-Cookie:
sid=...`）、带 Cookie 的 `/me`（`user=ada`）、不带 Cookie 的 `/me`（401）。
所以这一批的客户端和服务端在同一个示例里互相验证，`cmake --build build --target std-serve` 不联网。
回归脚本里显式列出十九个模块正文（httpd 要 http/tcp，assets 还要
mime/url/fs/io/path/err，session 要 rand/time/cookie，客户端要 httpc）。

### 集成示例：`examples/stdcrypto.c6`

```sh
cmake --build build --target std-crypto
```

```
stdcrypto: 标准库第二十三批（md5 / sha512 / hkdf / pbkdf2）
md5: abc = 900150983cd24fb0d6963f7d28e17f72
sha512: abc = ddaf35a193617abacc417349ae204131...
hkdf: prk = 077709362c2e32df0ddc3f0dc47bba63...
pbkdf2: sha1(salt,4096) = 4b007901b765489abead49d926f721...
token: hmac-sha256 = 7d2f...（校验用常数时间比较）
stdcrypto: 28 check(s), 0 failure(s)
```

四节全是纯计算：md5 用 RFC 1321 的向量和 63/64/65 切分验证流式喂入；sha512
验 SHA-512/SHA-384 的 FIPS 向量与 RFC 4231 的 HMAC-SHA-512；hkdf 走 RFC 5869
case 1 的 extract+expand 并核对 8160 字节上限；pbkdf2 用 RFC 6070 的 4096 次
SHA-1 向量和 SHA-256 的 64 字节向量。最后用 HMAC-SHA-256 拼一个「签名 token」：
签发、用 `sha256_eq` 常数时间校验、改一个字节后拒绝。期望值都来自 RFC，所以
输出与平台无关。回归脚本里显式列出十一个模块正文（md5/sha512 要 bits，
hkdf 要 sha256，pbkdf2 要 sha1+sha256）。

### 集成示例：`examples/stdfsx.c6`

```sh
cmake --build build --target std-fsx
```

```
stdfsx: 标准库第二十四批（walk / temp / lock / mmap）
temp: 临时文件/目录都建在系统临时目录下
mmap: anon 4 KiB 清零、文件映射改字节并 sync 回盘
walk: 2 文件 1 目录 7 字节，max_depth 与删树都对
lock: 跨进程互斥、超时与等待都对
stdfsx: 33 check(s), 0 failure(s)
```

四节：「temp」建临时文件写 6 字节、回读、删掉（第二次给 0），再建一个
`c6-dir-` 临时目录；「mmap」匿名映射 4 KiB 确认全零、填 `a..p` 再读回，
临时文件写 11 字节后做可写映射、改首字母、`sync(MS_SYNC)`、`unmap`，
再从磁盘读回 `Hello world`；「walk」在临时目录里搭 `a.txt` + `sub/b.txt`，
`walk_stat` 数出 2 文件 1 目录 7 字节，`max_depth = 1` 只看直属条目，
最后 `remove_tree` 删干净；「lock」`fork` 一个子进程持排他锁 250ms，父进程
先 `try_acquire` 拿到 0（忙）、`acquire(…, 60)` 超时、`acquire(…, 2000)` 等到
子进程退出后拿到。回归脚本里显式列出十一个模块正文（walk 要 fs/path/str/err，
lock 要 time，temp 只借 Str 类型）。

### 集成示例：`examples/stdcipher.c6`

```sh
cmake --build build --target std-cipher
```

```
stdcipher: 标准库第二十五批（aes / chacha20 / poly1305 / random）
aes: 128/192/256 + CTR(SP 800-38A) 都对
chacha20: RFC 8439 的块与加密向量都对
poly1305: RFC 8439 向量与流式喂入都对
random: 16 字节 / hex / [0,6) 都来自 /dev/urandom
aead: ChaCha20 + Poly1305 的 encrypt-then-MAC 与篡改检测都对
stdcipher: 27 check(s), 0 failure(s)
```

五节：「AES」验 FIPS 197 的 AES-128/192/256 三组分组向量（密钥就是
`00 01 02 ...`）与 SP 800-38A 的 CTR 向量，再做一次 CTR 解密还原；「ChaCha20」
验 RFC 8439 §2.3.2 的块函数和 §2.4.2 的加密向量（那段 "Ladies and
Gentlemen..."），并解密还原；「Poly1305」验 RFC 8439 §2.5.2 的 tag，并用
1 字节一喂验证流式与一次性一致；「random」从 `/dev/urandom` 取 16 字节、hex 与
`[0, 6)`，确认两次不同、0 字节是空操作；最后是组合：随机生成加密 key、MAC key
和 nonce，ChaCha20 加密、Poly1305 对密文打 MAC，收方先验 MAC 再解密，改一个
密文字节之后 MAC 必须变。期望值全部来自 FIPS/NIST/RFC 向量，不联网。

### 集成示例：`examples/stddata.c6`

```sh
cmake --build build --target std-data
```

```
stddata: 标准库第二十六批（bencode / msgpack / cbor / pem）
bencode: d4:name4:demo3:idsli1ei2eee 编解码都对
msgpack: map/str/int 编解码都对
cbor: a1616101 / 3903e7 / 半精度 1.5 都对
pem: PUBLIC KEY 封装/拆封与多块迭代都对
stddata: 15 check(s), 0 failure(s)
```

四节用同一份「带嵌套的小字典」走四种格式：bencode 编出
`d4:name4:demo3:idsli1ei2eee` 并逐个读标记；msgpack 编一个两键的 map
（`name`/`n=-7`）再解回来，另验 `128` 的 `cc80`；cbor 验 `a1616101`、
`-1000` 的 `3903e7` 和半精度 `f93e00` → 1.5；pem 把 48 字节「假 DER」封装成
`PUBLIC KEY` 块再拆封回原字节，最后把两块拼起来确认迭代器能读 2 块。

### 集成示例：`examples/stdcalc.c6`

```sh
cmake --build build --target std-calc
```

```
stdcalc: 标准库第二十七批（geometry / interp / stats / matrix）
stats: 1..5 均值 3、样本方差 2.5，分位数/直方图/相关都对
matrix: 2x2 乘法、3x3 det=1、solve 得到 (1,3)
geometry: 向量/单位化/矩形交并都对
interp: lerp/remap/smoothstep/缓动/Catmull-Rom 都对
stdcalc: 32 check(s), 0 failure(s)
```

四节都是纯计算：stats 用 Welford 流式累加 1..5（均值 3、样本方差 2.5、总体
方差 2），再对 1..9 求中位数 5、25% 分位 3、4 格直方图 `[2,2,2,3]` 和完全正
相关；matrix 算 2x2 乘法（19/22/43/50）、3x3 行列式 1、2x2 方程组
`2x+y=5, x+3y=10` 的解 `(1,3)`；geometry 验 3-4-5 向量、单位化 (0.6,0.8)、
叉积与矩形交并；interp 验 lerp/remap/smoothstep、`ease_in_quad(0.5)=0.25`、
`ease_out_sine(0.5)≈0.7071` 和 Catmull-Rom 中点。

### 集成示例：`examples/stdarch.c6`

```sh
cmake --build build --target std-arch
```

```
stdarch: 标准库第二十八批（deflate / zlib / gzip / tar）
deflate: 600 字节重复文本压到 28 字节，stored 兜底也通
zlib: 600 字节 -> 34 字节（含 6 字节头尾）
gzip: 600 字节 -> 46 字节，mtime 与校验都写进去了
tar: 2 个文件、3072 字节归档，读回来都对
targz: tar(3072) -> gzip(162) -> 解压回 tar，读回 readme.txt
stdarch: 22 check(s), 0 failure(s)
```

五节按依赖顺序：deflate 先把 600 字节重复文本用 fixed Huffman 压到 28 字节、
stored 兜底也往返；zlib 套上 `78 01` 头与 Adler-32；gzip 套上 10 字节头
（mtime=1234567890）与 CRC-32/ISIZE；tar 写两个文件（`a.txt` 9 字节、
`dir/b.txt` 3 字节、mtime=1700000000）再读回来核对名字/大小/内容/时间；
最后把 3072 字节的 tar 用 gzip 压成 162 字节，解压后重新用 tar 读——一次
`.tar.gz` 的完整链路。

### 集成示例：`examples/stdbin.c6`

```sh
cmake --build build --target std-bin
```

```
stdbin: 标准库第二十九批（wav / png / elf / zip）
wav: 48 字节文件，4 帧 @ 8000 Hz
png: 70 字节，IHDR/IDAT/IEND 三块，IDAT 解出 5 字节
elf: 320 字节，machine=62 entry=0x400000，节名表解析正常
zip: 225 字节归档，2 个条目（stored + deflate）全解出
stdbin: 20 check(s), 0 failure(s)
```

四段字节都是按规范生成的**真实文件**（Python 的 `wave`/`zlib`/`struct`/
`zipfile`），示例只负责解析：

- WAV：`fmt ` 给出 PCM/单声道/8000 Hz/8 位/1 字节对齐，`data` 在偏移 44、
  4 字节，`frames()` 得 4；
- PNG：签名 + IHDR（1x1、8 位、RGBA）+ IDAT + IEND，三块 CRC 全对；IDAT 的
  13 字节交给 `zlib_decompress`，解出「滤波字节 0 + RGBA(255,0,0,255)」；
- ELF：ELF64 小端、machine=62、entry=0x400000，三个节里能取到 `.text`
  （PROGBITS、16 字节）与 `.shstrtab`；
- ZIP：EOCD → 中央目录两项（`a.txt` stored 9 字节、`b.txt` deflate 51→22
  字节），`data()` 解出并校验 CRC。

### 集成示例：`examples/stdimg.c6`

```sh
cmake --build build --target std-img
```

```
stdimg: 标准库第三十批（bmp / tga / qoi / pnm）
bmp: 70 字节、24 位、行对齐后 8 字节/行
tga: 31 字节、类型 10、左下原点
qoi: 38 字节解出 2x2，重编码 38 字节后仍一致
pnm: 23 字节 P6，另加一张 16 位灰度
stdimg: 16 check(s), 0 failure(s)
```

四个格式读的是同一张 2x2 图（上排红/绿、下排蓝/白），解出来必须逐字节等于
同一份 RGBA 期望值——这同时钉住了 BMP 的自下而上行序、TGA 的左下原点与
BGR 换序、QOI 的 RGB 操作码、PNM 的头解析。QOI 那一节还把解出的 RGBA 用
`qoi_encode` 编回去（38 字节）再解一遍，验编码器的 RUN/INDEX 路径。

### 集成示例：`examples/stdenc.c6`

```sh
cmake --build build --target std-enc
```

```
== asn1
   INTEGER 7
   OID 2.5.4.3
   UTF8String hi
   UTCTime 2026-01-01 00:00:00
== x509
   subject: C=CN O=SuperC CN=example.test
   serial=1092  v3  key=2048  sig=256 字节
   有效期: 2026-11-12 -> 2036-11-09
== jwt
   header : {"alg":"HS256","typ":"JWT"}
   payload: {"sub":"1234567890","name":"John Doe","iat":1516239022}
== otp
   HOTP(6) 前五个：755224 287082 359152 969429 338314
   TOTP(8) t=1234567890 -> 89005924

24 check(s), 0 failure(s)
```

四节各钉一条线：asn1 用手写 DER 走 `SEQUENCE{INTEGER,OID,UTF8String,UTCTime}`
的每一种解码；x509 解一张 829 字节的自签证书并核对版本/序列号/CN/有效期/
2048 位公钥；jwt 用 HS256 已知令牌验签，再改载荷一个字节、换一把密钥看它被拒；
otp 打 RFC 4226 的前五个计数器码与 RFC 6238 的 `t=1234567890` 八位码，并验
前后一步的时间窗口。

### 集成示例：`examples/stdgfx.c6`

```sh
cmake --build build --target std-gfx
```

```
== lzw
   256 字节压缩成 57 字节，解回来 256 字节
== gif
   3x2，4 个全局色，透明索引 1
== tiff
   4x3，3 样本/像素，压缩 1，1 条带
== ico
   4x3，DIB 位深 32、PNG 负载 102 字节
== png
   4x3 RGBA，颜色类型 6，位深 8

18 check(s), 0 failure(s)
```

LZW 那一节用 256 字节的周期序列把字典撑到码宽增长再解回来；GIF 验画布/全局
调色板/透明索引；TIFF 验 IFD 的样本数与条带数并抽查首尾像素；ICO 用**同一张
图**的两种负载（32 位 DIB 与 PNG）解码后逐字节比对——这同时钉住了 DIB 的自下
而上行序、BGRA 换序、AND 掩码和 PNG 负载的分派；最后把 ICO 里那段 PNG 单独
交给 `png_decode`，验 IHDR 与首像素。

### 集成示例：`examples/stddoc.c6`

```sh
cmake --build build --target std-doc
```

```
== html
   7 个开始标签、6 个结束标签、13 段文本、1 处注释、1 个 DOCTYPE
   实体解码 12 字节：[a < b && c A]
== yaml
   10 个键、2 个序列项、最深 3 层
== vcard
   Grace Hoppe / US Nav / 7 个属性
== ics
   2 个事件，第二个 SUMMARY 长 41 字节

23 check(s), 0 failure(s)
```

HTML 那一节把 `PAGE` 分两遍扫：第一遍数开始/结束/文本/注释/DOCTYPE 并顺手取
`<a>` 的 `href`（`img` 自闭合，所以开始标签比结束多一个），第二遍专门找
`script` 里那段含 `<` 的原文；YAML 那节遍历一份 CI 配置，靠 `depth` 判断
`branches:` 下的第二个序列项，再解开 `image` 与 `CFLAGS` 的引号；vCard 与
iCalendar 各用一次折行（`Grace\r\n  Hopper`、`long\r\n  wrapped summary`），
验摊平后的字节数与内容。

### 集成示例：`examples/stdproto.c6`

```sh
cmake --build build --target std-proto
```

```
== sse
   2 个事件，最后一段 data 拼成 13 字节
== socks5
   问候 3 字节：05 01 00
   CONNECT 域名 23 字节（域名 16 字节）
   应答 10 字节：rep=0 绑定 198.51.100.9:8080
== mqtt
   CONNECT 20 字节、keepalive 30
   PUBLISH 19 字节
== snappy
   108 字节压成 58 字节，解回来 108 字节

21 check(s), 0 failure(s)
```

四个模块都是纯字节层，所以示例不带套接字：SSE 用一段带注释、`retry` 和两条
多行 `data` 的流验「只有出现过 data 才派发」；SOCKS5 造 3 字节问候与 23 字节
域名 CONNECT（`ATYP=3`、域名长度、端口 `0x01BB`），再把一段 10 字节应答解出
绑定地址与 `rep=0`，并用 6 字节前缀验半包返回 0；MQTT 造 CONNECT 与 QoS1
PUBLISH，解出包号/载荷并跑 `home/+` 与 `factory/#` 两条通配；Snappy 把 108 字节
压到 58 字节再解回来，另跑一遍「不给哈希表」的字面量模式。

### 集成示例：`examples/stdexec.c6`

```sh
cmake --build build --target std-exec
```

```
== cpio
   bin/hello：8 字节，数据在 236
== pe
   amd64，1 个节，入口 RVA 0x1000，镜像基址 0x140000000
== macho
   arm64，exec，1 个节，入口偏移 0x1000
== wasm
   导出 start（kind=0 index=0）

15 check(s), 0 failure(s)
```

四个容器都是「在内存里拼出来再解析」，所以示例不依赖任何外部文件：cpio 用
同一个构建器写「目录 + 8 字节文件 + `TRAILER!!!`」；PE 只写一个 `.text` 节并
把 RVA `0x1000` 映回文件偏移 `0x400`（顺便验了 PE32+ 的 64 位 `ImageBase`）；
Mach-O 只写一个 `LC_SEGMENT_64`（一个 `__text` 节）加一条 `LC_MAIN`；wasm 只写
`export` 与 `code` 两个节，解出 `start` 这个名字。

### 集成示例：`examples/stdser.c6`

```sh
cmake --build build --target std-ser
```

四种格式各一节：BSON 现场拼 `{svc:"api", port:8080, tags:["a","b"]}`、UBJSON
现场拼同样形状的文档（含 `#` 计数数组）、plist 解一段 58 字节的 `bplist00`、
Markdown 把一段带标题/列表/代码块的文档渲染成 HTML。

### 集成示例：`examples/stdsys.c6`

```sh
cmake --build build --target std-sys
```

四节：`sysinfo` 打印内核版本、主机名、CPU 数、页大小、运行时长与负载；
`resource` 打印 `RLIMIT_NOFILE`/`RLIMIT_STACK` 与自身的 CPU 时间、峰值 RSS、
缺页与上下文切换；`user` 打印当前用户、家目录、登录壳与主组；`pty` 用伪终端
跑 `sh -c "echo pty-ok; tty"` 并抓输出，再回读窗口大小。

### 集成示例：`examples/stdhash.c6`

```sh
cmake --build build --target std-hash
```

四节各自对已知向量：`SHA3-256("abc")`、`SHAKE128("",32)`、`BLAKE2s-256("abc")`、
`BLAKE2s-128("abc")`、`CRC32C("123456789")`、`XXH32("")` / `XXH64("")`；另外
每节都验一遍「流式喂」与「一次喂完」结果相同。

### 集成示例：`examples/stdlegacy.c6`

```sh
cmake --build build --target std-legacy
```

四节各自现场拼一份数据：PCX 走「头 + RLE 行 + 768 字节 VGA 调色板」；HDR 走
老式平铺扫描线并演示 `hdr_to_rgb` 的夹断；XBM 验证位序（每字节低位在左、跨字节
的第二字节）；XPM 验证透明键、`#RRGGBB` 与 `#RGB` 两种色值和 alpha。

### 集成示例：`examples/stdfont.c6`

```sh
cmake --build build --target std-font
```

四节：BDF 走「头 + 度量 + 位图」并校验首行与中间行；WOFF 造两张表（一张未压缩、
一张压缩）验证 `compLength`/`origLength` 与 tag 查找；SVG 规范化后打印命令序列与
包围盒；TrueType 造 5 张表，用一段 `cmap` format 4 验证 `A`..`Z` 的连续映射和
`hmtx` 的越界回退。这个目标链接要带 `-lm`（`svg` 用了 `pow`/`fabs`）。

### 集成示例：`examples/stddisk.c6`

```sh
cmake --build build --target std-disk
```

四节：MBR 先当纯 MBR 读（一个保护性分区），再叠上 GPT 头与一张表项（名字 `EFI`）；
FAT16 走「BPB + 一条 `README.TXT` 目录项 + 小写查找」；ISO 9660 拼主卷描述符与
根目录两条记录（`.` 与 `HELLO.TXT;1`）；ext2 拼超级块、块组描述符与 2 号 inode
（根目录）。

### 集成示例：`examples/stdtranscode.c6`

```sh
cmake --build build --target std-transcode
```

四节：basE91 用已知向量核字符表（对 ASCII 文本会略微膨胀，1.23 字符/字节是给
二进制用的）；uuencode 校验完整块的 `begin 644 data` / `end` 结构与 45 字节折行；
yEnc 校验转义、`=ybegin` 头部字段与往返；EBCDIC 校验 CP037 的码位（`A`=0xC1、
`0`=0xF0、空格=0x40）与表外字符替换。

### 集成示例：`examples/stdaudio.c6`

```sh
cmake --build build --target std-audio
```

四节：MP3 造「ID3v2 头 + ID3v1 尾 + 一帧」，验证跳过标签后的首帧定位与帧长；
Ogg 造一个 Opus BOS 页，验证页长度与 `pre-skip`；FLAC 造 STREAMINFO 与
VORBIS_COMMENT 两块，验证按位打包的采样率与注释；MIDI 造一条轨，把三个事件顺次
走完并核对与 `MTrk` 长度一致。

### 集成示例：`examples/stdproto2.c6`

```sh
cmake --build build --target std-proto2
```

四节：SMTP 走「多行应答 + 末行应答 + EHLO + DATA 点填充」并验证 CR/LF 注入被拒；
FTP 走「220 + PASV 解析 + RETR + LIST/MLSD 行」；RESP 解批量串与整数、再编一条
`SET k v`；Telnet 造 `IAC WILL ECHO` 与 `IAC IAC`，验证应答方向与去转义。

### 集成示例：`examples/stdstruct.c6`

```sh
cmake --build build --target std-ds
```

四节：树状数组用 2 的幂做数据，核对前缀和、区间和与「首个前缀和 >= target」的
定位；线段树同时建求和与最值两棵，改点后核对区间值；并查集把 0..7 串成一条链，
核对集合数、集合大小与重复合并返回 -1；布隆过滤器加入三个键再验未加入的键基本
查不到（并打印置位比例）。

### 集成示例：`examples/stdwords.c6`

```sh
cmake --build build --target std-words
```

四节：slug 把标题折成 URL（含 UTF-8 去音标）；命名风格把 `HTTPServerConfig` 转成
蛇形、短横、驼峰与帕斯卡；罗马数字把 1..3999 全跑一遍往返；发音编码对比
`Robert`/`Rupert` 与 `Smith`/`Smyth`。

### 集成示例：`examples/stdnumeric.c6`

```sh
cmake --build build --target std-math2
```

四节：矢量算长度/点积/叉积/投影/夹角；多项式算 `p(2)`、`p'(2)`、乘法与求根；
FFT 用 16 点单频余弦验证「第 2 与第 14 频点幅度 = n/2」并做正逆往返还原；样条用
等距四点采样验证单调与端点。这个目标链接要带 `-lm`。

### 集成示例：`examples/stdtime.c6`

```sh
cmake --build build --target std-time
```

四节：日历算「2024-02-29 是第几天/星期几/第几周」并反解 epoch 起点；ISO 8601 解析
`Z` 与 `+08:00` 两种写法核对同一时刻、再格式化回去；时长把 `1h30m` 转成毫秒再转回
字符串；cron 验证工作时段表达式与「每天 03:30」的下次运行时间。

### 集成示例：`examples/stdpacket.c6`

```sh
cmake --build build --target std-packet
```

四节：NTP 拼一个服务器应答、算参考时间戳与「服务器快 5 秒」的偏移估计；syslog 解析
5424 与 3164 各一条并构造 5424；STUN 造一条带 XOR-MAPPED-ADDRESS 的成功应答再解回
`192.0.2.1:32853`；TFTP 把 RRQ/DATA/ACK/ERROR 各来回一遍。

### 集成示例：`examples/stddb.c6`

```sh
cmake --build build --target std-db
```

四节：日志先用 `LOG_INFO` 档位验证 DEBUG 被过滤、环形覆盖后 dump 从最旧的可用记录
开始；SQLite 造「文件头 + 叶子表页 + 一个单元」并解出 rowid 与 payload；PostgreSQL
构造并拆 `Q` 报文与启动包、按名取 `user`/`database`；MySQL 拆 `COM_QUERY` 并解析
一个最小 HandshakeV10。

### 集成示例：`examples/stdhash2.c6`

```sh
cmake --build build --target std-hash2
```

四节：FNV 打一遍一次性与流式（确认分片结果一致）；Adler-32 校验已知向量并用
`adler32_combine` 与整体值对照；MurmurHash3 验 32 位向量与 128 位的两个 64 位半
（含跨块的 20 字节用例）；SipHash 用官方向量（空串、15 字节）并演示定时安全比较。

### 集成示例：`examples/stdordered.c6`

```sh
cmake --build build --target std-ordered
```

四节：Treap 插 10 个键后查排名、第 k 小与删除后的第 k 小；堆用 8 个乱序值取前 3 大、
再用最小堆演示「排序得降序」与 `pushpop` 的 top-k 用法；跳表乱序插 8 个键后按
`skip_first`/`skip_next` 遍历并核对升序；计数器统计 HTTP 方法频次并取最多的键。

### 集成示例：`examples/stdcmp.c6`

```sh
cmake --build build --target std-bwt
```

四节：BWT 用 `banana` 核 `nnbaaa`/主行号 3，再用一段重复子串多的文本验证「变换后
相邻重复变多」并逆变换还原；MTF 核对索引序列与「200 个相同字节 → 199 个 0」；
差分覆盖字节与时间戳两种；Huffman 用重复文本算压缩率并往返，另验单符号特判。

### 集成示例：`examples/stdsubs.c6`

```sh
cmake --build build --target std-subs
```

四节全是**方法调用**：SRT 用 `doc.open/next/count/seek/rewind` 逐条打印并跳到 3 秒；
ASS 用 `doc.title()` 取标题、`doc.seek(3000)` 定位；LRC 用 `doc.tag("ti")` 与
`doc.offset()` 读元信息、`doc.next(&line)` 读歌词；M3U 用 `doc.is_extended()`/`count()`
并生成一条 `#EXTINF` 往返。

### 集成示例：`examples/stdcreds.c6`

```sh
cmake --build build --target std-creds
```

四节都用游标方法：netrc 用 `doc.find` 精确命中再退回 `default`；ssh config 用
`doc.match(host, &blk)` + `blk.get(...)` 取 `user`/`port`，并用 `doc.lookup` 验证
`Host *` 兜底；公钥行打印类型与位数提示；crontab 用 `doc.var("PATH", &v)` 读变量、
`doc.next(&line)` 读定时行（含 `@reboot`）。

### 集成示例：`examples/stdgeo.c6`

```sh
cmake --build build --target std-geo
```

四节：geo 算北京→上海的距离与方位、10 公里目的地、5 公里包围盒并用
`box.contains(p)`/`box.expand(p)` 验证；geohash 打印北京的 `wx4g0b` 并取东邻居；
Maidenhead 把 `(41.714, -72.727)` 编成 `FN31pr` 再解出格子与中心；dms 解析
`39°54'15"N` 并用方法 `d.to_deg()`/`d.from_deg()`/`d.format()` 往返。链接带 `-lm`。

### 集成示例：`examples/stdpkg.c6`

```sh
cmake --build build --target std-pkg
```

四节都用游标方法：ar 现场拼两个成员后 `doc.next(&m)` 逐条打印并用 `doc.find` 按名查；
COFF 造一个 `.text` 节验证 `doc.section(0, &s)`；Java class 造三个常量池项与一个方法，
用 `doc.next(&cp)` 数 Utf8 项、`doc.method(0, &m)` 取方法名与描述符；RPM 造两个 tag
并用 `doc.get(RPMTAG_NAME, &e)` + `doc.value(&e, &v)` 取值。

### 集成示例：`examples/stdcheck.c6`

```sh
cmake --build build --target std-check
```

四节：校验位用 Luhn/ISBN-10(`X`)/ISBN-13/Verhoeff 各验一条合法与非法号，并现场用
`luhn_digit` 拼出一个合法号；CRC 用 `"123456789"` 的五个标准检查值，再用 `c.init`/
`c.update` 分片更新与 `c.reset` 对比；汉明码对 16 个 nibble 做往返、再打错一位看
`b.syndrome()`/`b.fix()` 纠正；经典密码把凯撒/ROT13/Atbash/维吉尼亚/异或/栅栏都跑
一遍往返。

### 集成示例：`examples/stdlinux.c6`

```sh
cmake --build build --target std-linux
```

四节：mounts 逐条打印并用 `unescape` 还原 `/mnt/my\040disk`；fstab 用 `doc.find` 查
`/tmp` 并验证省略的 dump/passno；os-release 用 `doc.find("PRETTY_NAME")` 取发行版名；
unit 文件用 `doc.next` 打印 `[段] 键=值`、再用 `doc.get("Service","ExecStart")` 定位。

### 集成示例：`examples/stdbin2.c6`

```sh
cmake --build build --target std-bin2
```

四节：binio 用 `w.put_u16le`/`w.put_u32be` 写一段再 `r.u16le()`/`r.u64be()` 读回，
并核对字节序；bitio 按 3+4+1 位打包成 `0xAE` 再逐段读回；half 验 `1.0/‑2.0/65504`
的位型、`NaN`/`inf` 识别与 bf16 往返精度；align 演示 up/down/padding/next_pow2。
链接带 `-lm`。

### 集成示例：`examples/stdclean.c6`

```sh
cmake --build build --target std-clean
```

四节都用方法：`o.apply` 把 `"  hello\t\tworld\r\n  "` 洗成 `hello world`、再用
`is_clean` 判定干净串；`t.expand`/`t.unexpand` 把行首 4 个空格与 `\t` 互转；
`q.quote` 把 `it's a test` 引用成 `'it'\''s a test'` 再 `q.unquote` 还原；
`o.spell`/`o.decode` 把 `c6` 拼成 `Charlie Six` 再解回 `C6`。

### 集成示例：`examples/stdcolor.c6`

```sh
cmake --build build --target std-color
```

四节都用方法：`c.hex`/`c.hsl` 打印 `#3366CC` 的表示与 HSL、`c.lerp` 与白色各半得到
`#99B3E6`、`c.contrast` 给 7.8；调色板用 `doc.next` 打印三个颜色、`doc.find("Blue")`
按名查找；命名颜色用 `lookup`/`name_of`/`nearest` 把 `#FE0102` 归到 `red`；单位换算用
`convert` 与 `c.init`/`c.to` 处理方法验证公里↔米、摄氏↔华氏、MiB↔KiB。

### 集成示例：`examples/stdcontainers.c6`

```sh
cmake --build build --target std-cont
```

四节都用方法：栈拿来判括号是否配平（`{(})` 要能发现、`((` 要报缺右括号）；队列放
1..4 后出两个、再进 10/11 验证回绕顺序；槽位分配器演示分配/释放/复用与
`alloc_contig`；多重集合统计 `42×5 / 7×2 / 99×1` 并用 `b.max` 找出出现最多的键。

### 集成示例：`examples/stdstats2.c6`

```sh
cmake --build build --target std-stats
```

四节都用方法：直方图把 20 个样本分进 5 箱并打印箱宽与箱中心均值、用 `h.mode` 找众数
箱；`m.push` 演示窗口滑动（10,20,30 → 20.0，滑入 50 后 35.0）与 `m.ema_push`；
`a.summarize` 一次给出均值/标准差/最值、`a.corr(&b)` 验完全相关；`q.compute` 给
p25/p50/p75/IQR。链接带 `-lm`。

### 集成示例：`examples/stdsearch.c6`

```sh
cmake --build build --target std-search
```

四节都用方法：KMP 在「the quick brown fox…」里找 `the`（首次 0、两次）并用单字母
模式计数；BMH 找 `needle` 并打印坏字符表步长；后缀数组对 `banana` 打印
`5 3 1 0 4 2`、用 `x.search("ana")` 得最早出现 1、`x.lcp` 打印相邻 LCP；wordplay 验
经典回文句、`cbbd` 的最长回文与 `listen`/`silent` 的异位词判定。

### 集成示例：`examples/stdlegacy2.c6`

```sh
cmake --build build --target std-audio2
```

四节：AIFF 现场拼 `COMM`/`SSND` 两个块，验证 80 位扩展浮点的采样率（8000 Hz）、
声道/帧数与采样数据位置，再用 `doc.next` 遍历块；AU 验证 `pcm16` 编码、每样本字节数
与数据偏移；VOC 用率字节 166 得到 11111 Hz 并遍历块；IRCAM 用单精度浮点位解出
32768 Hz 并检查 `info` 块缺失时的数据偏移。

### 集成示例：`examples/stdnet2.c6`

```sh
cmake --build build --target std-proto3
```

四节都用方法：IRC 解析 `:nick!user@host PRIVMSG #chan :Hello there` 并取 nick、认出
`433` 数字命令、构造 `PRIVMSG`/`PING`；Gopher 用 `doc.next` 打印菜单（类型+名字+端口）
并 `doc.find` 按名字查找；WHOIS 用 `doc.get("domain name")` 大小写不敏感地取值；
ident 构造 `USERID` 应答再解回来，并验证 `ERROR` 应答长度。

### 集成示例：`examples/stdmarkup.c6`

```sh
cmake --build build --target std-markup
```

四节都用游标方法：reST 打印每条的 `rst_kind_name` 与层级、`doc.heading_level('=')` 查
层级表；Org 打印 `todo_name` 与标题、`org_link` 取链接；LaTeX 用 `command_name` 打
章节层级并验证 `tex_escape("50% & 3_2")`；POD 用 `pod_kind_name` 遍历到 `=cut`，再用
`pod_strip` 去掉 `B<>` 格式码。

### 集成示例：`examples/stdtextan.c6`

```sh
cmake --build build --target std-textan
```

四节都用方法：`WordDoc` 切出 9 个词并打印前几个、`word_count`/`average_len` 做统计；
`SentDoc` 切出 3 句并给出首句范围；`Ngram` 抽 `banana` 的四元三元组、`unique`/`freq`
给不同数与 `ana` 的频次；`ReadStats.analyze` 对简单句与堆长词的句子算 Flesch 与年级，
对比「谁更难读」。

### 集成示例：`examples/stdcfg.c6`

```sh
cmake --build build --target std-cfg2
```

四节都用方法：`DotEnv` 读 `PORT`/`HOST`/`DEBUG`（引号与尾部注释都处理掉）；`HostsDoc`
用 `doc.lookup("web.alias")` 走别名表；`ResolvDoc` 统计两个 `nameserver` 并用
`first_nameserver` 取第一个地址；`KnownDoc` 用 `doc.match` 命中 IP 与大小写不同的域名，
说明哈希条目会被跳过。

### 集成示例：`examples/stdmatch.c6`

```sh
cmake --build build --target std-match
```

四节都用方法：`Aho` 用四个 DNA 模式扫描 `ushers` 并打印 `[id]@位置`；`Rk` 找 `needle`
的位置与次数、验证可重叠计数；`IntervalSet` 插入三段后合并成两段、打印总长度、点包含
与挖洞；`Aligner` 对 `GATTACA`/`GCATGCU` 给出分数 0 的对齐（`G-ATTACA`/`GCA-TGCU`）。

### 集成示例：`examples/stdasync.c6`

```sh
cmake --build build --target std-async
```

四节都用方法：`Future` 先挂 `then` 再 `resolve(7)`，重复 resolve 无效，并用
`all`/`any` 组合两个 Future；`TimerHeap` 插三个定时器后按截止时间升序触发；
`Sched.spawn` 两个 `step` 任务、`step_all`/`run` 轮转到全部完成；`Reactor` 注册
管道读事件与 100ms 定时器，`run_once(900, 0)` 无事发生、`run_once(1100, 0)` 触发
定时器、写入数据后被派发读事件。

### 集成示例：`examples/stdasync2.c6`

```sh
cmake --build build --target std-async2
```

四节都用方法：`Executor` 同时挂任务、定时器与管道读事件，打印每个 `tick` 处理的事件数；
`Asio` 先写 `alpha\nbe`（交付 1 行、留半个行）、再写 `ta\ngamma\n` 凑齐 `beta` 并交付
`gamma`；`Retry` 连失败 5 次打印 100/200/400/800/1000ms 的退避曲线；`AwaitGroup`
三个任务收尾后把 Future 结算成 3，再用 `fail(-4)` 演示失败码。

### 集成示例：`examples/stdmath3.c6`

```sh
cmake --build build --target std-math3
```

四节都用方法：`Solve` 用二分（42 次）、牛顿（6 次）与割线分别求 √2 并打印残差；
`Ode` 对 `y'=y` 走 100 步 RK4（误差 2.2e-10）再对比 Euler（1.3e-2）；`Optimize` 用
黄金分割、三分法与网格细化找 `0.75` 处的极小；`Fit` 先拟合带噪直线（打印 rss/r2）
再拟合抛物线并 `value_at(3)`。

### 集成示例：`examples/stdlinalg.c6`

```sh
cmake --build build --target std-linalg
```

四节都用方法：`Lu` 对 3×3 矩阵分解后打印 `det = 4`、解出 `(1,1,1)`、验 `A·A⁻¹`；
`Eigen` 先 `jacobi` 拿到特征值 1 与 3（2 次扫掠）再另建实例用 `power` 得到 3；
`Tridiag` 解 8 阶 Poisson 方程（`det = 9`、解全 1）；`Sparse` 从稠密矩阵建 CSR，
打印行非零数/行和、`A·[1,2,3] = [7,6,19]`，最后转置并检查行偏移。

### 集成示例：`examples/stdsearch2.c6`

```sh
cmake --build build --target std-search2
```

四节都用方法：`InvIndex` 建 3 篇文档的索引（4 个词槽、7 个倒排项）后查 `fast` 与
`fast AND car`；`Bm25` 用三篇文档算出平均长度 120，对比同样 `tf=3` 时短文档得分
（1.7263）高于长文档（1.3921）；`Keyword` 对一句话取 Top-3（`fox ×2` 居首）；
`Stem` 打印 running/caresses/quickly/happiness/cats 的词干。

### 集成示例：`examples/stdgraph2.c6`

```sh
cmake --build build --target std-graph2
```

四节都用方法：`Mst` 对 5 个点 6 条边跑 Kruskal（总权 11，打印选中的四条边）再用
`prim` 交叉验证；`Flow` 复现 CLRS 的 6 顶点网络（最大流 23、源点两条边 12/11、
反向残余 12）并验证 `reset_flow` 后可重算；`Scc` 对「一个三元环 + 自环 + 孤立点」
给出 3 个分量；`Match` 给出 3 对完美匹配，再用「三个左点只连一个右点」验证最大基数
只有 1。

### 集成示例：`examples/stdasync3.c6`

```sh
cmake --build build --target std-async3
```

四节都用方法：`Co` 手写状态机（sleep 30ms → 等 Future → 让出一次 → 结束，打印拿到的
1234 与恢复次数）；`AW_*` 宏把同一件事写成五行线性代码（`sum = 1 + 9 + 100`）；
`Scope` 起三个子协程、打印 `completed=3`、再用 `fail(-5)` 演示「一个失败全体收尾」；
`Limiter` 用 2 个额度 + 2 个排队演示额度转交。

### 集成示例：`examples/stdgeo2.c6`

```sh
cmake --build build --target std-geo2
```

四节都用方法：`Hull` 从 6 个点里算出 4 个顶点的凸包（面积/周长都是 16，打印第 3 个
顶点）；`Poly` 用凹的 L 形算面积 12、判非凸、求形心与逐条边；`Seg` 求对角线交点
（2,2）、共线重叠段中点（3,0）与垂足参数；`Closest` 分治与暴力两种算法给出同一对
（0 与 2，距离 √2）。

### 集成示例：`examples/stdasync4.c6`

```sh
cmake --build build --target std-async4
```

四节都是「建任务 → 驱动 → 看结果」：`aio_write_all` 写两行、`aio_read_line` 逐行读回
（`alpha` / `beta`）；`achan_send`/`achan_recv` 传一条 `ping`（累计 1 帧 8 字节）；
`apump_fd` 把 14 字节流搬过一对 pipe；`Rt.wait` 驱动一个读任务并查到 `state` 变 -1，
再用 `co` + `Rt.run()` 跑一个顶层任务。

### 语言级 async 的三条硬约束（写库时踩过）

1. `async` 函数**不能是方法**：`async int f(Str *s)` 直接报
   `'async' functions cannot be methods`。所以 async 函数的句柄参数写成 `void *`，
   非 async 的辅助函数才用方法（`ch.init()`、`rt.wait(t)`）。
2. `await` 只能出现在 `async` 函数体里，操作数只能是 async 调用或 `c6_io(fd, ev)`；
   想在普通函数里发起任务就用 `task t = f(…)` 拿句柄，再交给 `__c6_co_wait`/`Rt.wait`。
3. `c6_io` 只保证「fd 可读/可写」，不排队：同一个 fd 上只该有一个读任务、一个写任务。
   行读要区分「空行」和「EOF」时用 `aio_read_line_x(…, &eof)`。

### 集成示例：`examples/stdmesh.c6`

```sh
cmake --build build --target std-mesh
```

四节都走「载入 → 游标 → 计数/包围盒」：OBJ 里数出 4 顶点 4 面、法向 1 个、包围盒
`[0,1]³`；STL 先按 ASCII 解一个三角形（面积 0.5），再手搓一段二进制 STL 验证小端
浮点读出来的顶点是 (2,0,0) 与 (0,2,0)；PLY 的四边形面报出 4 个顶点、前三个 0/1/2；
MTL 先遍历两块材质，再 `find("red")` 取 `Kd`/`Ns`/`map_Kd`，`find("steel")` 取 `Ni`。

### 集成示例：`examples/stdhttps.c6`

```sh
cmake --build build --target std-https
```

四节：`Tls13.handshake()` 派生出的握手 client key 前四字节与参考值一致；同步 `Https`
先跑明文往返（`200 hello, https!`）再用 `tlskdf` 的密钥走一遍 TLS 记录层；
异步 `Httpsa` 用 `task` 句柄驱动一次、再用两个 `co` 顶层任务同时挂两路（`a=one b=two`）；
最后 `abench` 打三行实测指标（本机 x86-64，TCC 后端）：

```
async 任务创建+驱动+回收: 3000 ops / 521 us -> 5754115 ops/s (173 ns/op)
async 一次挂起+恢复（await c6_io）: 500 ops / 1293 us -> 386592 ops/s (2586 ns/op)
co 顶层任务批跑（__c6_co_run）: 500 ops / 1048 us -> 477048 ops/s (2096 ns/op)
```

读法：**建/跑/销毁一个任务 ≈ 173 ns**（纯用户态，无 syscall）；**一次真正的挂起+恢复
≈ 2.6 us**（含 `epoll_wait()` + `read()` 两次系统调用）；`co` 批量时单任务摊销 ≈ 2.1 us，
比逐个 `task` 略省一点（少了每轮的 `__c6_co_wait` 调用与 destroy）。所以这套框架的
会话成本基本等于「一次 `epoll_wait()`」——一线程挂几千路连接时，摊到每路上就是这点开销。

### 集成示例：`examples/stdasync5.c6`

```sh
cmake --build build --target std-async5
```

五节：`APool` 限 2 个在飞（第三个被拒但仍可跑，`active=2 peak=2 denied=1`）、
`AGroup` 把「一个写 + 三个读」攒成一组 `join`（`joined=4 fails=0`）、`Budget`
在 1000 ms 预算内走 20 轮 `await ayield()`、`ACancel` 父子联动取消让 8 步的任务
在安全点直接返回 0（`parent.reason=1 child.steps=8`），最后 `abench` 三行指标：

```
async 任务创建+驱动+回收: 2000 ops / 309 us -> 6471046 ops/s (154 ns/op)
async 一次挂起+恢复（await c6_io）: 300 ops / 760 us -> 394369 ops/s (2535 ns/op)
co 顶层任务批跑（__c6_co_run）: 300 ops / 486 us -> 616687 ops/s (1621 ns/op)
```

框架整体（分层图、三种启动方式、诚实清单）见 [async-framework.md](async-framework.md)；
和 C / C++ / Go / Rust / Uya 的横向对比（同一件事的写法 + 实测数据）见
[async-comparison.md](async-comparison.md)，跑一次就是 `cmake --build build --target bench-async`。

### 集成示例：`examples/stdub.c6`

```sh
cmake --build build --target std-ub                 # 不带参数：分析内置的演示源码
./build/stdub 你的文件.c6    # 带参数：分析真实文件
```

`stdub` 是 pp/lex/parse/ub 四件套的命令行：先 `read_file` 读进内存，`pp_expand`
展开宏与 `#include "..."`（系统头 `<...>` 保持 opaque，搜索目录用 `-I DIR` 给），
`parse_program` 建 AST 并报告「没认出来的构造」，再 `ub_run` 跑检查，最后用
`pp_locate` 把每条发现映射回**原始**文件与行列按下面的形状打印——
**每一条都带具体修法和一整行可直接粘回源码的代码**：

```
demo.c6:11:12: 一定 [UB-DIV0] 除以常量 0
   11 |     return x / 0;
        | 除数是字面量 0：整数除零没有结果，x86 上直接 #DE 崩掉，编译器也可能顺手把它折叠成任意值
   修法 | 换成非 0 的常量（例如 1），或者先判断除数再除
   代码 | x / 1;

stdub: 演示样例共 9 条（一定 8、可能 1）
```

退出码：`0` 干净、`1` 有「一定」级问题、`2` 用法/读文件错误（「可能」级不改变退出码，
适合放进 CI 的 `-Werror` 位置）。检查项、可信度口径、抑制写法（`// c6ub-ignore`
或 `// c6ub-ignore UB-DIV0`）和全部限制见 [ubcheck.md](ubcheck.md)。
### 第八十五批：密钥交换与安全策略（`x25519` / `hsts` / `robots` / `base45`）

四个模块都以「结构体方法」为主入口，状态型的三家还各带一个游标/句柄：

**`std/net/x25519.c6`（Curve25519 密钥交换，RFC 7748）**——16 个 16 位肢的域运算 +
常数时间蒙哥马利阶梯（条件交换用掩码，不用分支）。

```c
Dh alice = { { 0 }, { 0 }, 0 };
alice.init(secret32);                 // clamp + 算公钥
alice.agree(shared, bob.public_key()); // 全零结果（非法公钥）返回 0
alice.is_ready() / alice.private_key() / alice.public_key();
x25519(out, scalar, point) / x25519_base(out, scalar) / clamp(s) / is_zero(b);
```

**`std/net/hsts.c6`（RFC 6797 策略库）**——解析 `Strict-Transport-Security`，按主机名
（含子域、IP 字面量、时钟倒退）判定要不要强制 https：

```c
HstsPolicy p = { 0 };
hsts_parse("max-age=31536000; includeSubDomains", &p);
HstsStore st = { 0 };
st.init();
st.add("example.com", p.max_age, p.subdomains, now);   // max_age=0 表示撤销
st.match("www.example.com", now);                      // 1
st.expired(now) / st.prune(now) / st.remove(h) / st.find(h) / st.count();
HstsDoc d = { 0 }; HstsEntry e = { 0 };
d.open(&st); while (d.next(&e)) { /* e.host / e.max_age / e.subdomains */ }
d.count() / d.reset();
```

**`std/net/robots.c6`（RFC 9309 抓取许可）**——逐行扫描器 + 最长匹配判定（支持 `*`
与结尾 `$`，同长度 Allow 赢，具体 agent 组优先于 `*`）：

```c
Robots rb = { 0 };
rb.init();
rb.load(text, len, "c6bot");
rb.allowed("/admin/x");        // 0
rb.sitemap_count() / rb.sitemap(i) / rb.count() / rb.dropped();
RobotsDoc d = { 0 }; RobotsLine ln = { 0 };
d.open(text, len); while (d.next(&ln)) { /* ln.key / ln.val / ln.lineno */ }
```

**`std/encoding/base45.c6`（RFC 9285）**——45 进制（QR 的 alphanumeric 字符表），
一次性编解码 + 流式编码器 `B45Enc`：

```c
char out[32]; u8 back[32];
b45_encode((const u8 *)"Hello!!", 7, out, sizeof out);   // 11, "%69 VD92EX0"
b45_decode((char[:]){ out, 11 }, back, sizeof back);      // 7
B45Enc e = { 0 };
e.init(buf, cap); e.put(src, n); e.put_byte(c); e.finish(); e.length() / e.ok();
```

两条容易踩的坑写进了测试：**空格是 base45 的第 36 个字符**（不能当分隔符跳过，只有
`\t\n\r\v\f` 才跳）；**`max-age=0` 在 HSTS 里是「撤销」而不是「立刻过期」**。

### 集成示例：`examples/stdsec.c6`

```sh
cmake --build build --target std-sec
```

五节：X25519 双方算公钥/共享密钥一致、全零公钥被拒、clamp 三位检查；HSTS 的头解析
（缺 `max-age` 判失败）、大小写与末尾点规范化、子域命中、过期与 `prune`、游标遍历、
`max-age=0` 撤销；robots 的最长匹配、`$` 锚定、更长的 Allow 反超、sitemap 收集与
游标行号；base45 的四个 RFC 向量、流式与一次性逐字节一致、非法输入与容量；最后把
「响应头 → 策略 → 抓取许可 → 共享密钥 base45 指纹」串成一条流水线（75 条检查）。

### 第八十六批：服务端中间件语义（`ratelimit` / `httpcache` / `quotedprintable` / `strdist`）

四个模块全是「判断型」的库：不碰 IO、不读时钟、时间由调用方传，方便测试和复用。

**`std/net/ratelimit.c6`**——两种限流口径，句柄方法：

```c
Bucket b = { 0 };
b.init(10, 5);                       // 容量 10、每秒补 5
if (!b.take(now_ms))                 // 1 = 放行，0 = 限流
    sleep_ms(b.retry_after(1, now_ms));
b.refill(now_ms) / b.take_n(n, now) / b.avail() / b.capacity() / b.rate() / b.denied();

Window w = { 0 };
w.init(100);                         // 每 1000 ms 最多 100 次（10 个 100 ms 槽）
w.allow(now_ms) / w.count(now_ms) / w.limit() / w.wgranted() / w.wdenied() / w.reset();
```

**`std/net/httpcache.c6`**——RFC 9111 的判断要点 + 定容缓存槽 + 游标：

```c
CacheControl cc = { 0 };
cc_parse("public, max-age=60, must-revalidate", &cc);
cc.lifetime();                       // s-maxage 优先，其次 max-age
cc.storable();                       // no-store/no-cache/private 时为 0

Cache c = { 0 };
c.init();
c.put("/index.html", "\"v1\"", 60 * 1000, 0, now);   // life 与 now 同单位
c.lookup("/index.html", now + 30000);                   // 1 新鲜 / 2 过期回源 / 0 未命中
c.etag_of(key) / c.purge(key) / c.expire(now) / c.count() / c.evictions();
CacheDoc d = { 0 }; CacheSlot sl = { 0 };
d.open(&c); while (d.next(&sl)) { /* sl.key / sl.etag / sl.hits */ }
```

**`std/encoding/quotedprintable.c6`**——RFC 2045 的 QP 编解码，只有一份编码逻辑
（`qp_encode()` 就是流式编码器一次性喂完，`qp_encoded_len()` 是同一状态机只计数）：

```c
qp_encode((const u8 *)"a=b", 3, out, sizeof out);     // 5, "a=3Db"
qp_decode((char[:]){ out, 5 }, back, sizeof back);     // 3
QpEnc e = { 0 };
e.init(buf, cap); e.put(data, len); e.finish(); e.length() / e.ok();
```

**`std/text/strdist.c6`**——距离/相似度全部千分制整数（不引浮点），外加最佳匹配器：

```c
lev("kitten", 6, "sitting", 7);                  // 3
osa("ca", 2, "ac", 2);                           // 1（允许相邻换位）
hamming("karolin", 7, "kathrin", 7);             // 3
lcs("ABCBDAB", 7, "BDCABA", 6);                  // 4
jaro_milli(a, alen, b, blen) / jaro_winkler_milli(...) / similarity_milli(...);
Matcher m = { 0 };
m.init("index.html", 10, 700);                   // 阈值 700/1000
m.consider("index.htm", 9);                      // 打分并记住最佳
m.best_index() / m.best_score() / m.count() / m.reset();
```

### 集成示例：`examples/stdmw.c6`

```sh
cmake --build build --target std-mw
```

五节：令牌桶的突发/补充/重试与滑动窗口的 1 秒滑出；`Cache-Control` 解析、新鲜度
边界、ETag 弱/强比较、缓存槽淘汰与游标；QP 的一次性/流式一致与行尾空白编码；
编辑距离/Jaro-Winkler/最佳匹配器；最后串成一条「限流 → 缓存 → 回源 → 模糊找资源」
的请求路径（8 个请求里 4 个被限流、1 个回源、3 个命中缓存）。

### 第八十七批：发现与配置协议（`coap` / `dhcp` / `ssdp` / `translit`）

三个协议模块都是「4 字节头 / 固定头 + TLV 选项 + 游标」，接口形状刻意统一：
`m.parse(buf, len)` 解析、`d.open(&m, buf, len)` 开游标、`d.next(&o)` 逐条取、
`b.init/start/option/finish` 构造。**parse 也做成了方法**（首参结构体指针），
这样三个模块可以有同名方法而不撞车（见上文「跨模块同名」那条）。

**`std/net/coap.c6`**（RFC 7252）：

```c
CoapMsg m = { 0 };
m.parse(buf, n);                        // 0 = 合法（版本必须是 1、token ≤ 8）
m.code_str(line, sizeof line);           // 端点码点：0.01 / 2.05
CoapDoc d = { 0 }; CoapOpt o = { 0 };
d.open(&m, buf, n);                      // 游标：open / next / count / reset
while (d.next(&o)) { /* o.num / o.len / o.off */ }

CoapBuilder b = { 0 };
b.init(out, sizeof out);
b.start(COAP_CON, COAP_GET, 0x4242);     // 方法：start / token / option / payload / finish
b.token(tok, 2);
b.option(COAP_OPT_URI_PATH, (const unsigned char *)"temp", 4);
```

**`std/net/dhcp.c6`**（RFC 2131 / 2132）：

```c
DhcpMsg m = { 0 };
m.parse(buf, n);                         // 校验 236 头 + magic cookie
m.xid / m.chaddr / m.hlen
DhcpDoc d = { 0 }; DhcpOpt o = { 0 };
d.open(&m, buf, n);
d.find(DHCP_OPT_MSG_TYPE, &o);           // 按编号找，不影响游标进度
ip4_str(buf + o.off, ip, sizeof ip);     // "192.168.7.42"
ip4_parse("10.0.0.1", a4);

DhcpBuilder b = { 0 };
b.init(out, sizeof out);                 // 至少 300 字节
b.header(DHCP_BOOTREQUEST, xid, mac, 6);
b.option(DHCP_OPT_MSG_TYPE, "\x01", 1);
b.finish();                              // 补 END 并填充到 300 字节
```

**`std/net/ssdp.c6`**（UPnP 发现）：

```c
SsdpMsg m = { 0 };
m.parse(buf, n);
m.is_search() / m.is_notify() / m.is_response();
SsdpDoc d = { 0 }; SsdpHdr h = { 0 };
d.open(&m, buf, n);
d.get("ST", &h);                          // 头部名大小写不敏感
name_eq(buf, h.name_off, h.name_len, "HOST");

SsdpBuilder b = { 0 };
b.init(out, sizeof out);
b.start(SSDP_M_SEARCH, "*");              // 自动写 HOST: 239.255.255.250:1900
b.header("MAN", "\"ssdp:discover\"");
b.finish();                               // 补空行
```

**`std/text/translit.c6`**——UTF-8 → 近似 ASCII（拉丁去音符、常见符号换 ASCII、
全角转半角、组合符号丢弃），带标志位与流式句柄：

```c
translit("Café Zürich", 13, out, sizeof out, TR_DEFAULT);   // "Cafe Zurich"
translit_len("Café", 5, TR_DEFAULT);                        // 4：先量后写
Translit t = { 0 };
t.init(buf, sizeof buf, TR_FOLD_CASE | TR_REPLACE_UNKNOWN);
t.put(chunk, len);     // 方法：init / put / finish / length / ok / dropped
t.finish();
```

### 集成示例：`examples/stdproto4.c6`

```sh
cmake --build build --target std-proto4
```

五节：CoAP 构造 GET /temp 并解析回来（选项游标 + 码点格式化）；DHCP 构造
DISCOVER/REQUEST、往返解析、`find` 取消息类型与请求 IP、IPv4 格式化；SSDP 构造
M-SEARCH（自动 HOST）、解析 NOTIFY 与设备应答；translit 折叠变音符/全角/大小写
得到 slug；最后串成「SSDP 发现 → 从 LOCATION 抠主机 → CoAP GET → 折叠写日志」
（56 条检查）。

### 第八十八批：网络运维与媒体清单（`netflow` / `wol` / `vtt` / `zone`）

两个二进制协议 + 两个文本格式，接口仍是「`parse`/`next` + 句柄 + 构造器」那一套。

**`std/net/netflow.c6`**（NetFlow v5）：

```c
NetflowHeader h = { 0 };
h.parse(buf, n);                       // 版本 5 + 长度对得上 count
FlowDoc d = { 0 }; Flow f = { 0 };
d.open(&h, buf, n);                    // 游标：open / next / count / reset
while (d.next(&f)) {
    char a[16] = { 0 }, b[16] = { 0 };
    f.src_str(a, sizeof a);            // 方法：src_str / dst_str / next_hop_str
    f.dst_str(b, sizeof b);
    f.octets_per_packet();             // 平均每报文字节
    f.duration_ms();                   // last - first（回绕按 0）
}

NetflowBuilder b = { 0 };
b.init(out, sizeof out);
b.header(1, uptime, unix_secs, seq, engine_id);
b.record(&f);
b.finish();
```

**`std/net/wol.c6`**（Wake-on-LAN）：

```c
WolPacket w = { 0 };
w.init();
w.set_mac(mac6);                        // 方法：set_mac / set_password / build / parse
w.set_password(pw6);                    // 可选 SecureOn 密码
w.build();                              // 102 / 108 字节
w.data() / w.length() / w.mac_of();

mac_str(mac, text, sizeof text);        // "00:1a:2b:3c:4d:5e"
mac_parse(text, back);                  // 也接受 '-' 分隔与大写
```

**`std/data/vtt.c6`**（WebVTT）：

```c
VttDoc d = { 0 }; VttCue c = { 0 };
d.open(text, len);                      // 头部必须是 WEBVTT
while (d.next(&c)) {                    // NOTE/STYLE/REGION 整块跳过
    char a[16] = { 0 }, b[16] = { 0 };
    c.start_str(a, sizeof a);           // 方法：start_str / end_str / duration_ms
    c.end_str(b, sizeof b);
    /* text + c.text_off, c.text_len 是正文（多行原样保留） */
}
parse_ts("01:02.500", 9, &ms);          // 毫秒可省小时
ts_str(62500, buf, sizeof buf);         // "00:01:02.500"
```

**`std/data/zone.c6`**（DNS 区域文件）：

```c
ZoneDoc d = { 0 }; ZoneRec r = { 0 };
d.open(text, len);
while (d.next(&r)) {                    // 1 记录 / 0 读完 / -1 格式错误
    char owner[96] = { 0 }, type[16] = { 0 }, rdata[256] = { 0 };
    r.owner_copy(text, owner, sizeof owner);   // 方法：owner_copy / type_name / rdata_copy
    r.type_name(type, sizeof type);
    r.rdata_copy(text, rdata, sizeof rdata);   // 多行 SOA 拼成一行
    r.inherit_owner;                     // 这一条是否继承了上一条的 owner
}
```

支持 `;` 注释、跨行括号、省略 owner、`$TTL`/`$ORIGIN` 伪记录（也会被 `next()`
交出来，`r.kind` 区分）；`$INCLUDE`/`$GENERATE` 与未知类型保守判非法。

### 集成示例：`examples/stdops.c6`

```sh
cmake --build build --target std-ops
```

五节：NetFlow 两条记录往返与统计；WoL 魔术包（含密码）构建/解析与 MAC 字符串；
WebVTT 两条字幕（带 id / 带 settings，NOTE 跳过）；DNS 区域文件的 `$TTL`、
`$ORIGIN`、跨行 SOA、继承 owner 的 NS、两条 A 记录；最后串成「区域文件找主机 →
发 WoL → 记一条 NetFlow → 出一条 VTT 通知」（62 条检查）。

### 第八十九批：文档与邮件（`plural` / `mbox` / `kdl` / `rtf`）

**`std/text/plural.c6`**——英文单复数与计数短语：

```c
Plural p = { { { { 0 } } }, 0, { { 0 } }, 0 };
p.init();
p.of("city", out, sizeof out);             // "cities"
p.of("child", out, sizeof out);            // "children"（不规则表）
p.of("information", out, sizeof out);      // 原样（不可数表）
p.count_str(3, "file", out, sizeof out);   // "3 files"
p.add_irregular("cactus", "cacti");        // 自定义
p.add_uncountable("feedback");
```

**`std/data/mbox.c6`**——Unix mailbox 分卷 + 头部游标：

```c
MboxDoc d = { 0 }; MboxMsg m = { 0 };
d.open(text, len);                         // 游标：open / next / count / reset
while (d.next(&m)) {                       // 按行首 "From " 切分
    MboxHdrDoc hd = { 0 }; MboxHdr h = { 0 };
    hd.open_headers(&m, text);             // 头部游标：open_headers / next_header / get_header
    hd.get_header("subject", &h);          // 名字大小写不敏感
    hd.header_value("x-long", buf, sizeof buf);   // 续行折叠成一个空格
    /* m.body_off / m.body_len：正文里的 ">From " 不算分隔符 */
}
```

*游标方法故意不叫 `next`/`count`/`reset`*：同名但参数类型不同的两个方法在同一
模块里会绑错（编译器按先定义的那个解析），这里用 `next_header` / `header_count` /
`reset_headers` 区分——这条已经写进模块头注释。

**`std/data/kdl.c6`**——KDL 文档（kdl.dev v1）的节点与参数游标：

```c
KdlDoc d = { 0 }; KdlNode n = { 0 };
d.open(text, len);                         // 深度优先、文档顺序
while (d.next(&n)) {
    n.depth; n.name_off; n.name_len; n.is_string; n.has_children;
    KdlArgDoc ad = { 0 }; KdlArg a = { 0 };
    ad.open_args(&n, text);                // 参数游标：open_args / next_arg / arg_count
    while (ad.next_arg(&a))
        ;                                  // a.is_prop / a.name_* / a.val_* / a.is_string
}
```

**`std/data/rtf.c6`**——RTF 纯文本提取（控制字剥离、转义、`\uN` → UTF-8）：

```c
RtfDoc d = { 0 };
char out[256] = { 0 };
d.open(text, len);                         // 必须以 {\rtf 开头
d.plain_text(out, sizeof out);             // 整篇
// 或流式：while ((n = d.next_text(chunk, sizeof chunk)) > 0) ...
```

忽略整组：`\*` 可忽略目标与 `fonttbl`/`colortbl`/`stylesheet`/`info`/`pict` 等；
`\par`/`\line` → 换行、`\tab` → 制表符、`\'hh` → 原字节。

### 集成示例：`examples/stddocs.c6`

```sh
cmake --build build --target std-docs
```

五节：单复数与计数短语；mbox 两条消息（头部游标、续行折叠、`>From`）；KDL 嵌套
节点与参数/属性游标；RTF 抽取（`fonttbl` 跳过、`\u20320` → 「你」）；最后串成
「KDL 读输出目录 + mbox 取主题 + plural 生成数量 + RTF 抽正文」（48 条检查）。

### 第九十五批：RSA / ECDSA / X.509 / WebPKI（`rsa` / `ecdsa` / `x509` / `webpki`）

四个模块、四层离线验签，全部在 `std/encoding/`，零分配、纯 c6，回到每批 4 个模块的
节奏。底层只做公钥验签与大整数模运算，上层把证书、信任锚与 TLS 1.3 CertificateVerify
串起来；全程不碰私钥，不引入外部证书库或系统 CA 包。

**`std/encoding/rsa.c6`**——RSA 公钥验签（PKCS#1 v1.5 与 RSASSA-PSS，SHA-256/384/512）：

- 工厂/方法：`pk.init(n, e)` 建 `RsaPub`；`verify_pkcs1_v15(hash, msg, sig)` 与
  `verify_pss(hash, salt_len, msg, sig)` 做一次性验签，`*_ws(&work, ...)` 复用调用方给的
  `RsaWork`（workspace 化后单步栈 ≤4096 字节）；`rsa_hash_len(hash)` 给摘要长度
  （SHA-256/384/512 = 32/48/64，未知返回 0）。
- 取值范围与边界：模长 ≤4096 位（`RSA_MAX_BYTES`=512），只验签、不签名、不做私钥运算；
  `RsaHash` 只收 SHA-256/384/512，`Error` 区分参数/范围/填充/摘要/不支持算法。
- 测试块 6 个：同一组 1024 位公钥 + 真实 PKCS#1 v1.5/PSS 签名做正例，篡改消息/填充/
  签名长度/哈希与 workspace 路径逐项拒绝。

**`std/encoding/ecdsa.c6`**——ECDSA 公钥验签（P-256 / P-384）：

- 工厂/方法：`EcdsaPub.init(curve, point)` 收压缩或未压缩点（也支持 `init_xy` 分离坐标）、
  `EcdsaPub.verify(&sig, digest)`；`EcdsaSig.decode_der(curve, der)` 严格解
  `SEQUENCE{INTEGER r, INTEGER s}`，`decode_rs(curve, r, s)` 收原始大端字节；带 `*_ws`
  复用 `EcdsaWork`；`EcdsaCurve` 为 `ECDSA_P256`/`ECDSA_P384`。
- 只验签，不做签名/ECDH/secp256k1；`Error` 区分参数、曲线、点不在曲线上、DER 格式、
  签名范围与摘要不匹配（`MISMATCH`）。
- 测试块 9 个：P-256/P-384 的正例、截断与原始 `r,s` 路径、压缩点、坏点/坏 DER/坏摘要
  拒绝，以及 workspace 单步栈约束。

**`std/encoding/x509.c6`**——X.509 v3 DER 解析与单级验签：

- `X509ParsedCert.parse(der)` 解出一张证书的 version/serial/issuer/subject/有效期/
  `spki`/签名算法与扩展；`valid_at(now_sec)` 用**闭区间**比较 notBefore/notAfter；
  `issuer_matches(&issuer)` 与 `x509_dn_equal(a,b)` 比原始 DER DN 字节；
  `verify_ws(&issuer.spki, &work)`/`verify` 验签名，`verify_issuer(_ws)` 把 DN 匹配与
  验签合成一步。
- 支持 RSA PKCS#1 v1.5/PSS 与 ECDSA，对弱算法/算法不匹配/不支持的扩展/未知关键扩展/
  超限等给对应 `Error`；不做 PEM 解码、多级链构造、CRL/OCSP。
- 与旧 `std/data/x509.c6`（`X509Cert` 字段读取）同名不同路径、不冲突；本批只新增
  `std.encoding.x509`，旧模块与 `quictls` 的既有用法保持不动。
- 测试块 5 个：R1/I1/L1 与 PSS 叶等夹具覆盖解析、单级 RSA/ECDSA 验签、有效期端点、
  弱算法/坏扩展/未知关键扩展与坏输入拒绝。

**`std/encoding/webpki.c6`**——离线 WebPKI 链校验与 TLS 1.3 CertificateVerify：

- `webpki_work_init(&w)` 初始化 `WebpkiWork`；`WebpkiCertList` 传叶/中间证书链与信任锚，
  `webpki_verify_chain(&chain, &anchors, host, now_ms, &w, &fail_level)` 从锚出发校验：
  信任锚、叶有效期（毫秒闭区间）、SAN 主机名/IP、EKU/KU、BasicConstraints 与路径长度、
  NameConstraints、弱签名算法、未知关键扩展、环与深度上限；失败给错误码与
  `fail_level`，`webpki_reason_text(detail)` 给稳定原因串（如 `host`/`not_yet_valid`/
  `cv_spki`）。
- `webpki_verify_cv`/`webpki_verify_cv_der` 验 TLS 1.3 CertificateVerify：
  `CvScheme` 支持 RSA-PSS SHA-256/384/512（0x0804/0x0805/0x0806）与 ECDSA
  P-256/SHA-256（0x0403）、P-384/SHA-384（0x0503）；签名必须匹配叶证书 SPKI 的算法族，
  否则报 `cv_spki`；`webpki_dn_equal` 比 DER DN。
- 规模上限：链 ≤8、锚 ≤256、单证 ≤4096、总输入 ≤16384（`WebpkiConst`）；不做网络访问、
  可信锚库、CRL/OCSP/CT；输入与临时状态全在调用方。
- 测试块 5 个：R1/I1/L1 及 PSS/ECDSA/直接叶锚正例，坏主机名/过期/弱算法/未知关键扩展/
  链环与深度等负例，以及 CertificateVerify 的五种 scheme 与 `_der` 入口。

- 集成示例 `examples/stdwebpki.c6`（`ctest --test-dir build -R '^std-webpki$'`，30 条检查）
  + `tests/regression.sh` 的 `std-webpki` 用例（同时进 `C6_STD_TARGETS` / `C6_TEST_ALL`）
  + `stdtest` 的 `deps` 映射（rsa→sha256/sha512/bits；ecdsa 无额外依赖；x509→asn1/
    str/rsa/ecdsa/sha256/sha512/bits；webpki→asn1/x509/rsa/ecdsa/sha256/sha512/
    punycode/str/utf8/bits）。
- 错误码用模块内 `enum Error`（std 号段自动管理，不写 `errbase.def`）；`std/` 到 **407**
  个模块（encoding 59 / net 70）。

### 第九十六批：从 airouter 归纳的通用原语（`strmap` / `jscan` / `str` / `base64` / `fs` / `jwt` / `redis`）

这一批没有新示例、也不加 `C6_STD_TARGETS` / `C6_TEST_ALL` 用例：两件新增模块（`std/container/strmap.c6`
与 `std/data/jscan.c6`）是下游 airouter 在请求热路径与装载期索引里反复手写的原语，另外五件是在既有
模块上补强（`str` / `base64` / `fs` / `jwt` / `redis`）。全部零分配、不引第三方依赖、纯 c6；新增模块的
`tests/regression.sh` `stdtest` 依赖映射均为 `deps=""`。按既有先例，本批不改 `tcc/tccgen.c` 与
`docs/reference/grammar.md`（新模块错误码走 std 号段自动管理，不写 `errbase.def`）。

**`std/container/strmap.c6`**——只读字符串键索引 `StrMap`（借用调用方 `keys` / `slots`，零分配）：

- API：`strmap_slots_for(nkeys)` 返回 >=2*nkeys 的最小 2 的幂（`nkeys==0` 或超 `STRMAP_MAX_KEYS`
  =1<<23 返回 0）；`m.build(keys, nkeys, slots, cap)`（`int!error`）校验入参后把 `slots` 清零为 -1
  并按 FNV-1a 64 开放寻址 + 线性探测插入；`m.get(key)` 命中返回 keys 下标、未命中/未构建/坏切片
  -1（探测上限 cap 次防坏表死循环）；`count()`/`has(key)`/`key_at(i, &out)`。
- 边界与语义：只记两个指针 + 计数，**不分配、不释放、不复制键字节、不删除、不扩容、不排序**；
  key 按内容（`char[:]` 的字节与长度）比较，空表 `get` 一律 -1；重复 key 整表 `INVAL` 失败并复位
  为未构建状态（不留半张表）；`cap` 必须是 2 的幂且 >= 2*nkeys（负载因子 <= 0.5）；键字节生命周期
  由调用方保证（建表后 `keys` 的 data/len 不能再变）。
- 验证：`./c6c/build/c6c -I . -I std -test std/container/strmap.c6` → 10 test(s), 0 failure(s)。

**`std/data/jscan.c6`**——零分配 JSON 结构快扫（不建 DOM，只给原文 span 与标量）：

- API：`jscan_skip(b, i)` 跳过一个值返回其后下标（坏值/未闭合 -1）；`jscan_valid(b)` 整串为一个
  结构合法值且余料只有空白（1/0）；`jscan_span(b, key, &out)` 顶层 key 的取值区间（1 命中 /
  0 没有或不是对象）；`jscan_decode(raw, out)` 解含引号 raw 的转义（`\"` `\\` `\/` `\b` `\f`
  `\n` `\r` `\t` `\uXXXX` 与代理对，落单代理/坏十六进制 -1，先量后写、放不下不写半截）；
  `jscan_str(b, key, out)` 顶层字符串值解码；`jscan_int(b, key, &out)` 顶层整数或布尔
  （`true/false`→1/0，词法 `[+-]?digits`，前导零按十进制，小数/指数/字符串/对象/缺键回 0，
  **越界钳位到 I64_MIN/I64_MAX 并返回 1，绝不回绕**，如 2^64+1 → I64_MAX）；`jscan_at(arr, idx, &out)`
  取数组第 idx 元素原文 span（`idx<0` 返回元素个数，非数组/截断/尾逗号 -1）。
- 边界与语义：只 import `std.core.types`（不把 `std.text.str` 的 `struct Str` 带进来），对外一律
  `char[:]`；输出是输入 `b` 的视图或写调用方缓冲，不分配/不复制/不拥有；有意不做完整 RFC 8259
  校验（只跟踪括号深度、引号与 `,` 后不能立刻闭合，不校验括号类型配对/缺逗号/嵌套深度，迭代 O(n)
  不递归）；重复键取第一个、key 按原始字节精确比较（不解 `\u`、不做大小写折叠）。与
  `std.data.json` 的分工：json 是 Arena DOM（控制面/配置与整棵文档随机访问），jscan 是热路径只读
  几个顶层键；`std.data.jtape` 介于两者之间——整棵文档的零拷贝 span tape（严格 RFC 8259 校验、
  不复制/解码字符串、线性 `jtape_get`），适合热路径只读结构并按需解码单个字段。
- 验证：`./c6c/build/c6c -I . -I std -test std/data/jscan.c6` → 8 test(s), 0 failure(s)。

**`std/text/str.c6`**——补 `to_i64` 与 `eq_ct`：

- `to_i64(&out)`：十进制有符号 64 位解析（允许两端空白与单个前导 `+`/`-`），覆盖完整
  I64_MIN..I64_MAX；错误码 1/2/3/4 与 `to_int`/`to_u64` 对齐（1 空、2 不是数字、3 越界、4 没有
  数字），`*out` 只在成功时写；负端绝对值上限 9223372036854775808，先判后乘全程 u64 不回绕。
- `eq_ct(char[:] o)`：常数时间逐字节比较（无符号 XOR 累积、不提前返回），长度不等先返回 0
  （长度本身不是秘密）；空串口径与 `cmp`/`eq` 一致，有长度却无字节不解引用直接判不等。
- 验证：`./c6c/build/c6c -I . -I std -test std/text/str.c6` → 29 test(s), 0 failure(s)。

**`std/encoding/base64.c6`**——补严格标准表判据 `b64_strict_valid` / `b64_strict_decoded_len`：

- 与既有宽容解码分开的一层：只认标准表 `A-Za-z0-9+/`、不认 URL-safe `-`/`_` 与任何 ASCII 空白、
  长度必须 `%4==0`、`=` 只允许末尾 0/1/2 个且补齐规则正确、尾字符未用低位必须为 0（canonical，
  `Zg==` 收 `Zh==` 拒）；空输入/长度 <=0/空指针按非法处理（valid 0、decoded_len -1）。
- `b64_strict_decoded_len(s)` 合法返回 >0 字节数且与 `b64_decoded_len(s, 0, 1)` 对平；既有
  `b64_decoded_len`/`b64_decode` 的宽容语义（跳空白、不查 canonical 尾位）不变。
- 验证：`./c6c/build/c6c -I . -I std -test std/encoding/base64.c6` → 17 test(s), 0 failure(s)。

**`std/os/fs.c6`**——补原子写 `fs_write_atomic(char *dir, char *path, char[:] data, u32 mode)`：

- 同目录 `O_EXCL` 临时文件 → 写全（EINTR 重试）→ `fsync(tmp)` → `close` → `rename(tmp, path)`
  → `fsync(dir)` 最佳努力；`fsync(tmp)` 失败**不 rename** 并清临时文件，任何失败路径都清掉临时
  文件、不留半成品；rename 成功后目录 fsync 失败不影响成功结果（只影响崩溃持久性）。
- 错误（`std.core.err`）：空路径/空数据 `INVAL`，`dir`/`path` 达 `PATH_MAX` 或临时名放不下
  `RANGE`，建临时/写/fsync/close/rename 失败 `IO`（消息含 `"fsync"` 便于定位）。
- 验证：`./c6c/build/c6c -I . -I std -test std/os/fs.c6` → 16 test(s), 0 failure(s)。

**`std/data/jwt.c6`**——补 HS256 签发 `jwt_sign_hs256(char[:] payload, char[:] key, char[:] out)`：

- 固定 header `{"alg":"HS256","typ":"JWT"}`，结果 `hdr.payload.sig` 三段 Base64URL（无填充）写进
  `out`，成功返回写入长度并在 `out.data[len]` 补 NUL（要求 `len+1 <= out.len`）；容量不够/空 `out`/
  空指针/负长度/`payload.len > JWT_SIGN_PAYLOAD_MAX`（2048 字节）一律返回 -1 且 `out` 一个字节
  都不改；空 `payload` 可签（但既有 `jwt_verify` 要求每段非空，不接受空载荷段，语义不变）。
- `payload` 是调用方已序列化的 JSON 字节（不做 JSON 校验）；`key` 任意字节、空 key 合法；不分配，
  中间串在栈上拼，故有 2048 字节上限（更大载荷请用流式接口自行组装）；不做 `exp`/`nbf` 校验。
- 验证：`./c6c/build/c6c -I . -I std -test std/data/jwt.c6` → 72 test(s), 0 failure(s)。

**`std/net/redis.c6`**——RESP 长度加固与切片命令编码：

- 加固：`$` 的声明长度与 `*` 的声明个数只接受 -1（null）或 `0..I32_MAX`（2147483647），超过/小于
  -1 一律返回 -1；解析长度/个数与计算 `data_off`/`total` 全程 i64，先确认 v 落在 [-1, I32_MAX]
  再做边界检查，杜绝 `(int)` 截断与加法回绕；`:` 整数仍走 `resp_int`（i64，上限 1e12，乘加前先判
  上界防回绕）。
- 新增 `resp_encode_cmds(char[:] *argv, int argc, char *dst, int cap)`：与 `resp_encode_cmd` 同形
  （数组头 + 每项 bulk），收切片数组、保留切片里的任意字节（含 NUL 与非 NUL 结尾）；先量总长再
  写，容量不够返回 -1 且 `dst` 一个字节都不写；`argv`/`dst` 为空、`argc<=0`、负长度或坏切片返回 -1。
- 验证：`./c6c/build/c6c -I . -I std -test std/net/redis.c6` → 30 test(s), 0 failure(s)。

---

### 第九十七批：JSON 单遍解析与 O(1) 键索引、零拷贝 `jtape`

这一批只动 `std/data/json.c6` 的性能路径并新增 `std/data/jtape.c6`，不改既有接口契约：

- **`std/data/json.c6`**：合并对象收尾时若成员数 ≥ `JSON_IX_MIN`(32) 且 arena 放得下，就在 arena
  里建开放寻址键索引 `JsonIx`（`Json` 末尾新增 `JsonIx *ix`，`sizeof(Json)` 72→80）；`get`
  校验索引仍匹配后 O(1) 查找（仍逐字节确认），重复键仍返回最后一个，无索引/手工节点/索引
  失配回退倒序线性扫。解析改为单遍容器/字符串 + 与 `parse_f64` 逐位一致的数字快路径 +
  SWAR 扫描/转义 + 对象 `kids`/`keys` 合并一次分配；解析失败恢复 arena 并回退旧两遍解析器，
  错误码 / `err_pos` / 消息 / NOMEM 逐字节一致。写出新增单遍版 `write_unchecked` /
  `json_escape_unchecked` / `json_unescape_unchecked`（已知容量足够时用，失败时 `dst` 内容
  未定义；旧 `write` / `json_escape` / `json_unescape` 先量后写、放不下不写半截的契约不变）。
  当前 75 tests（含 4 块大对象索引回归）。
- **`std/data/jtape.c6`**（新模块）：零拷贝 tape JSON 解析（严格 RFC 8259，深度上限 64）：
  `jtape_parse` 在调用方 `Arena` 上铺扁平 `JtNode` tape（`start`/`end` 是原文 span，字符串/
  数字不复制不解码），访问器 `jtape_count`/`jtape_child`/`jtape_member_key`/`jtape_get`/
  `jtape_raw`/`jtape_str`/`jtape_i64`，返回码 `JT_OK`/`JT_ERR_*`；不做 DOM/writer、不按字符串
  分配、不替代 `std.data.json` 的 DOM 接口（三层分工：`json` DOM / `jscan` 顶层快扫 / `jtape`
  整棵文档 span tape）。当前 46 tests。
- 验证：`./c6c/build/c6c -I . -I std -test std/data/jtape.c6` → 46 test(s), 0 failure(s)；
  `./c6c/build/c6c -I . -I std -test std/data/json.c6` → 75 test(s), 0 failure(s)。

---

### 第九十四批：QUIC 与 HTTP/3（`quic` / `aead` / `hpack` / `qpack` / `h3` / `quichp` / `quictls` / `quicrecovery` / `quicstream` / `quicconn` / `h3conn` / `h3c` / `h3d` / `quicd`）

十四个模块、九层，从「一个字节怎么解释」一路铺到「一条 GET 怎么拿到响应」。这一批
破了两个惯例：一是「每批 4 个模块」（QUIC 全栈拆成 4 个就没法互相验证），二是
`docs/stdlib-coverage.md` 里「QUIC 不做」的结论——原因也写在那篇里：这十四个模块
**零第三方依赖、全部纯 c6**，最大的 `quictls` 也只用到 `std/encoding` 的
sha256 / hkdf / aead。

**`std/net/quic.c6`**——报文层（RFC 9000 §16/§17/§19）：

```c
u8 buf[256] = { 0 };
quic_varint_put(buf, sizeof buf, 15293);      // 2 字节变长整数
quic_varint_get(buf, 2, &v);                  // 读回来
quic_varint_size(64);                         // 按值给长度：2
quic_pn_expand(largest, truncated, 2);        // 包号展开（§17.1）

Packet p = { 0 };
p.parse(buf, n, dcid_len);                    // 长/短包头
p.is_long() / p.packet_bytes() / p.version_at(buf, 0);

HeaderBuilder b = { 0 };
b.init(out, cap);
b.long_header(QUIC_PACKET_INITIAL, 1, dcid, 8, scid, 8);
b.token(tok, tok_len); b.length(1200); b.pn(2, 7); b.finish();

Frame f = { 0 };
f.parse(buf, n);                              // 帧头 + 负载偏移（相对帧首）
f.is_stream() / f.type / f.stream_id / f.offset / f.data_len / f.fin;
frame_put_stream(out, cap, 4, 1, 100, 1, "abc", 3, 1);   // id,has_off,off,has_len,data,n,fin

AckIt it = { 0 };
it.open(&f, buf, n);                          // ACK 区间游标
while (it.next(&lo, &hi)) ...
```

**`std/encoding/aead.c6`**——AEAD 组合层（AES-128/256-GCM 与 ChaCha20-Poly1305），
把「nonce 派生 + 加密 + 出 tag」压成一次调用：

```c
AeadKey k = { 0 };
k.init(AEAD_AES_128_GCM, key, 16);
k.seal(out, &n, nonce, nonce_len, aad, aad_len, pt, pt_len);
k.open(pt, &pn, nonce, nonce_len, aad, aad_len, ct, ct_len);   // tag 不符返回负
```

**`std/net/hpack.c6` / `std/net/qpack.c6`**——HPACK（RFC 7541）与 QPACK（RFC 9204）：
静态表（QPACK 99 项）、动态表（容量 + 逐出 + 阻塞计数）、霍夫曼编解码、前缀整数，
以及 QPACK 的「编码器流指令 / 解码器流指令」：

```c
HpackTable t = { 0 }; t.init(cap);
hpack_encode_literal(&t, out, cap, name, nlen, value, vlen, huffman);
hpack_decode(&t, block, n, &it);              // 逐字段游标式取值

QpackTable q = { 0 }; q.init(0);
h3_request_encode(&q, out, cap, "GET", "https", "host", "/p", 0);  // 末参 = 霍夫曼
h3_request_decode(&q, block, n, &req);
qpack_encoder_ins(&q, buf, n, &ins);          // 对端编码器流上的指令
```

**`std/net/h3.c6`**——HTTP/3 语法层（RFC 9114）：帧（DATA/HEADERS/SETTINGS/GOAWAY/
PUSH_PROMISE…）、SETTINGS 三元组、请求/响应的伪头、单向流类型：

```c
h3_frame_parse(buf, n, &fr);                  // type / len / hdr_len
h3_settings_encode(&st, out, cap);            // st.present 的位选三项
h3_status_encode(out, cap, &table, 200, 0);   // :status: 200
h3_stream_type(buf, n, &used);                // 0x00 控制 / 0x02 QPACK 编码器 / 0x03 解码器
```

**`std/net/quichp.c6`**——头保护（RFC 9001 §5.4）：AES-ECB 或 ChaCha20 取 16 字节
采样、算 5 字节掩码、只掩首字节低 4 位与包号：

```c
HpKey k = { 0 };
k.init(HP_AES, key, key_len);                 // HP_AES / HP_CHACHA
k.protect_at(pkt, n, pn_off, pn_len, &ok);    // 采样点是 pn_off + 4
k.apply(sample16, first_byte, is_long, pn_bytes, pn_len);
```

**`std/net/quictls.c6`**——TLS 1.3 握手消息层与 QUIC 密钥表（RFC 8446 / 9001）：
ClientHello / ServerHello / EncryptedExtensions / Certificate / CertificateVerify /
Finished 的解析与构造、HelloRetryRequest 识别、密钥调度（early / handshake / master
→ `quic key` / `quic iv` / `quic hp`），证书链交给 `std/data/x509`：

```c
tls_hello_parse(buf, n, &hello, 0);           // 末参：是不是服务器方向
tls13_quic_key(cipher, secret, TLS13_STAGE_HANDSHAKE, keys);   // 成功返回 1
tls13_handshake_secret(cipher, shared, transcript, out);
```

**`std/net/quicrecovery.c6`**——丢包恢复与拥塞控制（RFC 9002）：RTT 采样（扣 ACK
delay）、平滑 RTT 与抖动、PTO（含退避）、按包号与时间双条件的丢包检测、NewReno：

```c
Recovery r = { 0 };
r.init(/* max_datagram */ 1200);
r.on_sent(pn, now, is_ack_eliciting) / r.on_ack(pn, now, ack_delay);
r.on_lost(pn, now);                           // 拥塞事件（同一恢复期内只触发一次）
r.pto_timeout() / r.can_send(bytes) / r.on_ack_eliciting_sent(now);
```

**`std/net/quicstream.c6`**——流状态机（RFC 9000 §2/§4）：编号、乱序与重叠补齐、
final_size 一致性、收发缓冲（滑动窗口）、流级与连接级流控：

```c
QStreams all = { 0 };
all.init(server);                             // 服务端视角
all.set_max_streams(0, 8); all.set_recv_max_data(64 * 1024);
all.on_data(id, off, data, n, fin);           // 对端数据（乱序/重叠都幂等）
all.find(id)->read(buf, cap);                 // 读出已到齐的部分
all.open(0);                                  // 本端开一条双向流
all.take_data(&all, s, out, cap);             // 出队待发字节
```

**`std/net/quicconn.c6`**——一条 1-RTT 连接：包号、头保护（收发两侧）、帧分发、
ACK 区间管理、CRYPTO 缓冲、流表：

```c
QConn c = { 0 };
c.init(server, scid, len); c.set_dcid(dcid, len);
c.set_keys(TLS13_AES_128_GCM_SHA256, rx_secret, tx_secret);
c.on_packet(pkt, n, now);                     // 解保护 + 分发帧
c.write_stream(0, "hi", 2); c.read_stream(0, buf, cap);
c.flush(out, cap, now);                       // 攒一个包：ACK + 待发流数据
c.ack_pending_of() / c.packets_rx_of() / c.next_pn_of();
```

**`std/net/h3conn.c6`**——HTTP/3 会话：开控制流与两条 QPACK 流、发 SETTINGS、
`pump()` 抽数据、按流解帧、QPACK 解码、请求/响应/正文：

```c
H3Peer p = { 0 };
p.init(&qc);                                  // 三条单向流（0x00/0x02/0x03）+ SETTINGS
p.start_request("GET", "https", "host", "/"); // 返回请求流号
p.send_response(id, 200); p.send_data(id, "ok", 2); p.finish_stream(id);
p.pump();                                     // 抽数据 → 解帧（返回处理的流数）
p.request_of() / p.response_of() / p.body / p.body_len / p.err_of();
```

**`std/net/h3c.c6` / `std/net/h3d.c6`**——客户端驱动与服务端路由表：

```c
H3Client c = { 0 };
c.init(scid, 8); c.peer(dcid, 8, "example.com");
c.keys(TLS13_AES_128_GCM_SHA256, rx, tx);
c.get("/index.html");                         // 返回流号
c.flush(out, cap, now) / c.feed(pkt, n, now) / c.poll();
c.status_of() / c.body_of() / c.have_response();

H3Server s = { 0 };
s.init(scid, 8); s.peer(dcid, 8); s.keys(...);
s.route("/health", 200, "ok");                // 同路径再登记 = 改内容
s.feed(pkt, n, now); s.poll();                // 有请求就回（没命中回 404）
s.flush(out, cap, now); s.last_path_of() / s.handled_of();
```

**`std/net/quicd.c6`**——一个 UDP 端口上的分流：短包头按已登记 CID 的前缀匹配，
长包头读自带的 DCID 长度；`flush_all` 轮流刷所有连接：

```c
QuicDaemon d = { 0 };
d.init(16); d.add(&conn_a); d.add(&conn_b);
d.deliver(pkt, n, now);                       // 交给所属连接（不认识则丢）
d.flush_all(sink, ctx, now);                  // sink(ctx, pkt, n)
d.count_of() / d.find(cid, len) / d.dropped_of();
```

### 集成示例：`examples/stdquic.c6`

```sh
ctest --test-dir build -R '^std-quic$' --output-on-failure
```

五节正好是从下往上五层：变长整数与帧；流的乱序补齐与流控；一对 `QConn` 之间的
一次 1-RTT 往返（写流 → 读流 → 挂 ACK → 收 ACK → 回写 → 读响应）；`H3Client` +
`H3Server` 在内存里跑两次 GET（命中 `/health` 与 404）；`QuicDaemon` 按 CID 把两个
数据报分给两条连接。全部流量都在进程内存里，不绑端口、不联外网，离线可跑
（72 条检查）。

### 第九十批：网络管理与可观测（`prometheus` / `gemini` / `snmp` / `nntp`）

**`std/net/prometheus.c6`**——Prometheus 文本暴露格式（语法层，不解释语义）：

```c
PromDoc d = { 0 }; PromSample s = { 0 };
d.open(text, len);                       // 游标：open / next / count / sample_count / reset
while (d.next(&s))                       // 样本 / # HELP / # TYPE / 注释
    ;                                    // s.name_* / s.labels_* / s.value_* / s.ts_* / s.type_code

PromBuilder b = { 0 };
b.init(out, sizeof out);                 // 方法：init / help / type / sample / finish
b.help("build_info", "构建信息");
b.type("build_info", PROM_GAUGE);
b.sample("build_info", "{branch=\"main\"}", "1", 0);
```

**`std/net/gemini.c6`**——Gemini 协议报文层：

```c
GeminiReq r = { 0 };
r.parse("gemini://h.test/docs?q=1\r\n", 29);   // 0 = 合法
r.host_copy(line, host, sizeof host);            // 缺省端口 1965
r.path_copy(line, path, sizeof path);            // 空路径补成 "/"

GeminiResp resp = { 0 };
resp.parse(buf, n);                              // "20 text/gemini\r\n" + body
resp.is_success() / is_redirect() / is_error() / needs_cert();
resp.meta_copy(buf, meta, sizeof meta);
build_request(out, cap, host, port, path, query); // 构造请求行
build_header(out, cap, 20, "text/gemini");        // 构造响应头
```

**`std/net/snmp.c6`**——SNMPv2c（自带最小 BER）：

```c
SnmpMsg m = { 0 };
m.parse(buf, n);                         // 0 = 合法（version 必须是 v2c=1）
m.pdu / request_id / error_status / error_index / nvb
m.community_copy(buf, comm, sizeof comm);

SnmpDoc d = { 0 }; SnmpVb vb = { 0 };
d.open(&m, buf);                         // 游标：open / next / count / reset
while (d.next(&vb)) {                    // 每条：OID + 原始值
    vb.oid_str(buf, oid, sizeof oid);    // "1.3.6.1.2.1.1.3.0"
    vb.int_value(buf, &v);               // INTEGER/Counter32/Gauge32/TimeTicks/Counter64
}

SnmpBuilder b = { 0 };
b.init(buf, sizeof buf, "public");       // 方法：init / set_pdu / varbind / get / finish
b.set_pdu(SNMP_RESPONSE);
b.varbind("1.3.6.1.2.1.1.3.0", SNMP_TIMETICKS, ticks2, 2);
```

**`std/net/nntp.c6`**——NNTP 报文层：

```c
NntpCmd c = { 0 };
c.init(cmd, sizeof cmd);                 // 方法：init / line / line2 / finish
c.line("GROUP", "comp.lang.c");          // 512 字节上限、参数不许带空格
NntpResp r = { 0 };
r.parse(buf, n);                         // 3 位状态码 + 空格 + 说明 + CRLF
r.is_ok() / is_continue() / is_multi() / text_copy(...);
body_end(buf, n, r.body_off);            // 多行正文以单独一行 "." 结束
undot(in, len, out, cap);                // 行首点双写还原
```

### 集成示例：`examples/stdmgmt.c6`

```sh
cmake --build build --target std-mgmt
```

五节：Prometheus 构造/解析；Gemini 请求行与响应状态；SNMP Response（sysDescr +
sysUpTime）构造与解析；NNTP 命令行、多行正文与去点双写；最后串成「健康检查 →
输出 Prometheus 暴露格式」（53 条检查）。

### 第九十一批：网段、字节序、排序键、断词（`cidr` / `endian` / `collate` / `hyphen`）

**`std/net/cidr.c6`**——IPv4/IPv6 的 CIDR 与子网划分：

```c
Cidr c = { 0 };
c.parse("192.168.7.9/16", 15);        // 主机位清零（network = 192.168.0.0）
c.contains_text("192.168.7.9");       // 1
c.network_str(buf, sizeof buf);       // "192.168.0.0"
c.broadcast_str(buf, sizeof buf);     // "192.168.255.255"（仅 v4）
c.host_count();                       // 65534（v6 给 -1）

SubnetDoc d = { 0 }; Subnet sn = { 0 };
d.open(&c, 18);                       // 游标：open / next / count / reset
while (d.next(&sn))
    sn.net_str(buf, sizeof buf);
```

**`std/core/endian.c6`**——字节序读写游标（不依赖 libc）：

```c
EndianReader r = { 0 };
r.init(buf, len, 0);                  // 0 = 大端，1 = 小端
r.read_u32() / read_u16() / read_u64() / read_u8();   // 越界后 ok() 变假
r.uint_le(3);                         // 按位宽读（3 字节）
r.skip(2) / seek(0) / position() / remaining() / ok();

EndianWriter w = { 0 };
w.init_writer? -> init_writer(&w, out, cap, 1);
w.put32(0x12345678) / put16 / put64 / put8 / put_bytes;
w.length() / writer_ok() / bytes();
bswap16/bswap32/bswap64 / host_is_little();
```

**`std/text/collate.c6`**——排序键，让 `memcmp` 等于人眼顺序：

```c
Collator c = { 0 };
c.init(COLLATE_CASELESS | COLLATE_IGNORE_PUNCT | COLLATE_NUMERIC);
c.key("File10", 6, out, sizeof out);   // 折叠后的字节串
c.compare("file2", 5, "file10", 6);    // <0（数字按数值比）
c.equal("a-b", 3, "ab", 2);            // 忽略标点后相等
```

**`std/text/hyphen.c6`**——断词（VCCV 启发式 + 常见前后缀，明确不是 TeX 字典）：

```c
Hyphenator h = { 0 };
h.init(5, 2, 3);                       // 最短 5；头 2 尾 3 不动
int pos[8] = { 0 };
h.breaks("computer", 8, pos, 8);       // 断点下标
h.hyphenate("hyphenation", 11, '-', out, sizeof out);   // "hyp-hena-tion"
h.config(&min_len, &min_head, &min_tail);
```

### 集成示例：`examples/stdutil.c6`

```sh
cmake --build build --target std-util
```

五节：CIDR 解析/包含/子网划分；大端小端读写与换序；排序键（大小写/标点/数字）；
断词与连字符插入；最后串成「主机清单 → 按网段归组 → 按人眼顺序排序 → 折行」
（45 条检查）。

### 第九十二批：HTTP/2（`hpack` / `http2` / `http2c` / `http2d`）

以前 `std/` 只到 HTTP/1.1（`http` / `httpc` / `httpd`）。这一批把 HTTP/2 的**明文形态 h2c** 补齐：
头压缩、帧层、客户端、服务端骨架四层，全部零分配、缓冲由调用方给。四个模块只依赖
`std.core.types` / `std.text.str` / `std.net.tcp`，不链 TLS、不加第三方依赖。

**`std/encoding/hpack.c6`**——HPACK 头压缩（RFC 7541）：

```c
Hpack h = { 0 };
hpack_init(&h, tbuf, sizeof tbuf, 4096, arena, sizeof arena);   // 动态表字节区 + arena

HpackField f[2] = { 0 };
f[0].name = SS(":method");   f[0].value = SS("GET");
f[1].name = SS("user-agent"); f[1].value = SS("h2c/1.0");
int n = hpack_put_block(&h, f, 2, blk, sizeof blk);     // 静态/动态表命中给索引，值走 Huffman

HpackField out[16] = { 0 };
int cnt = 0;
hpack_decode_block(&h, blk, n, out, 16, &cnt);          // 对端用增量索引时往动态表里放

hpack_int_put / hpack_int_get           // 1..8 位前缀整数
hpack_str_put / hpack_huff_len / hpack_huff_encode / hpack_huff_decode
hpack_static / hpack_index / hpack_field_size / hpack_set_max
hpack_err / hpack_why / hpack_size / hpack_count / hpack_max
```

三档编码策略（`HPACK_AUTO` / `HPACK_NO_INDEX` / `HPACK_NEVER`）：编码端**不**往动态表里插
（这样同一份头块永远编成同样的字节），解码端按对端的指令插；`authorization` / `cookie` /
`set-cookie` / `proxy-authorization` 强制 never-indexed，头名自动转小写。Huffman 表用
「按码长分桶 + 每桶偏移」的扁平数组，解码不需要建树。

**`std/net/http2.c6`**——帧层：

```c
h2_frame_write(buf, cap, H2_DATA, H2_END_STREAM, 1, "abc", 3);   // 返回 9 + 负载
h2_frame_head(buf, n, &f);                                       // 半包 0 / 完整 1 / 坏帧 -1
h2_payload_off(p, len, flags, has_priority, &off);               // 跳过 PADDED / PRIORITY 前缀
h2_preface_check(p, n);                                          // 24 字节 preface，短的给 0
h2_settings_write / h2_settings_parse / h2_setting_find
h2_window_write / h2_window_parse
h2_rst_write / h2_rst_parse
h2_ping_write / h2_ping_parse                                    // 8 字节负载往返
h2_goaway_write / h2_goaway_parse
```

`H2Pipe`（`h2_pipe_attach`/`send`/`recv`/`payload`/`discard`/`write`）把「读满一帧 / 写满一帧」
收成一套同步原语，`http2c` 与 `http2d` 都建在它上面，所以两者拿 `socketpair` 就能互测。

**`std/net/http2c.c6`**——h2c 客户端：

```c
H2Client c = h2c_connect("127.0.0.1", 8080, 3000, hb, sizeof hb, tb, sizeof tb,
                         ar, sizeof ar);
H2Response r = { 0 };
HpackField hdrs[32] = { 0 };
char body[8192] = { 0 };

h2c_get(&c, SS("example.com"), SS("/hi"), &r, hdrs, 32, body, sizeof body);
r.status;                                  // 200
r.body;                                    // 视图，指向调用方的 body 缓冲
h2c_header(&r, SS("content-type"));        // 取一个响应头

/* 带 body：自动补 content-length；body 必须放得进首窗 */
h2c_request(&c, SS("POST"), SS("example.com"), SS("/echo"), extra, 1, payload,
            &r, hdrs, 32, body, sizeof body);
```

连上先发 preface + SETTINGS，等对端 SETTINGS 落地才发请求；SETTINGS / PING 自动应答，收到 DATA
自动还 WINDOW_UPDATE，GOAWAY / RST_STREAM 让本次请求失败（原因在 `why()`）。一条连接串行发请求，
流号 1/3/5…，CONTINUATION 与填充都拼装。请求体超首窗时**本地**拒绝，不会挂在等 WINDOW_UPDATE 上。

**`std/net/http2d.c6`**——h2c 服务端骨架：

```c
Server srv = h2d_listen("127.0.0.1", 8080, 8);
char hb[16384] = { 0 }, tb[4096] = { 0 }, ar[4096] = { 0 };
Conn c = h2d_accept(&srv, hb, sizeof hb, tb, sizeof tb, ar, sizeof ar);

Request req = { 0 };
char body[4096] = { 0 };
HpackField hdrs[32] = { 0 };

while (h2d_next_request(&c, &req, body, sizeof body, hdrs, 32) == 1) {
    req.method / req.path / req.authority / req.body;      // 请求已经收全
    h2d_respond(&c, &req, 200, SS("text/plain"), SS("hi\n"), extra, 0);
}
h2d_respond_text(&c, &req, 404, "nope\n");                // 快捷入口
```

连接上来第一件事必须是 preface（HTTP/1 报文直接判协议错），一条连接一次一个流，并发的流回
`RST_STREAM(REFUSED_STREAM)`；响应体必须放得进当前窗口，超了直接失败而不是排队。

有意的边界（都写进模块注释）：**只做 h2c（明文、prior knowledge）**——不做 ALPN，也不把 TLS
记录层塞进来（那层是 `std.net.https` / `std.net.tlsrec` 的活）；不做服务端推送、不做并发流、
不做请求体跨窗口排队。协议本身是完整的：CONTINUATION 拼装、填充、优先前缀、SETTINGS 协商、
WINDOW_UPDATE、RST_STREAM、PING、GOAWAY 都处理了，头压缩是整个 RFC 7541（含动态表与 Huffman）。

### 集成示例：`examples/stdh2.c6`

```sh
cmake --build build --target std-h2
```

四节：HPACK 的静态表 / 整数 / Huffman / 动态表；帧层各类帧往返；`fork` 起 h2c 服务端，客户端在
同一条连接上打 GET / POST / 404 三条流，再验「超首窗请求体被本地拒绝」；最后验 HTTP/1 报文被
preface 拒绝（49 条检查）。

真机互通方向用过 `curl --http2-prior-knowledge`（nghttp2）：`http2d` 的服务端回 200/404、响应头、
60000 字节响应体、POST 回显，curl 关闭时发的 GOAWAY 也被正常收尾。

## 相关回归用例

* `tests/generic_scope.c6` + `tests/tu/generic_scope.c6`：模板实例的作用域
  边界（字段名 vs 同名方法、方法形参名不漏到调用方、两个 TU 都实例化同一
  模板时方法体是弱符号）。
* `cmake --build build --target stdtest`：`std/` 下每个模块的全部 `test` 块。
* `cmake --build build --target std-demo`：`examples/wordcount.c6` 那个集成示例。
* `cmake --build build --target std-tour`：`examples/stdtour.c6`，新模块的拼装示例（自带自检）。
* `cmake --build build --target std-kit`：`examples/stdkit.c6`，第三批模块的拼装示例（自带自检）。
* `cmake --build build --target std-box`：`examples/stdbox.c6`，第四批模块的拼装示例（自带自检）。
* `cmake --build build --target std-web`：`examples/stdweb.c6`，第五批模块的拼装示例（自带自检）。
* `cmake --build build --target std-net`：`examples/stdnet.c6`，第六批模块的拼装示例（自带自检）。
* `cmake --build build --target std-more`：`examples/stdmore.c6`，第七批模块的拼装示例（自带自检）。
* `cmake --build build --target std-next`：`examples/stdnext.c6`，第八批模块的拼装示例（自带自检）。
* `cmake --build build --target std-node`：`examples/stdnode.c6`，第九批模块的拼装示例（自带自检）。
* `cmake --build build --target std-form`：`examples/stdform.c6`，第十批模块的拼装示例（自带自检）。
* `cmake --build build --target std-embed`：`examples/stdembed.c6`，第十一批（嵌入式基础）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-text`：`examples/stdtext.c6`，第十二批（文本算法）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-num`：`examples/stdnum.c6`，第十三批（数值类型）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-pack`：`examples/stdpack.c6`，第十四批（压缩与文本编码）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-conf`：`examples/stdconf.c6`，第十五批（配置与文档格式）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-cli`：`examples/stdcli.c6`，第十六批（命令行工具基础）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-wire`：`examples/stdwire.c6`，第十七批（网络协议基础）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-algo`：`examples/stdalgo.c6`，第十八批（算法与容器）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-thread`：`examples/stdthread.c6`，第十九批（并发与同步）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-term`：`examples/stdterm.c6`，第二十批（终端与进程控制）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-client`：`examples/stdclient.c6`，第二十一批（网络客户端）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-serve`：`examples/stdserve.c6`，第二十二批（Web 服务端）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-crypto`：`examples/stdcrypto.c6`，第二十三批（摘要与密钥派生）模块的
  拼装示例（自带自检）。
* `cmake --build build --target std-fsx`：`examples/stdfsx.c6`，第二十四批（文件系统进阶）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-cipher`：`examples/stdcipher.c6`，第二十五批（对称加密基础）模块的
  拼装示例（自带自检）。
* `cmake --build build --target std-data`：`examples/stddata.c6`，第二十六批（数据格式）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-calc`：`examples/stdcalc.c6`，第二十七批（数值工具）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-arch`：`examples/stdarch.c6`，第二十八批（压缩与归档）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-bin`：`examples/stdbin.c6`，第二十九批（二进制文件格式）模块的
  拼装示例（自带自检）。
* `cmake --build build --target std-img`：`examples/stdimg.c6`，第三十批（图像解码）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-enc`：`examples/stdenc.c6`，第三十一批（编码与凭据）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-gfx`：`examples/stdgfx.c6`，第三十二批（图像与 LZW）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-doc`：`examples/stddoc.c6`，第三十三批（结构化文本格式）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-proto`：`examples/stdproto.c6`，第三十四批（网络协议编解码）模块的
  拼装示例（自带自检）。
* `cmake --build build --target std-exec`：`examples/stdexec.c6`，第三十五批（二进制容器格式）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-ser`：`examples/stdser.c6`，第三十六批（序列化与标记）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-sys`：`examples/stdsys.c6`，第三十七批（系统视图）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-hash`：`examples/stdhash.c6`，第三十八批（哈希与校验）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-legacy`：`examples/stdlegacy.c6`，第三十九批（老图形格式）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-font`：`examples/stdfont.c6`，第四十批（字体与矢量）模块的拼装示例
  （自带自检，链接带 `-lm`）。
* `cmake --build build --target std-disk`：`examples/stddisk.c6`，第四十一批（分区与文件系统）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-transcode`：`examples/stdtranscode.c6`，第四十二批（老式文本编码）模块
  的拼装示例（自带自检）。
* `cmake --build build --target std-audio`：`examples/stdaudio.c6`，第四十三批（音频容器）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-proto2`：`examples/stdproto2.c6`，第四十四批（文本行协议）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-ds`：`examples/stdstruct.c6`，第四十五批（基础数据结构）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-words`：`examples/stdwords.c6`，第四十六批（文本变换）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-math2`：`examples/stdnumeric.c6`，第四十七批（数值工具）模块的拼装示例
  （自带自检，链接带 `-lm`）。
* `cmake --build build --target std-time`：`examples/stdtime.c6`，第四十八批（时间工具）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-packet`：`examples/stdpacket.c6`，第四十九批（网络报文）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-db`：`examples/stddb.c6`，第五十批（日志与数据库）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-hash2`：`examples/stdhash2.c6`，第五十一批（非加密散列补齐）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-ordered`：`examples/stdordered.c6`，第五十二批（有序容器）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-bwt`：`examples/stdcmp.c6`，第五十三批（变换式压缩积木）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-subs`：`examples/stdsubs.c6`，第五十四批（字幕与播放列表）模块的拼装示例
  （自带自检，全部用结构体方法调用）。
* `cmake --build build --target std-creds`：`examples/stdcreds.c6`，第五十五批（凭据与配置）模块的拼装示例
  （自带自检，全部用结构体方法调用）。
* `cmake --build build --target std-geo`：`examples/stdgeo.c6`，第五十六批（地理编码）模块的拼装示例
  （自带自检，链接带 `-lm`）。
* `cmake --build build --target std-pkg`：`examples/stdpkg.c6`，第五十七批（目标文件与包）模块的拼装示例
  （自带自检，全部用结构体方法调用）。
* `cmake --build build --target std-check`：`examples/stdcheck.c6`，第五十八批（校验与纠错）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-linux`：`examples/stdlinux.c6`，第五十九批（Linux 配置文本）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-bin2`：`examples/stdbin2.c6`，第六十批（二进制与数值工具）模块的拼装
  示例（自带自检，链接带 `-lm`）。
* `cmake --build build --target std-clean`：`examples/stdclean.c6`，第六十一批（文本清洗与标注）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-color`：`examples/stdcolor.c6`，第六十二批（颜色与单位）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-cont`：`examples/stdcontainers.c6`，第六十三批（基础容器补充）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-stats`：`examples/stdstats2.c6`，第六十四批（统计小工具）模块的拼装示例
  （自带自检，链接带 `-lm`）。
* `cmake --build build --target std-search`：`examples/stdsearch.c6`，第六十五批（字符串算法）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-audio2`：`examples/stdlegacy2.c6`，第六十六批（老音频格式头）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-proto3`：`examples/stdnet2.c6`，第六十七批（小型文本协议）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-markup`：`examples/stdmarkup.c6`，第六十八批（轻量标记语言）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-textan`：`examples/stdtextan.c6`，第六十九批（文本分析）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-cfg2`：`examples/stdcfg.c6`，第七十批（系统配置文件）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-match`：`examples/stdmatch.c6`，第七十一批（匹配与对齐）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-async`：`examples/stdasync.c6`，第七十二批（异步编程基础）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-async2`：`examples/stdasync2.c6`，第七十三批（async 之上再盖一层）模块的拼装
  示例（自带自检）。
* `cmake --build build --target std-math3`：`examples/stdmath3.c6`，第七十四批（数值方法与拟合）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-linalg`：`examples/stdlinalg.c6`，第七十五批（线性代数）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-search2`：`examples/stdsearch2.c6`，第七十六批（检索与关键词）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-graph2`：`examples/stdgraph2.c6`，第七十七批（图算法进阶）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-async3`：`examples/stdasync3.c6`，第七十八批（co / async-await 框架）模块的
  拼装示例（自带自检）。
* `cmake --build build --target std-geo2`：`examples/stdgeo2.c6`，第七十九批（计算几何）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-async4`：`examples/stdasync4.c6`，第八十批（语言级 async）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-mesh`：`examples/stdmesh.c6`，第八十一批（OBJ/STL/PLY/MTL）模块的拼装示例
  （自带自检）。
* `cmake --build build --target std-https`：`examples/stdhttps.c6`，第八十二批（同步/异步 HTTPS + 性能指标）
  模块的拼装示例（自带自检与实测指标）。
* `cmake --build build --target std-async5`：`examples/stdasync5.c6`，第八十三批（预算/任务组/额度/取消）
* `cmake --build build --target std-ub`：`examples/stdub.c6`，第八十四批（pp/lex/parse/ub
  静态分析，`ub.c6` 引擎自带 153 个 test；含字段敏感 points-to 别名、符号堆大小/区间、
  对齐/严格别名/指针算术比较/空函数指针与函数指针签名检查、
  二期栈未初始化/只读段/悬垂地址/缺返回/未序贯修改检查、
  realloc 全别名失效，以及接入 `std.analysis.pp` 后的宏/`#include`/角色宏展开与
  「映射回原始行列」；预处理接入的回归另见 `cmake --build build --target ubpp`）
* `std/net/inet.c6` 的「RFC 5952 压缩」用例：8 组输入对 8 组期望输出，含
  `2001:db8:0:0:1:0:0:1`、同长零段取第一个（`1:0:0:2:0:0:3:4`）、
  单组零不压（`2001:db8:0:1:1:1:1:1`）与只有单零段的 `0:0:1::`。
* `std/encoding/bitbuf.c6` 的「整段字节」用例：写/读两侧共用一套边界，钉住
  `put_bytes`/`get_bytes` 的起始下标（曾经在循环里用增长中的游标当下标，
  第二字节写到了下一格）。
* `std/container/pqueue.c6` 的「交错 push/pop」：100 次混合操作，每步都跑 `is_valid()`，
  钉住 sift_up/sift_down 的四种交换方向。
* `std/net/url.c6` 的「RFC 3986 §5.4 的相对解析」：23 条 normal + abnormal 用例
  （`../..//g`、`g;x=1/../y`、结尾 `/.` 与 `/..` 都在里面），钉住 `remove_dots`
  的每个分支；另有「全零初始化的 `Url` 不该给出端口」的回归。
* `std/net/httpc.c6` 的「构建请求」用例：先量再写的容量边界（放不下返回 -1 且
  `dst` 一个字节不动）、调用方给了 `Host`/`Content-Length` 时自动头不重复追加。
* `std/net/httpc.c6` 的「chunked 解码」用例：带扩展（`5;ext=1`）、带 trailer、
  数据不够（返回 0 + `incomplete`）、body 缓冲太小、chunk 数据后缺 CRLF 都钉住。
* `std/net/resolver.c6` 的 `parse_reply` 用例：id 不匹配、TC 置位、rcode 非 0、
  RR 被截断都返回 0/-1；`a`/`a16` 传 0 时不提取记录（只做校验）。
* `std/net/assets.c6` 的「路径安全」用例：`/../etc/passwd`、`/sub/../../...`、
  `%2e%2e` 编码、`%00` 解码、`//a.txt` 与 `/./a.txt` 都钉住（默认还拒符号链接）。
* `std/net/session.c6` 的「过期与容量」用例：`expire(now)` 是按传入时钟回收（不
  依赖 `sleep`）、ttl 到期后 `find` 给 0、16 槽满了之后 `create` 给 0、`destroy_all`
  的计数。
* `std/net/httpd.c6` 的「三态」用例：`read_request` 的 1/0/-1、chunked 请求与
  不完整请求、`serve_once` 的 200/404/400 与空连接 0。
* `std/encoding/sha512.c6` 的「112 字节向量」与「127/128/129 切分」：钉住 128
  字节块边界和 128 位长度填充（长度跨 2^61 字节才用得上高 64 位）。
* `std/encoding/hkdf.c6` 的 RFC 5869 A.2：80 字节的 IKM/salt/info、L=82，一次
  跨块且末尾半块的扩展。
* `std/encoding/pbkdf2.c6` 的「iters=1 等于一次 HMAC」：把 PBKDF2 的块公式和
  `hmac_sha1` 对上，钉住 `INT(i)` 的大端编码。
* `std/os/walk.c6` 的「max_depth 与跳过子树」：0 层一个不访问、1 层只访问直属
  条目、目录回调返回 0 时整棵子树被跳过（目录自己仍被回调一次）。
* `std/os/lock.c6` 的「跨进程互斥」：同一进程两个句柄**不**冲突（fcntl 锁按
  进程合并），子进程持有的排他锁才会挡住父进程；短超时返回 0、长等待拿到。
* `std/os/mmap.c6` 的「读写映射落盘」：`write_at` 改首字节、`sync(MS_SYNC)`、
  `unmap` 之后从磁盘读回；匿名映射 `sync` 返回 0、长度 0 是坏映射。
* `std/encoding/aes.c6` 的 FIPS 197 三组向量 + 逆密码：加密之后再 `decrypt_block`
  必须还原，轮数分别是 10/12/14（顺带钉住密钥扩展的 `i % nk` 分支）。
* `std/encoding/chacha20.c6` 的「分块 vs 一次」：200 字节按 64+64+72 切、计数器
  手工推进 7/8/9，结果必须和一次调用完全一致（钉住计数器递增的位置）。
* `std/encoding/poly1305.c6` 的「空消息」：tag 必须等于 key 的后 16 字节（钉住
  `final` 里 `h + s` 的收尾和 padding 的边界）。
* `std/encoding/random.c6` 的 `rand_below` 分布冒烟：300 次取 `[0,10)` 至少出现
  5 种值（挡住「掩码写错导致只出 0」这类 bug），并检查大 bound 不越界。
* `std/data/bencode.c6` 的「坏输入」：`i03e`（前导零）、`i-0e`、`i12x`、
  `5:abc`（长度超过剩余）都要 -1，且 `error_at` 给出偏移。
* `std/data/msgpack.c6` 的边界值：`0/127/128/255/256/65535/65536/2^32` 的宽度
  选择，以及 int64 下限 `d3 8000000000000000` 的解码。
* `std/data/cbor.c6` 的「附加信息」分支：`17`/`1818`/`1903e8`/`1a...`/`1b...`
  逐个钉住 0/1/2/4/8 字节的长度编码，另验 `f9` 半精度转 f64。
* `std/data/pem.c6` 的「100 字节 DER」：Base64 正好 3 行（64/64/8）、最宽 64，
  且容量不够时不写半截。
* `std/core/stats.c6` 的「Welford 与 add_n 一致」：1..5 的样本方差必须是 2.5、
  总体方差 2；2,4,4,4 的均值 3.5/样本方差 1，钉住在线更新的分母。
* `std/core/matrix.c6` 的「stride 视图上的转置」：3x2 存在 3x3 缓冲里（每行
  一个空洞），转置成 2x3 之后逐元素核对，钉住 `r*step+c` 的下标。
* `std/core/matrix.c6` 的「行列式与奇异矩阵」：3x3 的 det=1、2x2 的 det=5，
  奇异矩阵 det=0 且 `solve` 返回 0。
* `std/core/interp.c6` 的「缓动端点」：11 条曲线都满足 f(0)=0、f(1)=1，
  `out_back` 中段必须超过 1（钉住它不是被钳制的曲线）。
* `std/encoding/deflate.c6` 的「三种块」：Python zlib 生成的 stored（200 字节）、
  固定 Huffman（同一段文本）、动态 Huffman（108 字节的 `abc` 重复）三条向量，
  钉住 BTYPE 分支与动态表的 code-length 解码。
* `std/encoding/deflate.c6` 的「空输入与单字节」：`deflate_fixed(0,0)` 仍是合法
  空流（只有块结束码），单字节往返不丢。
* `std/encoding/zlib.c6` 的「FCHECK 与校验和」：改 FLG 的一位、改尾部的
  Adler-32、把 CM 改成 9，都必须 -1；`78 01` 的头字节与 `(CMF<<8|FLG)%31==0`
  一起钉。
* `std/encoding/gzip.c6` 的「页脚」：改 CRC、改 ISIZE、改 magic、置保留位，
  四条都必须 -1；外部 Python gzip 向量能解出原文。
* `std/data/bmp.c6` 的 8 位调色板：`clrUsed=2` 的两项调色板 + 两行像素
  （每行 2 字节对齐），上排得到红/黑，钉住调色板与自下而上的组合。
* `std/data/tga.c6` 的 32 位未压缩 + 左上原点（descriptor 0x28）：alpha 128
  的半透明白必须原样保留，`top_origin` 为真。
* `std/data/qoi.c6` 的「纯色流」：2x2 同色只需要一个 RGB 操作码加一个 RUN，
  编码结果不超过 30 字节；解码端的 `done != total` 会在流提前结束时报错。
* `std/data/pnm.c6` 的 16 位 P6：maxval 65535 的 0xffff/0x0000 样本按
  `v*255/maxval` 缩放后必须是 255/0，大端读法错了这一条会立刻红。
* `std/data/wav.c6` 的「跳块」：`JUNK` 块（3 字节 + 1 补齐）之后的 `fmt `
  仍能解析；`data` 在 `fmt` 之前时整体判无效。
* `std/data/png.c6` 的「坏 CRC」：改 IHDR 数据的一个字节后块仍能切出来，但
  `crc_ok=0`，`png_parse` 拒绝；类型不是字母时 `next` 返回 -1。
* `std/data/elf.c6` 的 ELF32/ELF64 双向量：32 位节头 40 字节、64 位 64 字节，
  `.text`/`.shstrtab` 的节名与字段两边都对；`shnum` 改大必须整份判无效。
* `std/data/zip.c6` 的「CRC 与本地头」：改 stored 数据的一个字节 → CRC 不符
  -1；改本地头签名 → -1；中央目录的元数据仍然可读。
* `std/encoding/tar.c6` 的「长名字」：200 字节的路径拆进 prefix/name 之后能原样
  拼回来；checksum 字段按「全空格」口径计算并与读端一致。
* `std/encoding/uuid.c6` 的 v5 已知向量：与 Python `uuid.uuid5` 逐字节一致
  （`www.example.com` / `python.org` / `www.widgets.com`）。
* `std/container/map.c6` 的「墓碑不会在扩容时复活」：删除留下墓碑后继续插入触发扩容，
  验证墓碑不会被搬进新表（写 `std/container/set` 时踩到的真实 bug）。

* `std/encoding/punycode.c6` 的向量：RFC 3492 的德语/中文/日语/韩语/俄语/阿拉伯语
  样本逐字节对过 Python `str.encode('punycode')`，IDNA 的
  `münchen.de`/`中文.cn`/`пример.рф` 与 `idna` 编解码一致；另有「纯 ASCII 带
  结尾 `-`」「63/255 字节上限」「空标签/坏 punycode 被拒」的回归。
* `std/net/multipart.c6` 的「伪分隔符」用例：`--bX` 这种不是分隔符的行要当
  preamble 跳过（boundary 是另一个分隔符的前缀时最容易踩），钉住
  `mp_find_delim` 的行尾判定；另有「无头 part」「preamble/epilogue」「LF 行尾」
  三条。
* `std/data/props.c6` 的「续行」用例：行尾奇数个反斜杠才续行（偶数个是字面
  反斜杠），`value` 视图跨过原始 `\`+换行，解码时合并；另钉住 `\u` 代理对与
  落单代理的 -1。
* `std/text/width.c6` 的判宽表：`中`/`Ａ`/`🙂` = 2 列、`U+0301` 组合符与
  `U+1160` 谚文中声 = 0 列、控制字符 0 列（严格版 -1）、非法字节 1 列；
  `text_prefix_len` 不切半个 UTF-8 序列。
* `std/core/crc.c6` 的 check 值：CRC-8/SMBUS `0xf4`、CRC-8/MAXIM `0xa1`、
  CRC-16/CCITT-FALSE `0x29b1`、XMODEM `0x31c3`、MODBUS `0x4b37`、ARC `0xbb3d`、
  CRC-32C `0xe3069283`，CRC-32/IEEE 的裸寄存器值 `0x340bc6d9`（xorout 前）；
  另有「分三段喂 == 一次喂完」「空输入给 init」「Fletcher-16 的空输入是 0」。
* `std/encoding/frame.c6` 的 COBS 边界：254 个非零字节必须编成 256 字节
  （`0xff` 后跟一个空组），`cobs_encoded_len` 对含 0 的 300 字节输入给出精确
  长度而不是上界；坏输入（`0x00` code、截断的 code、负载里的 0）与坏 SLIP
  转义/负载里的 END 都要失败，且失败时目标缓冲保持原样。
* `std/core/pool.c6` 的「未对齐缓冲」：`base` 必须向上对齐后才能发块，块大小
  向上取整（20 → 32）；`free` 拒绝池外/不对齐指针，`reset` 之后从第一块重新
  开始发；坏参数得到容量 0、`alloc` 永远返回 0 的池。
* `std/core/fixed.c6` 的边界：Q16.16 的 `round`/`floor`/`ceil`/`frac` 对负数
  的语义、`mul`/`add` 的饱和（`30000 * 2` → `I32_MAX`）、`sqrt(4)` 精确为 2、
  Q15 的 `(-1.0) * (-1.0)` 饱和到 32767；`sin`/`cos` 在 π/2 的整数倍处取精确值。
