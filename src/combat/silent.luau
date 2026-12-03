-- Roselith :: silent aim
-- Redirects the game's own raycasts toward a candidate inside a degree-based
-- FOV cone. Nothing moves on screen: the shot leaves at a different angle,
-- which is what makes it invisible in first person.

local ctx = ...

local Silent = { __name = "silent" }

local Runtime, Settings, Targets, Hook

local state = {
	position = nil,
	origin = nil,
	reason = nil,
}

local METHODS = { "Raycast", "FindPartOnRay", "FindPartOnRayWithIgnoreList", "FindPartOnRayWithWhitelist" }

local pack = table.pack or function(...)
	return { n = select("#", ...), ... }
end

--------------------------------------------------------------------------------
-- helpers
--------------------------------------------------------------------------------

local function activationHeld()
	if not Settings.bool("silent_enabled") then
		return false
	end
	if Settings.bool("silent_requirefire") and not Runtime.keyDown("MouseButton1") then
		return false
	end
	return true
end

local function chancePass()
	local chance = Settings.number("silent_chance", 100)
	if chance >= 100 then
		return true
	end
	if chance <= 0 then
		return false
	end
	return math.random() * 100 <= chance
end

local function spreadPoint(position, origin)
	local spread = Settings.number("silent_spread", 0)
	if spread <= 0 then
		return position
	end
	local radius = spread * ((position - origin).Magnitude / 100)
	if radius <= 0 then
		return position
	end
	local offset = Vector3.new(
		(math.random() - 0.5) * 2,
		(math.random() - 0.5) * 2,
		(math.random() - 0.5) * 2
	)
	if offset.Magnitude < 0.001 then
		return position
	end
	return position + offset.Unit * (math.random() * radius)
end

local function redirect(origin, direction, maxAngle)
	if not state.position then
		return nil
	end
	local delta = state.position - origin
	if delta.Magnitude < 0.1 then
		return nil
	end
	if Runtime.angleBetween(direction, delta) > maxAngle then
		return nil
	end
	local point = spreadPoint(state.position, origin)
	local redirected = point - origin
	if redirected.Magnitude < 0.01 then
		return nil
	end
	return redirected.Unit * direction.Magnitude
end

--------------------------------------------------------------------------------
-- namecall handlers
--------------------------------------------------------------------------------

local function raycastHandler(_, ...)
	if not activationHeld() or not chancePass() then
		return nil
	end
	local args = pack(...)
	local origin = args[1]
	local direction = args[2]
	if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return nil
	end
	local redirected = redirect(origin, direction, Settings.number("silent_fov", 12))
	if not redirected then
		return nil
	end
	args[2] = redirected
	return args
end

local function rayObjectHandler(_, ...)
	if not activationHeld() or not chancePass() then
		return nil
	end
	local args = pack(...)
	local ray = args[1]
	if typeof(ray) ~= "Ray" then
		return nil
	end
	local redirected = redirect(ray.Origin, ray.Direction, Settings.number("silent_fov", 12))
	if not redirected then
		return nil
	end
	args[1] = Ray.new(ray.Origin, redirected)
	return args
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

local function refreshTarget()
	if not Settings.bool("silent_enabled") then
		state.position = nil
		return
	end
	local camera = Runtime.camera()
	if not camera then
		state.position = nil
		return
	end
	local origin = camera.CFrame.Position
	local entry = Targets.bestForRay(origin, camera.CFrame.LookVector, Settings.number("silent_fov", 12), {
		part = Settings.text("silent_part", "head"),
		visibleOnly = Settings.bool("silent_visible"),
	})
	state.origin = origin
	state.position = entry and entry.position or nil
end

-- The namecall hook is the riskiest thing this project does: it edits the game
-- metatable and replaces __namecall, which some titles treat as tampering and
-- which some executors handle badly. Installing it on inject for a feature that
-- is switched off was crashing clients, so it is now bound to the toggle.
local hooked = false

local function engage()
	if hooked or not Hook then
		return
	end
	local ok, reason = Hook.install()
	if not ok then
		state.reason = reason
		ctx.report("silent aim unavailable: " .. tostring(reason))
		return
	end
	Hook.register("Raycast", raycastHandler)
	Hook.register("FindPartOnRay", rayObjectHandler)
	Hook.register("FindPartOnRayWithIgnoreList", rayObjectHandler)
	Hook.register("FindPartOnRayWithWhitelist", rayObjectHandler)
	hooked = true
end

local function disengage()
	if not hooked or not Hook then
		return
	end
	for _, method in ipairs(METHODS) do
		Hook.unregister(method)
	end
	Hook.uninstall()
	hooked = false
end

function Silent.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
	Hook = ctx.modules.hook
end

function Silent.Update()
	if not Settings or not Targets then
		return
	end
	local enabled = Settings.bool("silent_enabled")
	if enabled and not hooked then
		engage()
	elseif not enabled and hooked then
		disengage()
	end
	refreshTarget()
end

function Silent.Unload()
	disengage()
	state.position = nil
end

return Silent
