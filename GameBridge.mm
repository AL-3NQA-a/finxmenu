#import "GameBridge.h"
#import "FinxOffsets.h"
#import <mach/mach.h>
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

static BOOL FinxReadBytesSafe(uintptr_t address, void *buffer, size_t size) {
    if (address == 0 || buffer == NULL || size == 0) return NO;
    if (address > UINTPTR_MAX - size) return NO;

    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(),
                                         (vm_address_t)address,
                                         (vm_size_t)size,
                                         (vm_address_t)buffer,
                                         &outSize);
    return (kr == KERN_SUCCESS && outSize == size);
}

void FinxBridgeSetBase(uintptr_t base) {
    g_ModuleBase = base;
}

uintptr_t FinxBridgeGetBase(void) {
    return g_ModuleBase;
}

bool FinxReadBool(uintptr_t address, bool *outValue) {
    if (!outValue) return false;
    uint8_t raw = 0;
    if (!FinxReadBytesSafe(address, &raw, sizeof(raw))) return false;
    *outValue = (raw != 0);
    return true;
}

bool FinxReadFloat(uintptr_t address, float *outValue) {
    if (!outValue) return false;
    float raw = 0.0f;
    if (!FinxReadBytesSafe(address, &raw, sizeof(raw))) return false;
    *outValue = raw;
    return true;
}

BOOL FinxBridgeReadBoolAtOffset(uintptr_t instance, uint32_t offset, BOOL fallback) {
    if (instance == 0) return fallback;
    bool val = false;
    if (!FinxReadBool(instance + (uintptr_t)offset, &val)) return fallback;
    return val ? YES : NO;
}

float FinxBridgeReadFloatAtOffset(uintptr_t instance, uint32_t offset, float fallback) {
    if (instance == 0) return fallback;
    float val = 0.0f;
    if (!FinxReadFloat(instance + (uintptr_t)offset, &val)) return fallback;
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
