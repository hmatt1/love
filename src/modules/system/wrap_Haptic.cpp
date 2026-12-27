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
#include "wrap_Haptic.h"
#include "common/Exception.h"

// C++
#include <cmath>
#include <initializer_list>
#include <string>

namespace love
{
namespace system
{

// The functions which read the table throw exceptions instead of calling
// luaL_error, because that would skip the destructors of the vectors. For the
// same reason they only use raw access: a metamethod could raise an error.

static void checkTable(lua_State *L, int idx, const std::string &what)
{
	if (!lua_istable(L, idx))
		throw love::Exception("Invalid %s: table expected, got %s.", what.c_str(), luaL_typename(L, idx));
}

/**
 * Pushes a field without calling metamethods, which could raise an error.
 **/
static void rawGetField(lua_State *L, int idx, const char *key)
{
	lua_pushstring(L, key);
	lua_rawget(L, idx);
}

/**
 * Checks that a table has no other fields than these, and if it's a list, that
 * its entries are numbered from 1 without gaps.
 * @return The number of entries in the list.
 **/
static int checkFields(lua_State *L, int idx, const std::string &what, bool list, std::initializer_list<const char *> fields)
{
	int length = list ? (int) luax_objlen(L, idx) : 0;
	int count = 0;

	lua_pushnil(L);
	while (lua_next(L, idx))
	{
		lua_pop(L, 1); // Only the key matters.

		if (list && lua_type(L, -1) == LUA_TNUMBER)
		{
			// All keys are different, so if each is one of 1 to length and
			// there are that many, none is missing.
			double key = lua_tonumber(L, -1);
			if (key < 1.0 || key > (double) length || key != std::floor(key))
				throw love::Exception("Invalid %s: entry %g isn't part of the list, which must go from 1 up without gaps.", what.c_str(), key);

			count++;
			continue;
		}

		bool known = false;
		std::string name = luaL_typename(L, -1);

		if (lua_type(L, -1) == LUA_TSTRING)
		{
			name = lua_tostring(L, -1);
			for (const char *field : fields)
				known = known || name == field;
		}

		if (!known)
			throw love::Exception("Invalid %s: unknown field '%s'.", what.c_str(), name.c_str());
	}

	if (count != length)
		throw love::Exception("Invalid %s: the list has gaps.", what.c_str());

	return count;
}

static double readNumber(lua_State *L, int idx, const std::string &what, const char *key, double defaultvalue)
{
	rawGetField(L, idx, key);

	double value = defaultvalue;
	if (lua_type(L, -1) == LUA_TNUMBER)
		value = lua_tonumber(L, -1);
	else if (!lua_isnil(L, -1))
		throw love::Exception("Invalid %s: '%s' must be a number, got %s.", what.c_str(), key, luaL_typename(L, -1));

	lua_pop(L, 1);
	return value;
}

template <typename T>
static T readConstant(lua_State *L, int idx, const std::string &what, const char *key)
{
	rawGetField(L, idx, key);

	T value;
	if (lua_type(L, -1) != LUA_TSTRING)
		throw love::Exception("Invalid %s: '%s' must be a string, got %s.", what.c_str(), key, luaL_typename(L, -1));

	if (!Haptic::getConstant(lua_tostring(L, -1), value))
	{
		std::string names;
		for (const std::string &name : Haptic::getConstants(T()))
			names += (names.empty() ? "'" : ", '") + name + "'";

		throw love::Exception("Invalid %s: unknown %s '%s', expected one of: %s", what.c_str(), key, lua_tostring(L, -1), names.c_str());
	}

	lua_pop(L, 1);
	return value;
}

static Haptic::Event readEvent(lua_State *L, int idx, const std::string &what)
{
	checkTable(L, idx, what);
	checkFields(L, idx, what, false, { "type", "time", "duration", "intensity", "sharpness", "attack", "decay", "release", "sustained" });

	Haptic::Event e;
	e.type = readConstant<Haptic::EventType>(L, idx, what, "type");
	e.time = readNumber(L, idx, what, "time", e.time);
	e.duration = readNumber(L, idx, what, "duration", e.duration);
	e.intensity = readNumber(L, idx, what, "intensity", e.intensity);
	e.sharpness = readNumber(L, idx, what, "sharpness", e.sharpness);
	e.attack = readNumber(L, idx, what, "attack", e.attack);
	e.decay = readNumber(L, idx, what, "decay", e.decay);
	e.release = readNumber(L, idx, what, "release", e.release);

	rawGetField(L, idx, "duration");
	if (e.type == Haptic::EVENT_CONTINUOUS && lua_isnil(L, -1))
		throw love::Exception("Invalid %s: a continuous event needs a 'duration'.", what.c_str());
	lua_pop(L, 1);

	rawGetField(L, idx, "sustained");
	if (lua_isboolean(L, -1))
		e.sustained = luax_toboolean(L, -1);
	else if (!lua_isnil(L, -1))
		throw love::Exception("Invalid %s: 'sustained' must be a boolean, got %s.", what.c_str(), luaL_typename(L, -1));
	lua_pop(L, 1);

	return e;
}

static double readPointNumber(lua_State *L, int idx, int i, const std::string &what)
{
	lua_rawgeti(L, idx, i);
	if (lua_type(L, -1) != LUA_TNUMBER)
		throw love::Exception("Invalid %s: a point must be { time, value }, two numbers.", what.c_str());

	double value = lua_tonumber(L, -1);
	lua_pop(L, 1);
	return value;
}

static Haptic::Curve readCurve(lua_State *L, int idx, const std::string &what)
{
	checkTable(L, idx, what);
	int count = checkFields(L, idx, what, true, { "parameter", "time" });

	Haptic::Curve c;
	c.parameter = readConstant<Haptic::Parameter>(L, idx, what, "parameter");
	c.time = readNumber(L, idx, what, "time", c.time);

	for (int i = 1; i <= count; i++)
	{
		lua_rawgeti(L, idx, i);
		int pidx = lua_gettop(L);

		std::string pwhat = what + ", point " + std::to_string(i);
		checkTable(L, pidx, pwhat);
		if (checkFields(L, pidx, pwhat, true, {}) != 2)
			throw love::Exception("Invalid %s: a point must be { time, value }, two numbers.", pwhat.c_str());

		Haptic::CurvePoint p;
		p.time = readPointNumber(L, pidx, 1, pwhat);
		p.value = readPointNumber(L, pidx, 2, pwhat);
		c.points.push_back(p);

		lua_pop(L, 1);
	}

	return c;
}

void luax_readhapticpattern(lua_State *L, int idx, Haptic::Pattern &pattern)
{
	if (!lua_checkstack(L, 10))
		throw love::Exception("Out of Lua stack space.");

	checkTable(L, idx, "haptic pattern");
	int count = checkFields(L, idx, "haptic pattern", true, { "curves" });

	for (int i = 1; i <= count; i++)
	{
		lua_rawgeti(L, idx, i);
		pattern.events.push_back(readEvent(L, lua_gettop(L), "haptic event " + std::to_string(i)));
		lua_pop(L, 1);
	}

	rawGetField(L, idx, "curves");
	if (!lua_isnil(L, -1))
	{
		int cidx = lua_gettop(L);
		checkTable(L, cidx, "haptic curves");
		count = checkFields(L, cidx, "haptic curves", true, {});

		for (int i = 1; i <= count; i++)
		{
			lua_rawgeti(L, cidx, i);
			pattern.curves.push_back(readCurve(L, lua_gettop(L), "haptic curve " + std::to_string(i)));
			lua_pop(L, 1);
		}
	}
	lua_pop(L, 1);
}

Haptic *luax_checkhaptic(lua_State *L, int idx)
{
	return luax_checktype<Haptic>(L, idx);
}

int w_Haptic_play(lua_State *L)
{
	Haptic *h = luax_checkhaptic(L, 1);
	double delay = luaL_optnumber(L, 2, 0.0);
	luax_catchexcept(L, [&]() { h->play(delay); });
	return 0;
}

int w_Haptic_stop(lua_State *L)
{
	luax_checkhaptic(L, 1)->stop();
	return 0;
}

int w_Haptic_pause(lua_State *L)
{
	luax_checkhaptic(L, 1)->pause();
	return 0;
}

int w_Haptic_resume(lua_State *L)
{
	luax_checkhaptic(L, 1)->resume();
	return 0;
}

int w_Haptic_isPlaying(lua_State *L)
{
	luax_pushboolean(L, luax_checkhaptic(L, 1)->isPlaying());
	return 1;
}

int w_Haptic_setLooping(lua_State *L)
{
	Haptic *h = luax_checkhaptic(L, 1);
	bool loop = luax_checkboolean(L, 2);
	double length = luaL_optnumber(L, 3, 0.0);
	luax_catchexcept(L, [&]() { h->setLooping(loop, length); });
	return 0;
}

int w_Haptic_isLooping(lua_State *L)
{
	luax_pushboolean(L, luax_checkhaptic(L, 1)->isLooping());
	return 1;
}

int w_Haptic_setRate(lua_State *L)
{
	Haptic *h = luax_checkhaptic(L, 1);
	double rate = luaL_checknumber(L, 2);
	luax_catchexcept(L, [&]() { h->setRate(rate); });
	return 0;
}

int w_Haptic_getRate(lua_State *L)
{
	lua_pushnumber(L, luax_checkhaptic(L, 1)->getRate());
	return 1;
}

int w_Haptic_setIntensity(lua_State *L)
{
	Haptic *h = luax_checkhaptic(L, 1);
	double intensity = luaL_checknumber(L, 2);
	luax_catchexcept(L, [&]() { h->setIntensity(intensity); });
	return 0;
}

int w_Haptic_getIntensity(lua_State *L)
{
	lua_pushnumber(L, luax_checkhaptic(L, 1)->getIntensity());
	return 1;
}

int w_Haptic_setSharpness(lua_State *L)
{
	Haptic *h = luax_checkhaptic(L, 1);
	double sharpness = luaL_checknumber(L, 2);
	luax_catchexcept(L, [&]() { h->setSharpness(sharpness); });
	return 0;
}

int w_Haptic_getSharpness(lua_State *L)
{
	lua_pushnumber(L, luax_checkhaptic(L, 1)->getSharpness());
	return 1;
}

static const luaL_Reg w_Haptic_functions[] =
{
	{ "play", w_Haptic_play },
	{ "stop", w_Haptic_stop },
	{ "pause", w_Haptic_pause },
	{ "resume", w_Haptic_resume },
	{ "isPlaying", w_Haptic_isPlaying },
	{ "setLooping", w_Haptic_setLooping },
	{ "isLooping", w_Haptic_isLooping },
	{ "setRate", w_Haptic_setRate },
	{ "getRate", w_Haptic_getRate },
	{ "setIntensity", w_Haptic_setIntensity },
	{ "getIntensity", w_Haptic_getIntensity },
	{ "setSharpness", w_Haptic_setSharpness },
	{ "getSharpness", w_Haptic_getSharpness },
	{ 0, 0 }
};

extern "C" int luaopen_haptic(lua_State *L)
{
	return luax_register_type(L, &Haptic::type, w_Haptic_functions, nullptr);
}

} // system
} // love
