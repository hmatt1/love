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

// LOVE
#include "Haptic.h"
#include "common/Exception.h"

// C++
#include <algorithm>
#include <cmath>

namespace love
{
namespace system
{

love::Type Haptic::type("Haptic", &Object::type);

static double checkFinite(double value, const char *what)
{
	if (!std::isfinite(value))
		throw love::Exception("Invalid haptic %s: the number must be finite.", what);
	return value;
}

static double checkClamped(double value, double minv, double maxv, const char *what)
{
	return std::min(std::max(checkFinite(value, what), minv), maxv);
}

static double checkNotNegative(double value, const char *what)
{
	return std::max(checkFinite(value, what), 0.0);
}

Haptic::Haptic()
{
}

Haptic::~Haptic()
{
}

void Haptic::checkPattern(Pattern &pattern)
{
	if (pattern.events.empty())
		throw love::Exception("A haptic pattern needs at least one event.");

	for (Event &e : pattern.events)
	{
		e.time = checkNotNegative(e.time, "event time");
		e.duration = checkNotNegative(e.duration, "event duration");

		// Core Haptics would play a continuous event of length 0 without end.
		if (e.type == EVENT_CONTINUOUS && e.duration <= 0.0)
			throw love::Exception("A continuous haptic event needs a duration of more than 0 seconds.");

		e.duration = std::min(e.duration, (double) MAX_EVENT_DURATION);
		e.intensity = checkClamped(e.intensity, 0.0, 1.0, "event intensity");
		e.sharpness = checkClamped(e.sharpness, 0.0, 1.0, "event sharpness");
		e.attack = checkClamped(e.attack, 0.0, 1.0, "event attack");
		e.decay = checkClamped(e.decay, 0.0, 1.0, "event decay");
		e.release = checkClamped(e.release, 0.0, 1.0, "event release");
	}

	for (Curve &c : pattern.curves)
	{
		if (c.points.empty())
			throw love::Exception("A haptic curve needs at least one point.");

		c.time = checkNotNegative(c.time, "curve time");

		double minv = c.parameter == PARAMETER_INTENSITY ? 0.0 : -1.0;
		double last = 0.0;

		for (CurvePoint &p : c.points)
		{
			p.time = checkNotNegative(p.time, "curve point time");
			p.value = checkClamped(p.value, minv, 1.0, "curve point value");

			if (p.time < last)
				throw love::Exception("The points of a haptic curve must be in the order of their times.");

			last = p.time;
		}
	}
}

void Haptic::play(double delay)
{
	start(checkNotNegative(delay, "delay"));
}

void Haptic::start(double /*delay*/)
{
}

void Haptic::stop()
{
}

void Haptic::pause()
{
}

void Haptic::resume()
{
}

bool Haptic::isPlaying() const
{
	return false;
}

void Haptic::update(const Settings &/*settings*/)
{
}

void Haptic::setLooping(bool loop, double length)
{
	length = checkNotNegative(length, "loop length");

	thread::Lock lock(mutex);
	settings.looping = loop;
	settings.loopLength = length;
	update(settings);
}

bool Haptic::isLooping() const
{
	thread::Lock lock(mutex);
	return settings.looping;
}

void Haptic::setRate(double rate)
{
	if (checkFinite(rate, "rate") <= 0.0)
		throw love::Exception("Invalid haptic rate: the number must be more than 0.");

	rate = checkClamped(rate, MIN_RATE, MAX_RATE, "rate");

	thread::Lock lock(mutex);
	settings.rate = rate;
	update(settings);
}

double Haptic::getRate() const
{
	thread::Lock lock(mutex);
	return settings.rate;
}

void Haptic::setIntensity(double intensity)
{
	intensity = checkClamped(intensity, 0.0, 1.0, "intensity");

	thread::Lock lock(mutex);
	settings.intensity = intensity;
	update(settings);
}

double Haptic::getIntensity() const
{
	thread::Lock lock(mutex);
	return settings.intensity;
}

void Haptic::setSharpness(double sharpness)
{
	sharpness = checkClamped(sharpness, -1.0, 1.0, "sharpness");

	thread::Lock lock(mutex);
	settings.sharpness = sharpness;
	update(settings);
}

double Haptic::getSharpness() const
{
	thread::Lock lock(mutex);
	return settings.sharpness;
}

STRINGMAP_CLASS_BEGIN(Haptic, Haptic::Style, Haptic::STYLE_MAX_ENUM, style)
{
	{ "light",     Haptic::STYLE_LIGHT     },
	{ "medium",    Haptic::STYLE_MEDIUM    },
	{ "heavy",     Haptic::STYLE_HEAVY     },
	{ "soft",      Haptic::STYLE_SOFT      },
	{ "rigid",     Haptic::STYLE_RIGID     },
	{ "selection", Haptic::STYLE_SELECTION },
	{ "success",   Haptic::STYLE_SUCCESS   },
	{ "warning",   Haptic::STYLE_WARNING   },
	{ "error",     Haptic::STYLE_ERROR     },
}
STRINGMAP_CLASS_END(Haptic, Haptic::Style, Haptic::STYLE_MAX_ENUM, style)

STRINGMAP_CLASS_BEGIN(Haptic, Haptic::EventType, Haptic::EVENT_MAX_ENUM, eventType)
{
	{ "transient",  Haptic::EVENT_TRANSIENT  },
	{ "continuous", Haptic::EVENT_CONTINUOUS },
}
STRINGMAP_CLASS_END(Haptic, Haptic::EventType, Haptic::EVENT_MAX_ENUM, eventType)

STRINGMAP_CLASS_BEGIN(Haptic, Haptic::Parameter, Haptic::PARAMETER_MAX_ENUM, parameter)
{
	{ "intensity", Haptic::PARAMETER_INTENSITY },
	{ "sharpness", Haptic::PARAMETER_SHARPNESS },
	{ "attack",    Haptic::PARAMETER_ATTACK    },
	{ "decay",     Haptic::PARAMETER_DECAY     },
	{ "release",   Haptic::PARAMETER_RELEASE   },
}
STRINGMAP_CLASS_END(Haptic, Haptic::Parameter, Haptic::PARAMETER_MAX_ENUM, parameter)

} // system
} // love
