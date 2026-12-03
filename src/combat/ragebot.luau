-- Roselith :: ragebot
-- Rivals fighter loop. Walks the closest live opponent, desyncs the root for a
-- single frame so the shot origin sits on them, and pushes UseItem with encoded
-- camera data at a fixed cadence. Every control lives in the combat tab; there
-- is no separate overlay and no globals.

local ctx = ...

local Ragebot = { __name = "ragebot" }

local Runtime, Settings, Notify, Targets

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local localPlayer = Players.LocalPlayer

local SLOT_INDEX = { Primary = 1, Secondary = 2, Melee = 3 }
local VOID_FLOOR = -40
-- Anything faster than this risks the server kicking the client for remote
-- spam long before it helps the aim.
local MIN_FIRE_RATE = 0.05
local DANGER_NAMES = { "kill", "lava", "death", "hazard", "damage", "chainsaw", "subspace tripmine" }

-- A NaN or infinite CFrame assigned to a humanoid root hard-crashes the client,
-- so every position that reaches a CFrame write is checked first.
local function finiteVector(vector)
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

local util, enumLibrary, fighterController, spectateController
local cachedRemote
local lastRemoteScan = 0
local ready = false
local lastResolve = 0

local character, humanoid, root
local currentTrack
local loadedEmote = nil
local lastPosition = Vector3.zero
local lastSafeCF = nil
local lastFire = 0
local pendingRestore = nil
local restoreConnection = nil
local deflecting = {}
local connections = {}
local charConnections = {}
local running = false

local function report(message)
	if Notify and type(Notify.push) == "function" then
		Notify.push(message)
	elseif type(warn) == "function" then
		warn("[roselith] " .. tostring(message))
	end
end

--------------------------------------------------------------------------------
-- fighter modules
--------------------------------------------------------------------------------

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
		spectateController = spectateController or requireModule(controllers, "SpectateController")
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
	if cachedRemote then
		return cachedRemote
	end

	if tick() - lastRemoteScan < 5 then
		return nil
	end
	lastRemoteScan = tick()

	-- Some Rivals builds move the remote between updates. One bounded scan is
	-- cheaper than every shot silently failing because the hardcoded path moved.
	local ok, descendants = pcall(function()
		return ReplicatedStorage:GetDescendants()
	end)
	if ok and type(descendants) == "table" then
		for _, instance in ipairs(descendants) do
			if instance.Name == "UseItem" and instance:IsA("RemoteEvent") then
				cachedRemote = instance
				return cachedRemote
			end
		end
	end
	return nil
end

local function equippedItem()
	local fighter = fighterController and fighterController.LocalFighter
	if not fighter then
		return nil
	end
	local item = fighter.EquippedItem
	if item then
		return item
	end
	if type(fighter.Get) == "function" then
		local ok, value = pcall(function()
			return fighter:Get("EquippedItem")
		end)
		if ok and value then
			return value
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- character state
--------------------------------------------------------------------------------

local function stopTrack(fade)
	if currentTrack then
		pcall(function()
			currentTrack:Stop(fade or 0.1)
		end)
		currentTrack = nil
	end
end

local function loadTrack()
	stopTrack(0)
	if not humanoid then
		return
	end

	local id = Settings.text("rage_emote", "")
	loadedEmote = id
	if id == "" then
		return
	end

	local animId = "rbxassetid://" .. id
	if type(game.GetObjects) == "function" then
		local ok, objects = pcall(function()
			return game:GetObjects(animId)
		end)
		if ok and type(objects) == "table" and objects[1] and objects[1]:IsA("Animation") then
			animId = objects[1].AnimationId
		end
	end

	local animation = Instance.new("Animation")
	animation.AnimationId = animId

	local track = nil
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		local ok, result = pcall(function()
			return animator:LoadAnimation(animation)
		end)
		if ok then
			track = result
		end
	end
	if not track then
		local ok, result = pcall(function()
			return humanoid:LoadAnimation(animation)
		end)
		if ok then
			track = result
		end
	end
	if not track then
		return
	end

	local weight = Settings.number("rage_weight", 1)
	if weight <= 0 then
		weight = 0.001
	end
	pcall(function()
		track.Priority = Enum.AnimationPriority.Action4
		track:Play(Settings.number("rage_fade_in", 0.1), weight, Settings.number("rage_emote_speed", 1))
	end)
	currentTrack = track
end

local invisible = false

-- Local-only transparency. Cosmetic, no physics work at all.
local function applyInvisible(part)
	if part:IsA("BasePart") or part:IsA("Decal") then
		part.LocalTransparencyModifier = invisible and 1 or 0
	end
end

local function refreshInvisible()
	if not character then
		return
	end
	for _, part in ipairs(character:GetDescendants()) do
		applyInvisible(part)
	end
end

local function setInvisible(on)
	if on == invisible then
		return
	end
	invisible = on
	refreshInvisible()
end

--------------------------------------------------------------------------------
-- collision drop ("invisible" extras)
--------------------------------------------------------------------------------

-- These stay solid while the rest of the body drops collision, otherwise the
-- character has no ground contact and falls straight into the void.
local GROUND_PARTS = {
	LeftFoot = true,
	RightFoot = true,
	["Left Leg"] = true,
	["Right Leg"] = true,
	LeftLeg = true,
	RightLeg = true,
}

local FOOT_NAMES = { "LeftFoot", "RightFoot", "Left Leg", "Right Leg", "LeftLeg", "RightLeg" }

local collisionOff = false
local collisionBaseline = {}
local rootFallback = false

local function hasFootContact()
	if not character then
		return false
	end
	for _, name in ipairs(FOOT_NAMES) do
		if character:FindFirstChild(name) then
			return true
		end
	end
	return false
end

local function applyCollision(part)
	if not part:IsA("BasePart") then
		return
	end

	if part == root then
		-- Custom rigs without feet have nothing to stand on, so keep the root
		-- solid as a fallback instead of dropping the player into the void.
		if collisionOff and rootFallback then
			if collisionBaseline[part] == nil then
				collisionBaseline[part] = part.CanCollide
			end
			part.CanCollide = true
		elseif collisionBaseline[part] ~= nil then
			part.CanCollide = collisionBaseline[part]
			collisionBaseline[part] = nil
		end
		return
	end

	if GROUND_PARTS[part.Name] then
		local baseline = collisionBaseline[part]
		if baseline ~= nil then
			part.CanCollide = baseline
			collisionBaseline[part] = nil
		end
		return
	end

	if collisionOff then
		if collisionBaseline[part] == nil then
			collisionBaseline[part] = part.CanCollide
		end
		part.CanCollide = false
	elseif collisionBaseline[part] ~= nil then
		part.CanCollide = collisionBaseline[part]
		collisionBaseline[part] = nil
	end
end

local function refreshCollision()
	if not character then
		return
	end
	rootFallback = not hasFootContact()
	for _, part in ipairs(character:GetDescendants()) do
		applyCollision(part)
	end
end

-- State changes only. The old build rewrote CanCollide on every part every
-- frame, which forced a physics broadphase rebuild each frame.
local function setCollisionOff(on)
	if on == collisionOff then
		return
	end
	collisionOff = on
	refreshCollision()
end

local function onCharacter(char)
	-- Restore the outgoing body first. Disconnecting without restoring is how a
	-- dropped-collision or desynced character ends up falling forever.
	setCollisionOff(false)
	setInvisible(false)

	for _, connection in ipairs(charConnections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	charConnections = {}

	character = char
	humanoid = char:WaitForChild("Humanoid", 10)
	root = char:WaitForChild("HumanoidRootPart", 10)
	lastPosition = root and root.Position or Vector3.zero
	lastSafeCF = root and root.CFrame or nil
	currentTrack = nil
	loadedEmote = nil
	invisible = false
	collisionOff = false
	collisionBaseline = {}

	charConnections[#charConnections + 1] = char.DescendantAdded:Connect(function(part)
		if invisible then
			applyInvisible(part)
		end
		if collisionOff then
			rootFallback = not hasFootContact()
			applyCollision(part)
		end
	end)

	task.wait(0.5)
	if Settings.bool("rage_enabled") and Settings.bool("rage_emote_enabled") then
		loadTrack()
	end
end

--------------------------------------------------------------------------------
-- world hazards
--------------------------------------------------------------------------------

local function isDangerous(obj)
	if obj:IsA("Model") then
		if Players:GetPlayerFromCharacter(obj) then
			return false
		end
	elseif obj:IsA("BasePart") then
		local model = obj:FindFirstAncestorOfClass("Model")
		if model and Players:GetPlayerFromCharacter(model) then
			return false
		end
	end
	local name = string.lower(obj.Name)
	for _, needle in ipairs(DANGER_NAMES) do
		if string.find(name, needle, 1, true) then
			return true
		end
	end
	return false
end

-- Disarm, never move. Teleporting map parts to y = -500 and anchoring them
-- rips the map out from under the physics solver, which is what was crashing
-- the client. Turning off collision and touch is enough to make a hazard inert.
local function sink(obj)
	if obj:IsA("BasePart") then
		pcall(function()
			obj.CanCollide = false
			obj.CanTouch = false
		end)
	elseif obj:IsA("Model") then
		for _, part in ipairs(obj:GetDescendants()) do
			if part:IsA("BasePart") then
				pcall(function()
					part.CanCollide = false
					part.CanTouch = false
				end)
			end
		end
	end
end

-- One cheap pass each time the ragebot is armed, then DescendantAdded covers
-- new hazards. Never call Workspace:GetDescendants() here: on a big map that
-- single call is what froze the game.
local function scanHazards()
	local deadline = os.clock() + 0.01
	local seen = 0

	local function visit(obj)
		if isDangerous(obj) then
			pcall(sink, obj)
		end
		seen = seen + 1
		return seen % 200 == 0 and os.clock() > deadline
	end

	for _, child in ipairs(Workspace:GetChildren()) do
		if visit(child) then
			return
		end
		if child:IsA("Model") or child:IsA("Folder") then
			for _, descendant in ipairs(child:GetChildren()) do
				if visit(descendant) then
					return
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- targeting
--------------------------------------------------------------------------------

local function updateDeflection()
	if not fighterController or not fighterController.Objects then
		return
	end
	pcall(function()
		for _, fighter in fighterController.Objects do
			local player = fighter.Player
			if player then
				local alive = fighter.Entity and fighter.Entity:IsAlive()
				if not alive or fighter:Get("IsSpectating") then
					deflecting[player] = false
				else
					local equipped = fighter.EquippedItem
					local viewName = equipped and equipped.ViewModel and equipped.ViewModel.Name or ""
					local cooldown = equipped and equipped._attack_cooldown or 0
					deflecting[player] = (viewName == "Katana" or viewName == "Chainsaw") and cooldown > tick()
				end
			end
		end
	end)
end

local function isEnemy(player)
	if player == localPlayer then
		return false
	end

	if spectateController then
		local duel = spectateController.CurrentDuelSubject
		if duel and type(duel.GetDueler) == "function" then
			local me = duel:GetDueler(localPlayer)
			local myTeam = me and me:Get("TeamID") or nil
			if myTeam and duel.Duelers then
				for _, dueler in duel.Duelers do
					if dueler.Player == player then
						return dueler:Get("TeamID") ~= myTeam
					end
				end
			end
		end
	end

	local otherTeam = player:GetAttribute("TeamID")
	local myTeam = localPlayer:GetAttribute("TeamID")
	if otherTeam and myTeam then
		return otherTeam ~= myTeam
	end
	return true
end

local lockedPlayer = nil
local lockedUntil = 0

local function closestTarget()
	if not Targets or not root then
		return nil
	end

	local part = Settings.text("rage_aimpart", "head")
	local maxDistance = Settings.number("rage_maxdist", 1000)
	local visibleOnly = Settings.bool("rage_visible")
	local sortBy = Settings.text("rage_target", "distance")
	if sortBy ~= "distance" and sortBy ~= "screen" then
		sortBy = "distance"
	end

	local candidates = Targets.collect({
		part = part,
		teamCheck = false,
		visibleOnly = visibleOnly,
		maxDistance = maxDistance,
		sortBy = sortBy,
	})

	local enemies = {}
	for _, entry in ipairs(candidates) do
		if isEnemy(entry.player) then
			enemies[#enemies + 1] = entry
		end
	end
	candidates = enemies
	if #candidates == 0 then
		return nil
	end

	-- Keep the same target for a moment. Constant re-picking at 20 Hz is what
	-- makes a ragebot look like it is twitching between two players.
	if Settings.bool("rage_lock") and lockedPlayer and tick() < lockedUntil then
		for _, entry in ipairs(candidates) do
			if entry.player == lockedPlayer then
				return entry
			end
		end
	end

	local best = candidates[1]
	if Settings.text("rage_target", "distance") == "health" then
		for _, entry in ipairs(candidates) do
			local bestHealth = best.humanoid and best.humanoid.Health or math.huge
			local entryHealth = entry.humanoid and entry.humanoid.Health or math.huge
			if entryHealth < bestHealth then
				best = entry
			end
		end
	end

	lockedPlayer = best.player
	lockedUntil = tick() + 0.35
	return best
end

--------------------------------------------------------------------------------
-- firing
--------------------------------------------------------------------------------

local function desyncTo(myRoot, targetCF)
	if not myRoot or not myRoot.Parent or not finiteVector(targetCF.Position) then
		return
	end

	local oldCF = myRoot.CFrame
	local oldVelocity = myRoot.AssemblyLinearVelocity
	local oldRotation = myRoot.AssemblyAngularVelocity

	local function restore()
		if myRoot and myRoot.Parent then
			pcall(function()
				myRoot.CFrame = oldCF
				myRoot.AssemblyLinearVelocity = oldVelocity
				myRoot.AssemblyAngularVelocity = oldRotation
			end)
		end
	end

	-- Keep the pending restore reachable: if the script unloads mid-shot the
	-- character must still be put back where it was.
	pendingRestore = restore
	myRoot.CFrame = targetCF

	local connection
	connection = RunService.RenderStepped:Connect(function()
		connection:Disconnect()
		restoreConnection = nil
		pendingRestore = nil
		restore()
	end)
	restoreConnection = connection
end

local function fire(item, originCF, aimPart)
	local remote = useItemRemote()
	if not remote or not item or not aimPart then
		return
	end
	if not finiteVector(aimPart.Position) or not finiteVector(originCF.Position) then
		return
	end
	if type(util) ~= "table" or type(util.EncodeCFrame) ~= "function" then
		return
	end

	local prediction = Settings.number("rage_prediction", 0)
	local velocity = Runtime.velocity(aimPart)
	local jitter = Vector3.new(
		(math.random() - 0.5) * 0.02,
		(math.random() - 0.5) * 0.02,
		(math.random() - 0.5) * 0.02
	)
	local aimedPosition = aimPart.Position + velocity * prediction + jitter
	local originPosition = originCF.Position
	if (originPosition - aimPart.Position).Magnitude < 0.05 then
		-- CFrame.lookAt with a zero-length direction produces NaNs, which put
		-- the character at invalid coordinates. Nudge instead.
		originPosition = originPosition + Vector3.new(0, 0.1, 0)
	end
	local aimCF = CFrame.lookAt(originPosition, aimedPosition)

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
		[key1] = util:EncodeCFrame(aimPart.CFrame),
		[key2] = aimPart,
		[key3] = util:EncodeCFrame(aimPart.CFrame:ToObjectSpace(CFrame.new(aimedPosition))),
	}

	pcall(function()
		remote:FireServer(objectId, startShooting, cameraData, nil)
	end)
end

--------------------------------------------------------------------------------
-- frame loop
--------------------------------------------------------------------------------

local function onHeartbeat()
	if not running then
		return
	end

	if not ready and tick() - lastResolve > 1 then
		lastResolve = tick()
		resolve()
	end

	-- Absolutely nothing below this point may run while the ragebot is off.
	-- The old build did the "anti void" rescue before this check, so a disabled
	-- ragebot still wrote root.CFrame every frame and could drop you into the
	-- map. Turning the toggle off must mean zero CFrame and zero collision
	-- writes.
	if not Settings.bool("rage_enabled") then
		if invisible then
			setInvisible(false)
		end
		if collisionOff then
			setCollisionOff(false)
		end
		return
	end

	if not character or not root or not root.Parent then
		return
	end

	setInvisible(Settings.bool("rage_invisible"))
	setCollisionOff(Settings.bool("rage_invisible"))

	-- Only ever rescue back to a spot we actually stood on. No hardcoded
	-- height: on a floating map y = 50 is under the world.
	if root.Position.Y < VOID_FLOOR then
		if lastSafeCF then
			root.CFrame = lastSafeCF
			root.AssemblyLinearVelocity = Vector3.zero
		end
	elseif root.Position.Y > 5 and humanoid and humanoid.FloorMaterial ~= Enum.Material.Air then
		lastSafeCF = root.CFrame
	end

	if Settings.bool("rage_stop_on_move") and currentTrack and currentTrack.IsPlaying then
		local moved = (root.Position - lastPosition).Magnitude > 0.1
		local jumping = humanoid and humanoid:GetState() == Enum.HumanoidStateType.Jumping
		if moved or jumping then
			stopTrack(Settings.number("rage_fade_out", 0.1))
		end
	end
	lastPosition = root.Position

	if not ready then
		return
	end

	updateDeflection()

	local entry = closestTarget()
	if not entry then
		return
	end

	if not entry.humanoid or entry.humanoid.Health <= 0 or deflecting[entry.player] then
		return
	end
	if not fighterController.LocalFighter then
		return
	end
	local item = equippedItem()
	if not item then
		return
	end
	local fireRate = Settings.number("rage_firerate", 0.05)
	if fireRate < MIN_FIRE_RATE then
		fireRate = MIN_FIRE_RATE
	end
	if tick() - lastFire < fireRate then
		return
	end

	local chance = Settings.number("rage_hitchance", 100)
	if chance < 100 and math.random() * 100 > chance then
		return
	end

	local aimPart = entry.part or entry.root
	if not aimPart or not finiteVector(aimPart.Position) or not finiteVector(entry.root.Position) then
		return
	end
	lastFire = tick()

	local targetPosition
	if Settings.bool("rage_desync") then
		-- Fixed, predictable spot: a hair above the target's root, never a
		-- random radius, never a random height, never below the target.
		targetPosition = entry.root.Position + Vector3.new(0, 1, 0)
		if (targetPosition - aimPart.Position).Magnitude < 0.5 then
			targetPosition = targetPosition + Vector3.new(0, 0.5, 0)
		end
	end

	local originCF
	if targetPosition then
		-- Opt-in and risky: this moves your root for one frame, which some
		-- servers read as a position desync.
		local desyncCF = CFrame.lookAt(targetPosition, aimPart.Position) * CFrame.Angles(math.rad(180), 0, 0)
		desyncTo(root, desyncCF)
		originCF = desyncCF
	else
		-- Default path: fire from the real camera and never write a CFrame.
		-- Same result, no teleport, nothing for position validation to flag.
		local camera = Runtime and Runtime.camera()
		originCF = camera and camera.CFrame or root.CFrame
	end

	pcall(fire, item, originCF, aimPart)
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Ragebot.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Notify = ctx.modules.notify
	Targets = ctx.modules.targets

	running = true

	connections[#connections + 1] = localPlayer.CharacterAdded:Connect(function(char)
		task.spawn(onCharacter, char)
	end)

	connections[#connections + 1] = Players.PlayerRemoving:Connect(function(player)
		deflecting[player] = nil
	end)

	connections[#connections + 1] = RunService.Heartbeat:Connect(onHeartbeat)

	connections[#connections + 1] = Workspace.DescendantAdded:Connect(function(obj)
		if not Settings.bool("rage_enabled") or not Settings.bool("rage_antihazard") then
			return
		end
		if (obj:IsA("BasePart") or obj:IsA("Model")) and isDangerous(obj) then
			pcall(sink, obj)
		end
	end)

	if localPlayer.Character then
		task.spawn(onCharacter, localPlayer.Character)
	end

	task.spawn(function()
		resolve()
		while running do
			if not ready then
				resolve()
			end
			task.wait(1)
		end
	end)

	task.spawn(function()
		local wasArmed = false
		while running do
			local armed = Settings.bool("rage_enabled") and Settings.bool("rage_antihazard")
			if armed and not wasArmed then
				scanHazards()
			end
			wasArmed = armed
			task.wait(1)
		end
	end)

	task.spawn(function()
		while running do
			task.wait(1)
			if Settings.bool("rage_enabled") and fighterController and fighterController.LocalFighter then
				local slot = SLOT_INDEX[Settings.text("rage_slot", "Primary")] or 1
				pcall(function()
					fighterController.LocalFighter:EquipItem(slot)
				end)
			end
			local emoteOn = Settings.bool("rage_enabled") and Settings.bool("rage_emote_enabled")
			local emote = Settings.text("rage_emote", "")
			if not emoteOn then
				if currentTrack then
					stopTrack(Settings.number("rage_fade_out", 0.1))
				end
				loadedEmote = nil
			elseif emote ~= loadedEmote then
				loadTrack()
			end
		end
	end)
end

function Ragebot.Unload()
	running = false

	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	connections = {}

	-- Put the character back before dropping every reference: a shot that was
	-- still waiting for its restore frame must not leave you at the target.
	if restoreConnection then
		pcall(function()
			restoreConnection:Disconnect()
		end)
		restoreConnection = nil
	end
	if pendingRestore then
		pcall(pendingRestore)
		pendingRestore = nil
	end

	stopTrack(0)
	setCollisionOff(false)
	setInvisible(false)

	for _, connection in ipairs(charConnections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	charConnections = {}

	deflecting = {}
	collisionBaseline = {}
	collisionOff = false
	invisible = false
	character = nil
	humanoid = nil
	root = nil
	loadedEmote = nil
end

return Ragebot
