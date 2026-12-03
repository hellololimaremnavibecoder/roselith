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
	if state.window and type(state.window.set_menu_visibility) == "function" then
		pcall(function()
			state.window.set_menu_visibility(visible)
		end)
	end
end

function Window.Unload()
	if state.pack and type(state.pack.unload) == "function" then
		pcall(function()
			state.pack:unload()
		end)
	end
	state.pack = nil
	state.window = nil
end

return Window
