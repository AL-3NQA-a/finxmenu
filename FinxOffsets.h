#ifndef FINXOFFSETS_H
#define FINXOFFSETS_H

#include <cstdint>

namespace FinxOffsets {
    inline constexpr uint32_t StaticClass                        = 0x5C;
    inline constexpr uint32_t MatchStatus                        = 0x100;
    inline constexpr uint32_t GameTimer                          = 0x18;
    inline constexpr uint32_t FixedDeltaTime                     = 0x2C;
    inline constexpr uint32_t Player_IsDead                      = 0x6C;
    inline constexpr uint32_t Player_Data                        = 0x78;
    inline constexpr uint32_t Avatar_IsVisible                   = 0x109;
    inline constexpr uint32_t Avatar_Data                        = 0x28;
    inline constexpr uint32_t Avatar_Data_IsTeam                 = 0x10;
    inline constexpr uint32_t MainCameraTransform                = 0x460;
    inline constexpr uint32_t m_CurrentAimRotation               = 0x1C94;
    inline constexpr uint32_t m_AuxAimResetTime                  = 0xF00;
    inline constexpr uint32_t LastAimingInfoFromWeaponAdjusted = 0xF28;
    inline constexpr uint32_t NoReload                           = 0x111;
    inline constexpr uint32_t IsClientBot                        = 0x518;
}

#endif // FINXOFFSETS_H
