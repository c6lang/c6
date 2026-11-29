/* c6c 自带 <fnmatch.h>（POSIX 通配匹配，host tool modpost 用） */
#ifndef _C6C_FNMATCH_H
#define _C6C_FNMATCH_H
#define FNM_NOMATCH 1
#define FNM_NOESCAPE 0x01
#define FNM_PATHNAME 0x02
#define FNM_PERIOD 0x04
int fnmatch(const char *pattern, const char *string, int flags);
#endif
