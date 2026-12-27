-- love.system


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
----------------------------------OBJECTS---------------------------------------
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


-- Haptic (love.system.newHaptic)
love.test.system.Haptic = function(test)
  local haptic = love.system.newHaptic({ { type = 'continuous', duration = 5 } })
  test:assertObject(haptic)
  test:assertEquals('Haptic', haptic:type(), 'check type')
  -- check playing, which does nothing without core haptics
  local has = love.system.hasHaptics()
  test:assertFalse(haptic:isPlaying(), 'check not playing at first')
  haptic:play()
  test:assertEquals(has, haptic:isPlaying(), 'check play')
  haptic:pause()
  test:assertFalse(haptic:isPlaying(), 'check pause')
  haptic:resume()
  test:assertEquals(has, haptic:isPlaying(), 'check resume')
  haptic:stop()
  test:assertFalse(haptic:isPlaying(), 'check stop')
  haptic:resume()
  test:assertFalse(haptic:isPlaying(), 'check resume after stop')
  haptic:play(0.5)
  haptic:play(-1)
  haptic:stop()
  test:assertFalse(pcall(haptic.play, haptic, math.huge), 'check delay is finite')
  -- check looping
  test:assertFalse(haptic:isLooping(), 'check not looping')
  haptic:setLooping(true)
  test:assertTrue(haptic:isLooping(), 'check looping')
  haptic:setLooping(true, 2)
  test:assertTrue(haptic:isLooping(), 'check looping with length')
  haptic:setLooping(false)
  test:assertFalse(haptic:isLooping(), 'check looping off')
  test:assertFalse(pcall(haptic.setLooping, haptic, true, 0/0), 'check length is finite')
  -- check rate
  test:assertEquals(1, haptic:getRate(), 'check default rate')
  haptic:setRate(2)
  test:assertEquals(2, haptic:getRate(), 'check rate')
  haptic:setRate(1e300)
  test:assertEquals(10, haptic:getRate(), 'check rate max')
  haptic:setRate(1e-300)
  test:assertEquals(0.1, haptic:getRate(), 'check rate min')
  haptic:setRate(2)
  test:assertFalse(pcall(haptic.setRate, haptic, 0), 'check rate above 0')
  test:assertFalse(pcall(haptic.setRate, haptic, math.huge), 'check rate is finite')
  test:assertEquals(2, haptic:getRate(), 'check rate is kept after an error')
  -- check intensity, a factor
  test:assertEquals(1, haptic:getIntensity(), 'check default intensity')
  haptic:setIntensity(0.25)
  test:assertEquals(0.25, haptic:getIntensity(), 'check intensity')
  haptic:setIntensity(-1)
  test:assertEquals(0, haptic:getIntensity(), 'check intensity min')
  haptic:setIntensity(2)
  test:assertEquals(1, haptic:getIntensity(), 'check intensity max')
  test:assertFalse(pcall(haptic.setIntensity, haptic, 0/0), 'check intensity is finite')
  -- check sharpness, which is added
  test:assertEquals(0, haptic:getSharpness(), 'check default sharpness')
  haptic:setSharpness(-0.5)
  test:assertEquals(-0.5, haptic:getSharpness(), 'check sharpness')
  haptic:setSharpness(-2)
  test:assertEquals(-1, haptic:getSharpness(), 'check sharpness min')
  haptic:setSharpness(2)
  test:assertEquals(1, haptic:getSharpness(), 'check sharpness max')
  -- check it can be collected while it plays
  haptic:play()
  haptic = nil
  collectgarbage()
  collectgarbage()
end


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
----------------------------------METHODS---------------------------------------
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


-- love.system.getClipboardText
love.test.system.getClipboardText = function(test)
  -- ignore if not using window
  if love.test.windowmode == false then 
    return test:skipTest('clipboard only available in window mode') 
  end
  -- check clipboard value is set
  love.system.setClipboardText('helloworld')
  test:assertEquals('helloworld', love.system.getClipboardText(), 'check clipboard match')
end


-- love.system.getOS
love.test.system.getOS = function(test)
  -- check os is in documented values
  local os = love.system.getOS()
  local options = {'OS X', 'Windows', 'Linux', 'Android', 'iOS'}
  test:assertMatch(options, os, 'check value matches')
end


-- love.system.getPreferredLocales
love.test.system.getPreferredLocales = function(test)
  local locale = love.system.getPreferredLocales()
  test:assertNotNil(locale)
  test:assertEquals('table', type(locale), 'check returns table')
end


-- love.system.getPowerInfo
love.test.system.getPowerInfo = function(test)
  -- check battery state is one of the documented states
  local state, percent, seconds = love.system.getPowerInfo()
  local states = {'unknown', 'battery', 'nobattery', 'charging', 'charged'}
  test:assertMatch(states, state, 'check value matches')
  -- if percent/seconds check within expected range
  if percent ~= nil then
    test:assertRange(percent, 0, 100, 'check battery percent within range')
  end
  if seconds ~= nil then
    test:assertNotNil(seconds)
  end
end


-- love.system.getProcessorCount
love.test.system.getProcessorCount = function(test)
  test:assertNotNil(love.system.getProcessorCount()) -- youd hope right
end


-- love.system.getMemorySize
love.test.system.getMemorySize = function(test)
  test:assertNotNil(love.system.getMemorySize())
end


-- love.system.hasBackgroundMusic
love.test.system.hasBackgroundMusic = function(test)
  test:assertNotNil(love.system.hasBackgroundMusic())
end


-- love.system.hasHaptics
love.test.system.hasHaptics = function(test)
  local has = love.system.hasHaptics()
  test:assertEquals('boolean', type(has), 'check returns boolean')
  -- only core haptics on ios can play patterns
  if not test:isOS('iOS') then
    test:assertFalse(has, 'check no haptics on this os')
  end
end


-- love.system.newHaptic
love.test.system.newHaptic = function(test)
  -- check everything a pattern can have
  test:assertObject(love.system.newHaptic({
    { type = 'transient', time = 0, intensity = 1, sharpness = 0.8 },
    { type = 'continuous', time = 0.1, duration = 0.4, intensity = 0.5, sharpness = 0.2,
      attack = 0, decay = 0, release = 0, sustained = true },
    curves = {
      { parameter = 'intensity', time = 0.1, { 0, 1 }, { 0.4, 0 } },
      { parameter = 'sharpness', { 0, -1 }, { 0.1, 1 } }
    }
  }))
  -- check values out of range are accepted (lua cant see what they become)
  test:assertObject(love.system.newHaptic({
    { type = 'continuous', time = -1, duration = 100, intensity = 5, sharpness = -5 },
    curves = { { parameter = 'release', { 0, -9 } } }
  }))
  -- check a curve with more points than core haptics takes at once
  local curve = { parameter = 'intensity' }
  for i=1,40 do curve[i] = { i/40, i/40 } end
  test:assertObject(love.system.newHaptic({
    { type = 'continuous', duration = 1 }, curves = { curve }
  }))
  -- check apples own file format
  local ahap = '{ "Version": 1.0, "Pattern": [ { "Event": { "Time": 0.0, "EventType": "HapticTransient" } } ] }'
  test:assertObject(love.system.newHaptic(love.filesystem.newFileData(ahap, 'knock.ahap')))
  love.filesystem.write('knock.ahap', ahap)
  test:assertObject(love.system.newHaptic('knock.ahap'))
  love.filesystem.remove('knock.ahap')
  -- check a byte order mark is skipped
  test:assertObject(love.system.newHaptic(love.filesystem.newFileData('\239\187\191' .. ahap, 'bom.ahap')))
  -- check mistakes give an error that names them
  local function check(expected, ...)
    local ok, err = pcall(love.system.newHaptic, ...)
    test:assertFalse(ok, 'check refused: ' .. expected)
    test:assertTrue(string.find(tostring(err), expected, 1, true) ~= nil, tostring(err))
  end
  local inf, nan = math.huge, 0/0
  check('table, filename, File, or Data expected')
  check('table, filename, File, or Data expected', true)
  check('at least one event', {})
  -- check nothing in a list is dropped silently
  local tap = { type = 'transient' }
  check("entry 0 isn't part of the list", { [0] = tap, tap })
  check("entry 1.5 isn't part of the list", { tap, [1.5] = tap })
  check('the list', { tap, nil, tap })
  check('the list', { tap, tap, nil, nil, tap })
  check("unknown field 'number'", { { 'transient', type = 'transient' } })
  -- check metamethods arent called
  check("'type' must be a string", { setmetatable({}, { __index = function() error('called') end }) })
  check('haptic event 1: table expected', { 'transient' })
  check("haptic event 2: 'type' must be a string", { { type = 'transient' }, {} })
  check("unknown type 'tap'", { { type = 'tap' } })
  check("unknown field 'strength'", { { type = 'transient', strength = 1 } })
  check("unknown field 'curve'", { { type = 'transient' }, curve = {} })
  check("'intensity' must be a number", { { type = 'transient', intensity = '1' } })
  check("'sustained' must be a boolean", { { type = 'transient', sustained = 1 } })
  check("needs a 'duration'", { { type = 'continuous' } })
  check('duration of more than 0', { { type = 'continuous', duration = 0 } })
  check('must be finite', { { type = 'transient', time = inf } })
  check('must be finite', { { type = 'transient', sharpness = nan } })
  local function curves(curve)
    return { { type = 'transient' }, curves = curve }
  end
  check('haptic curves: table expected', curves(1))
  check("'parameter' must be a string", curves({ {} }))
  check("unknown parameter 'volume'", curves({ { parameter = 'volume' } }))
  check('at least one point', curves({ { parameter = 'intensity' } }))
  check('point 1: table expected', curves({ { parameter = 'intensity', 1 } }))
  check('two numbers', curves({ { parameter = 'intensity', { 0 } } }))
  check('two numbers', curves({ { parameter = 'intensity', { 0, 1, 0.5 } } }))
  check('two numbers', curves({ { parameter = 'intensity', { 0, '1' } } }))
  check("unknown field 'value'", curves({ { parameter = 'intensity', { 0, value = 1 } } }))
  check("entry 0 isn't part of the list", curves({ [0] = { parameter = 'intensity', { 0, 1 } } }))
  check('must be finite', curves({ { parameter = 'intensity', { 0, nan } } }))
  check('order of their times', curves({ { parameter = 'intensity', { 1, 0 }, { 0, 1 } } }))
  check('nofile.ahap', 'nofile.ahap')
  check("isn't an .ahap file", love.filesystem.newFileData('RIFF', 'sound.wav'))
  check("isn't an .ahap file", love.filesystem.newFileData(' ', 'empty.ahap'))
end


-- love.system.openURL
love.test.system.openURL = function(test)
  test:skipTest('cant test this worked')
  --test:assertNotEquals(nil, love.system.openURL('https://love2d.org'), 'check open URL')
end


-- love.system.playHaptic
-- @NOTE cant test what it feels like, but it has to work on every platform
love.test.system.playHaptic = function(test)
  local styles = {
    'light', 'medium', 'heavy', 'soft', 'rigid',
    'selection', 'success', 'warning', 'error'
  }
  for s=1,#styles do
    test:assertTrue(pcall(love.system.playHaptic, styles[s]), 'check style ' .. styles[s])
  end
  test:assertTrue(pcall(love.system.playHaptic, 'light', 0.5), 'check intensity')
  test:assertTrue(pcall(love.system.playHaptic, 'light', 7), 'check intensity out of range is accepted')
  test:assertFalse(pcall(love.system.playHaptic), 'check style is needed')
  test:assertFalse(pcall(love.system.playHaptic, 'loud'), 'check unknown style')
  test:assertFalse(pcall(love.system.playHaptic, 'light', 'much'), 'check intensity type')
  test:assertFalse(pcall(love.system.playHaptic, 'light', 0/0), 'check intensity is finite')
end


-- love.system.prepareHaptics
love.test.system.prepareHaptics = function(test)
  test:assertTrue(pcall(love.system.prepareHaptics), 'check no error')
end


-- love.system.getClipboardText
love.test.system.setClipboardText = function(test)
  -- ignore if not using window
  if love.test.windowmode == false then 
    return test:skipTest('clipboard only available in window mode') 
  end
  -- check value returned is what was set
  love.system.setClipboardText('helloworld')
  test:assertEquals('helloworld', love.system.getClipboardText(), 'check set text')
end


-- love.system.stopHaptics
love.test.system.stopHaptics = function(test)
  test:assertTrue(pcall(love.system.stopHaptics), 'check no error with nothing to stop')
  local haptic = love.system.newHaptic({ { type = 'continuous', duration = 5 } })
  haptic:setLooping(true)
  haptic:play()
  love.system.stopHaptics()
  test:assertFalse(haptic:isPlaying(), 'check stopped')
  haptic:resume()
  test:assertFalse(haptic:isPlaying(), 'check resume after stop')
  -- check it only stops what came before it
  haptic:play()
  test:assertEquals(love.system.hasHaptics(), haptic:isPlaying(), 'check play after stop')
  haptic:stop()
end


-- love.system.vibrate
-- @NOTE cant really test this
love.test.system.vibrate = function(test)
  test:skipTest('cant test this worked')
end
