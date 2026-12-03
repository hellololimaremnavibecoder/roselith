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
local BRANCH = env().RoselithBranch or nil
local VERSION = "0.4.0"
local PLACEHOLDER = "owner/repo"

-- Literal examples people paste instead of their real account. Matching these
-- gives a direct "that is the example, not your repo" message instead of a
-- confusing 404 for a repo that does not exist.
local EXAMPLE_REPOS = {
	[PLACEHOLDER] = true,
	["yourname/repo"] = true,
	["yourname/roselith"] = true,
	["your-name/repo"] = true,
	["yourname/your-repo"] = true,
	["username/repo"] = true,
	["username/roselith"] = true,
	["user/repo"] = true,
	["name/repo"] = true,
}

local function isPlaceholder(repo)
	if type(repo) ~= "string" then
		return true
	end
	return repo == "" or EXAMPLE_REPOS[string.lower(repo)] == true
end

-- re-executing the loadstring should replace the old instance, not stack on it
local previous = env().Roselith
if type(previous) == "table" and type(previous.unload) == "function" then
	pcall(previous.unload)
end

local BASE = ""

-- load order == dependency order; Init() is called in this same order
local ORDER = {
	"core/runtime",
	"core/settings",
	"core/keybinds",
	"core/config",
	"core/notify",
	"visuals/esp",
	"combat/targets",
	"combat/aimbot",
	"combat/silent",
	"combat/triggerbot",
	"combat/hitbox",
	"combat/ragebot",
	"player/movement",
	"player/misc",
	"player/cosmetics",
	"player/spoof",
	"ui/window",
	"ui/menu",
}

local reports = {}

local function report(message)
	reports[#reports + 1] = message
	local line = "[roselith] " .. tostring(message)
	-- print as well as warn: several executors hide warn output
	if type(warn) == "function" then
		warn(line)
	end
	if type(print) == "function" then
		print(line)
	end
end

-- When nothing loads there is no UI to notify, so the failure is invisible and
-- looks like "the script did nothing". Draw it on screen instead.
local function showFailure(headline, detail)
	report(headline)
	print("[roselith] " .. tostring(detail or ""))

	local ok = pcall(function()
		local gui = Instance.new("ScreenGui")
		gui.Name = "RoselithLoader"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 10000
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

		local frame = Instance.new("Frame")
		frame.Size = UDim2.fromOffset(600, 150)
		frame.Position = UDim2.fromOffset(24, 24)
		frame.BackgroundColor3 = Color3.fromRGB(18, 10, 14)
		frame.BackgroundTransparency = 0.05
		frame.BorderSizePixel = 0
		frame.Parent = gui

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, -24, 1, -24)
		label.Position = UDim2.fromOffset(12, 12)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.Code
		label.TextSize = 14
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.TextColor3 = Color3.fromRGB(226, 110, 148)
		label.Text = "roselith  " .. VERSION .. "\n\n" .. tostring(headline) .. "\n\n" .. tostring(detail or "")
		label.Parent = frame

		local parented = pcall(function()
			gui.Parent = game:GetService("CoreGui")
		end)
		if not parented or not gui.Parent then
			local player = game:GetService("Players").LocalPlayer
			local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
			if playerGui then
				gui.Parent = playerGui
			end
		end
	end)
	if not ok then
		print("[roselith] could not draw the failure notice")
	end
end

-- The repo may use main or master. Try both once, before fetching 17 modules.
local function rawUrl(repo, branch, path)
	return string.format("https://raw.githubusercontent.com/%s/%s/%s", repo, branch, path)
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
	showFailure("this executor has no loadstring", "roselith compiles every module from source, so it cannot run here")
	return
end

--------------------------------------------------------------------------------
-- boot
--------------------------------------------------------------------------------

local modules = {}
local loadedOrder = {}

if isPlaceholder(REPO) then
	showFailure(
		"the repo is still an example, not yours",
		"you set REPO to \"" .. tostring(REPO) .. "\"\n\n"
			.. "open your repo in a browser; the address bar shows\n"
			.. "  github.com/<username>/<repo>\n\n"
			.. "then edit main.luau:\n"
			.. "  local REPO = \"<username>/<repo>\"\n\n"
			.. "for example, if the address is github.com/alex/roselith\n"
			.. "  local REPO = \"alex/roselith\"\n\n"
			.. "or, before running the script in the executor:\n"
			.. "  getgenv().RoselithRepo = \"<username>/<repo>\""
	)
	return
end

-- Pick a branch that actually serves src/core/runtime.luau. Most repos use
-- main, older ones use master, and a private repo answers 404 either way.
local branches = BRANCH and { BRANCH } or { "main", "master" }
local probed = nil
for _, branch in ipairs(branches) do
	local source = fetch(rawUrl(REPO, branch, "src/core/runtime.luau"))
	if source then
		BRANCH = branch
		BASE = string.format("https://raw.githubusercontent.com/%s/%s/src/", REPO, branch)
		probed = source
		break
	end
end

if not probed then
	local tried = {}
	for _, branch in ipairs(branches) do
		tried[#tried + 1] = rawUrl(REPO, branch, "src/core/runtime.luau")
	end
	showFailure(
		"could not download src/core/runtime.luau from " .. REPO,
		"tried:\n  " .. table.concat(tried, "\n  ") .. "\n\n"
			.. "open the first URL above in a browser, logged out.\n"
			.. "if it 404s there, the loader will fail the same way.\n\n"
			.. "check these, in order:\n"
			.. "  1. the repo is PUBLIC (raw links do not carry your login)\n"
			.. "  2. main.luau is at the repo root\n"
			.. "  3. the folder is src/ at the repo root\n"
			.. "     -> " .. REPO .. "/src/core/runtime.luau\n"
			.. "     not " .. REPO .. "/robollox/src/... and not src/src/...\n"
			.. "  4. you edited the same main.luau you are executing\n"
			.. "     (a local copy or an old raw link still has the old repo)"
	)
	return
end

local ctx = {
	modules = modules,
	order = loadedOrder,
	version = VERSION,
	report = report,
}

for _, relative in ipairs(ORDER) do
	local source
	if relative == "core/runtime" then
		source = probed
	else
		source = fetch(BASE .. relative .. ".luau")
	end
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

if #loadedOrder == 0 then
	showFailure("nothing loaded from " .. REPO .. "@" .. BRANCH, table.concat(reports, "\n"))
	return
end

if not modules.window or not modules.menu then
	local missing = {}
	for _, line in ipairs(reports) do
		if string.find(line, "missing", 1, true) or string.find(line, "compile failed", 1, true) then
			missing[#missing + 1] = line
		end
	end
	showFailure(
		"loaded " .. #loadedOrder .. " modules but no menu (" .. REPO .. "@" .. BRANCH .. ")",
		(#missing > 0 and table.concat(missing, "\n"))
			or "src/ui/window.luau or src/ui/menu.luau did not return a module"
	)
	return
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
