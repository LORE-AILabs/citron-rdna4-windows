/* Test-only Vulkan interposer. Never link into or package with the engine.
 * Each arm is consumed exactly once; no actual VRAM pressure is generated. */
#define _POSIX_C_SOURCE 200809L
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned long last_case, calls;

/* File format: unique positive case number, operation, ordinal, VkResult.
 * The driver publishes a complete file by atomic rename between requests. */
static int inject(const char *operation, VkResult *result)
{
    const char *path = getenv("CITRON_GPU_RECOVERY_ARM");
    if (!path || !*path) return 0;
    pthread_mutex_lock(&lock);
    FILE *file = fopen(path, "r");
    unsigned long id, ordinal;
    char op[16], extra;
    int status;
    int hit = 0;
    if (file) {
        int fields = fscanf(file, "%lu %15s %lu %d %c",
                            &id, op, &ordinal, &status, &extra);
        fclose(file);
        if (fields == 4 && id && ordinal && id >= last_case) {
            if (id != last_case) {
                last_case = id;
                calls = 0;
            }
            if (!strcmp(op, operation) && ++calls == ordinal) {
                /* A failed unlink must not silently inject a second fault. */
                if (unlink(path) != 0) abort();
                *result = (VkResult)status;
                fprintf(stderr, "citron recovery injection case=%lu op=%s ordinal=%lu status=%d\n",
                        id, op, ordinal, status);
                hit = 1;
            }
        }
    }
    pthread_mutex_unlock(&lock);
    return hit;
}

static void *real_symbol(const char *name)
{
    void *symbol = dlsym(RTLD_NEXT, name);
    if (!symbol) {
        fprintf(stderr, "citron recovery missing Vulkan symbol: %s\n", name);
        abort();
    }
    return symbol;
}

VKAPI_ATTR void VKAPI_CALL vkGetPhysicalDeviceMemoryProperties2(
    VkPhysicalDevice device, VkPhysicalDeviceMemoryProperties2 *props)
{
    PFN_vkGetPhysicalDeviceMemoryProperties2 real =
        (PFN_vkGetPhysicalDeviceMemoryProperties2)real_symbol("vkGetPhysicalDeviceMemoryProperties2");
    real(device, props);
    for (VkBaseOutStructure *p = props->pNext; p; p = p->pNext) {
        if (p->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT) {
            VkResult ignored;
            if (inject("guard", &ignored)) {
                VkPhysicalDeviceMemoryBudgetPropertiesEXT *budget = (void *)p;
                for (uint32_t i = 0; i < props->memoryProperties.memoryHeapCount; ++i)
                    budget->heapBudget[i] = budget->heapUsage[i];
            }
            break;
        }
    }
}

VKAPI_ATTR VkResult VKAPI_CALL vkAllocateMemory(
    VkDevice device, const VkMemoryAllocateInfo *info,
    const VkAllocationCallbacks *callbacks, VkDeviceMemory *memory)
{
    VkResult result;
    if (inject("allocate", &result)) {
        *memory = VK_NULL_HANDLE;
        return result;
    }
    PFN_vkAllocateMemory real = (PFN_vkAllocateMemory)real_symbol("vkAllocateMemory");
    return real(device, info, callbacks, memory);
}

VKAPI_ATTR VkResult VKAPI_CALL vkBindBufferMemory(
    VkDevice device, VkBuffer buffer, VkDeviceMemory memory, VkDeviceSize offset)
{
    VkResult result;
    if (inject("bind", &result)) return result;
    PFN_vkBindBufferMemory real = (PFN_vkBindBufferMemory)real_symbol("vkBindBufferMemory");
    return real(device, buffer, memory, offset);
}

VKAPI_ATTR VkResult VKAPI_CALL vkMapMemory(
    VkDevice device, VkDeviceMemory memory, VkDeviceSize offset,
    VkDeviceSize size, VkMemoryMapFlags flags, void **data)
{
    VkResult result;
    if (inject("map", &result)) {
        *data = NULL;
        return result;
    }
    PFN_vkMapMemory real = (PFN_vkMapMemory)real_symbol("vkMapMemory");
    return real(device, memory, offset, size, flags, data);
}
