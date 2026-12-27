# Haptics

An addition of the fork https://github.com/hmatt1/love, not part of the original LÖVE. It plays every
haptic iOS offers: the ready-made ones, and patterns of your own through Core Haptics. The same code
runs on all other platforms, where it checks its arguments and plays nothing.

## Ready-made haptics

```lua
love.system.playHaptic("light")
love.system.playHaptic("heavy", 0.5)     -- intensity from 0 to 1
```

The styles are `light`, `medium`, `heavy`, `soft`, `rigid` (something hits something), `selection` (a choice
changes), `success`, `warning` and `error`. Only the first five use the intensity.

`love.system.prepareHaptics()` wakes the hardware, so the next haptic comes without delay. Call it about a
second before you need it, for example when a finger goes down. The hardware goes back to sleep by itself.

`love.system.stopHaptics()` stops all patterns and the vibration. LÖVE does that by itself when the game
restarts and on the error screen. If your game has its own `love.errorhandler`, call it there.

## A pattern of your own

```lua
local rumble = love.system.newHaptic({
    { type = "transient",  time = 0,   intensity = 1,   sharpness = 0.8 },
    { type = "continuous", time = 0.1, duration = 0.4, intensity = 0.5, sharpness = 0.2 },
    curves = { { parameter = "intensity", time = 0.1, { 0, 1 }, { 0.4, 0 } } },
})
rumble:play()
```

A `transient` event is a tap, a `continuous` one lasts for its `duration`. All times are in seconds.

| Field of an event | Range | Default |
| --- | --- | --- |
| `time` | from 0 | 0 |
| `duration` | above 0, up to 30 | needed for `continuous` |
| `intensity` | 0 to 1 | 1 |
| `sharpness` | 0 (dull) to 1 (crisp) | 0.5 |
| `attack`, `decay`, `release` | 0 to 1, not seconds | 0 |
| `sustained` | `false`: fades with `decay`, may end early | `true` |

The last two rows only matter to continuous events. The `duration` of a transient event doesn't make the tap
longer, but it does make the pattern longer, which helps when looping.

A curve changes all events while the pattern plays, in straight lines through its `{ time, value }` points.
Their times count from the `time` of the curve. `intensity` is a factor from 0 to 1; `sharpness`, `attack`,
`decay` and `release` are added and go from -1 to 1.

Numbers outside of a range are clamped. These are errors, on every platform:

- a wrong type, an unknown name, or a number that isn't finite
- a pattern without events, or a curve without points
- a continuous event without a `duration`, or with one of 0 or less
- points of a curve which aren't in the order of their times, or aren't exactly two numbers
- a list with gaps, or with entries that aren't numbered from 1

Fields which only come from a metatable aren't seen.

## A file, and changes while it plays

```lua
local engine = love.system.newHaptic("haptics/engine.ahap")
engine:setLooping(true)
engine:play()

function love.update(dt)
    engine:setIntensity(speed / maxSpeed)
end
```

`.ahap` is Apple's own format, which haptics editors can write. A filename, File or Data works. It has to be
UTF-8, with or without a byte order mark. Only iOS reads all of it: a broken file plays nothing there and
leaves a line in the log. Sounds in the file are ignored.

| Method | |
| --- | --- |
| `play([delay])` | From the start, also if it already plays. |
| `stop()`, `pause()`, `resume()` | A paused pattern ends when iOS stops the engine, see below. |
| `isPlaying()` | `false` while paused, and always without Core Haptics. |
| `setLooping(loop [, length])`, `isLooping()` | `length` in seconds; without it, that of the pattern. |
| `setRate(rate)`, `getRate()` | The speed, from 0.1 to 10. 0 or less is an error. |
| `setIntensity(v)`, `getIntensity()` | A factor from 0 to 1, for all events. A curve for the intensity overrides it. |
| `setSharpness(v)`, `getSharpness()` | From -1 to 1, added to all events. A curve for the sharpness overrides it. |

If Lua collects a Haptic that is playing, it plays to its end, but a looping or paused one stops.

## What each platform does

| | `playHaptic` | Patterns | `vibrate(seconds)` |
| --- | --- | --- | --- |
| iPhone 8 and later | yes | yes, `hasHaptics()` is `true` | lasts as long as asked |
| Older iPhones | iPhone 7 | no | about half a second |
| iPad, iPod touch, simulator | no | no | no |
| Android | no | no | as before |
| All others | no | no | no |

- `vibrate` lasts for 60 seconds at most. On iOS a new vibration replaces the last one, and `vibrate(0)` or
  less only stops it. If Core Haptics is missing or fails to start, the old vibration of about half a second
  takes its place, which can't be stopped.
- The engine starts with the first pattern. That takes a moment and never blocks the game; the pattern
  follows as soon as it can, or not at all if that takes more than a second. A looping one
  follows however late. If iOS keeps refusing, the engine isn't tried again for up to five seconds.
- When the app goes to the background or a call comes in, iOS stops the engine, and that ends all patterns,
  also paused ones. It may do the same when nothing has played for a while. Call `play()` again.
- iOS mutes haptics while the app records sound.
- On iOS 13, curves may have no effect.
