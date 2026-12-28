#import "MemoryReading.h"
#import <mach/mach.h>
#import <mach/vm_map.h>

bool FinxMemReadBytes(uintptr_t address, void *outBuffer, size_t size) {
    if (address == 0 || outBuffer == NULL || size == 0) return false;
    if (address > UINTPTR_MAX - size) return false;

    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(),
                                         (vm_address_t)address,
                                         (vm_size_t)size,
                                         (vm_address_t)outBuffer,
                                         &outSize);
    return (kr == KERN_SUCCESS && outSize == size);
}

bool FinxMemReadBool(uintptr_t address, bool *outValue) {
    if (!outValue) return false;
    uint8_t raw = 0;
    if (!FinxMemReadBytes(address, &raw, sizeof(raw))) return false;
    *outValue = (raw != 0);
    return true;
}

bool FinxMemReadInt32(uintptr_t address, int32_t *outValue) {
    if (!outValue) return false;
    int32_t raw = 0;
    if (!FinxMemReadBytes(address, &raw, sizeof(raw))) return false;
    *outValue = raw;
    return true;
}

bool FinxMemReadUInt32(uintptr_t address, uint32_t *outValue) {
    if (!outValue) return false;
    uint32_t raw = 0;
    if (!FinxMemReadBytes(address, &raw, sizeof(raw))) return false;
    *outValue = raw;
    return true;
}

bool FinxMemReadFloat(uintptr_t address, float *outValue) {
    if (!outValue) return false;
    float raw = 0.0f;
    if (!FinxMemReadBytes(address, &raw, sizeof(raw))) return false;
    *outValue = raw;
    return true;
}

bool FinxMemReadPointer(uintptr_t address, uintptr_t *outValue) {
    if (!outValue) return false;
    uintptr_t raw = 0;
    if (!FinxMemReadBytes(address, &raw, sizeof(raw))) return false;
    *outValue = raw;
    return true;
}
