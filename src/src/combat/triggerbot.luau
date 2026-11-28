-- Roselith :: triggerbot
-- Ray-based: casts through the crosshair (plus an optional pixel ring) and fires
-- once an enemy stays under it for the configured reaction time.

local ctx = ...

local Triggerbot = { __name = "triggerbot" }

local Runtime, Settings, Targets

local accumulated = 0
local lastClick = 0

local function excludeFilter()
	return Enum.RaycastFilterType.Exclude or Enum.RaycastFilterType.Blacklist
end

local function playerFromInstance(instance)
	if not instance then
		return nil
	end
	local character = instance:FindFirstAncestorOfClass("Model")
	while character do
		local player = Runtime.Players:GetPlayerFromCharacter(character)
		if player then
			return player, character
		end
		character = character.Parent and character.Parent:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function castAt(screenOffsetX, screenOffsetY)
	local camera = Runtime.camera()
	local player = Runtime.localPlayer()
	if not camera or not player then
		return nil
	end

	local origin = camera.CFrame.Position
	local viewport = Runtime.viewport()
	local center = Vector2.new(viewport.X / 2 + screenOffsetX, viewport.Y / 2 + screenOffsetY)
	local ray = camera:ViewportPointToRay(center.X, center.Y)
	local direction = ray.Direction * Settings.number("trigger_maxdist", 1000)

	local params = RaycastParams.new()
	params.FilterType = excludeFilter()
	params.IgnoreWater = true
	params.FilterDescendantsInstances = { player.Character }

	local result = workspace:Raycast(origin, direction, params)
	if not result then
		return nil
	end
	return result.Instance
end

local function targetUnderCrosshair()
	local radius = Settings.number("trigger_fov", 14)
	local instance = castAt(0, 0)
	if instance then
		return instance
	end
	if radius <= 0 then
		return nil
	end
	local rings = { 0, 90, 180, 270, 45, 135, 225, 315 }
	for _, angle in ipairs(rings) do
		local radians = math.rad(angle)
		local hit = castAt(math.cos(radians) * radius, math.sin(radians) * radius)
		if hit then
			return hit
		end
	end
	return nil
end

local function fire()
	local click = nil
	if type(mouse1click) == "function" then
		click = mouse1click
	elseif type(mouse1press) == "function" and type(mouse1release) == "function" then
		click = function()
			mouse1press()
			task.wait(0.02)
			mouse1release()
		end
	else
		local virtualUser = game:GetService("VirtualUser")
		click = function()
			virtualUser:CaptureController()
			virtualUser:ClickButton1(Vector2.new(0, 0))
		end
	end
	local ok = pcall(click)
	lastClick = os.clock()
	return ok
end

local function activationHeld()
	local key = string.lower(Settings.text("trigger_key", "always"))
	if key == "always" then
		return true
	end
	if key == "mouse 1" then
		return Runtime.keyDown("MouseButton1")
	elseif key == "mouse 2" then
		return Runtime.keyDown("MouseButton2")
	elseif key == "none" then
		return false
	end
	return Runtime.keyDown(key)
end

function Triggerbot.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
end

function Triggerbot.Update(delta)
	if not Settings.bool("trigger_enabled") then
		accumulated = 0
		return
	end
	if not activationHeld() then
		accumulated = 0
		return
	end

	local instance = targetUnderCrosshair()
	if not instance then
		accumulated = 0
		return
	end

	local player = playerFromInstance(instance)
	if not player then
		accumulated = 0
		return
	end

	local localPlayer = Runtime.localPlayer()
	if player == localPlayer then
		accumulated = 0
		return
	end

	if Settings.bool("trigger_visible") then
		local _, _, root = Runtime.alive(player)
		if not root then
			accumulated = 0
			return
		end
	end

	local required = Settings.number("trigger_delay", 60) / 1000
	accumulated = accumulated + delta
	if accumulated >= required and os.clock() - lastClick > 0.05 then
		fire()
		accumulated = 0
	end
end

return Triggerbot
