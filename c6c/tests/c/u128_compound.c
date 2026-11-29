#include <stdio.h>
typedef unsigned __int128 u128;
struct fc {
    union {
        struct {
            void *freelist;
            union {
                unsigned long counters;
                struct { unsigned inuse:16; unsigned objects:15; unsigned frozen:1; unsigned oe:1; unsigned on:1; };
            };
        };
        u128 freelist_counters;
    };
};
#define SHOW(t) printf("%-10s fl=%llx ctr=%llx inuse=%u objs=%u fz=%u\n", t, \
    (unsigned long long)(unsigned long)v.freelist, (unsigned long long)v.counters, v.inuse, v.objects, v.frozen)
static void reset(struct fc *v) { v->freelist_counters = 0; v->freelist = (void *)0x1122334455667788ULL; v->counters = 0x00000000deadbeefUL; }
int main(void) {
    struct fc v; struct fc *p = &v;
    reset(p); p->inuse = 5;                    SHOW("set inuse");
    reset(p); p->inuse = 5; p->inuse++;        SHOW("inuse++");
    reset(p); p->objects = 5; p->objects++;    SHOW("objects++");
    reset(p); p->frozen = 1;                   SHOW("set frozen");
    reset(p); p->inuse++;                      SHOW("zero inc");
    reset(p); p->counters += 1;                SHOW("ctr+=");
    reset(p); p->counters |= 0x80000000UL;     SHOW("ctr|=");
    reset(p); v.freelist_counters += 1;        SHOW("u128+=");
    return 0;
}
