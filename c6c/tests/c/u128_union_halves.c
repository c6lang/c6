#include <stdio.h>
typedef unsigned __int128 u128;
typedef unsigned long long u64;
union U { u128 full; struct { u64 lo, hi; }; };
static void dump(const char *t, union U *u) { printf("%s lo=%llx hi=%llx\n", t, u->lo, u->hi); }
static u128 pass(u128 v) { return v; }
static void pr(u128 v) { union U o = { .full = v }; dump("param ", &o); }
int main(void) {
    union U a, b;
    a.lo = 0x1111111111111111ULL; a.hi = 0x2222222222222222ULL;
    dump("src   ", &a);
    b.full = a.full;                     dump("assign", &b);
    union U c = { .full = a.full };      dump("init  ", &c);
    union U d; d.full = pass(a.full);    dump("byval ", &d);
    pr(a.full);
    return 0;
}
