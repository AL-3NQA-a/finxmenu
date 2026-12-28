#ifndef GAMEBRIDGE_H
#define GAMEBRIDGE_H

// extern "C" for base management
#ifdef __cplusplus
extern "C" {
#endif

// Safe reading functions
// Reads a bool value from a memory address, returns true if successful
bool FinxReadBool(uint32_t address);

// Reads a float value from a memory address, returns true if successful
bool FinxReadFloat(uint32_t address, float* outValue);

// Sync settings from NSUserDefaults after authentication verification
// authVerified: whether authentication was verified
void FinxBridgeSyncSettings(BOOL authVerified);

#ifdef __cplusplus
}
#endif

#endif // GAMEBRIDGE_H
