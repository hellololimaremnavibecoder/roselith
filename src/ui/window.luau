-- Roselith :: window
-- Owns the UI pack. Fetched once, cached to disk, then handed to the menu.
-- If the pack cannot load (no HTTP, no getcustomasset, offline) the script
-- keeps running headless: every feature reads its defaults from settings.

local ctx = ...

local Window = { __name = "window" }

local PACK_URL = "https://raw.githubusercontent.com/i77lhm/vaderpaste/refs/heads/main/library.lua"
local CACHE_DIR = "Roselith"
local CACHE_FILE = CACHE_DIR .. "/pack.lua"
local MIN_PACK_SIZE = 5000

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local ACCENT = Color3.fromRGB(226, 110, 148)
local ACCENT_GLOW = Color3.fromRGB(150, 62, 92)

-- Roselith brand: rose quartz on near-black. Applied before the window is
-- built, so every element the pack constructs picks it up.
local THEME = {
	accent = Color3.fromRGB(226, 110, 148),
	glow = Color3.fromRGB(150, 62, 92),
}

local function applyTheme(pack)
	if type(pack.update_theme) ~= "function" then
		return
	end
	for key, color in pairs(THEME) do
		pcall(function()
			pack:update_theme(key, color)
		end)
	end
end

local state = {
	pack = nil,
	window = nil,
	reason = nil,
	source = nil,
	visible = true,
}

local function filesystem()
	return type(readfile) == "function" and type(writefile) == "function"
end

local function ensureFolder()
	if type(isfolder) == "function" and type(makefolder) == "function" then
		local ok, exists = pcall(isfolder, CACHE_DIR)
		if not ok or not exists then
			pcall(makefolder, CACHE_DIR)
		end
	end
end

local function readCache()
	if not filesystem() or type(isfile) ~= "function" then
		return nil
	end
	local exists = false
	pcall(function()
		exists = isfile(CACHE_FILE)
	end)
	if not exists then
		return nil
	end
	local ok, body = pcall(readfile, CACHE_FILE)
	if ok and type(body) == "string" and #body > MIN_PACK_SIZE then
		return body
	end
	return nil
end

local function writeCache(body)
	if not filesystem() then
		return
	end
	ensureFolder()
	pcall(writefile, CACHE_FILE, body)
end

local function fetchPack()
	local cached = readCache()
	if cached then
		return cached, "cache"
	end

	local httpGet = type(game.HttpGet) == "function" and game.HttpGet or nil
	if not httpGet then
		httpGet = type(game.HttpGetAsync) == "function" and game.HttpGetAsync or nil
	end
	if httpGet and type(httpGet) == "function" then
		local ok, body = pcall(function()
			return httpGet(PACK_URL)
		end)
		if ok and type(body) == "string" and #body > MIN_PACK_SIZE then
			writeCache(body)
			return body, "network"
		end
	end

	local globalHttpGet = rawget(getfenv(), "httpget") or rawget(getfenv(), "HttpGet")
	if type(globalHttpGet) == "function" then
		local ok, body = pcall(globalHttpGet, PACK_URL)
		if ok and type(body) == "string" and #body > MIN_PACK_SIZE then
			writeCache(body)
			return body, "network"
		end
	end

	return nil, "pack unavailable"
end

local function compile(source)
	local compiler = nil
	if type(loadstring) == "function" then
		compiler = loadstring
	elseif type(luau_load) == "function" then
		compiler = function(code)
			return luau_load(code, "=pack", 0)
		end
	end
	if not compiler then
		return nil, "executor has no loadstring"
	end
	local ok, chunk = pcall(compiler, source)
	if not ok or type(chunk) ~= "function" then
		return nil, "pack failed to compile"
	end
	return chunk
end

local function runPack()
	local source, origin = fetchPack()
	if not source then
		return nil, origin
	end
	state.source = origin

	local chunk, why = compile(source)
	if not chunk then
		return nil, why
	end

	local ok, result = pcall(chunk)
	if not ok then
		return nil, tostring(result)
	end

	local pack = result
	if type(pack) ~= "table" then
		pack = type(getgenv) == "function" and getgenv().library or nil
	end
	if type(pack) ~= "table" or type(pack.window) ~= "function" then
		return nil, "pack did not return a library"
	end
	return pack
end

--------------------------------------------------------------------------------
-- cursor
--------------------------------------------------------------------------------

local cursor = {
	gui = nil,
	root = nil,
	glow = nil,
	gradient = nil,
	shown = false,
}
local cursorBound = false

local function newInstance(className, properties)
	local instance = Instance.new(className)
	for key, value in pairs(properties or {}) do
		instance[key] = value
	end
	return instance
end

local function circle(parent, size, thickness, transparency)
	local frame = newInstance("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = parent,
	})
	newInstance("UICorner", { CornerRadius = UDim.new(1, 0), Parent = frame })
	if thickness then
		newInstance("UIStroke", {
			Color = ACCENT,
			Thickness = thickness,
			Transparency = transparency or 0,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = frame,
		})
	end
	return frame
end

local function ensureCursor()
	if cursor.gui and cursor.gui.Parent then
		return cursor.gui
	end

	local gui = newInstance("ScreenGui", {
		Name = "RoselithCursor",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = 20000,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	if not gui then
		return nil
	end

	local root = newInstance("Frame", {
		Name = "cursor",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(48, 48),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	})

	local glow = circle(root, 38, 9, 0.72)
	glow.ZIndex = 1
	local glowStroke = glow:FindFirstChildOfClass("UIStroke")
	cursor.glow = glowStroke
	if glowStroke then
		local ok, gradient = pcall(function()
			return newInstance("UIGradient", {
				Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, ACCENT),
					ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 196, 216)),
					ColorSequenceKeypoint.new(1, ACCENT_GLOW),
				}),
				Parent = glowStroke,
			})
		end)
		if ok then
			cursor.gradient = gradient
		end
	end

	local ring = circle(root, 17, 2, 0.05)
	ring.ZIndex = 3
	local ringStroke = ring:FindFirstChildOfClass("UIStroke")
	if ringStroke then
		ringStroke.Color = Color3.fromRGB(255, 235, 242)
	end

	local dot = newInstance("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(4, 4),
		BackgroundColor3 = ACCENT,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = root,
	})
	newInstance("UICorner", { CornerRadius = UDim.new(1, 0), Parent = dot })

	-- Four ticks make it read as a crosshair instead of a plain dot.
	for _, spec in ipairs({
		{ Vector2.new(0.5, 0), UDim2.fromOffset(2, 7) },
		{ Vector2.new(0.5, 1), UDim2.fromOffset(2, 7) },
		{ Vector2.new(0, 0.5), UDim2.fromOffset(7, 2) },
		{ Vector2.new(1, 0.5), UDim2.fromOffset(7, 2) },
	}) do
		newInstance("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(spec[1].X, spec[1].Y),
			Size = spec[2],
			BackgroundColor3 = ACCENT,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			ZIndex = 3,
			Parent = root,
		})
	end

	local parented = false
	local ok, core = pcall(function()
		return game:GetService("CoreGui")
	end)
	if ok and core then
		local assigned = pcall(function()
			gui.Parent = core
		end)
		parented = assigned and gui.Parent ~= nil
	end
	if not parented then
		local player = Players.LocalPlayer
		local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
		if playerGui then
			local assigned = pcall(function()
				gui.Parent = playerGui
			end)
			parented = assigned and gui.Parent ~= nil
		end
	end
	if not parented then
		gui:Destroy()
		return nil
	end

	cursor.gui = gui
	cursor.root = root
	return gui
end

-- The game's camera re-locks the mouse every frame. A bound render step at
-- Camera priority runs after it, so the unlock actually sticks instead of
-- fighting the camera script for the last write.
local function bindCursor()
	if cursorBound then
		return
	end
	cursorBound = true
	local ok = pcall(function()
		-- A previous execution that crashed before Unload can leave this name
		-- bound; re-binding the same name throws, so clear it first.
		pcall(function()
			RunService:UnbindFromRenderStep("RoselithCursor")
		end)
		RunService:BindToRenderStep("RoselithCursor", Enum.RenderPriority.Camera.Value + 1, function()
			if not state.visible or not state.pack or not state.window then
				return
			end
			pcall(function()
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				UserInputService.MouseIconEnabled = false
			end)
			if cursor.root and cursor.root.Visible then
				local location = UserInputService:GetMouseLocation()
				cursor.root.Position = UDim2.fromOffset(location.X, location.Y)
			end
		end)
	end)
	if not ok then
		cursorBound = false
	end
end

function Window.Update()
	-- A headless client has no menu, so it must not steal the mouse.
	if not state.pack or not state.window then
		return
	end

	if not state.visible then
		if cursor.shown then
			cursor.shown = false
			if cursor.root then
				cursor.root.Visible = false
			end
			pcall(function()
				UserInputService.MouseIconEnabled = true
			end)
		end
		return
	end

	local gui = ensureCursor()
	if not gui then
		return
	end
	cursor.shown = true
	if cursor.root then
		cursor.root.Visible = true
		local location = UserInputService:GetMouseLocation()
		cursor.root.Position = UDim2.fromOffset(location.X, location.Y)
	end

	-- The game locks the mouse every frame in first person; forcing Default is
	-- what actually releases it while the menu is up.
	pcall(function()
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = false
	end)

	local now = os.clock()
	if cursor.gradient then
		cursor.gradient.Rotation = (now * 140) % 360
	end
	if cursor.glow then
		cursor.glow.Transparency = 0.68 + 0.08 * math.sin(now * 4)
	end
end

function Window.Init()
	local Runtime = ctx.modules.runtime
	local Settings = ctx.modules.settings

	local pack, why = runPack()
	if not pack then
		state.reason = why
		ctx.report("ui unavailable (" .. tostring(why) .. "), running headless")
		return
	end

	state.pack = pack
	applyTheme(pack)

	if type(pack.flags) == "table" then
		Settings.attach(pack.flags)
	end

	local ok, window = pcall(function()
		return pack:window({
			name = "roselith",
			size = UDim2.fromOffset(520, 640),
		})
	end)
	if not ok or not window then
		state.reason = "window creation failed"
		ctx.report("ui: window creation failed")
		return
	end

	state.window = window
	-- second pass catches any element the pack registered while building
	applyTheme(pack)
	bindCursor()
end

function Window.pack()
	return state.pack
end

function Window.object()
	return state.window
end

function Window.ready()
	return state.pack ~= nil and state.window ~= nil
end

function Window.notify(text)
	if state.pack and type(state.pack.notification) == "function" then
		pcall(function()
			state.pack:notification({ text = tostring(text) })
		end)
	end
end

function Window.setVisible(visible)
	state.visible = visible == true
	if state.window and type(state.window.set_menu_visibility) == "function" then
		pcall(function()
			state.window.set_menu_visibility(state.visible)
		end)
	end
	if not state.visible then
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			UserInputService.MouseIconEnabled = true
		end)
	end
end

function Window.Unload()
	if cursorBound then
		pcall(function()
			RunService:UnbindFromRenderStep("RoselithCursor")
		end)
		cursorBound = false
	end
	if cursor.gui then
		pcall(function()
			cursor.gui:Destroy()
		end)
		cursor.gui = nil
		cursor.root = nil
		cursor.glow = nil
		cursor.gradient = nil
		cursor.shown = false
	end
	pcall(function()
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
	end)
	if state.pack and type(state.pack.unload) == "function" then
		pcall(function()
			state.pack:unload()
		end)
	end
	state.pack = nil
	state.window = nil
end

return Window
