/**
 * Copyright (c) 2006-2026 LOVE Development Team
 *
 * This software is provided 'as-is', without any express or implied
 * warranty.  In no event will the authors be held liable for any damages
 * arising from the use of this software.
 *
 * Permission is granted to anyone to use this software for any purpose,
 * including commercial applications, and to alter it and redistribute it
 * freely, subject to the following restrictions:
 *
 * 1. The origin of this software must not be misrepresented; you must not
 *    claim that you wrote the original software. If you use this software
 *    in a product, an acknowledgment in the product documentation would be
 *    appreciated but is not required.
 * 2. Altered source versions must be plainly marked as such, and must not be
 *    misrepresented as being the original software.
 * 3. This notice may not be removed or altered from any source distribution.
 *
 * ALTERED VERSION: this file is not part of the original LOVE. It was added
 * in the fork https://github.com/hmatt1/love (haptics for iOS).
 **/

#ifndef LOVE_SYSTEM_WRAP_HAPTIC_H
#define LOVE_SYSTEM_WRAP_HAPTIC_H

// LOVE
#include "Haptic.h"
#include "common/runtime.h"

namespace love
{
namespace system
{

/**
 * Reads a pattern from a Lua table. Throws a love::Exception if something in
 * the table has the wrong type or an unknown name. It doesn't check the
 * numbers, Haptic::checkPattern does.
 **/
void luax_readhapticpattern(lua_State *L, int idx, Haptic::Pattern &pattern);

Haptic *luax_checkhaptic(lua_State *L, int idx);
extern "C" int luaopen_haptic(lua_State *L);

} // system
} // love

#endif // LOVE_SYSTEM_WRAP_HAPTIC_H
