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

#ifndef LOVE_SYSTEM_HAPTIC_H
#define LOVE_SYSTEM_HAPTIC_H

// LOVE
#include "common/config.h"
#include "common/Object.h"
#include "common/StringMap.h"
#include "thread/threads.h"

// C++
#include <vector>

namespace love
{
namespace system
{

/**
 * A haptic pattern which can be played. This base class checks and stores
 * everything but plays nothing: it's what platforms without haptics use.
 **/
class Haptic : public Object
{
public:

	static love::Type type;

	// The ready-made haptics of the system.
	enum Style
	{
		STYLE_LIGHT,
		STYLE_MEDIUM,
		STYLE_HEAVY,
		STYLE_SOFT,
		STYLE_RIGID,
		STYLE_SELECTION,
		STYLE_SUCCESS,
		STYLE_WARNING,
		STYLE_ERROR,
		STYLE_MAX_ENUM
	};

	enum EventType
	{
		EVENT_TRANSIENT,
		EVENT_CONTINUOUS,
		EVENT_MAX_ENUM
	};

	// What a curve can change while a pattern plays.
	enum Parameter
	{
		PARAMETER_INTENSITY,
		PARAMETER_SHARPNESS,
		PARAMETER_ATTACK,
		PARAMETER_DECAY,
		PARAMETER_RELEASE,
		PARAMETER_MAX_ENUM
	};

	struct Event
	{
		EventType type = EVENT_TRANSIENT;
		double time = 0.0;
		double duration = 0.0;
		double intensity = 1.0;
		double sharpness = 0.5;

		// Only used by continuous events.
		double attack = 0.0;
		double decay = 0.0;
		double release = 0.0;
		bool sustained = true;
	};

	struct CurvePoint
	{
		double time = 0.0;
		double value = 0.0;
	};

	struct Curve
	{
		Parameter parameter = PARAMETER_INTENSITY;
		double time = 0.0;
		std::vector<CurvePoint> points;
	};

	struct Pattern
	{
		std::vector<Event> events;
		std::vector<Curve> curves;
	};

	// The longest continuous event Core Haptics plays, in seconds.
	static const int MAX_EVENT_DURATION = 30;

	// Core Haptics takes any rate above 0. Beyond these nothing useful is left
	// of a pattern, and at some point the number doesn't fit into a float.
	static constexpr double MIN_RATE = 0.1;
	static constexpr double MAX_RATE = 10.0;

	Haptic();
	virtual ~Haptic();

	/**
	 * Throws an exception if the pattern can't be played, and clamps values to
	 * the ranges Core Haptics allows:
	 * time (of events, curves and points): 0 or more.
	 * duration: at most 30 seconds.
	 * intensity, sharpness, attack, decay and release of an event: [0, 1].
	 * Points of an intensity curve: [0, 1], of all other curves: [-1, 1].
	 **/
	static void checkPattern(Pattern &pattern);

	/**
	 * Plays the pattern from its start, also if it's playing or paused.
	 * @param delay Seconds to wait first. Negative values are clamped to 0.
	 **/
	void play(double delay);

	virtual void stop();
	virtual void pause();
	virtual void resume();
	virtual bool isPlaying() const;

	/**
	 * @param length Seconds after which the pattern starts again. 0 is the
	 *        length of the pattern itself. Negative values are clamped to 0.
	 **/
	void setLooping(bool loop, double length);
	bool isLooping() const;

	/**
	 * Sets the speed, which must be more than 0. Clamped to [0.1, 10].
	 **/
	void setRate(double rate);
	double getRate() const;

	/**
	 * Multiplies the intensity of all events. Clamped to [0, 1].
	 **/
	void setIntensity(double intensity);
	double getIntensity() const;

	/**
	 * Is added to the sharpness of all events. Clamped to [-1, 1].
	 **/
	void setSharpness(double sharpness);
	double getSharpness() const;

	STRINGMAP_CLASS_DECLARE(Style);
	STRINGMAP_CLASS_DECLARE(EventType);
	STRINGMAP_CLASS_DECLARE(Parameter);

protected:

	struct Settings
	{
		bool looping = false;
		double loopLength = 0.0;
		double rate = 1.0;
		double intensity = 1.0;
		double sharpness = 0.0;
	};

	virtual void start(double delay);

	// Called when the settings have changed, with the lock still held: the last
	// call always has the newest settings. It must not call the methods above.
	virtual void update(const Settings &settings);

private:

	// A Haptic can be used by several threads.
	love::thread::MutexRef mutex;
	Settings settings;

}; // Haptic

} // system
} // love

#endif // LOVE_SYSTEM_HAPTIC_H
