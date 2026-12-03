-- Roselith :: silent aim
-- Remote based. The old build replaced the game's __namecall metamethod so it
-- could rewrite every raycast the engine made. That wrapper put a Lua call in
-- front of every method the client invoked (thousands per second) and was what
-- froze and crashed Rivals. This version never touches a metatable: it asks the
-- game's own UseItem remote to send one shot at the target, exactly like the
-- ragebot, and only while you are already firing.

local ctx = ...

local Silent = { __name = "silent" }

local Runtime, Settings, Targets

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local localPlayer = Players.LocalPlayer

local util, enumLibrary, fighterController
local cachedRemote
local ready = false
local lastResolve = 0
local lastFire = 0

local DEFAULT_INTERVAL = 0.08
-- If the crosshair is already this close to the target the game's own shot
-- lands; sending another one just doubles the remote traffic.
local ALREADY_ON_TARGET = 1.0

--------------------------------------------------------------------------------
-- helpers
--------------------------------------------------------------------------------

local function finite(vector)
	if typeof(vector) ~= "Vector3" then
		return false
	end
	return vector.X == vector.X
		and vector.Y == vector.Y
		and vector.Z == vector.Z
		and math.abs(vector.X) < 1e6
		and math.abs(vector.Y) < 1e6
		and math.abs(vector.Z) < 1e6
end

local function requireModule(parent, name)
	if not parent then
		return nil
	end
	local module = parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok then
		return result
	end
	return nil
end

local function resolve()
	local modules = ReplicatedStorage:FindFirstChild("Modules")
	if modules then
		util = util or requireModule(modules, "Utility")
		enumLibrary = enumLibrary or requireModule(modules, "EnumLibrary")
	end

	local scripts = localPlayer:FindFirstChild("PlayerScripts")
	local controllers = scripts and scripts:FindFirstChild("Controllers")
	if controllers then
		fighterController = fighterController or requireModule(controllers, "FighterController")
	end

	ready = util ~= nil and enumLibrary ~= nil and fighterController ~= nil
	return ready
end

local function useItemRemote()
	if cachedRemote and cachedRemote.Parent then
		return cachedRemote
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local replication = remotes and remotes:FindFirstChild("Replication")
	local fighter = replication and replication:FindFirstChild("Fighter")
	cachedRemote = fighter and fighter:FindFirstChild("UseItem") or nil
	return cachedRemote
end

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

--------------------------------------------------------------------------------
-- firing
--------------------------------------------------------------------------------

local function shoot(entry, origin)
	local remote = useItemRemote()
	local item = fighterController
		and fighterController.LocalFighter
		and fighterController.LocalFighter.EquippedItem
	if not remote or not item or not entry.part then
		return
	end
	if type(item.Get) ~= "function" then
		return
	end
	if not finite(origin) or not finite(entry.part.Position) then
		return
	end

	local point = spreadPoint(entry.part.Position, origin)
	if not finite(point) then
		return
	end
	if (point - origin).Magnitude < 0.5 then
		return
	end
	local aimCF = CFrame.lookAt(origin, point)

	local key0 = string.char(0)
	local key1 = string.char(1)
	local key2 = string.char(2)
	local key3 = string.char(3)

	local objectId
	local enumOk, startShooting = pcall(function()
		objectId = item:Get("ObjectID")
		return enumLibrary:ToEnum("StartShooting")
	end)
	if not enumOk or objectId == nil or startShooting == nil then
		return
	end

	local cameraData = {}
	cameraData[key1] = {
		[key0] = util:EncodeCFrame(aimCF),
		[key1] = util:EncodeCFrame(entry.part.CFrame),
		[key2] = entry.part,
		[key3] = util:EncodeCFrame(entry.part.CFrame:ToObjectSpace(CFrame.new(point))),
	}

	pcall(function()
		remote:FireServer(objectId, startShooting, cameraData, nil)
	end)
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Silent.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
end

function Silent.Update()
	if not Settings or not Targets or not Runtime then
		return
	end
	if not Settings.bool("silent_enabled") then
		return
	end
	if not ready and tick() - lastResolve > 1 then
		lastResolve = tick()
		resolve()
	end
	if not ready then
		return
	end
	if not activationHeld() then
		return
	end

	local interval = Settings.number("silent_delay", DEFAULT_INTERVAL)
	if interval < 0.03 then
		interval = 0.03
	end
	if tick() - lastFire < interval then
		return
	end

	local camera = Runtime.camera()
	if not camera then
		return
	end
	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector
	if not finite(origin) or not finite(direction) then
		return
	end

	local entry = Targets.bestForRay(origin, direction, Settings.number("silent_fov", 12), {
		part = Settings.text("silent_part", "head"),
		visibleOnly = Settings.bool("silent_visible"),
		teamCheck = true,
	})
	if not entry then
		return
	end

	-- Already under the crosshair: the player's own shot covers it.
	if entry.angle and entry.angle <= ALREADY_ON_TARGET then
		return
	end
	if not chancePass() then
		return
	end

	lastFire = tick()
	pcall(shoot, entry, origin)
end

function Silent.Unload()
	cachedRemote = nil
	util = nil
	enumLibrary = nil
	fighterController = nil
	ready = false
end

return Silent
