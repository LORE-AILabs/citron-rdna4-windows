// A/B have the same lane-to-major-coordinate mapping for row-major A and
// column-major B in RADV wave32. Each gfx1201 lane owns eight FP16 values,
// four adjacent packed words. Retain coopMatLoad on other fragment layouts.
// This variant changes only operand loads, not FP16 scaling or K16 order.
#ifdef RDNA4_DIRECT_OPERANDS
#define CITRON_LOAD_FP16(matrix, tile, offset, stride, matrix_layout) \
    do { \
        if (rdna4_fragments!=0u) { \
            uint citron_lane=gl_SubgroupInvocationID; \
            uint citron_base=(offset)+(citron_lane%16u)*(stride); \
            [[unroll]] for(uint citron_pair=0u;citron_pair<matrix.length()/2u;citron_pair++) { \
                f16vec2 citron_values=unpackFloat2x16(tile[citron_base+fragment_inner(citron_lane,2u*citron_pair)/2u]); \
                matrix[2u*citron_pair]=citron_values.x; \
                matrix[2u*citron_pair+1u]=citron_values.y; \
            } \
        } else { \
            coopMatLoad(matrix,tile,offset,stride,matrix_layout); \
        } \
    } while(false)
#else
#define CITRON_LOAD_FP16(matrix, tile, offset, stride, matrix_layout) coopMatLoad(matrix,tile,offset,stride,matrix_layout)
#endif
