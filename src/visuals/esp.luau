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
local CORNER_LENGTH = 10
local CORNER_THICKNESS = 2
local ACCENT = Color3.fromRGB(226, 110, 148)
local GLOW_COLOR = Color3.fromRGB(255, 150, 190)

local function gradientSequence(main)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, main),
		ColorSequenceKeypoint.new(0.35, Color3.fromRGB(255, 214, 230)),
		ColorSequenceKeypoint.new(0.7, Color3.fromRGB(190, 110, 255)),
		ColorSequenceKeypoint.new(1, main),
	})
end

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
	local fillGradient = newInstance("UIGradient", {
		Name = "fillGradient",
		Color = gradientSequence(ACCENT),
		Rotation = 35,
		Parent = fill,
	})

	-- Two soft strokes behind the box give the bloom without a second box.
	local glowOuter = newInstance("Frame", {
		Name = "glowOuter",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = group,
	})
	local glowOuterStroke = newInstance("UIStroke", {
		Color = GLOW_COLOR,
		Thickness = 7,
		Transparency = 0.9,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = glowOuter,
	})
	local glowInner = newInstance("Frame", {
		Name = "glowInner",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = group,
	})
	local glowInnerStroke = newInstance("UIStroke", {
		Color = GLOW_COLOR,
		Thickness = 3,
		Transparency = 0.72,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = glowInner,
	})

	local box = newInstance("Frame", {
		Name = "box",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = group,
	})
	local stroke = newInstance("UIStroke", {
		Color = ACCENT,
		Thickness = 1.2,
		Transparency = 0.05,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = box,
	})
	local boxGradient = newInstance("UIGradient", {
		Name = "boxGradient",
		Color = gradientSequence(ACCENT),
		Rotation = 35,
		Parent = stroke,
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
	local headDotStroke = newInstance("UIStroke", {
		Color = Color3.fromRGB(255, 235, 242),
		Thickness = 1,
		Transparency = 0.35,
		Parent = headDot,
	})

	local healthText = newInstance("TextLabel", {
		Name = "healthText",
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Color3.fromRGB(235, 255, 240),
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextStrokeTransparency = 0.1,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = group,
	})

	local arrow = newInstance("TextLabel", {
		Name = "offscreenArrow",
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		Text = "➤",
		TextSize = 26,
		TextColor3 = ACCENT,
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextStrokeTransparency = 0.2,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Parent = group,
	})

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
		boxGradient = boxGradient,
		glowOuter = glowOuter,
		glowOuterStroke = glowOuterStroke,
		glowInner = glowInner,
		glowInnerStroke = glowInnerStroke,
		corners = corners,
		fill = fill,
		fillGradient = fillGradient,
		healthBack = healthBack,
		healthFill = healthFill,
		healthText = healthText,
		nameLabel = nameLabel,
		distanceLabel = distanceLabel,
		weaponLabel = weaponLabel,
		headDot = headDot,
		headDotStroke = headDotStroke,
		arrow = arrow,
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

local function hideBundleExtras(bundle)
	bundle.box.Visible = false
	bundle.fill.Visible = false
	bundle.healthBack.Visible = false
	bundle.healthText.Visible = false
	bundle.nameLabel.Visible = false
	bundle.distanceLabel.Visible = false
	bundle.weaponLabel.Visible = false
	bundle.headDot.Visible = false
	bundle.snapLine.Visible = false
	bundle.glowOuter.Visible = false
	bundle.glowInner.Visible = false
	for _, corner in ipairs(bundle.corners) do
		corner.Visible = false
	end
end

local function updateBundle(entry, rect, cameraPosition, now, viewport)
	local bundle = bundles[entry.player]
	if not bundle then
		bundle = buildBundle()
		if not bundle then
			return
		end
		bundles[entry.player] = bundle
	end

	now = now or os.clock()
	viewport = viewport or Runtime.viewport()

	local base = Settings.color("esp_color")
	local gradientOn = Settings.bool("esp_gradient")
	local pulse = Settings.bool("esp_pulse")
	if gradientOn then
		local hue = (now * 0.07) % 1
		base = base:Lerp(Color3.fromHSV(hue, 0.55, 1), 0.5)
	end

	bundle.group.Visible = true
	bundle.stroke.Color = base
	bundle.stroke.Transparency = pulse and (0.05 + 0.2 * (0.5 + 0.5 * math.sin(now * 6))) or 0.05
	bundle.headDot.BackgroundColor3 = base
	bundle.headDotStroke.Color = Color3.fromRGB(255, 235, 242)
	bundle.snapLine.BackgroundColor3 = Settings.color("esp_snaplinecolor")
	bundle.weaponLabel.TextColor3 = base:Lerp(Color3.fromRGB(255, 255, 255), 0.35)
	bundle.arrow.TextColor3 = base

	if gradientOn then
		local sequence = gradientSequence(base)
		bundle.boxGradient.Enabled = true
		bundle.boxGradient.Color = sequence
		bundle.boxGradient.Rotation = (now * 85) % 360
		bundle.fillGradient.Enabled = true
		bundle.fillGradient.Color = sequence
		bundle.fillGradient.Rotation = (-now * 70) % 360
	else
		bundle.boxGradient.Enabled = false
		bundle.fillGradient.Enabled = false
	end

	-- Off-screen: one arrow at the edge pointing the way, nothing else.
	if not rect then
		hideBundleExtras(bundle)
		local showArrow = Settings.bool("esp_offscreen")
		bundle.arrow.Visible = showArrow
		if not showArrow then
			bundle.group.Visible = false
			return
		end

		local screen, onScreen = Runtime.worldToScreen(entry.root.Position)
		local center = viewport * 0.5
		local direction = Vector2.new(0, 1)
		if screen then
			direction = screen - center
			if not onScreen and direction.Magnitude < 1 then
				direction = Vector2.new(0, 1)
			end
		end
		if direction.Magnitude < 0.5 then
			direction = Vector2.new(0, 1)
		end
		direction = direction.Unit

		local margin = 46
		local scaleX = math.huge
		local scaleY = math.huge
		if math.abs(direction.X) > 0.001 then
			scaleX = (center.X - margin) / math.abs(direction.X)
		end
		if math.abs(direction.Y) > 0.001 then
			scaleY = (center.Y - margin) / math.abs(direction.Y)
		end
		local scale = math.min(scaleX, scaleY)
		local point = center + direction * math.max(scale, 0)
		bundle.arrow.Position = UDim2.fromOffset(point.X, point.Y)
		bundle.arrow.Rotation = math.deg(math.atan2(direction.Y, direction.X))
		return
	end

	bundle.arrow.Visible = false

	local x = rect.x - BOX_PADDING
	local y = rect.y - BOX_PADDING
	local width = rect.width + BOX_PADDING * 2
	local height = rect.height + BOX_PADDING * 2

	local boxVisible = Settings.bool("esp_box")
	bundle.box.Position = UDim2.fromOffset(x, y)
	bundle.box.Size = UDim2.fromOffset(width, height)
	bundle.box.Visible = boxVisible

	local glowOn = Settings.bool("esp_glow") and boxVisible
	bundle.glowOuter.Visible = glowOn
	bundle.glowInner.Visible = glowOn
	if glowOn then
		local bloom = pulse and (0.86 + 0.06 * math.sin(now * 4)) or 0.9
		bundle.glowOuter.Position = UDim2.fromOffset(x, y)
		bundle.glowOuter.Size = UDim2.fromOffset(width, height)
		bundle.glowInner.Position = UDim2.fromOffset(x, y)
		bundle.glowInner.Size = UDim2.fromOffset(width, height)
		bundle.glowOuterStroke.Color = base
		bundle.glowInnerStroke.Color = base
		bundle.glowOuterStroke.Transparency = bloom
		bundle.glowInnerStroke.Transparency = math.max(0.45, bloom - 0.16)
	end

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
		corner.BackgroundColor3 = base
	end

	bundle.fill.Position = UDim2.fromOffset(x, y)
	bundle.fill.Size = UDim2.fromOffset(width, height)
	bundle.fill.Visible = Settings.bool("esp_fill")
	if bundle.fill.Visible then
		local fillColour = Settings.color("esp_fillcolor")
		if gradientOn then
			fillColour = fillColour:Lerp(base, 0.35)
		end
		bundle.fill.BackgroundColor3 = fillColour
		bundle.fill.BackgroundTransparency = math.clamp(
			0.62 + 0.3 * Settings.transparency("esp_fillcolor"),
			0.2,
			0.97
		)
		bundle.fillGradient.Color = gradientSequence(fillColour)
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

		bundle.healthText.Visible = Settings.bool("esp_healthtext")
		if bundle.healthText.Visible then
			bundle.healthText.Text = tostring(math.floor(healthPercent * 100 + 0.5)) .. "%"
			bundle.healthText.Position = UDim2.fromOffset(x - 36, y + height * 0.5 - 7)
			bundle.healthText.Size = UDim2.fromOffset(28, 14)
		end
	else
		bundle.healthText.Visible = false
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
	local now = os.clock()
	local viewport = Runtime.viewport()

	if not Targets then
		return
	end

	for _, entry in ipairs(Targets.players()) do
		local include = showTeam or not entry.friendly
		if include and (entry.root.Position - cameraPosition).Magnitude <= maxDistance then
			local rect = Runtime.screenBounds(entry.character)
			local drawable = rect ~= nil
			local offscreenWanted = rect == nil and Settings.bool("esp_offscreen")
			if drawable and visibleOnly then
				local headPart = entry.character:FindFirstChild("Head") or entry.root
				drawable = Runtime.visible(headPart, { localCharacter, entry.character })
			end
			if rect and drawable then
				activePlayers[entry.player] = true
				updateBundle(entry, rect, cameraPosition, now, viewport)
			elseif offscreenWanted then
				activePlayers[entry.player] = true
				updateBundle(entry, nil, cameraPosition, now, viewport)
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
