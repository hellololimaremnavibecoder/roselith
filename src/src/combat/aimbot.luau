-- Roselith :: aimbot
-- Camera-space aim with pixel FOV, smoothing, optional movement prediction and
-- mouse-move mode for titles whose camera is locked by the game.

local ctx = ...

local Aimbot = { __name = "aimbot" }

local Runtime, Settings, Targets

local circle = nil
local activeTarget = nil

local KEY_ALIASES = {
	["mouse 1"] = "MouseButton1",
	["mouse 2"] = "MouseButton2",
	["mouse 3"] = "MouseButton3",
}

local function activationHeld()
	local raw = string.lower(Settings.text("aim_key", "Mouse 2"))
	if raw == "always" then
		return true
	end
	if raw == "none" then
		return false
	end
	return Runtime.keyDown(KEY_ALIASES[raw] or Settings.text("aim_key", "Mouse 2"))
end

--------------------------------------------------------------------------------
-- fov circle
--------------------------------------------------------------------------------

local function ensureCircle()
	if circle then
		return circle
	end
	if type(Drawing) ~= "table" or type(Drawing.new) ~= "function" then
		return nil
	end
	local ok, created = pcall(function()
		return Drawing.new("Circle")
	end)
	if not ok or not created then
		return nil
	end
	pcall(function()
		created.Thickness = 1
		created.NumSides = 64
		created.Transparency = 1
		created.Color = Color3.fromRGB(124, 227, 198)
		created.Filled = false
	end)
	circle = created
	return circle
end

local function updateCircle(shouldShow, radius, center)
	local object = ensureCircle()
	if not object then
		return
	end
	pcall(function()
		object.Visible = shouldShow
		if shouldShow then
			object.Position = center
			object.Radius = radius
		end
	end)
end

--------------------------------------------------------------------------------
-- aim
--------------------------------------------------------------------------------

local function aimPoint(entry)
	local position = entry.part.Position
	local prediction = Settings.number("aim_prediction", 0)
	if prediction > 0 then
		position = position + Runtime.velocity(entry.part) * prediction
	end
	local randomStuds = Settings.number("aim_random", 0)
	if randomStuds > 0 then
		position = position + Vector3.new(
			(math.random() - 0.5) * randomStuds,
			(math.random() - 0.5) * randomStuds,
			(math.random() - 0.5) * randomStuds
		)
	end
	return position
end

local function aimCamera(position, delta)
	local camera = Runtime.camera()
	if not camera then
		return
	end
	local smooth = math.max(Settings.number("aim_smooth", 6), 1)
	local alpha = Runtime.clamp(delta * (60 / smooth) * 0.4, 0, 1)
	local goal = CFrame.lookAt(camera.CFrame.Position, position)
	camera.CFrame = camera.CFrame:Lerp(goal, alpha)
end

local function aimMouse(position, delta)
	local move = nil
	if type(mousemoverel) == "function" then
		move = mousemoverel
	elseif type(mouseMoveRelative) == "function" then
		move = mouseMoveRelative
	end
	if not move then
		aimCamera(position, delta)
		return
	end

	local screen = Runtime.worldToScreen(position)
	if not screen then
		return
	end
	local current = Runtime.mousePosition()
	local smooth = math.max(Settings.number("aim_smooth", 6), 1)
	local alpha = Runtime.clamp(delta * (60 / smooth) * 0.4, 0, 1)
	local dx = (screen.X - current.X) * alpha
	local dy = (screen.Y - current.Y) * alpha
	if math.abs(dx) >= 0.5 or math.abs(dy) >= 0.5 then
		pcall(move, math.floor(dx), math.floor(dy))
	end
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Aimbot.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
end

function Aimbot.Update(delta)
	local enabled = Settings.bool("aim_enabled")
	local fov = Settings.number("aim_fov", 130)
	local center = Runtime.screenCenter()

	if not enabled then
		activeTarget = nil
		updateCircle(false, fov, center)
		return
	end

	updateCircle(Settings.bool("aim_circle"), fov, center)

	if not activationHeld() then
		activeTarget = nil
		return
	end

	local mode = string.lower(Settings.text("aim_mode", "camera"))
	local aimOrigin = center
	if mode == "mouse" then
		aimOrigin = Runtime.mousePosition()
	end

	local entry = Targets.best({
		part = Settings.text("aim_part", "head"),
		center = aimOrigin,
		fov = fov,
		teamCheck = Settings.bool("aim_team"),
		visibleOnly = Settings.bool("aim_visible"),
		maxDistance = Settings.number("aim_maxdist", 900),
		sortBy = "screen",
	})

	activeTarget = entry
	if not entry then
		return
	end

	local position = aimPoint(entry)
	if mode == "mouse" then
		aimMouse(position, delta)
	else
		aimCamera(position, delta)
	end
end

function Aimbot.target()
	return activeTarget
end

function Aimbot.Unload()
	if circle then
		pcall(function()
			circle:Remove()
		end)
		circle = nil
	end
	activeTarget = nil
end

return Aimbot
