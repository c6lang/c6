/* c6c 自带 <stdbool.h>
 *
 * 关键：bool 类型必须**总是**定义——内核 include/linux/stddef.h 定义了
 * _LINUX_STDDEF_H 和 enum { false=0, true=1 }，却**没有**定义 bool 类型。
 * gcc 的系统 stdbool.h 与之独立，先 include linux/stddef.h 再 include
 * stdbool.h 依然有 bool；c6c 旧版把整个文件用 _LINUX_STDDEF_H guard 掉，
 * 导致 modpost 等 host tool 里 `bool x;` 变成未声明类型（type defaults to
 * int），struct 字段报"这里要 ';'"。
 *
 * 所以拆成两层：
 *   - _C6C_BOOL_H 只护 bool 类型与 __bool_true_false_are_defined，无条件生效；
 *   - true/false 与 nolibc 的 enum 互斥（谁先谁生效），避免 #define false 0
 *     把内核的 `enum { false = 0 }` 展开成 `enum { 0 = 0 }`。
 */
#ifndef _C6C_BOOL_H
#define _C6C_BOOL_H
#define bool _Bool
#define __bool_true_false_are_defined 1
#endif

/* true/false 与"完整"内核 linux/stddef.h 的 `enum { false=0, true=1 }`
 * 互斥：那个 enum 先出现时不能再 `#define false 0`（会变成 `enum { 0=0 }`）。
 * 但 _LINUX_STDDEF_H 这个 guard **UAPI 版也用**——glibc 的 <sys/socket.h>
 * 会间接包含 /usr/include/linux/stddef.h，它只定义 _LINUX_STDDEF_H 与
 * __always_inline，并**不**给 true/false。此时若照旧抑制，modpost 的
 * sumversion.c（先 <netinet/in.h> 再经 modpost.h 拿 <stdbool.h>）就会
 * 报一堆 "未声明的标识符 true/false"。
 * 用完整版独有的 offsetofend 做判据：它在 enum true/false 之后定义，
 * 只有完整 linux/stddef.h 才会给出。 */
#if !defined(_NOLIBC_STDBOOL_H) && !defined(offsetofend) && !defined(_C6C_TF_H)
#define _C6C_TF_H
/* 与 tools/include/nolibc/stdbool.h 同步 guard，谁先被 include 谁生效 */
#define _NOLIBC_STDBOOL_H
#define true 1
#define false 0
#endif
