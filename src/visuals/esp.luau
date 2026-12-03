-- Roselith :: esp
-- Instance-based overlay (no Drawing dependency) plus Highlight chams.
-- One cached bundle per player, hidden rather than rebuilt when unused.

local ctx = ...

local ESP = { __name = "esp" }

local Runtime, Settings, Targets

local gui = nil
local bundles = {}      -- [player] = element bundle
local highlights = {}   -- [character] = Highlight

local BOX_PADDING = 8
local HEAD_DOT_SIZE = 5
local CORNER_LENGTH = 8
local CORNER_THICKNESS = 2
local ACCENT = Color3.fromRGB(226, 110, 148)

--------------------------------------------------------------------------------
-- construction
--------------------------------------------------------------------------------

-- CoreGui is not writable in every executor/identity, and assigning there can
-- throw. Try it, then fall back to PlayerGui instead of erroring every frame.
local function ensureGui()
	if gui and gui.Parent then
		return gui
	end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "Roselith"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 999
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local candidates = {}
	local ok, core = pcall(function()
		return game:GetService("CoreGui")
	end)
	if ok and core then
		candidates[#candidates + 1] = core
	end
	local player = Runtime.localPlayer()
	local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		candidates[#candidates + 1] = playerGui
	end

	for _, parent in ipairs(candidates) do
		local parented = pcall(function()
			screenGui.Parent = parent
		end)
		if parented and screenGui.Parent then
			gui = screenGui
			return gui
		end
	end

	screenGui:Destroy()
	return nil
end

local function newInstance(className, properties)
	local instance = Instance.new(className)
	for key, value in pairs(properties or {}) do
		instance[key] = value
	end
	return instance
end

local function buildBundle()
	local root = ensureGui()
	if not root then
		return nil
	end

	local group = newInstance("Frame", {
		Name = "target",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		Parent = root,
	})

	local fill = newInstance("Frame", {
		Name = "fill",
		BackgroundColor3 = ACCENT,
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
		Parent = group,
	})

	local box = newInstance("Frame", {
		Name = "box",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = group,
	})
	local stroke = newInstance("UIStroke", {
		Color = ACCENT,
		Thickness = 1,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = box,
	})

	-- Eight little bars make the corner brackets. Cheap, and far easier to read
	-- at distance than a plain 1px rectangle.
	local corners = {}
	for index = 1, 8 do
		corners[index] = newInstance("Frame", {
			Name = "corner",
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
			Parent = group,
		})
	end

	local healthBack = newInstance("Frame", {
		Name = "healthBack",
		BackgroundColor3 = Color3.fromRGB(10, 10, 12),
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Parent = group,
	})
	newInstance("UICorner", { CornerRadius = UDim.new(1, 0), Parent = healthBack })

	local healthFill = newInstance("Frame", {
		Name = "healthFill",
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Parent = healthBack,
	})
	newInstance("UICorner", { CornerRadius = UDim.new(1, 0), Parent = healthFill })

	local nameLabel = newInstance("TextLabel", {
		Name = "name",
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(245, 245, 247),
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextStrokeTransparency = 0.15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = group,
	})

	local distanceLabel = newInstance("TextLabel", {
		Name = "distance",
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(232, 190, 205),
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextStrokeTransparency = 0.15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = group,
	})

	local weaponLabel = newInstance("TextLabel", {
		Name = "weapon",
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(200, 200, 204),
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextStrokeTransparency = 0.15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = group,
	})

	local headDot = newInstance("Frame", {
		Name = "headDot",
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Parent = group,
	})
	newInstance("UICorner", { CornerRadius = UDim.new(1, 0), Parent = headDot })

	local snapLine = newInstance("Frame", {
		Name = "snapLine",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = ACCENT,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Parent = group,
	})

	return {
		group = group,
		box = box,
		stroke = stroke,
		corners = corners,
		fill = fill,
		healthBack = healthBack,
		healthFill = healthFill,
		nameLabel = nameLabel,
		distanceLabel = distanceLabel,
		weaponLabel = weaponLabel,
		headDot = headDot,
		snapLine = snapLine,
	}
end

--------------------------------------------------------------------------------
-- chams
--------------------------------------------------------------------------------

local function applyHighlight(entry, colour)
	local character = entry.character
	local highlight = highlights[character]
	if not highlight or highlight.Parent ~= character then
		highlight = newInstance("Highlight", {
			Name = "RoselithCham",
			Adornee = character,
			Parent = character,
		})
		highlights[character] = highlight
	end
	highlight.FillColor = colour
	highlight.FillTransparency = 0.62
	highlight.OutlineColor = colour
	highlight.OutlineTransparency = 0
	if Settings.bool("esp_walls") then
		highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	else
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	end
	return highlight
end

local function clearHighlight(character)
	local highlight = highlights[character]
	if highlight then
		pcall(function()
			highlight:Destroy()
		end)
		highlights[character] = nil
	end
end

local function clearAllHighlights()
	for character in pairs(highlights) do
		clearHighlight(character)
	end
end

--------------------------------------------------------------------------------
-- per-frame
--------------------------------------------------------------------------------

local function orientLine(line, fromPoint, toPoint)
	local delta = toPoint - fromPoint
	local length = delta.Magnitude
	if length < 0.5 then
		line.Visible = false
		return
	end
	line.Visible = true
	line.Position = UDim2.fromOffset(fromPoint.X, fromPoint.Y)
	line.Size = UDim2.fromOffset(length, 1)
	line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
end

local function hideBundle(bundle)
	bundle.group.Visible = false
end

local function updateBundle(entry, rect, cameraPosition)
	local bundle = bundles[entry.player]
	if not bundle then
		bundle = buildBundle()
		if not bundle then
			return
		end
		bundles[entry.player] = bundle
	end

	local colour = Settings.color("esp_color")
	bundle.stroke.Color = colour
	bundle.headDot.BackgroundColor3 = colour
	bundle.snapLine.BackgroundColor3 = Settings.color("esp_snaplinecolor")
	bundle.weaponLabel.TextColor3 = Color3.fromRGB(200, 200, 204)

	bundle.group.Visible = true

	local x = rect.x - BOX_PADDING
	local y = rect.y - BOX_PADDING
	local width = rect.width + BOX_PADDING * 2
	local height = rect.height + BOX_PADDING * 2

	local boxVisible = Settings.bool("esp_box")
	bundle.box.Position = UDim2.fromOffset(x, y)
	bundle.box.Size = UDim2.fromOffset(width, height)
	bundle.box.Visible = boxVisible

	local corners = bundle.corners
	if boxVisible then
		corners[1].Position = UDim2.fromOffset(x, y)
		corners[1].Size = UDim2.fromOffset(CORNER_LENGTH, CORNER_THICKNESS)
		corners[2].Position = UDim2.fromOffset(x, y)
		corners[2].Size = UDim2.fromOffset(CORNER_THICKNESS, CORNER_LENGTH)
		corners[3].Position = UDim2.fromOffset(x + width - CORNER_LENGTH, y)
		corners[3].Size = UDim2.fromOffset(CORNER_LENGTH, CORNER_THICKNESS)
		corners[4].Position = UDim2.fromOffset(x + width - CORNER_THICKNESS, y)
		corners[4].Size = UDim2.fromOffset(CORNER_THICKNESS, CORNER_LENGTH)
		corners[5].Position = UDim2.fromOffset(x, y + height - CORNER_THICKNESS)
		corners[5].Size = UDim2.fromOffset(CORNER_LENGTH, CORNER_THICKNESS)
		corners[6].Position = UDim2.fromOffset(x, y + height - CORNER_LENGTH)
		corners[6].Size = UDim2.fromOffset(CORNER_THICKNESS, CORNER_LENGTH)
		corners[7].Position = UDim2.fromOffset(x + width - CORNER_LENGTH, y + height - CORNER_THICKNESS)
		corners[7].Size = UDim2.fromOffset(CORNER_LENGTH, CORNER_THICKNESS)
		corners[8].Position = UDim2.fromOffset(x + width - CORNER_THICKNESS, y + height - CORNER_LENGTH)
		corners[8].Size = UDim2.fromOffset(CORNER_THICKNESS, CORNER_LENGTH)
	end
	for _, corner in ipairs(corners) do
		corner.Visible = boxVisible
		corner.BackgroundColor3 = colour
	end

	bundle.fill.Position = UDim2.fromOffset(x, y)
	bundle.fill.Size = UDim2.fromOffset(width, height)
	bundle.fill.Visible = Settings.bool("esp_fill")
	if bundle.fill.Visible then
		bundle.fill.BackgroundColor3 = Settings.color("esp_fillcolor")
		bundle.fill.BackgroundTransparency = math.clamp(
			0.65 + 0.3 * Settings.transparency("esp_fillcolor"),
			0.2,
			0.97
		)
	end

	local humanoid = entry.humanoid
	local healthPercent = 1
	if humanoid and humanoid.MaxHealth > 0 then
		healthPercent = math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1)
	end

	local barWidth = 4
	bundle.healthBack.Visible = Settings.bool("esp_health")
	if bundle.healthBack.Visible then
		bundle.healthBack.Position = UDim2.fromOffset(x - barWidth - 4, y)
		bundle.healthBack.Size = UDim2.fromOffset(barWidth, height)
		bundle.healthFill.Size = UDim2.fromScale(1, healthPercent)
		bundle.healthFill.Position = UDim2.fromScale(0, 1 - healthPercent)
		bundle.healthFill.BackgroundColor3 = Color3.fromHSV(0.33 * healthPercent, 0.75, 1)
	end

	bundle.nameLabel.Visible = Settings.bool("esp_name")
	if bundle.nameLabel.Visible then
		bundle.nameLabel.Text = entry.player.DisplayName
		bundle.nameLabel.Position = UDim2.fromOffset(x - 40, y - 18)
		bundle.nameLabel.Size = UDim2.fromOffset(width + 80, 16)
	end

	bundle.distanceLabel.Visible = Settings.bool("esp_distance")
	if bundle.distanceLabel.Visible then
		local studs = math.floor((entry.root.Position - cameraPosition).Magnitude)
		bundle.distanceLabel.Text = tostring(studs) .. "m"
		bundle.distanceLabel.Position = UDim2.fromOffset(x - 40, y + height + 2)
		bundle.distanceLabel.Size = UDim2.fromOffset(width + 80, 14)
	end

	bundle.weaponLabel.Visible = Settings.bool("esp_weapon")
	if bundle.weaponLabel.Visible then
		local weapon = Runtime.weaponName(entry.character)
		bundle.weaponLabel.Text = weapon
		local weaponY = y + height + 16
		if bundle.distanceLabel.Visible then
			weaponY = weaponY + 12
		end
		bundle.weaponLabel.Position = UDim2.fromOffset(x - 40, weaponY)
		bundle.weaponLabel.Size = UDim2.fromOffset(width + 80, 14)
	end

	local head = entry.character:FindFirstChild("Head")
	local headScreen = nil
	local headOnScreen = false
	if head and head:IsA("BasePart") then
		headScreen, headOnScreen = Runtime.worldToScreen(head.Position)
	end

	bundle.headDot.Visible = false
	if Settings.bool("esp_headdot") and headScreen and headOnScreen then
		bundle.headDot.Visible = true
		bundle.headDot.Size = UDim2.fromOffset(HEAD_DOT_SIZE, HEAD_DOT_SIZE)
		bundle.headDot.Position = UDim2.fromOffset(headScreen.X - HEAD_DOT_SIZE / 2, headScreen.Y - HEAD_DOT_SIZE / 2)
	end

	if Settings.bool("esp_snapline") then
		local viewport = Runtime.viewport()
		local from = Vector2.new(viewport.X / 2, viewport.Y)
		local target = Vector2.new(x + width / 2, y + height)
		orientLine(bundle.snapLine, from, target)
	else
		bundle.snapLine.Visible = false
	end
end

function ESP.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
end

function ESP.Update()
	local enabled = Settings.bool("esp_enabled")
	local wantChams = enabled and Settings.bool("esp_chams")
	local showTeam = Settings.bool("esp_team")
	local visibleOnly = Settings.bool("esp_visible_only")
	local maxDistance = Settings.number("esp_maxdist", 1200)
	local camera = Runtime.camera()

	if not camera then
		return
	end

	if not enabled then
		for _, bundle in pairs(bundles) do
			hideBundle(bundle)
		end
		if next(highlights) then
			clearAllHighlights()
		end
		return
	end

	local cameraPosition = camera.CFrame.Position
	local localCharacter = Runtime.localPlayer() and Runtime.localPlayer().Character
	local activePlayers = {}

	if not Targets then
		return
	end

	for _, entry in ipairs(Targets.players()) do
		local include = showTeam or not entry.friendly
		if include and (entry.root.Position - cameraPosition).Magnitude <= maxDistance then
			local rect = Runtime.screenBounds(entry.character)
			local drawable = rect ~= nil
			if drawable and visibleOnly then
				local headPart = entry.character:FindFirstChild("Head") or entry.root
				drawable = Runtime.visible(headPart, { localCharacter, entry.character })
			end
			if drawable and rect then
				activePlayers[entry.player] = true
				updateBundle(entry, rect, cameraPosition)
			end
		end

		if wantChams then
			local colour = entry.friendly and Color3.fromRGB(120, 160, 220) or Settings.color("esp_color")
			applyHighlight(entry, colour)
		end
	end

	for player, bundle in pairs(bundles) do
		if not activePlayers[player] then
			hideBundle(bundle)
		end
	end

	if not wantChams then
		clearAllHighlights()
	else
		for character in pairs(highlights) do
			local characterParent = character.Parent
			if not characterParent then
				clearHighlight(character)
			end
		end
	end
end

function ESP.Unload()
	for player, bundle in pairs(bundles) do
		pcall(function()
			bundle.group:Destroy()
		end)
		bundles[player] = nil
	end
	clearAllHighlights()
	if gui then
		pcall(function()
			gui:Destroy()
		end)
		gui = nil
	end
end

return ESP
