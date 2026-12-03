-- Lunyx :: runtime
-- Shared services, entity access and math. Everything volatile (camera,
-- local player) is resolved through a function so respawns and camera swaps
-- never leave a stale reference behind.

local ctx = ...

local Runtime = { __name = "runtime" }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")

Runtime.Players = Players
Runtime.RunService = RunService
Runtime.Input = UserInputService
Runtime.Lighting = Lighting

local MOUSE_BUTTONS = {
	MouseButton1 = Enum.UserInputType.MouseButton1,
	MouseButton2 = Enum.UserInputType.MouseButton2,
	MouseButton3 = Enum.UserInputType.MouseButton3,
}

local BODY_PARTS = { "Head", "UpperTorso", "Torso", "HumanoidRootPart" }

--------------------------------------------------------------------------------
-- environment
--------------------------------------------------------------------------------

function Runtime.localPlayer()
	return Players.LocalPlayer
end

function Runtime.camera()
	return workspace.CurrentCamera
end

function Runtime.viewport()
	local camera = workspace.CurrentCamera
	if camera then
		return camera.ViewportSize
	end
	return Vector2.new(1920, 1080)
end

function Runtime.screenCenter()
	return Runtime.viewport() * 0.5
end

function Runtime.mousePosition()
	local ok, position = pcall(function()
		return UserInputService:GetMouseLocation()
	end)
	if ok and position then
		return position
	end
	return Runtime.screenCenter()
end

--------------------------------------------------------------------------------
-- entities
--------------------------------------------------------------------------------

function Runtime.character(player)
	if not player then
		return nil
	end
	return player.Character
end

function Runtime.humanoid(character)
	if not character then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

function Runtime.root(character)
	if not character then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart")
end

function Runtime.alive(player)
	local character = Runtime.character(player)
	if not character or not character.Parent then
		return nil, nil, nil
	end
	local humanoid = Runtime.humanoid(character)
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil, nil
	end
	local root = Runtime.root(character)
	if not root then
		return nil, nil, nil
	end
	return character, humanoid, root
end

function Runtime.teamOf(player)
	local ok, team = pcall(function()
		return player.Team
	end)
	if ok then
		return team
	end
	return nil
end

function Runtime.sameTeam(a, b)
	local teamA = Runtime.teamOf(a)
	local teamB = Runtime.teamOf(b)
	if not teamA or not teamB then
		return false
	end
	return teamA == teamB
end

-- preferences: "Head" | "Torso" | "HumanoidRootPart" | "Closest"
function Runtime.aimPart(character, preference, fromPosition)
	if not character then
		return nil
	end
	if preference and preference ~= "Closest" then
		local direct = character:FindFirstChild(preference)
		if direct and direct:IsA("BasePart") then
			return direct
		end
	end
	if preference == "Closest" and fromPosition then
		local best, bestDistance = nil, math.huge
		for _, name in ipairs(BODY_PARTS) do
			local part = character:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				local distance = (part.Position - fromPosition).Magnitude
				if distance < bestDistance then
					best, bestDistance = part, distance
				end
			end
		end
		return best
	end
	for _, name in ipairs(BODY_PARTS) do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return nil
end

function Runtime.weaponName(character)
	if not character then
		return ""
	end
	local tool = character:FindFirstChildOfClass("Tool")
	if tool then
		return tool.Name
	end
	for _, child in ipairs(character:GetChildren()) do
		if child:IsA("Tool") then
			return child.Name
		end
	end
	return ""
end

function Runtime.velocity(part)
	if not part then
		return Vector3.zero
	end
	local ok, velocity = pcall(function()
		return part.AssemblyLinearVelocity
	end)
	if ok and typeof(velocity) == "Vector3" then
		return velocity
	end
	local ok2, legacy = pcall(function()
		return part.Velocity
	end)
	if ok2 and typeof(legacy) == "Vector3" then
		return legacy
	end
	return Vector3.zero
end

--------------------------------------------------------------------------------
-- visibility
--------------------------------------------------------------------------------

local function excludeFilter()
	return Enum.RaycastFilterType.Exclude or Enum.RaycastFilterType.Blacklist
end

function Runtime.visible(targetPart, ignoreRoots)
	local camera = workspace.CurrentCamera
	if not camera or not targetPart then
		return false
	end
	local origin = camera.CFrame.Position
	local delta = targetPart.Position - origin
	local params = RaycastParams.new()
	params.FilterType = excludeFilter()
	params.IgnoreWater = true
	local ignore = {}
	for _, item in ipairs(ignoreRoots or {}) do
		if item then
			ignore[#ignore + 1] = item
		end
	end
	params.FilterDescendantsInstances = ignore
	local result = workspace:Raycast(origin, delta, params)
	if not result then
		return true
	end
	local hit = result.Instance
	if hit == targetPart then
		return true
	end
	if targetPart.Parent and hit:IsDescendantOf(targetPart.Parent) then
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- projection
--------------------------------------------------------------------------------

function Runtime.worldToScreen(position)
	local camera = workspace.CurrentCamera
	if not camera then
		return nil, false, 0
	end
	local point, onScreen = camera:WorldToViewportPoint(position)
	return Vector2.new(point.X, point.Y), onScreen and point.Z > 0, point.Z
end

-- R6 + R15 body part names. Using a whitelist (instead of GetBoundingBox)
-- keeps hats, accessories and the held weapon out of the box, which is what
-- made every ESP rectangle tall and sloppy.
local BODY_PART_SET = {
	Head = true,
	HumanoidRootPart = true,
	Torso = true,
	UpperTorso = true,
	LowerTorso = true,
	["Left Arm"] = true,
	["Right Arm"] = true,
	["Left Leg"] = true,
	["Right Leg"] = true,
	LeftUpperArm = true,
	LeftLowerArm = true,
	LeftHand = true,
	RightUpperArm = true,
	RightLowerArm = true,
	RightHand = true,
	LeftUpperLeg = true,
	LeftLowerLeg = true,
	LeftFoot = true,
	RightUpperLeg = true,
	RightLowerLeg = true,
	RightFoot = true,
}

local function projectBounds(camera, minPoint, maxPoint)
	local minX, minY = math.huge, math.huge
	local maxX, maxY = -math.huge, -math.huge
	local visible = 0

	for xSign = -1, 1, 2 do
		for ySign = -1, 1, 2 do
			for zSign = -1, 1, 2 do
				local corner = Vector3.new(
					xSign < 0 and minPoint.X or maxPoint.X,
					ySign < 0 and minPoint.Y or maxPoint.Y,
					zSign < 0 and minPoint.Z or maxPoint.Z
				)
				local point = camera:WorldToViewportPoint(corner)
				if point.Z > 0 then
					visible = visible + 1
					minX = math.min(minX, point.X)
					minY = math.min(minY, point.Y)
					maxX = math.max(maxX, point.X)
					maxY = math.max(maxY, point.Y)
				end
			end
		end
	end

	if visible < 1 then
		return nil
	end

	return {
		x = minX,
		y = minY,
		width = math.max(maxX - minX, 2),
		height = math.max(maxY - minY, 2),
	}
end

function Runtime.screenBounds(character)
	if not character then
		return nil
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end

	local minPoint = Vector3.new(math.huge, math.huge, math.huge)
	local maxPoint = Vector3.new(-math.huge, -math.huge, -math.huge)
	local found = 0

	for _, part in ipairs(character:GetChildren()) do
		if part:IsA("BasePart") and BODY_PART_SET[part.Name] then
			local half = part.Size * 0.5
			local cf = part.CFrame
			for xSign = -1, 1, 2 do
				for ySign = -1, 1, 2 do
					for zSign = -1, 1, 2 do
						local point = cf * Vector3.new(xSign * half.X, ySign * half.Y, zSign * half.Z)
						minPoint = Vector3.new(
							math.min(minPoint.X, point.X),
							math.min(minPoint.Y, point.Y),
							math.min(minPoint.Z, point.Z)
						)
						maxPoint = Vector3.new(
							math.max(maxPoint.X, point.X),
							math.max(maxPoint.Y, point.Y),
							math.max(maxPoint.Z, point.Z)
						)
					end
				end
			end
			found = found + 1
		end
	end

	-- Custom rigs fall back to the model bounds so nothing disappears.
	if found < 2 then
		local ok, boundsCFrame, boundsSize = pcall(function()
			return character:GetBoundingBox()
		end)
		if not ok or not boundsCFrame or not boundsSize then
			return nil
		end
		local half = boundsSize * 0.5
		minPoint = boundsCFrame.Position - half
		maxPoint = boundsCFrame.Position + half
	end

	return projectBounds(camera, minPoint, maxPoint)
end

--------------------------------------------------------------------------------
-- math helpers
--------------------------------------------------------------------------------

function Runtime.clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

function Runtime.lerp(a, b, alpha)
	return a + (b - a) * alpha
end

function Runtime.lerpFrame(a, b, alpha)
	return a:Lerp(b, alpha)
end

function Runtime.pixelDelta(screenA, screenB)
	local dx = screenA.X - screenB.X
	local dy = screenA.Y - screenB.Y
	return math.sqrt(dx * dx + dy * dy)
end

function Runtime.angleBetween(a, b)
	local unitA, unitB = a.Unit, b.Unit
	return math.deg(math.acos(Runtime.clamp(unitA:Dot(unitB), -1, 1)))
end

--------------------------------------------------------------------------------
-- input
--------------------------------------------------------------------------------

function Runtime.keyDown(name)
	if not name or name == "" or name == "None" then
		return false
	end
	local mouse = MOUSE_BUTTONS[name]
	if mouse then
		local ok, pressed = pcall(function()
			return UserInputService:IsMouseButtonPressed(mouse)
		end)
		return ok and pressed
	end
	local keyCode = Enum.KeyCode[name]
	if not keyCode then
		return false
	end
	local ok, held = pcall(function()
		return UserInputService:IsKeyDown(keyCode)
	end)
	return ok and held
end

function Runtime.watchKey(name, callback)
	local mouse = MOUSE_BUTTONS[name]
	if mouse then
		return UserInputService.InputBegan:Connect(function(input, processed)
			if processed then
				return
			end
			if input.UserInputType == mouse then
				callback()
			end
		end)
	end
	local keyCode = Enum.KeyCode[name]
	if not keyCode then
		return nil
	end
	return UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == keyCode then
			callback()
		end
	end)
end

function Runtime.onKeyDown(callback)
	return UserInputService.InputBegan:Connect(function(input, processed)
		if processed or input.KeyCode == Enum.KeyCode.Unknown then
			return
		end
		callback(input)
	end)
end

--------------------------------------------------------------------------------
-- misc
--------------------------------------------------------------------------------

function Runtime.featureEnabled(section, flag)
	if type(section) ~= "table" then
		return false
	end
	if flag then
		return section[flag] == true
	end
	return section.enabled == true
end

function Runtime.hasMethod(instance, method)
	return instance ~= nil and type(instance[method]) == "function"
end

function Runtime.onReady(modules)
	local notify = modules.notify
	if notify and type(notify.push) == "function" then
		notify.push("roselith " .. tostring(ctx.version) .. " loaded")
	end
end

return Runtime
