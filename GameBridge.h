#ifndef GAMEBRIDGE_H
#define GAMEBRIDGE_H

#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void FinxBridgeSetBase(uintptr_t base);
uintptr_t FinxBridgeGetBase(void);

bool FinxReadBool(uintptr_t address, bool *outValue);
bool FinxReadFloat(uintptr_t address, float *outValue);

BOOL FinxBridgeReadBoolAtOffset(uintptr_t instance, uint32_t offset, BOOL fallback);
float FinxBridgeReadFloatAtOffset(uintptr_t instance, uint32_t offset, float fallback);

BOOL FinxBridgeIsPlayerDead(uintptr_t player);
BOOL FinxBridgeIsClientBot(uintptr_t player);
BOOL FinxBridgeIsAvatarVisible(uintptr_t avatar);
BOOL FinxBridgeIsTeamAvatar(uintptr_t avatarData);
float FinxBridgeGetGameTimer(uintptr_t matchObj);

void FinxBridgeSyncSettings(BOOL authVerified);

#ifdef __cplusplus
}
#endif

#endif // GAMEBRIDGE_H
