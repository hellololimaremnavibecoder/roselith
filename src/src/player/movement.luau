-- Roselith :: movement
-- Speed, jump, fly and noclip with explicit state capture, so disabling always
-- puts the humanoid back exactly where the game left it.

local ctx = ...

local Movement = { __name = "movement" }

local Runtime, Settings

local saved = nil        -- humanoid values captured when a feature first applies
local flying = false
local touchedCollide = {} -- [part] = previous CanCollide

local function capture(humanoid)
	if saved then
		return
	end
	saved = {
		walkSpeed = humanoid.WalkSpeed,
		jumpPower = humanoid.JumpPower,
		useJumpPower = humanoid.UseJumpPower,
		platformStand = humanoid.PlatformStand,
	}
end

local function release(humanoid)
	if not saved then
		return
	end
	pcall(function()
		humanoid.WalkSpeed = saved.walkSpeed
		humanoid.JumpPower = saved.jumpPower
		humanoid.UseJumpPower = saved.useJumpPower
		humanoid.PlatformStand = saved.platformStand
	end)
	saved = nil
	flying = false
end

local function clearNoclip()
	for part, previous in pairs(touchedCollide) do
		if part.Parent then
			pcall(function()
				part.CanCollide = previous
			end)
		end
		touchedCollide[part] = nil
	end
end

local function applyNoclip(character, enabled)
	if not enabled then
		clearNoclip()
		return
	end
	for _, part in ipairs(character:GetDescendants()) do
		if part:IsA("BasePart") and part.CanCollide then
			touchedCollide[part] = true
			part.CanCollide = false
		end
	end
end

local function inputDown(keyCode)
	local ok, held = pcall(function()
		return Runtime.Input:IsKeyDown(keyCode)
	end)
	return ok and held
end

local function flyStep(humanoid, root, delta)
	local camera = Runtime.camera()
	if not camera then
		return
	end

	humanoid.PlatformStand = true

	local look = camera.CFrame.LookVector
	local right = camera.CFrame.RightVector
	local move = Vector3.zero

	if inputDown(Enum.KeyCode.W) then
		move = move + look
	end
	if inputDown(Enum.KeyCode.S) then
		move = move - look
	end
	if inputDown(Enum.KeyCode.D) then
		move = move + right
	end
	if inputDown(Enum.KeyCode.A) then
		move = move - right
	end
	if inputDown(Enum.KeyCode.Space) then
		move = move + Vector3.yAxis
	end
	if inputDown(Enum.KeyCode.LeftControl) then
		move = move - Vector3.yAxis
	end

	if move.Magnitude > 0 then
		local speed = Settings.number("move_flyspeed", 48)
		root.CFrame = root.CFrame + move.Unit * speed * delta
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
		end)
	end
end

function Movement.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
end

function Movement.Update(delta)
	local _, humanoid, root = Runtime.alive(Runtime.localPlayer())
	if not humanoid or not root then
		if saved then
			saved = nil
			flying = false
		end
		if next(touchedCollide) then
			clearNoclip()
		end
		return
	end

	local character = root.Parent

	local wantSpeed = Settings.bool("move_speed_enabled")
	local wantJump = Settings.bool("move_jump_enabled")
	local wantFly = Settings.bool("move_fly")
	local wantNoclip = Settings.bool("move_noclip")

	if wantSpeed or wantJump or wantFly or wantNoclip then
		capture(humanoid)
	end

	if wantSpeed then
		local speed = Settings.number("move_speed", 34)
		if humanoid.WalkSpeed ~= speed then
			humanoid.WalkSpeed = speed
		end
	end

	if wantJump then
		local jump = Settings.number("move_jump", 70)
		humanoid.UseJumpPower = true
		if humanoid.JumpPower ~= jump then
			humanoid.JumpPower = jump
		end
	end

	if wantFly then
		flying = true
		flyStep(humanoid, root, delta)
	elseif flying then
		flying = false
		pcall(function()
			humanoid.PlatformStand = false
		end)
	end

	applyNoclip(character, wantNoclip)

	if not (wantSpeed or wantJump or wantFly or wantNoclip) and saved then
		release(humanoid)
	end
end

function Movement.Unload()
	local _, humanoid = Runtime.alive(Runtime.localPlayer())
	if humanoid then
		release(humanoid)
	end
	clearNoclip()
end

return Movement
