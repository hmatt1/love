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

#ifndef LOVE_SYSTEM_IOS_HAPTIC_H
#define LOVE_SYSTEM_IOS_HAPTIC_H

// LOVE
#include "common/config.h"
#include "system/Haptic.h"

#ifdef LOVE_IOS

// C++
#include <cstddef>

namespace love
{
namespace system
{
namespace ios
{

// All of these can be called from any thread, and none of them waits.

/**
 * Whether the device can play Core Haptics patterns.
 **/
bool hasHaptics();

/**
 * Starts the engine and wakes the generators of the ready-made haptics.
 **/
void prepareHaptics();

void playHaptic(love::system::Haptic::Style style, double intensity);

/**
 * Creates a Haptic from a pattern which Haptic::checkPattern has checked.
 **/
love::system::Haptic *newHaptic(const love::system::Haptic::Pattern &pattern);

/**
 * Creates a Haptic from the contents of an .ahap file.
 **/
love::system::Haptic *newHaptic(const void *data, size_t size);

/**
 * Vibrates for the given time, at most 60 seconds. A new vibration replaces
 * the last one, and 0 or less only stops that. If Core Haptics is missing or
 * fails, the system's own vibration takes its place: about 0.5 seconds, which
 * can't be stopped.
 **/
void vibrate(double seconds);

/**
 * Stops all patterns and the vibration. Does nothing if there were none.
 **/
void stopHaptics();

} // ios
} // system
} // love

#endif // LOVE_IOS
#endif // LOVE_SYSTEM_IOS_HAPTIC_H
