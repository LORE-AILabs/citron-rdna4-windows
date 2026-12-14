#include <assert.h>
#include <stdio.h>
#include "../src/kv_sparse_layout.h"

int main(void) {
    const uint64_t a=CITRON_KV_ALIGNMENT;
    CitronKVRange ranges[]={{a,2*a},{4*a,a},{5*a,a}};
    CitronKVBind binds[2*CITRON_KV_MAX_RANGES+1];
    uint32_t count=0;
    uint64_t local=0,host=0;
    assert(citron_kv_partition(7*a-4,7*a,65536,ranges,3,binds,&count,&local,&host));
    assert(count==6 && local==3*a && host==4*a);
    uint64_t end=0,offsets[2]={0,0};
    for (uint32_t i=0;i<count;i++) {
        assert(binds[i].start==end && binds[i].size>0 && binds[i].memory_offset==offsets[binds[i].host]);
        offsets[binds[i].host]+=binds[i].size;
        end+=binds[i].size;
    }
    assert(end==7*a && offsets[0]==local && offsets[1]==host);
    assert(!citron_kv_partition(7*a,7*a,3*a,ranges,3,binds,&count,&local,&host));
    assert(!citron_kv_partition(5*a,5*a,65536,ranges,3,binds,&count,&local,&host));
    assert(!citron_kv_partition(7*a,7*a,65536,ranges,0,binds,&count,&local,&host));
    ranges[1].start=2*a;
    assert(!citron_kv_partition(7*a,7*a,65536,ranges,3,binds,&count,&local,&host));
    ranges[1].start=4*a+4;
    assert(!citron_kv_partition(7*a,7*a,65536,ranges,3,binds,&count,&local,&host));
    ranges[1].start=4*a; ranges[1].size=UINT64_MAX;
    assert(!citron_kv_partition(7*a,7*a,65536,ranges,3,binds,&count,&local,&host));
    puts("sparse KV partition passed");
}
