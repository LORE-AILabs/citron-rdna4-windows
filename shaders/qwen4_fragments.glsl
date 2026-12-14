// RADV wave32 16x16 KHR cooperative matrix register layout. This is not
// portable to arbitrary Vulkan drivers. The native GPU policy sets ID 4
// only for gfx1201; the default retains the gfx11 layout.
layout(constant_id=4) const uint rdna4_fragments=0;
uint fragment_row(uint lane, uint element) {
    return rdna4_fragments!=0 ? element+(lane/16)*8 : 2*element+lane/16;
}
uint fragment_inner(uint lane, uint element) {
    return rdna4_fragments!=0 ? element+(lane/16)*8 : element;
}
