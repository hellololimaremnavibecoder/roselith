-- Roselith :: misc
-- World and camera tweaks with captured originals so toggling off is clean.

local ctx = ...

local Misc = { __name = "misc" }

local Runtime, Settings

local lightingSaved = nil
local appliedFov = nil
local antiAfkAt = 0
local ANTI_AFK_INTERVAL = 55

local function applyFullbright(enabled)
	local lighting = Runtime.Lighting
	if not lighting then
		return
	end
	if enabled and not lightingSaved then
		lightingSaved = {
			Brightness = lighting.Brightness,
			Ambient = lighting.Ambient,
			OutdoorAmbient = lighting.OutdoorAmbient,
			GlobalShadows = lighting.GlobalShadows,
			FogEnd = lighting.FogEnd,
			ClockTime = lighting.ClockTime,
		}
		lighting.Brightness = 3
		lighting.Ambient = Color3.fromRGB(150, 150, 150)
		lighting.OutdoorAmbient = Color3.fromRGB(150, 150, 150)
		lighting.GlobalShadows = false
		lighting.FogEnd = 100000
		lighting.ClockTime = 12
	elseif not enabled and lightingSaved then
		pcall(function()
			lighting.Brightness = lightingSaved.Brightness
			lighting.Ambient = lightingSaved.Ambient
			lighting.OutdoorAmbient = lightingSaved.OutdoorAmbient
			lighting.GlobalShadows = lightingSaved.GlobalShadows
			lighting.FogEnd = lightingSaved.FogEnd
			lighting.ClockTime = lightingSaved.ClockTime
		end)
		lightingSaved = nil
	end
end

local function applyFov(enabled)
	local camera = Runtime.camera()
	if not camera then
		return
	end
	if enabled then
		local target = Settings.number("world_fov", 90)
		if camera.FieldOfView ~= target then
			if not appliedFov then
				appliedFov = camera.FieldOfView
			end
			camera.FieldOfView = target
		end
	elseif appliedFov then
		pcall(function()
			camera.FieldOfView = appliedFov
		end)
		appliedFov = nil
	end
end

local function pulseAntiAfk()
	local now = os.clock()
	if now - antiAfkAt < ANTI_AFK_INTERVAL then
		return
	end
	antiAfkAt = now
	local ok = pcall(function()
		local virtualUser = game:GetService("VirtualUser")
		virtualUser:CaptureController()
		virtualUser:ClickButton1(Vector2.new(0, 0))
	end)
	if not ok then
		pcall(function()
			local virtualUser = game:GetService("VirtualUser")
			virtualUser:CaptureController()
		end)
	end
end

function Misc.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
end

function Misc.Update()
	applyFullbright(Settings.bool("world_fullbright"))
	applyFov(Settings.bool("world_fov_enabled"))
	if Settings.bool("world_antiafk") then
		pulseAntiAfk()
	else
		antiAfkAt = 0
	end
end

function Misc.Unload()
	applyFullbright(false)
	applyFov(false)
end

return Misc
