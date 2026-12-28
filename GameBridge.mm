#import "GameBridge.h"
#import "FinxOffsets.h"
#import "MemoryReading.h"
#import <objc/runtime.h>
#import <objc/message.h>

static uintptr_t g_ModuleBase = 0;

static BOOL FinxIsAuthVerifiedRuntime(void) {
    Class authCls = objc_getClass("FinxAuthManager");
    if (!authCls) return NO;
    id auth = ((id (*)(id, SEL))objc_msgSend)(authCls, sel_registerName("shared"));
    SEL sel = sel_registerName("isVerified");
    if (!auth || ![auth respondsToSelector:sel]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(auth, sel);
}

void FinxBridgeSetBase(uintptr_t base) {
    g_ModuleBase = base;
}

uintptr_t FinxBridgeGetBase(void) {
    return g_ModuleBase;
}

bool FinxReadBool(uintptr_t address, bool *outValue) {
    return FinxMemReadBool(address, outValue);
}

bool FinxReadFloat(uintptr_t address, float *outValue) {
    return FinxMemReadFloat(address, outValue);
}

BOOL FinxBridgeReadBoolAtOffset(uintptr_t instance, uint32_t offset, BOOL fallback) {
    if (instance == 0) return fallback;
    bool val = false;
    if (!FinxMemReadBool(instance + (uintptr_t)offset, &val)) return fallback;
    return val ? YES : NO;
}

float FinxBridgeReadFloatAtOffset(uintptr_t instance, uint32_t offset, float fallback) {
    if (instance == 0) return fallback;
    float val = 0.0f;
    if (!FinxMemReadFloat(instance + (uintptr_t)offset, &val)) return fallback;
    return val;
}

BOOL FinxBridgeIsPlayerDead(uintptr_t player) {
    return FinxBridgeReadBoolAtOffset(player, FinxOffsets::Player_IsDead, NO);
}

BOOL FinxBridgeIsClientBot(uintptr_t player) {
    return FinxBridgeReadBoolAtOffset(player, FinxOffsets::IsClientBot, NO);
}

BOOL FinxBridgeIsAvatarVisible(uintptr_t avatar) {
    return FinxBridgeReadBoolAtOffset(avatar, FinxOffsets::Avatar_IsVisible, NO);
}

BOOL FinxBridgeIsTeamAvatar(uintptr_t avatarData) {
    return FinxBridgeReadBoolAtOffset(avatarData, FinxOffsets::Avatar_Data_IsTeam, NO);
}

float FinxBridgeGetGameTimer(uintptr_t matchObj) {
    return FinxBridgeReadFloatAtOffset(matchObj, FinxOffsets::GameTimer, 0.0f);
}

void FinxBridgeSyncSettings(BOOL authVerified) {
    if (!authVerified && !FinxIsAuthVerifiedRuntime()) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *switches = [ud dictionaryForKey:@"com.finx.menu.switches.v1"];
    NSDictionary *sliders  = [ud dictionaryForKey:@"com.finx.menu.sliders.v1"];
    (void)switches;
    (void)sliders;
    (void)FinxOffsets::StaticClass;
}
