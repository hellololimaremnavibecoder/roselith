--[[
	Roselith :: loader
	Single-file entrypoint. Pulls every module from the repo's src/ tree and boots
	them in dependency order. No packer, no build step: edit src/, push, and the
	loadstring picks the change up.

	Set REPO below to your GitHub "owner/name". Keep the repo public: raw
	GitHub URLs do not carry credentials.

	Overrides, handy while testing:
		getgenv().RoselithRepo = "someone/roselith"
		getgenv().RoselithBranch = "dev"
]]

local function env()
	if type(getgenv) == "function" then
		return getgenv()
	end
	return shared or {}
end

local REPO = env().RoselithRepo or "hellololimaremnavibecoder/roselith"
local BRANCH = env().RoselithBranch or "main"
local VERSION = "0.3.0"

-- re-executing the loadstring should replace the old instance, not stack on it
local previous = env().Roselith
if type(previous) == "table" and type(previous.unload) == "function" then
	pcall(previous.unload)
end

local BASE = string.format("https://raw.githubusercontent.com/%s/%s/src/", REPO, BRANCH)

-- load order == dependency order; Init() is called in this same order
local ORDER = {
	"core/runtime",
	"core/settings",
	"core/keybinds",
	"core/config",
	"core/notify",
	"net/hook",
	"visuals/esp",
	"combat/targets",
	"combat/aimbot",
	"combat/silent",
	"combat/triggerbot",
	"combat/hitbox",
	"combat/ragebot",
	"player/movement",
	"player/misc",
	"ui/window",
	"ui/menu",
}

local reports = {}

local function report(message)
	reports[#reports + 1] = message
	if type(warn) == "function" then
		warn("[roselith] " .. tostring(message))
	end
end

--------------------------------------------------------------------------------
-- fetch / compile
--------------------------------------------------------------------------------

local function fetch(url)
	local function valid(body)
		if type(body) ~= "string" or #body < 32 then
			return false
		end
		-- GitHub answers a bad path with "404: Not Found" as the body
		if string.find(string.lower(string.sub(body, 1, 40)), "404:", 1, true) then
			return false
		end
		return true
	end

	local ok, body = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and valid(body) then
		return body
	end

	if type(httpget) == "function" then
		local ok2, body2 = pcall(httpget, url)
		if ok2 and valid(body2) then
			return body2
		end
	end

	return nil
end

local compile = loadstring
if type(compile) ~= "function" and type(getfenv) == "function" then
	local luauLoad = rawget(getfenv(), "luau_load")
	if type(luauLoad) == "function" then
		compile = function(source, name)
			return luauLoad(source, name, 0)
		end
	end
end

if type(compile) ~= "function" then
	report("executor has no loadstring")
	return
end

--------------------------------------------------------------------------------
-- boot
--------------------------------------------------------------------------------

local modules = {}
local loadedOrder = {}

if REPO == "owner/repo" then
	report("edit main.luau and set REPO to your github owner/name, or set getgenv().RoselithRepo")
	return
end

local ctx = {
	modules = modules,
	order = loadedOrder,
	version = VERSION,
	report = report,
}

for _, relative in ipairs(ORDER) do
	local source = fetch(BASE .. relative .. ".luau")
	if not source then
		report("missing " .. relative)
	else
		local ok, chunk = pcall(compile, source, "=" .. relative)
		if not ok or type(chunk) ~= "function" then
			report("compile failed: " .. relative)
		else
			local ran, result = pcall(chunk, ctx)
			if not ran then
				report(relative .. ": " .. tostring(result))
			elseif type(result) ~= "table" or type(result.__name) ~= "string" then
				report(relative .. ": bad module contract")
			else
				modules[result.__name] = result
				loadedOrder[#loadedOrder + 1] = result.__name
			end
		end
	end
end

for _, name in ipairs(loadedOrder) do
	local module = modules[name]
	if type(module.Init) == "function" then
		local ok, err = pcall(module.Init)
		if not ok then
			report(name .. ".Init: " .. tostring(err))
		end
	end
end

-- Settings.set writes straight into the flag table, which the features read.
-- When a value comes from a saved config the matching pack element also has to
-- move, otherwise the UI shows the old value and the next click overwrites the
-- loaded one. The pack exposes one setter per element for exactly this.
ctx.replaceFlagValue = function(flag, value)
	local window = modules.window
	local pack = window and type(window.pack) == "function" and window.pack() or nil
	local setters = pack and pack.config_flags
	local setter = type(setters) == "table" and setters[flag] or nil
	if type(setter) ~= "function" then
		return
	end
	-- the colour picker takes (color, transparency); everything else takes one value
	if typeof(value) == "Color3" then
		pcall(setter, value, 0)
	else
		pcall(setter, value)
	end
end

--------------------------------------------------------------------------------
-- driver
--------------------------------------------------------------------------------

local RunService = game:GetService("RunService")
local running = true
local failures = 0

local connection = RunService.RenderStepped:Connect(function(delta)
	if not running then
		return
	end
	for _, name in ipairs(loadedOrder) do
		local module = modules[name]
		if type(module.Update) == "function" then
			local ok, err = pcall(module.Update, delta)
			if not ok then
				failures = failures + 1
				if failures <= 5 then
					report(name .. ".Update: " .. tostring(err))
				end
			end
		end
	end
end)

local function unload()
	if not running then
		return
	end
	running = false
	if connection then
		connection:Disconnect()
		connection = nil
	end
	for index = #loadedOrder, 1, -1 do
		local module = modules[loadedOrder[index]]
		if type(module) == "table" and type(module.Unload) == "function" then
			pcall(module.Unload)
		end
	end
end

local api = {
	modules = modules,
	ctx = ctx,
	version = VERSION,
	unload = unload,
	reports = reports,
}

if type(getgenv) == "function" then
	getgenv().Roselith = api
elseif type(shared) == "table" then
	shared.Roselith = api
end

local runtime = modules.runtime
if runtime and type(runtime.onReady) == "function" then
	pcall(runtime.onReady, modules)
end
