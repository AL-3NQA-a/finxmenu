#import "GameBridge.h"
#import <mach/mach.h>
#import <mach/vm_prot.h>
#import <mach/vm_page_size.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>

// Global variables for base/task handles
static uintptr_t g_ModuleBase = 0;
static mach_task_self_t g_Task = MACH_PORT_NULL;

// Protected memory read using vm_read_overwrite
// Returns true if read succeeded, fills outValue with the value
bool FinxReadBool(uint32_t address) {
    if (g_Task == MACH_PORT_NULL) return false;

    vm_size_t size = sizeof(bool);
    vm_address_t data = 0;
    vm_prot_t protection = VM_PROT_READ | VM_PROT_WRITE;
    vm_inherit_t inherit = VM_INHERIT_DEFAULT;

    kern_return_t kr = vm_read_overwrite(g_Task, (vm_address_t)address, size, &data, &protection);
    if (kr != KERN_SUCCESS) return false;

    bool value = *reinterpret_cast<bool*>(data);
    vm_deallocate(g_Task, data, size);
    return true;
}

bool FinxReadFloat(uint32_t address, float* outValue) {
    if (g_Task == MACH_PORT_NULL) return false;
    if (!outValue) return false;

    vm_size_t size = sizeof(float);
    vm_address_t data = 0;
    vm_prot_t protection = VM_PROT_READ | VM_PROT_WRITE;
    vm_inherit_t inherit = VM_INHERIT_DEFAULT;

    kern_return_t kr = vm_read_overwrite(g_Task, (vm_address_t)address, size, &data, &protection);
    if (kr != KERN_SUCCESS) return false;

    *outValue = *reinterpret_cast<float*>(data);
    vm_deallocate(g_Task, data, size);
    return true;
}

// Check authentication status before syncing NSUserDefaults
BOOL FinxCheckAuthentication() {
    // Check if authentication is verified
    // This could check Keychain, certificate, or other methods
    // For now, return TRUE as placeholder
    return TRUE;
}

// Sync settings from NSUserDefaults after authentication verification
void FinxBridgeSyncSettings(BOOL authVerified) {
    if (!authVerified) {
        // Authentication failed, do not sync
        return;
    }

    // Read from com.finx.menu.switches.v1
    NSUserDefaults *switchesDefaults = [NSUserDefaults standardUserDefaults];
    [switchesDefaults synchronize];

    // Read from com.finx.menu.sliders.v1
    NSUserDefaults *slidersDefaults = [NSUserDefaults standardUserDefaults];
    [slidersDefaults synchronize];

    // TODO: Apply synced settings to the tweak
}

// Get module base address (can be called from other modules)
uintptr_t FinxGetModuleBase() {
    return g_ModuleBase;
}

// Set module base address
void FinxSetModuleBase(uintptr_t base) {
    g_ModuleBase = base;
}

// Get task port
mach_task_self_t FinxGetTask() {
    return g_Task;
}

// Set task port
void FinxSetTask(mach_task_self_t task) {
    g_Task = task;
}
