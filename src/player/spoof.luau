-- Roselith :: spoof
-- Local identity overlay: a custom overhead tag (name, display name, PLUS and
-- verified badges) plus a small set of client-side appearance presets.
--
-- Nothing here touches remotes. Roblox does not let a local script rename a
-- player or grant Roblox Plus, so this is a visual spoof that only you see.

local ctx = ...

local Spoof = { __name = "spoof" }

local Runtime, Settings, Window

local Players = game:GetService("Players")

local ACCENT = Color3.fromRGB(226, 110, 148)
local BADGE_BLUE = Color3.fromRGB(74, 156, 255)
local TAG_NAME = "RoselithSpoofTag"

local tagGui = nil
local tagKey = nil
local appliedAvatar = nil
local savedParts = {}
local lastCharacter = nil

local function localPlayer()
	return Players.LocalPlayer
end

local function clampText(text)
	text = tostring(text or "")
	if #text > 28 then
		text = string.sub(text, 1, 25) .. "..."
	end
	return text
end

--------------------------------------------------------------------------------
-- appearance presets
--------------------------------------------------------------------------------

local function remember(part, property)
	local bucket = savedParts[part]
	if not bucket then
		bucket = {}
		savedParts[part] = bucket
	end
	if bucket[property] == nil then
		bucket[property] = part[property]
	end
end

local function restoreAppearance()
	for part, bucket in pairs(savedParts) do
		if part and part.Parent then
			for property, value in pairs(bucket) do
				pcall(function()
					part[property] = value
				end)
			end
		end
	end
	savedParts = {}
	appliedAvatar = nil
end

local function paint(preset)
	local character = localPlayer() and localPlayer().Character
	if not character then
		appliedAvatar = preset
		return
	end
	restoreAppearance()

	if preset == "none" or preset == "" then
		appliedAvatar = preset
		return
	end

	for _, part in ipairs(character:GetDescendants()) do
		if part:IsA("BasePart") then
			if preset == "headless" then
				if part.Name == "Head" then
					remember(part, "LocalTransparencyModifier")
					pcall(function()
						part.LocalTransparencyModifier = 1
					end)
				end
			elseif preset == "korblox" then
				if part.Name == "RightUpperLeg" or part.Name == "Right Leg" or part.Name == "RightFoot" then
					remember(part, "Color")
					pcall(function()
						part.Color = Color3.fromRGB(26, 26, 30)
					end)
				end
			elseif preset == "neon" then
				remember(part, "Material")
				remember(part, "Color")
				pcall(function()
					part.Material = Enum.Material.Neon
					part.Color = Color3.fromRGB(255, 168, 204)
				end)
			elseif preset == "shadow" then
				remember(part, "Material")
				remember(part, "Color")
				pcall(function()
					part.Material = Enum.Material.SmoothPlastic
					part.Color = Color3.fromRGB(18, 18, 22)
				end)
			end
		elseif part:IsA("Decal") and preset == "headless" then
			remember(part, "Transparency")
			pcall(function()
				part.Transparency = 1
			end)
		end
	end
	appliedAvatar = preset
end

--------------------------------------------------------------------------------
-- tag
--------------------------------------------------------------------------------

local function destroyTag()
	if tagGui then
		pcall(function()
			tagGui:Destroy()
		end)
	end
	tagGui = nil
	tagKey = nil
end

local function makeBadge(parent, name, text, colour, x)
	local badge = Instance.new("TextLabel")
	badge.Name = name
	badge.AnchorPoint = Vector2.new(0, 0.5)
	badge.Position = UDim2.new(0, x, 0.5, 0)
	badge.Size = UDim2.fromOffset(34, 14)
	badge.BackgroundColor3 = colour
	badge.BackgroundTransparency = 0.1
	badge.BorderSizePixel = 0
	badge.Font = Enum.Font.GothamBold
	badge.TextSize = 9
	badge.TextColor3 = Color3.fromRGB(255, 255, 255)
	badge.Text = text
	badge.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = badge
	return badge
end

local function buildTag(character)
	destroyTag()
	local head = character and character:FindFirstChild("Head")
	if not head then
		return nil
	end

	local gui = Instance.new("BillboardGui")
	gui.Name = TAG_NAME
	gui.Adornee = head
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 1200
	gui.Size = UDim2.fromOffset(260, 62)
	gui.StudsOffset = Vector3.new(0, 2.9, 0)
	gui.Parent = head

	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromScale(1, 1)
	holder.Parent = gui

	local display = Instance.new("TextLabel")
	display.Name = "display"
	display.AnchorPoint = Vector2.new(0.5, 0.5)
	display.Position = UDim2.new(0.5, 0, 0.38, 0)
	display.Size = UDim2.new(1, -52, 0, 20)
	display.BackgroundTransparency = 1
	display.Font = Enum.Font.GothamBold
	display.TextSize = 16
	display.TextColor3 = Color3.fromRGB(255, 244, 248)
	display.TextStrokeColor3 = Color3.fromRGB(20, 6, 12)
	display.TextStrokeTransparency = 0.2
	display.TextXAlignment = Enum.TextXAlignment.Right
	display.Text = ""
	display.Parent = holder

	local user = Instance.new("TextLabel")
	user.Name = "user"
	user.AnchorPoint = Vector2.new(0.5, 0.5)
	user.Position = UDim2.new(0.5, 0, 0.68, 0)
	user.Size = UDim2.new(1, -52, 0, 14)
	user.BackgroundTransparency = 1
	user.Font = Enum.Font.GothamMedium
	user.TextSize = 12
	user.TextColor3 = ACCENT
	user.TextStrokeColor3 = Color3.fromRGB(20, 6, 12)
	user.TextStrokeTransparency = 0.35
	user.TextXAlignment = Enum.TextXAlignment.Right
	user.Text = ""
	user.Parent = holder

	local plus = makeBadge(holder, "PLUS", "PLUS", BADGE_BLUE, 4)
	plus.AnchorPoint = Vector2.new(0, 0.5)
	plus.Position = UDim2.new(0, 4, 0.38, 0)
	plus.Visible = false

	local verified = makeBadge(holder, "VERIFIED", "✓", Color3.fromRGB(64, 186, 118), 40)
	verified.AnchorPoint = Vector2.new(0, 0.5)
	verified.Position = UDim2.new(0, 40, 0.38, 0)
	verified.Visible = false

	tagGui = gui
	return gui
end

local function refreshTag(force)
	local player = localPlayer()
	if not player then
		return
	end
	local character = player.Character
	if not character then
		destroyTag()
		return
	end

	local enabled = Settings.bool("spoof_enabled")
	if not enabled then
		destroyTag()
		return
	end

	local displayText = clampText(Settings.text("spoof_display", player.DisplayName))
	if displayText == "" then
		displayText = clampText(player.DisplayName)
	end
	local userText = "@" .. clampText(Settings.text("spoof_username", player.Name))
	if userText == "@" then
		userText = "@" .. clampText(player.Name)
	end
	local plusOn = Settings.bool("spoof_plus")
	local verifiedOn = Settings.bool("spoof_verified")
	local key = table.concat({ displayText, userText, tostring(plusOn), tostring(verifiedOn) }, "|")
	local head = character:FindFirstChild("Head")

	if force or key ~= tagKey or not tagGui or tagGui.Parent ~= head then
		local gui = buildTag(character)
		if not gui then
			return
		end
		local holder = gui:FindFirstChildOfClass("Frame")
		local display = holder and holder:FindFirstChild("display")
		local user = holder and holder:FindFirstChild("user")
		if display then
			display.Text = displayText
		end
		if user then
			user.Text = userText
		end
		local plus = holder and holder:FindFirstChild("PLUS")
		local verified = holder and holder:FindFirstChild("VERIFIED")
		if plus then
			plus.Visible = plusOn
		end
		if verified then
			verified.Visible = verifiedOn
			verified.Position = UDim2.new(0, plusOn and 42 or 4, 0.38, 0)
		end
		tagKey = key
	end
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Spoof.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Window = ctx.modules.window

	local player = localPlayer()
	if player then
		player.CharacterAdded:Connect(function(character)
			lastCharacter = character
			appliedAvatar = nil
			task.wait(0.35)
			refreshTag(true)
			paint(Settings.text("spoof_avatar", "none"))
		end)
		lastCharacter = player.Character
	end
end

function Spoof.Update()
	if not Settings then
		return
	end
	local player = localPlayer()
	if player and player.Character ~= lastCharacter then
		lastCharacter = player.Character
		appliedAvatar = nil
		tagKey = nil
		task.defer(function()
			refreshTag(true)
			paint(Settings.text("spoof_avatar", "none"))
		end)
	end

	if not Settings.bool("spoof_enabled") then
		if tagGui then
			destroyTag()
		end
		if appliedAvatar ~= nil then
			restoreAppearance()
		end
		return
	end

	refreshTag(false)

	local preset = Settings.text("spoof_avatar", "none")
	if preset ~= appliedAvatar then
		paint(preset)
	end
end

function Spoof.refresh(force)
	refreshTag(force == true)
	paint(Settings.text("spoof_avatar", "none"))
end

function Spoof.preview()
	local text = "spoof preview: " .. clampText(Settings.text("spoof_display", "roselith"))
	if Window and type(Window.notify) == "function" then
		Window.notify(text)
	end
end

function Spoof.reset()
	destroyTag()
	restoreAppearance()
	if Settings and type(Settings.set) == "function" then
		Settings.set("spoof_avatar", "none")
		Settings.set("spoof_enabled", false)
	end
end

function Spoof.Unload()
	destroyTag()
	restoreAppearance()
end

return Spoof
