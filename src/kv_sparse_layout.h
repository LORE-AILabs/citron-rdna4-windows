#ifndef CITRON_KV_SPARSE_LAYOUT_H
#define CITRON_KV_SPARSE_LAYOUT_H
#include <stdint.h>
#include <stddef.h>

#define CITRON_KV_ALIGNMENT (UINT64_C(2) * 1024 * 1024)
#define CITRON_KV_MAX_RANGES 128u

typedef struct { uint64_t start, size; } CitronKVRange;
typedef struct { uint64_t start, size, memory_offset; int host; } CitronKVBind;

/* Every byte of the sparse resource must be bound, including padding.
 * Caller provides 2*count+1 slots. No host range can contain non-K/V bytes. */
static inline int citron_kv_partition(uint64_t bytes, uint64_t padded, uint64_t alignment,
                                     const CitronKVRange *ranges, uint32_t count,
                                     CitronKVBind *binds, uint32_t *bind_count,
                                     uint64_t *local, uint64_t *host) {
    if (!bytes || padded < bytes || !alignment || CITRON_KV_ALIGNMENT % alignment ||
        padded % alignment || !ranges || !count || count > CITRON_KV_MAX_RANGES ||
        !binds || !bind_count || !local || !host) return 0;
    uint64_t cursor=0, l=0, h=0;
    uint32_t n=0;
    for (uint32_t i=0;i<count;i++) {
        uint64_t start=ranges[i].start, size=ranges[i].size;
        if (start < cursor || start > bytes || !size || size > bytes-start ||
            start % CITRON_KV_ALIGNMENT || size % CITRON_KV_ALIGNMENT) return 0;
        if (start>cursor) {
            binds[n++]=(CitronKVBind){cursor,start-cursor,l,0};
            l+=start-cursor;
        }
        binds[n++]=(CitronKVBind){start,size,h,1};
        h+=size;
        cursor=start+size;
    }
    if (cursor<padded) {
        binds[n++]=(CitronKVBind){cursor,padded-cursor,l,0};
        l+=padded-cursor;
    }
    if (!l || !h) return 0;
    *bind_count=n; *local=l; *host=h;
    return 1;
}
#endif
