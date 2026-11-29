/* c6c 自带 <ctype.h>（只做 ASCII） */
#ifndef _C6C_CTYPE_H
#define _C6C_CTYPE_H

int isdigit(int c);
int isalpha(int c);
int isalnum(int c);
int isspace(int c);
int isupper(int c);
int islower(int c);
int isprint(int c);
int isgraph(int c);
int iscntrl(int c);
int ispunct(int c);
int isxdigit(int c);
/* POSIX/glibc isascii(c)：0..127 为真，且对 EOF 为假。
 * kallsyms 用它判断符号类型字符，定义成宏避免运行期多一次调用。 */
#define isascii(c) ((unsigned int)(c) < 0x80u)
int toupper(int c);
int tolower(int c);

#endif
