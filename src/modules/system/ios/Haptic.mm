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

#ifdef LOVE_IOS

#include "common/ios.h"

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreHaptics/CoreHaptics.h>

// C++
#include <algorithm>
#include <atomic>
#include <cstdint>

typedef love::system::Haptic LoveHaptic;

/**
 * How this works. Any thread may ask for something: it changes the player's
 * _want, and queues a sync. Everything that touches Core Haptics runs on one
 * serial queue. There, sync compares what's wanted with what the player does
 * and brings it in line. It always reads the latest wish, so it doesn't matter
 * how many syncs are queued, or in which order the wishes came.
 *
 * What holds on the queue, between two blocks:
 * - A player is in the engine's _active from the moment it's to play until it
 *   ends, also while it waits for the engine or is paused.
 * - If there are active players, there's an engine, starting or running.
 * - A CHHapticEngine is started once. When it stops for any reason, all of its
 *   players end and it's thrown away, so whatever an old engine still reports
 *   can be told by its generation.
 * - A player gets a new CHHapticAdvancedPatternPlayer every time it plays.
 *
 * The blocks only hold Objective-C objects, never a love::Object: Lua may
 * collect that one at any time.
 **/

// A haptic which couldn't be played for this many seconds isn't played at all:
// a tap long after its cause is worse than none.
static const NSTimeInterval MAX_LATENESS = 1.0;

// A shorter delay than this isn't worth the risk that it has passed before
// Core Haptics gets to it.
static const NSTimeInterval MIN_DELAY = 0.005;

// Core Haptics ignores all points of a curve after this many.
static const size_t MAX_CURVE_POINTS = 16;

// The longest vibration, in seconds.
static const double MAX_VIBRATION = 60.0;

// If the engine keeps failing, it isn't tried again for this many seconds, times
// the number of failures in a row, and at most the second number.
static const NSTimeInterval FAILURE_PAUSE = 0.5;
static const NSTimeInterval MAX_FAILURE_PAUSE = 5.0;

// The defaults are those of a new CHHapticAdvancedPatternPlayer.
struct LoveHapticSettings
{
	BOOL looping = NO;
	double loopLength = 0.0;
	float rate = 1.0f;
	float intensity = 1.0f;
	float sharpness = 0.0f;
};

struct LoveHapticRequest
{
	uint64_t serial = 0; // Which play this is, or 0 if nothing should play.
	NSTimeInterval due = 0.0;
	BOOL paused = NO;
	LoveHapticSettings settings;
};

// The serial number of the last play of all players, and that of the last one
// which stopHaptics has stopped.
static std::atomic<uint64_t> lastSerial {0};
static std::atomic<uint64_t> stoppedSerial {0};

static NSTimeInterval now()
{
	return [NSProcessInfo processInfo].systemUptime;
}

// Logs only the first failure of each kind.
static void logFailure(NSString *kind, NSString *reason)
{
	static NSMutableSet<NSString *> *logged = nil;
	static dispatch_once_t once = 0;
	dispatch_once(&once, ^{ logged = [NSMutableSet new]; });

	@synchronized (logged)
	{
		if ([logged containsObject:kind])
			return;
		[logged addObject:kind];
	}

	NSLog(@"LOVE haptics: could not %@: %@", kind, reason);
}

// Whether an error of a player means that its engine is down. All others only
// concern the player itself.
static BOOL isEngineDown(NSError *err)
{
	if (![err.domain isEqualToString:CoreHapticsErrorDomain])
		return NO;

	switch (err.code)
	{
	case CHHapticErrorCodeEngineNotRunning:
	case CHHapticErrorCodeEngineStartTimeout:
	case CHHapticErrorCodeServerInitFailed:
	case CHHapticErrorCodeServerInterrupted:
		return YES;
	default:
		return NO;
	}
}

// MARK: Interfaces

@class LoveHapticPlayer;

/**
 * Owns the CHHapticEngine. Everything but 'shared' and 'queue' may only be used
 * on the queue.
 **/
@interface LoveHapticEngine : NSObject

// nil if the device has no Core Haptics.
+ (instancetype)shared;

@property (nonatomic, readonly) dispatch_queue_t queue;
@property (nonatomic, readonly) CHHapticEngine *engine;

- (void)start;
- (void)activate:(LoveHapticPlayer *)player;
- (void)deactivate:(LoveHapticPlayer *)player;
- (void)engineWasLost;
- (void)playerFoundItDown;
- (void)playerHasStarted;
- (void)syncAll;

@end

/**
 * Plays one pattern. The first group of methods can be called on any thread,
 * the second only on the engine's queue.
 **/
@interface LoveHapticPlayer : NSObject

// nil if there's no Core Haptics or the pattern isn't valid.
+ (instancetype)playerWithDictionary:(NSDictionary *)dictionary;

// Whether the old system vibration takes its place if it can't be played. Set
// it before the first play.
@property (nonatomic) BOOL isVibration;

- (void)playAfter:(NSTimeInterval)delay;
- (void)stop;
- (void)pause;
- (void)resume;
- (void)changeSettings:(LoveHapticSettings)settings;
- (void)ownerWasDeleted;
- (BOOL)isPlaying;

- (BOOL)isWaiting;
- (void)sync;
- (void)begin;
- (void)engineWasLost;
- (void)giveUp;

@end

// MARK: Engine

@implementation LoveHapticEngine
{
	// If there's an _engine which isn't _running, it's starting.
	BOOL _running;
	NSUInteger _generation;

	// Failures since something has last played, and when to try again.
	NSUInteger _failures;
	NSTimeInterval _notBefore;

	// This also keeps a player alive after Lua has collected its Haptic.
	NSMutableSet<LoveHapticPlayer *> *_active;
}

+ (instancetype)shared
{
	static LoveHapticEngine *shared = nil;
	static dispatch_once_t once = 0;
	dispatch_once(&once, ^{
		if ([CHHapticEngine capabilitiesForHardware].supportsHaptics)
			shared = [[LoveHapticEngine alloc] init];
	});
	return shared;
}

- (instancetype)init
{
	if ((self = [super init]))
	{
		dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
		attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INTERACTIVE, 0);
		_queue = dispatch_queue_create("org.love2d.haptics", attr);
		_active = [NSMutableSet new];
	}
	return self;
}

- (void)start
{
	if (_engine != nil)
		return;

	// A game may play something many times a second, and each time would make a
	// new engine only to see it fail.
	if (now() < _notBefore)
	{
		for (LoveHapticPlayer *player in [_active allObjects])
			[player giveUp];
		return;
	}

	NSError *err = nil;
	CHHapticEngine *engine = [[CHHapticEngine alloc] initAndReturnError:&err];
	if (engine == nil)
	{
		[self engineFailed:err];
		return;
	}

	// Keeps LOVE's audio session out of this.
	engine.playsHapticsOnly = YES;
	engine.autoShutdownEnabled = YES;

	// All three handlers are called on another thread, and maybe after this
	// engine has been replaced.
	NSUInteger generation = ++_generation;
	dispatch_queue_t queue = self.queue;

	engine.stoppedHandler = ^(CHHapticEngineStoppedReason reason) {
		#pragma unused(reason)
		dispatch_async(queue, ^{ [self engineWasLost:generation]; });
	};

	engine.resetHandler = ^{
		dispatch_async(queue, ^{ [self engineWasLost:generation]; });
	};

	_engine = engine;

	[engine startWithCompletionHandler:^(NSError *starterr) {
		dispatch_async(queue, ^{ [self engine:generation didStart:starterr]; });
	}];
}

- (void)engine:(NSUInteger)generation didStart:(NSError *)err
{
	if (_engine == nil || generation != _generation)
		return;

	if (err != nil)
	{
		[self engineFailed:err];
		return;
	}

	_running = YES;

	// If one of them finds that the engine is down after all, the rest stays
	// in _active and waits for the next engine.
	for (LoveHapticPlayer *player in [_active allObjects])
	{
		if (!_running)
			break;
		[player begin];
	}
}

// The first failure may be bad luck, so the next try can follow at once.
- (void)countFailure
{
	if (++_failures > 1)
		_notBefore = now() + MIN(_failures * FAILURE_PAUSE, MAX_FAILURE_PAUSE);
}

- (void)playerFoundItDown
{
	[self countFailure];
	[self engineWasLost];
}

- (void)playerHasStarted
{
	_failures = 0;
}

- (void)engineFailed:(NSError *)err
{
	logFailure(@"start the engine", err.localizedDescription);
	[self countFailure];

	// The next one who wants to play tries again.
	_engine = nil;
	_running = NO;

	for (LoveHapticPlayer *player in [_active allObjects])
		[player giveUp];
}

- (void)engineWasLost:(NSUInteger)generation
{
	if (_engine != nil && generation == _generation)
		[self engineWasLost];
}

- (void)engineWasLost
{
	_running = NO;

	// Those which were still waiting for it stay active, but only once: this
	// can't go on for ever.
	for (LoveHapticPlayer *player in [_active allObjects])
		[player engineWasLost];

	_engine = nil;

	if (_active.count > 0)
		[self start];
}

- (void)activate:(LoveHapticPlayer *)player
{
	[_active addObject:player];

	if (_running)
		[player begin];
	else if ([player isWaiting])
		[self start];
}

- (void)deactivate:(LoveHapticPlayer *)player
{
	[_active removeObject:player];
}

- (void)syncAll
{
	for (LoveHapticPlayer *player in [_active allObjects])
		[player sync];
}

@end // LoveHapticEngine

// MARK: Player

static CHHapticDynamicParameter *dynamicParameter(CHHapticDynamicParameterID name, float value)
{
	return [[CHHapticDynamicParameter alloc] initWithParameterID:name value:value relativeTime:0.0];
}

@implementation LoveHapticPlayer
{
	CHHapticPattern *_pattern;

	// Guarded by @synchronized (self). Read it with 'request'.
	LoveHapticRequest _want;

	// Everything below is only used on the queue.
	uint64_t _serial; // The play it's busy with, or 0. Not 0 means active.
	NSTimeInterval _due;
	BOOL _paused;
	BOOL _retried;
	LoveHapticSettings _settings;

	// Only there from its start to its end. An active player without it waits.
	id<CHHapticAdvancedPatternPlayer> _player;
	LoveHapticSettings _applied; // What the _player was told.
	NSUInteger _run;             // Tells the _players apart.
}

+ (instancetype)playerWithDictionary:(NSDictionary *)dictionary
{
	if ([LoveHapticEngine shared] == nil || dictionary == nil)
		return nil;

	NSError *err = nil;
	NSString *reason = nil;
	CHHapticPattern *pattern = nil;

	// A file may contain anything, and what Core Haptics does with values of
	// the wrong type isn't documented.
	@try
	{
		pattern = [[CHHapticPattern alloc] initWithDictionary:dictionary error:&err];
		reason = err.localizedDescription;
	}
	@catch (NSException *e)
	{
		reason = e.reason;
	}

	if (pattern == nil)
	{
		logFailure(@"use a pattern", reason);
		return nil;
	}

	LoveHapticPlayer *player = [[LoveHapticPlayer alloc] init];
	player->_pattern = pattern;
	return player;
}

// Any thread.

- (LoveHapticRequest)request
{
	@synchronized (self)
	{
		LoveHapticRequest request = _want;
		if (request.serial <= stoppedSerial)
			request.serial = 0;
		return request;
	}
}

- (void)queueSync
{
	dispatch_async([LoveHapticEngine shared].queue, ^{ [self sync]; });
}

- (void)playAfter:(NSTimeInterval)delay
{
	@synchronized (self)
	{
		_want.serial = ++lastSerial;
		_want.due = now() + delay;
		_want.paused = NO;
	}
	[self queueSync];
}

- (void)stop
{
	@synchronized (self)
	{
		_want.serial = 0;
	}
	[self queueSync];
}

- (void)pause
{
	@synchronized (self)
	{
		// This makes no difference if nothing plays.
		_want.paused = YES;
	}
	[self queueSync];
}

- (void)resume
{
	@synchronized (self)
	{
		_want.paused = NO;
	}
	[self queueSync];
}

- (void)changeSettings:(LoveHapticSettings)settings
{
	@synchronized (self)
	{
		_want.settings = settings;
	}
	[self queueSync];
}

- (void)ownerWasDeleted
{
	@synchronized (self)
	{
		// Nobody could stop or resume it anymore. Others play to their end.
		if (_want.settings.looping || _want.paused)
			_want.serial = 0;
	}
	[self queueSync];
}

- (BOOL)isPlaying
{
	LoveHapticRequest want = [self request];
	return want.serial != 0 && !want.paused;
}

// Only on the queue.

- (BOOL)isWaiting
{
	return _serial != 0 && _player == nil && !_paused;
}

- (void)sync
{
	LoveHapticRequest want = [self request];

	if (want.serial != _serial)
	{
		// It was stopped, or is to play from the start.
		[self end];
		if (want.serial == 0)
			return;

		_serial = want.serial;
		_due = want.due;
		_paused = want.paused;
		_retried = NO;
		_settings = want.settings;
		[[LoveHapticEngine shared] activate:self];
		return;
	}

	if (_serial == 0)
		return;

	_settings = want.settings;
	BOOL changed = want.paused != _paused;
	_paused = want.paused;

	if (_player == nil)
	{
		if (changed && !_paused)
			_due = std::max(_due, now());
		[[LoveHapticEngine shared] activate:self];
		return;
	}

	[self applySettings:YES];

	if (!changed)
		return;

	NSError *err = nil;
	BOOL success = _paused ? [_player pauseAtTime:CHHapticTimeImmediate error:&err]
	                       : [_player resumeAtTime:CHHapticTimeImmediate error:&err];
	if (!success)
		[self didFail:err to:_paused ? @"pause a pattern" : @"resume a pattern"];
}

// Starts it if it waits for that. The engine is running.
- (void)begin
{
	// A sync may still be on its way, so what counts is what is wanted now.
	LoveHapticRequest want = [self request];
	if (_serial == 0 || _player != nil || want.serial != _serial)
		return;

	if (_paused && !want.paused)
		_due = std::max(_due, now());
	_paused = want.paused;
	_settings = want.settings;
	if (_paused)
		return;

	if (now() - _due > MAX_LATENESS && !_settings.looping)
	{
		[self end];
		return;
	}

	LoveHapticEngine *shared = [LoveHapticEngine shared];
	NSError *err = nil;
	_player = [shared.engine createAdvancedPlayerWithPattern:_pattern error:&err];

	if (_player != nil)
	{
		// Weak, because the _player holds on to its handler.
		__weak LoveHapticPlayer *weakself = self;
		dispatch_queue_t queue = shared.queue;
		NSUInteger run = ++_run;
		_player.completionHandler = ^(NSError *playerr) {
			#pragma unused(playerr)
			dispatch_async(queue, ^{ [weakself didFinish:run]; });
		};

		// Intensity and sharpness are sent before the start so that they're
		// there for the first event, and again after it in case the start has
		// reset them. Only the second time has to work.
		_applied = LoveHapticSettings();
		[self applySettings:NO];

		// Worked out last, because everything above takes time.
		NSTimeInterval left = _due - now();
		NSTimeInterval time = left > MIN_DELAY ? shared.engine.currentTime + left : CHHapticTimeImmediate;

		if ([_player startAtTime:time error:&err])
		{
			_applied.intensity = LoveHapticSettings().intensity;
			_applied.sharpness = LoveHapticSettings().sharpness;
			[self applySettings:YES];
			[shared playerHasStarted];
			return;
		}

		_player = nil;
	}

	[self didFail:err to:@"play a pattern"];
}

// Tells the _player what differs from what it was told before, and nothing
// else: a parameter which is sent would disturb a curve for the same one.
- (void)applySettings:(BOOL)log
{
	LoveHapticSettings old = _applied;
	_applied = _settings;

	if (_settings.looping != old.looping)
		_player.loopEnabled = _settings.looping;
	if (_settings.loopLength != old.loopLength)
		_player.loopEnd = _settings.loopLength;
	if (_settings.rate != old.rate)
		_player.playbackRate = _settings.rate;

	NSMutableArray<CHHapticDynamicParameter *> *parameters = [NSMutableArray new];
	if (_settings.intensity != old.intensity)
		[parameters addObject:dynamicParameter(CHHapticDynamicParameterIDHapticIntensityControl, _settings.intensity)];
	if (_settings.sharpness != old.sharpness)
		[parameters addObject:dynamicParameter(CHHapticDynamicParameterIDHapticSharpnessControl, _settings.sharpness)];

	NSError *err = nil;
	if (parameters.count > 0 && ![_player sendParameters:parameters atTime:CHHapticTimeImmediate error:&err]
		&& log && !isEngineDown(err)) // Then the engine tells it by itself.
		logFailure(@"change a pattern", err.localizedDescription);
}

- (void)didFinish:(NSUInteger)run
{
	// This also stops the _player, in case a resume has reached it after its
	// end.
	if (_player != nil && run == _run)
		[self end];
}

- (void)didFail:(NSError *)err to:(NSString *)what
{
	if (isEngineDown(err))
	{
		[[LoveHapticEngine shared] playerFoundItDown];
		return;
	}

	logFailure(what, err.localizedDescription);
	[self giveUp];
}

- (void)engineWasLost
{
	// One which hasn't started yet can wait for the next engine. A paused one
	// can't: resume would play it long after, by surprise.
	if (_player == nil && !_paused && !_retried)
	{
		_retried = YES;
		return;
	}

	if (_player == nil && !_paused)
		logFailure(@"play a pattern", @"the engine stopped twice");

	[self giveUp];
}

- (void)giveUp
{
	BOOL vibrate = self.isVibration && _player == nil && [self request].serial == _serial && now() - _due <= MAX_LATENESS;
	[self end];

	if (vibrate)
		love::ios::vibrate();
}

- (void)end
{
	if (_serial == 0)
		return;

	[_player stopAtTime:CHHapticTimeImmediate error:nil];
	_player = nil;

	@synchronized (self)
	{
		// Unless it has been asked to play again.
		if (_want.serial == _serial)
			_want.serial = 0;
	}

	_serial = 0;
	[[LoveHapticEngine shared] deactivate:self];
}

@end // LoveHapticPlayer

// MARK: Patterns as dictionaries

static NSDictionary *eventParameter(CHHapticEventParameterID name, double value)
{
	return @{ CHHapticPatternKeyParameterID: name, CHHapticPatternKeyParameterValue: @(value) };
}

static NSDictionary *eventDictionary(const LoveHaptic::Event &e)
{
	BOOL continuous = e.type == LoveHaptic::EVENT_CONTINUOUS;

	NSMutableArray *parameters = [NSMutableArray new];
	[parameters addObject:eventParameter(CHHapticEventParameterIDHapticIntensity, e.intensity)];
	[parameters addObject:eventParameter(CHHapticEventParameterIDHapticSharpness, e.sharpness)];

	if (continuous)
	{
		[parameters addObject:eventParameter(CHHapticEventParameterIDAttackTime, e.attack)];
		[parameters addObject:eventParameter(CHHapticEventParameterIDDecayTime, e.decay)];
		[parameters addObject:eventParameter(CHHapticEventParameterIDReleaseTime, e.release)];
		[parameters addObject:eventParameter(CHHapticEventParameterIDSustained, e.sustained ? 1.0 : 0.0)];
	}

	NSMutableDictionary *event = [NSMutableDictionary new];
	event[CHHapticPatternKeyEventType] = continuous ? CHHapticEventTypeHapticContinuous : CHHapticEventTypeHapticTransient;
	event[CHHapticPatternKeyTime] = @(e.time);
	event[CHHapticPatternKeyEventParameters] = parameters;

	// A transient event doesn't get longer, but the pattern does. That's useful
	// for loops.
	if (e.duration > 0.0)
		event[CHHapticPatternKeyEventDuration] = @(e.duration);

	return @{ CHHapticPatternKeyEvent: event };
}

static CHHapticDynamicParameterID curveParameter(LoveHaptic::Parameter parameter)
{
	switch (parameter)
	{
	case LoveHaptic::PARAMETER_SHARPNESS:
		return CHHapticDynamicParameterIDHapticSharpnessControl;
	case LoveHaptic::PARAMETER_ATTACK:
		return CHHapticDynamicParameterIDHapticAttackTimeControl;
	case LoveHaptic::PARAMETER_DECAY:
		return CHHapticDynamicParameterIDHapticDecayTimeControl;
	case LoveHaptic::PARAMETER_RELEASE:
		return CHHapticDynamicParameterIDHapticReleaseTimeControl;
	case LoveHaptic::PARAMETER_INTENSITY:
	case LoveHaptic::PARAMETER_MAX_ENUM:
		break;
	}
	return CHHapticDynamicParameterIDHapticIntensityControl;
}

static void addCurve(NSMutableArray *pattern, const LoveHaptic::Curve &curve)
{
	const std::vector<LoveHaptic::CurvePoint> &points = curve.points;

	// A long curve becomes several. Each starts with the last point of the one
	// before it.
	for (size_t first = 0; first < points.size(); first += MAX_CURVE_POINTS - 1)
	{
		if (first > 0 && first + 1 == points.size())
			break;

		size_t end = std::min(first + MAX_CURVE_POINTS, points.size());
		double start = points[first].time;

		// Only the first one may start with a pause.
		if (first == 0)
			start = 0.0;

		NSMutableArray *controlpoints = [NSMutableArray new];
		for (size_t i = first; i < end; i++)
		{
			[controlpoints addObject:@{
				CHHapticPatternKeyTime: @(points[i].time - start),
				CHHapticPatternKeyParameterValue: @(points[i].value),
			}];
		}

		[pattern addObject:@{ CHHapticPatternKeyParameterCurve: @{
			CHHapticPatternKeyParameterID: curveParameter(curve.parameter),
			CHHapticPatternKeyTime: @(curve.time + start),
			CHHapticPatternKeyParameterCurveControlPoints: controlpoints,
		} }];
	}
}

static NSDictionary *patternDictionary(const LoveHaptic::Pattern &pattern)
{
	NSMutableArray *entries = [NSMutableArray new];

	for (const LoveHaptic::Event &e : pattern.events)
		[entries addObject:eventDictionary(e)];

	for (const LoveHaptic::Curve &c : pattern.curves)
		addCurve(entries, c);

	return @{ CHHapticPatternKeyVersion: @1.0, CHHapticPatternKeyPattern: entries };
}

static NSDictionary *fileDictionary(const void *data, size_t size)
{
	NSError *err = nil;
	id file = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:data length:size] options:0 error:&err];

	if (![file isKindOfClass:[NSDictionary class]] || ![file[CHHapticPatternKeyPattern] isKindOfClass:[NSArray class]])
	{
		logFailure(@"read an .ahap file", err != nil ? err.localizedDescription : @"it has no pattern");
		return nil;
	}

	// The engine plays haptics only. Without its audio events, a file doesn't
	// fail because of a sound which Core Haptics can't find.
	NSMutableArray *entries = [NSMutableArray new];
	for (id entry in file[CHHapticPatternKeyPattern])
	{
		id event = [entry isKindOfClass:[NSDictionary class]] ? entry[CHHapticPatternKeyEvent] : nil;
		id type = [event isKindOfClass:[NSDictionary class]] ? event[CHHapticPatternKeyEventType] : nil;

		if (![type isEqual:CHHapticEventTypeAudioContinuous] && ![type isEqual:CHHapticEventTypeAudioCustom])
			[entries addObject:entry];
	}

	NSMutableDictionary *dictionary = [file mutableCopy];
	dictionary[CHHapticPatternKeyPattern] = entries;
	return dictionary;
}

// MARK: Ready-made haptics

// UIKit may only be used on the main thread. There it's done at once.
static void onMainThread(dispatch_block_t block)
{
	if ([NSThread isMainThread])
	{
		block();
		return;
	}

	NSTimeInterval asked = now();
	dispatch_async(dispatch_get_main_queue(), ^{
		if (now() - asked <= MAX_LATENESS)
			block();
	});
}

/**
 * The generators, kept between calls. Main thread only.
 **/
@interface LoveFeedback : NSObject

+ (instancetype)shared;
- (void)prepare;
- (void)play:(LoveHaptic::Style)style intensity:(CGFloat)intensity;

@end

@implementation LoveFeedback
{
	NSArray<UIImpactFeedbackGenerator *> *_impacts; // In the order of the styles.
	UISelectionFeedbackGenerator *_selection;
	UINotificationFeedbackGenerator *_notification;
}

+ (instancetype)shared
{
	static LoveFeedback *shared = nil;
	if (shared == nil)
		shared = [[LoveFeedback alloc] init];
	return shared;
}

- (instancetype)init
{
	if ((self = [super init]))
	{
		_impacts = @[
			[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight],
			[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium],
			[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy],
			[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft],
			[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid],
		];
		_selection = [[UISelectionFeedbackGenerator alloc] init];
		_notification = [[UINotificationFeedbackGenerator alloc] init];
	}
	return self;
}

- (void)prepare
{
	for (UIImpactFeedbackGenerator *impact in _impacts)
		[impact prepare];
	[_selection prepare];
	[_notification prepare];
}

- (void)play:(LoveHaptic::Style)style intensity:(CGFloat)intensity
{
	switch (style)
	{
	case LoveHaptic::STYLE_LIGHT:
	case LoveHaptic::STYLE_MEDIUM:
	case LoveHaptic::STYLE_HEAVY:
	case LoveHaptic::STYLE_SOFT:
	case LoveHaptic::STYLE_RIGID:
		[_impacts[style - LoveHaptic::STYLE_LIGHT] impactOccurredWithIntensity:intensity];
		break;
	case LoveHaptic::STYLE_SELECTION:
		[_selection selectionChanged];
		break;
	case LoveHaptic::STYLE_SUCCESS:
		[_notification notificationOccurred:UINotificationFeedbackTypeSuccess];
		break;
	case LoveHaptic::STYLE_WARNING:
		[_notification notificationOccurred:UINotificationFeedbackTypeWarning];
		break;
	case LoveHaptic::STYLE_ERROR:
		[_notification notificationOccurred:UINotificationFeedbackTypeError];
		break;
	case LoveHaptic::STYLE_MAX_ENUM:
		break;
	}
}

@end // LoveFeedback

namespace love
{
namespace system
{
namespace ios
{

/**
 * The Haptic that Lua has. Its player is an object of its own, which can
 * outlive it.
 **/
class Haptic : public love::system::Haptic
{
public:

	Haptic(NSDictionary *dictionary)
		: player([LoveHapticPlayer playerWithDictionary:dictionary])
	{
	}

	virtual ~Haptic()
	{
		@autoreleasepool
		{
			[player ownerWasDeleted];
		}
	}

	void stop() override
	{
		@autoreleasepool
		{
			[player stop];
		}
	}

	void pause() override
	{
		@autoreleasepool
		{
			[player pause];
		}
	}

	void resume() override
	{
		@autoreleasepool
		{
			[player resume];
		}
	}

	bool isPlaying() const override
	{
		return [player isPlaying];
	}

protected:

	void start(double delay) override
	{
		@autoreleasepool
		{
			[player playAfter:delay];
		}
	}

	void update(const Settings &settings) override
	{
		@autoreleasepool
		{
			LoveHapticSettings s;
			s.looping = settings.looping;
			s.loopLength = settings.loopLength;
			s.rate = (float) settings.rate;
			s.intensity = (float) settings.intensity;
			s.sharpness = (float) settings.sharpness;
			[player changeSettings:s];
		}
	}

private:

	// nil if there's nothing to play. All calls do nothing then.
	LoveHapticPlayer *player;

}; // Haptic

bool hasHaptics()
{
	@autoreleasepool
	{
		return [LoveHapticEngine shared] != nil;
	}
}

void prepareHaptics()
{
	@autoreleasepool
	{
		LoveHapticEngine *engine = [LoveHapticEngine shared];
		if (engine != nil)
			dispatch_async(engine.queue, ^{ [engine start]; });

		onMainThread(^{ [[LoveFeedback shared] prepare]; });
	}
}

void playHaptic(love::system::Haptic::Style style, double intensity)
{
	@autoreleasepool
	{
		onMainThread(^{ [[LoveFeedback shared] play:style intensity:(CGFloat) intensity]; });
	}
}

love::system::Haptic *newHaptic(const love::system::Haptic::Pattern &pattern)
{
	@autoreleasepool
	{
		return new Haptic(hasHaptics() ? patternDictionary(pattern) : nil);
	}
}

love::system::Haptic *newHaptic(const void *data, size_t size)
{
	@autoreleasepool
	{
		return new Haptic(hasHaptics() ? fileDictionary(data, size) : nil);
	}
}

void vibrate(double seconds)
{
	@autoreleasepool
	{
		// NaN counts as 0.
		double left = seconds > 0.0 ? std::min(seconds, MAX_VIBRATION) : 0.0;

		// One event can't be longer than 30 seconds, but several can follow
		// each other.
		love::system::Haptic::Pattern pattern;
		for (double time = 0.0; left > 0.0; )
		{
			love::system::Haptic::Event e;
			e.type = love::system::Haptic::EVENT_CONTINUOUS;
			e.time = time;
			e.duration = std::min(left, (double) love::system::Haptic::MAX_EVENT_DURATION);
			pattern.events.push_back(e);
			time += e.duration;
			left -= e.duration;
		}

		LoveHapticPlayer *next = nil;
		if (!pattern.events.empty())
		{
			next = [LoveHapticPlayer playerWithDictionary:patternDictionary(pattern)];
			next.isVibration = YES;

			// No Core Haptics. That vibration can't be stopped.
			if (next == nil)
				love::ios::vibrate();
		}

		static LoveHapticPlayer *vibration = nil;

		@synchronized ([LoveHapticPlayer class])
		{
			[vibration stop];
			vibration = next;
			[vibration playAfter:0.0];
		}
	}
}

void stopHaptics()
{
	@autoreleasepool
	{
		// Nothing was ever played, so there's no need for an engine.
		if (lastSerial == 0)
			return;

		// Locked so that the number can't go back if two threads do this.
		@synchronized ([LoveHapticEngine class])
		{
			stoppedSerial = lastSerial.load();
		}

		LoveHapticEngine *engine = [LoveHapticEngine shared];
		dispatch_async(engine.queue, ^{ [engine syncAll]; });
	}
}

} // ios
} // system
} // love

#endif // LOVE_IOS
