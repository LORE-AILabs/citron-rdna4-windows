/* Cooperative-matrix layout check.
 *
 * Citron's shaders hand-pack cooperative-matrix fragments using the
 * register layout RADV exposes on RDNA4. That layout is driver-defined,
 * so a driver that packs fragments differently would produce wrong
 * answers without any error. This program runs one 16x16x16 multiply
 * with known asymmetric inputs through the standard load/store path,
 * the hand-packed path the engine uses, and the two crosses, in fp16
 * and int8, and compares all 256 elements against a CPU reference.
 *
 * Build (MSYS2 UCRT64, or any Vulkan SDK):
 *   glslc -fshader-stage=compute diagnostics/coopmat-layout-check.comp \
 *         -o coopmat-layout-check.spv
 *   gcc -O2 diagnostics/coopmat-layout-check.c -o coopmat-layout-check \
 *       -lvulkan-1 -lm   (Linux: -lvulkan)
 * Run:
 *   ./coopmat-layout-check coopmat-layout-check.spv [device-id-hex]
 * With no device id it uses the first discrete GPU. Exit status is 0
 * only when every path matches the reference exactly.
 */
#include <vulkan/vulkan.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#define CK(x) do{VkResult r=(x); if(r){printf("VKERR %d at %s\n",r,#x); exit(2);}}while(0)
static uint16_t f2h(float f){ uint32_t x; memcpy(&x,&f,4);
 uint32_t s=(x>>16)&0x8000; int e=((x>>23)&0xff)-112; uint32_t m=x&0x7fffff;
 if(e<=0) return s; if(e>=31) return s|0x7c00; return s|(e<<10)|(m>>13); }
int main(int argc,char**argv){
 if(argc<2){fprintf(stderr,"usage: %s <shader.spv> [device-id-hex]\n",argv[0]);return 2;}
 uint32_t want_id=0;
 if(argc>2){char*end=0; unsigned long v=strtoul(argv[2],&end,16);
  if(!argv[2][0]||*end||v>0xffff){fprintf(stderr,"bad device id: %s\n",argv[2]);return 2;}
  want_id=(uint32_t)v;}
 VkApplicationInfo ai={.sType=VK_STRUCTURE_TYPE_APPLICATION_INFO,.apiVersion=VK_API_VERSION_1_3};
 VkInstanceCreateInfo ici={.sType=VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,.pApplicationInfo=&ai};
 VkInstance inst; CK(vkCreateInstance(&ici,0,&inst));
 uint32_t n=0; vkEnumeratePhysicalDevices(inst,&n,0);
 if(n>8)n=8;
 VkPhysicalDevice devs[8]; vkEnumeratePhysicalDevices(inst,&n,devs);
 VkPhysicalDevice pd=0;
 for(uint32_t i=0;i<n;i++){ VkPhysicalDeviceProperties p; vkGetPhysicalDeviceProperties(devs[i],&p);
   printf("gpu%u %s id=%04x driver=%u.%u.%u api=%u.%u.%u\n",i,p.deviceName,p.deviceID,
    VK_VERSION_MAJOR(p.driverVersion),VK_VERSION_MINOR(p.driverVersion),VK_VERSION_PATCH(p.driverVersion),
    VK_VERSION_MAJOR(p.apiVersion),VK_VERSION_MINOR(p.apiVersion),VK_VERSION_PATCH(p.apiVersion));
   if(want_id){ if(p.deviceID==want_id) pd=devs[i]; }
   else if(!pd && p.deviceType==VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) pd=devs[i]; }
 if(!pd){puts("no matching discrete GPU; pass a device id from the list above");return 2;}
 VkPhysicalDeviceProperties2 p2={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
 VkPhysicalDeviceDriverProperties dr={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
 p2.pNext=&dr; vkGetPhysicalDeviceProperties2(pd,&p2);
 printf("driverID=%d name=%s info=%s\n",dr.driverID,dr.driverName,dr.driverInfo);
 VkPhysicalDeviceLimits*L=&p2.properties.limits;
 printf("maxStorageBufferRange=%u push=%u wgCount=%u,%u,%u wgSize=%u,%u,%u wgInv=%u shared=%u\n",
  L->maxStorageBufferRange,L->maxPushConstantsSize,L->maxComputeWorkGroupCount[0],L->maxComputeWorkGroupCount[1],L->maxComputeWorkGroupCount[2],
  L->maxComputeWorkGroupSize[0],L->maxComputeWorkGroupSize[1],L->maxComputeWorkGroupSize[2],L->maxComputeWorkGroupInvocations,L->maxComputeSharedMemorySize);
 // Gate B memory
 VkPhysicalDeviceMemoryBudgetPropertiesEXT bud={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT};
 VkPhysicalDeviceMemoryProperties2 mp={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_PROPERTIES_2,.pNext=&bud};
 vkGetPhysicalDeviceMemoryProperties2(pd,&mp);
 for(uint32_t i=0;i<mp.memoryProperties.memoryHeapCount;i++)
  printf("heap%u size=%.3fGiB flags=%x budget=%.3fGiB usage=%.3fGiB\n",i,mp.memoryProperties.memoryHeaps[i].size/1073741824.0,mp.memoryProperties.memoryHeaps[i].flags,bud.heapBudget[i]/1073741824.0,bud.heapUsage[i]/1073741824.0);
 for(uint32_t i=0;i<mp.memoryProperties.memoryTypeCount;i++)
  printf("type%u heap=%u flags=%x\n",i,mp.memoryProperties.memoryTypes[i].heapIndex,mp.memoryProperties.memoryTypes[i].propertyFlags);
 uint32_t qn=0; vkGetPhysicalDeviceQueueFamilyProperties(pd,&qn,0);
 VkQueueFamilyProperties q[16]; if(qn>16)qn=16; vkGetPhysicalDeviceQueueFamilyProperties(pd,&qn,q);
 uint32_t fam=UINT32_MAX; for(uint32_t i=0;i<qn;i++){printf("queue%u flags=%x count=%u\n",i,q[i].queueFlags,q[i].queueCount);
  if(q[i].queueFlags&VK_QUEUE_COMPUTE_BIT){ if(fam==UINT32_MAX) fam=i;
   if(!(q[i].queueFlags&VK_QUEUE_GRAPHICS_BIT)) fam=i; }}
 if(fam==UINT32_MAX){puts("no compute queue");return 2;}
 // features like product
 VkPhysicalDeviceCooperativeMatrixFeaturesKHR cm={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR,.cooperativeMatrix=VK_TRUE};
 VkPhysicalDeviceVulkan12Features v12={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,.pNext=&cm,.shaderFloat16=VK_TRUE,.shaderInt8=VK_TRUE,.storageBuffer8BitAccess=VK_TRUE,.vulkanMemoryModel=VK_TRUE,.shaderBufferInt64Atomics=VK_FALSE};
 VkPhysicalDeviceVulkan13Features v13={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,.pNext=&v12,.subgroupSizeControl=VK_TRUE,.computeFullSubgroups=VK_TRUE};
 VkPhysicalDeviceFeatures2 f2={.sType=VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,.pNext=&v13};
 f2.features.sparseBinding=VK_TRUE; f2.features.shaderInt16=VK_TRUE;
 const char*exts[]={VK_KHR_COOPERATIVE_MATRIX_EXTENSION_NAME,VK_EXT_MEMORY_BUDGET_EXTENSION_NAME};
 float pri=1; VkDeviceQueueCreateInfo qi={.sType=VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,.queueFamilyIndex=fam,.queueCount=1,.pQueuePriorities=&pri};
 VkDeviceCreateInfo dci={.sType=VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,.pNext=&f2,.queueCreateInfoCount=1,.pQueueCreateInfos=&qi,.enabledExtensionCount=2,.ppEnabledExtensionNames=exts};
 VkDevice dev; CK(vkCreateDevice(pd,&dci,0,&dev)); puts("device created");
 // buffer requirements gate B
 VkBufferCreateInfo bi={.sType=VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,.size=1<<20,.usage=VK_BUFFER_USAGE_STORAGE_BUFFER_BIT|VK_BUFFER_USAGE_TRANSFER_SRC_BIT|VK_BUFFER_USAGE_TRANSFER_DST_BIT,.sharingMode=VK_SHARING_MODE_EXCLUSIVE};
 VkBuffer tb; CK(vkCreateBuffer(dev,&bi,0,&tb));
 VkMemoryRequirements mr; vkGetBufferMemoryRequirements(dev,tb,&mr);
 printf("buffer memTypeBits=%x align=%llu\n",mr.memoryTypeBits,(unsigned long long)mr.alignment);
 int staging=-1,resident=-1,hostlocal=-1;
 for(uint32_t i=0;i<mp.memoryProperties.memoryTypeCount;i++){ if(!(mr.memoryTypeBits&(1u<<i)))continue;
  VkMemoryPropertyFlags fl=mp.memoryProperties.memoryTypes[i].propertyFlags;
  uint32_t h=mp.memoryProperties.memoryTypes[i].heapIndex;
  int localHeap=!!(mp.memoryProperties.memoryHeaps[h].flags&VK_MEMORY_HEAP_DEVICE_LOCAL_BIT);
  if((fl&(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))==(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)
     && !(fl&VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) && !localHeap && staging<0) staging=i;
  if((fl&VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)&&!(fl&VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)&&resident<0) resident=i;
  if((fl&(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT|VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT))==(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT|VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)&&hostlocal<0) hostlocal=i; }
 printf("GATE_B staging(nonlocal coherent)=%d resident=%d hostVisibleLocal=%d\n",staging,resident,hostlocal);
 // try small allocs each
 int types[3]={staging,resident,hostlocal};
 for(int t=0;t<3;t++){ if(types[t]<0)continue;
  VkMemoryAllocateInfo ma={.sType=VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,.allocationSize=1<<20,.memoryTypeIndex=types[t]};
  VkDeviceMemory m; VkResult r=vkAllocateMemory(dev,&ma,0,&m); printf("alloc1MiB type%d -> %d\n",types[t],r); if(!r)vkFreeMemory(dev,m,0); }
 vkDestroyBuffer(dev,tb,0);
 // data
 static uint32_t w[8192]; float A[16][16],B[16][16]; int IA[16][16],IB[16][16];
 for(int r=0;r<16;r++)for(int k=0;k<16;k++){A[r][k]=((r*5+k*11)%17-8)/4.0f; IA[r][k]=(r*7+k*13)%31-15;}
 for(int k=0;k<16;k++)for(int c=0;c<16;c++){B[k][c]=((k*3+c*7)%15-7)/2.0f; IB[k][c]=(k*11+c*5)%29-14;}
 for(int r=0;r<16;r++)for(int k=0;k<16;k+=2) w[r*8+k/2]=f2h(A[r][k])|(f2h(A[r][k+1])<<16);
 for(int c=0;c<16;c++)for(int k=0;k<16;k+=2) w[128+c*8+k/2]=f2h(B[k][c])|(f2h(B[k+1][c])<<16);
 for(int r=0;r<16;r++)for(int k=0;k<16;k++) w[256+r*4+k/4]|=((uint32_t)(IA[r][k]&0xff))<<(8*(k%4));
 for(int c=0;c<16;c++)for(int k=0;k<16;k++) w[320+c*4+k/4]|=((uint32_t)(IB[k][c]&0xff))<<(8*(k%4));
 double E[16][16]; long IE[16][16];
 for(int r=0;r<16;r++)for(int c=0;c<16;c++){double s=0;long t=0;for(int k=0;k<16;k++){s+=(double)A[r][k]*B[k][c];t+=IA[r][k]*IB[k][c];}E[r][c]=s;IE[r][c]=t;}
 // buffer host visible
 bi.size=sizeof(w); VkBuffer buf; CK(vkCreateBuffer(dev,&bi,0,&buf));
 vkGetBufferMemoryRequirements(dev,buf,&mr);
 int ht=-1;
 for(uint32_t i=0;i<mp.memoryProperties.memoryTypeCount;i++){
  if(!(mr.memoryTypeBits&(1u<<i)))continue;
  VkMemoryPropertyFlags fl=mp.memoryProperties.memoryTypes[i].propertyFlags;
  if((fl&(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))==(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)){ht=i;break;}}
 if(ht<0){puts("no host-visible coherent memory type for the test buffer");return 2;}
 VkMemoryAllocateInfo ma={.sType=VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,.allocationSize=mr.size,.memoryTypeIndex=ht};
 VkDeviceMemory mem; CK(vkAllocateMemory(dev,&ma,0,&mem)); CK(vkBindBufferMemory(dev,buf,mem,0));
 for(int i=1024;i<2560;i++) w[i]=0x7fc0beefu; /* NaN sentinel: unwritten output must fail */
 void*ptr; CK(vkMapMemory(dev,mem,0,sizeof(w),0,&ptr)); memcpy(ptr,w,sizeof(w));
 // shader
 FILE*f=fopen(argv[1],"rb"); if(!f){perror(argv[1]);return 2;}
 fseek(f,0,SEEK_END); long sz=ftell(f); fseek(f,0,SEEK_SET);
 uint32_t*code=malloc(sz); fread(code,1,sz,f); fclose(f);
 VkDescriptorSetLayoutBinding bd={.binding=0,.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,.descriptorCount=1,.stageFlags=VK_SHADER_STAGE_COMPUTE_BIT};
 VkDescriptorSetLayoutCreateInfo dl={.sType=VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,.bindingCount=1,.pBindings=&bd};
 VkDescriptorSetLayout dsl; CK(vkCreateDescriptorSetLayout(dev,&dl,0,&dsl));
 VkPipelineLayoutCreateInfo pl={.sType=VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,.setLayoutCount=1,.pSetLayouts=&dsl};
 VkPipelineLayout layout; CK(vkCreatePipelineLayout(dev,&pl,0,&layout));
 VkShaderModuleCreateInfo sm={.sType=VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,.codeSize=sz,.pCode=code};
 VkShaderModule mod; CK(vkCreateShaderModule(dev,&sm,0,&mod));
 VkSpecializationMapEntry ent={4,0,4}; uint32_t specv=1;
 VkSpecializationInfo spec={1,&ent,4,&specv};
 VkPipelineShaderStageRequiredSubgroupSizeCreateInfo wave={.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_REQUIRED_SUBGROUP_SIZE_CREATE_INFO,.requiredSubgroupSize=32};
 VkComputePipelineCreateInfo pi={.sType=VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,.layout=layout,
  .stage={.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,.pNext=&wave,.stage=VK_SHADER_STAGE_COMPUTE_BIT,.module=mod,.pName="main",.pSpecializationInfo=&spec}};
 VkPipeline pipe; VkResult pr=vkCreateComputePipelines(dev,0,1,&pi,0,&pipe);
 printf("pipeline result=%d\n",pr); if(pr) return 3;
 VkDescriptorPoolSize ps={VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1};
 VkDescriptorPoolCreateInfo dp={.sType=VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,.maxSets=1,.poolSizeCount=1,.pPoolSizes=&ps};
 VkDescriptorPool pool; CK(vkCreateDescriptorPool(dev,&dp,0,&pool));
 VkDescriptorSetAllocateInfo da={.sType=VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,.descriptorPool=pool,.descriptorSetCount=1,.pSetLayouts=&dsl};
 VkDescriptorSet ds; CK(vkAllocateDescriptorSets(dev,&da,&ds));
 VkDescriptorBufferInfo dbi={buf,0,sizeof(w)};
 VkWriteDescriptorSet wr={.sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,.dstSet=ds,.descriptorCount=1,.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,.pBufferInfo=&dbi};
 vkUpdateDescriptorSets(dev,1,&wr,0,0);
 VkCommandPoolCreateInfo cp={.sType=VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,.queueFamilyIndex=fam};
 VkCommandPool cpool; CK(vkCreateCommandPool(dev,&cp,0,&cpool));
 VkCommandBufferAllocateInfo ca={.sType=VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,.commandPool=cpool,.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY,.commandBufferCount=1};
 VkCommandBuffer cb; CK(vkAllocateCommandBuffers(dev,&ca,&cb));
 VkCommandBufferBeginInfo bb={.sType=VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
 vkBeginCommandBuffer(cb,&bb); vkCmdBindPipeline(cb,VK_PIPELINE_BIND_POINT_COMPUTE,pipe);
 vkCmdBindDescriptorSets(cb,VK_PIPELINE_BIND_POINT_COMPUTE,layout,0,1,&ds,0,0);
 vkCmdDispatch(cb,1,1,1);
 VkMemoryBarrier mb={.sType=VK_STRUCTURE_TYPE_MEMORY_BARRIER,
  .srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT,.dstAccessMask=VK_ACCESS_HOST_READ_BIT};
 vkCmdPipelineBarrier(cb,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,1,&mb,0,0,0,0);
 vkEndCommandBuffer(cb);
 VkQueue queue; vkGetDeviceQueue(dev,fam,0,&queue);
 VkSubmitInfo si={.sType=VK_STRUCTURE_TYPE_SUBMIT_INFO,.commandBufferCount=1,.pCommandBuffers=&cb};
 CK(vkQueueSubmit(queue,1,&si,0)); CK(vkQueueWaitIdle(queue));
 memcpy(w,ptr,sizeof(w));
 int failures=0;
 const char*names[4]={"fp std/std","fp manual/manual(product)","fp stdload/manualstore","fp manualload/stdstore"};
 int offs[4]={1024,1280,1536,1792};
 for(int t=0;t<4;t++){int bad=0;double mx=0;int fr=-1,fc=-1;double fv=0;
  for(int r=0;r<16;r++)for(int c=0;c<16;c++){float v;memcpy(&v,&w[offs[t]+r*16+c],4);double d=fabs(v-E[r][c]);if(isfinite(v)&&d>mx)mx=d;if(!isfinite(v)||v!=(float)E[r][c]){if(bad==0){fr=r;fc=c;fv=v;}bad++;}}
  failures+=bad;
  printf("RESULT %s bad=%d/256 maxerr=%g firstbad r%d c%d got=%g exp=%g\n",names[t],bad,mx,fr,fc,fv,fr>=0?E[fr][fc]:0); }
 int ioffs[2]={2048,2304}; const char*inames[2]={"int8 std/std","int8 stdload/manualstore(product)"};
 for(int t=0;t<2;t++){int bad=0,fr=-1,fc=-1;long fv=0;
  for(int r=0;r<16;r++)for(int c=0;c<16;c++){int v=(int)w[ioffs[t]+r*16+c];if(v!=IE[r][c]){if(!bad){fr=r;fc=c;fv=v;}bad++;}}
  failures+=bad;
  printf("RESULT %s bad=%d/256 firstbad r%d c%d got=%ld exp=%ld\n",inames[t],bad,fr,fc,fv,fr>=0?IE[fr][fc]:0); }
 printf("fraglens A=%u acc=%u subgroup=%u iA=%u iacc=%u\n",w[5632],w[5664],w[5696],w[7680],w[7712]);
 if(failures){
  /* Raw fragment contents, so a changed layout can be worked out
   * from what each lane actually holds. */
  puts("RAW A fragment (lane: element values)");
  for(int lane=0;lane<32;lane++){printf("%2d:",lane);
   for(int e=0;e<8;e++){float v;memcpy(&v,&w[4096+lane*16+e],4);printf(" %g",v);}
   puts("");}
  printf("FAIL %d mismatched elements; the hand-packed layout does not match this driver\n",failures);
  return 1;
 }
 puts("PASS all paths match the CPU reference");
 return 0;
}
