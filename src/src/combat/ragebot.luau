-- Roselith :: ragebot
-- Rivals fighter loop. Walks the closest live opponent, desyncs the root for a
-- single frame so the shot origin sits on them, and pushes UseItem with encoded
-- camera data at a fixed cadence. Every control lives in the combat tab; there
-- is no separate overlay and no globals.

local ctx = ...

local Ragebot = { __name = "ragebot" }

local Runtime, Settings, Notify

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local localPlayer = Players.LocalPlayer

local SLOT_INDEX = { Primary = 1, Secondary = 2, Melee = 3 }
local RESTORE_BIND = "__roselith_rage_restore"
local SINK_HEIGHT = -500
local VOID_FLOOR = -40
local VOID_RETURN = 50
local DANGER_NAMES = { "kill", "lava", "death", "hazard", "damage", "chainsaw", "subspace tripmine" }

local util, enumLibrary, fighterController, spectateController
local ready = false
local lastResolve = 0

local character, humanoid, root
local currentTrack
local loadedEmote = nil
local lastPosition = Vector3.zero
local lastSafeCF = nil
local lastFire = 0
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
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local replication = remotes and remotes:FindFirstChild("Replication")
	local fighter = replication and replication:FindFirstChild("Fighter")
	return fighter and fighter:FindFirstChild("UseItem") or nil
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

-- Local-only transparency. The old version dropped CanCollide on every limb,
-- which made the character fall through the map and forced a physics rebuild
-- every frame. This is cosmetic and costs nothing.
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

local function onCharacter(char)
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

	charConnections[#charConnections + 1] = char.DescendantAdded:Connect(function(part)
		if invisible then
			applyInvisible(part)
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
	if obj:IsA("Model") and Players:GetPlayerFromCharacter(obj) then
		return false
	end
	local name = string.lower(obj.Name)
	for _, needle in ipairs(DANGER_NAMES) do
		if string.find(name, needle, 1, true) then
			return true
		end
	end
	return false
end

local function sink(obj)
	if obj:IsA("BasePart") then
		obj.CFrame = CFrame.new(obj.Position.X, SINK_HEIGHT, obj.Position.Z)
		obj.AssemblyLinearVelocity = Vector3.zero
		obj.AssemblyAngularVelocity = Vector3.zero
		obj.Anchored = true
	elseif obj:IsA("Model") then
		local primary = obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart")
		if primary then
			primary.CFrame = CFrame.new(primary.Position.X, SINK_HEIGHT, primary.Position.Z)
			primary.AssemblyLinearVelocity = Vector3.zero
			primary.AssemblyAngularVelocity = Vector3.zero
			primary.Anchored = true
		end
	end
end

-- One pass when the ragebot is switched on, then DescendantAdded covers new
-- hazards. The old version walked Workspace:GetDescendants() twice a second,
-- which is what tanked the framerate.
local hazardsScanned = false

local function scanHazards()
	if hazardsScanned then
		return
	end
	hazardsScanned = true
	local deadline = os.clock() + 0.02
	local seen = 0
	for _, obj in ipairs(Workspace:GetDescendants()) do
		if isDangerous(obj) then
			pcall(sink, obj)
		end
		seen = seen + 1
		if seen % 250 == 0 and os.clock() > deadline then
			break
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

local function closestTarget()
	local myRoot = root
	if not myRoot then
		return nil
	end
	local bestPlayer, bestRoot, bestHead, bestDistance = nil, nil, nil, 500
	for _, player in ipairs(Players:GetPlayers()) do
		if isEnemy(player) then
			local char = player.Character
			local pRoot = char and char:FindFirstChild("HumanoidRootPart")
			local pHead = char and char:FindFirstChild("Head")
			local pHum = char and char:FindFirstChildWhichIsA("Humanoid")
			if pRoot and pHead and pHum then
				local distance = (myRoot.Position - pRoot.Position).Magnitude
				if distance < bestDistance then
					bestPlayer, bestRoot, bestHead, bestDistance = player, pRoot, pHead, distance
				end
			end
		end
	end
	return bestPlayer, bestRoot, bestHead
end

--------------------------------------------------------------------------------
-- firing
--------------------------------------------------------------------------------

local function randomTenths(low, high)
	if high < low then
		high = low
	end
	local lo = math.floor(low * 10 + 0.5)
	local hi = math.floor(high * 10 + 0.5)
	if hi < lo then
		hi = lo
	end
	return math.random(lo, hi) / 10
end

local function desyncTo(myRoot, targetCF)
	local oldCF = myRoot.CFrame
	local oldVelocity = myRoot.AssemblyLinearVelocity
	local oldRotation = myRoot.AssemblyAngularVelocity
	myRoot.CFrame = targetCF
	RunService:BindToRenderStep(RESTORE_BIND, 101, function()
		RunService:UnbindFromRenderStep(RESTORE_BIND)
		if myRoot and myRoot.Parent then
			pcall(function()
				myRoot.CFrame = oldCF
				myRoot.AssemblyLinearVelocity = oldVelocity
				myRoot.AssemblyAngularVelocity = oldRotation
			end)
		end
	end)
end

local function fire(item, originCF, head)
	local remote = useItemRemote()
	if not remote then
		return
	end

	local jitter = Vector3.new(
		(math.random() - 0.5) * 0.1,
		(math.random() - 0.5) * 0.1,
		(math.random() - 0.5) * 0.1
	)
	local aimedPosition = head.Position + jitter
	local originPosition = originCF.Position
	if (originPosition - head.Position).Magnitude < 0.05 then
		-- CFrame.lookAt with a zero-length direction produces NaNs, which put
		-- the character at invalid coordinates. Nudge instead.
		originPosition = originPosition + Vector3.new(0, 0.1, 0)
	end
	local aimCF = CFrame.lookAt(originPosition, head.Position)

	local key0 = string.char(0)
	local key1 = string.char(1)
	local key2 = string.char(2)
	local key3 = string.char(3)

	local cameraData = {}
	cameraData[key1] = {
		[key0] = util:EncodeCFrame(aimCF),
		[key1] = util:EncodeCFrame(head.CFrame),
		[key2] = head,
		[key3] = util:EncodeCFrame(head.CFrame:ToObjectSpace(CFrame.new(aimedPosition))),
	}

	remote:FireServer(
		item:Get("ObjectID"),
		enumLibrary:ToEnum("StartShooting"),
		cameraData,
		nil
	)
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

	if not character or not root or not root.Parent then
		return
	end

	setInvisible(Settings.bool("rage_enabled") and Settings.bool("rage_invisible"))

	if root.Position.Y < VOID_FLOOR then
		local safe = lastSafeCF
		if safe then
			root.CFrame = safe
		else
			root.CFrame = CFrame.new(root.Position.X, VOID_RETURN, root.Position.Z)
		end
		root.AssemblyLinearVelocity = Vector3.zero
	elseif root.Position.Y > 5 then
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

	if not ready or not Settings.bool("rage_enabled") then
		return
	end

	updateDeflection()

	local targetPlayer, targetRoot, targetHead = closestTarget()
	if not targetPlayer or not targetRoot or not targetHead then
		return
	end

	local targetHumanoid = targetPlayer.Character and targetPlayer.Character:FindFirstChildWhichIsA("Humanoid")
	if not targetHumanoid or targetHumanoid.Health <= 0 or deflecting[targetPlayer] then
		return
	end
	if not fighterController.LocalFighter then
		return
	end
	local item = fighterController.LocalFighter.EquippedItem
	if not item then
		return
	end
	local fireRate = Settings.number("rage_firerate", 0.05)
	if tick() - lastFire < fireRate then
		return
	end
	lastFire = tick()

	local targetPosition
	if Settings.bool("rage_random_teleport") then
		local angle = math.random() * math.pi * 2
		local radius = randomTenths(Settings.number("rage_min_radius", 3), Settings.number("rage_max_radius", 8))
		local height = randomTenths(Settings.number("rage_height_min", -1), Settings.number("rage_height_max", 3))
		targetPosition = targetRoot.Position + Vector3.new(math.cos(angle) * radius, height, math.sin(angle) * radius)
	else
		local behind = Settings.number("rage_behind", 5)
		targetPosition = targetRoot.CFrame:PointToWorldSpace(Vector3.new(0, 0, behind))
	end

	local tooFar = (targetPosition - targetRoot.Position).Magnitude > 25
	if targetPosition.Y < 1 or targetPosition.Y > 200 or tooFar then
		targetPosition = targetRoot.Position + Vector3.new(0, 2, 2)
	end
	if (targetPosition - targetHead.Position).Magnitude < 0.1 then
		targetPosition = targetPosition + Vector3.new(0, 0.5, 0)
	end

	local desyncCF
	if Settings.bool("rage_desync") then
		desyncCF = CFrame.lookAt(targetPosition, targetHead.Position) * CFrame.Angles(math.rad(180), 0, 0)
	else
		desyncCF = root.CFrame
	end

	desyncTo(root, desyncCF)
	pcall(fire, item, desyncCF, targetHead)
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Ragebot.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Notify = ctx.modules.notify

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
		local wasEnabled = false
		while running do
			local enabled = Settings.bool("rage_enabled")
			if enabled and not wasEnabled and Settings.bool("rage_antihazard") then
				scanHazards()
			end
			wasEnabled = enabled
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

	pcall(function()
		RunService:UnbindFromRenderStep(RESTORE_BIND)
	end)

	stopTrack(0)
	restoreCollision()

	deflecting = {}
	originalCollision = {}
	collisionDropped = false
	character = nil
	humanoid = nil
	root = nil
	loadedEmote = nil
end

return Ragebot
