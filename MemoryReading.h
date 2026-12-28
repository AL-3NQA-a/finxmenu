#ifndef MEMORYREADING_H
#define MEMORYREADING_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

bool FinxMemReadBytes(uintptr_t address, void *outBuffer, size_t size);
bool FinxMemReadBool(uintptr_t address, bool *outValue);
bool FinxMemReadInt32(uintptr_t address, int32_t *outValue);
bool FinxMemReadUInt32(uintptr_t address, uint32_t *outValue);
bool FinxMemReadFloat(uintptr_t address, float *outValue);
bool FinxMemReadPointer(uintptr_t address, uintptr_t *outValue);

#ifdef __cplusplus
}
#endif

#endif // MEMORYREADING_H
