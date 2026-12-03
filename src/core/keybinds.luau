-- Roselith :: keybinds
-- Mode-aware bindings backed by the pack's keybind element. The element stores
-- { key, mode, active } in the flag table and already lets the user right-click
-- to pick press (toggle) / hold / always and capture any keyboard key or mouse
-- button, so there is no key whitelist anywhere in this project.
--
-- We compute the live state ourselves instead of trusting the pack's `active`:
-- the pack shares one global toggle across every binding, so two keybinds fight
-- each other. Hold is polled, which also survives focus changes.
--
-- `active` is level-triggered (is it on right now), `presses` is edge-triggered
-- (how many times the physical key went down) for things like the menu bind
-- where every press should flip the window.

local ctx = ...

local Keybinds = { __name = "keybinds" }

local Settings
local Input = game:GetService("UserInputService")

local MOUSE = {
	[Enum.UserInputType.MouseButton1] = true,
	[Enum.UserInputType.MouseButton2] = true,
	[Enum.UserInputType.MouseButton3] = true,
}

local toggled = {}    -- [flag] = boolean
local presses = {}    -- [flag] = number of physical key downs
local signatures = {} -- [flag] = key|mode, used to reset stale toggle state
local connections = {}

local function isBinding(value)
	return type(value) == "table"
		and value.key ~= nil
		and type(value.mode) == "string"
end

local function bindingOf(flag)
	if not Settings then
		return nil
	end
	local value = Settings.get(flag)
	if isBinding(value) then
		return value
	end
	return nil
end

local function keyMatches(key, input)
	if typeof(key) ~= "EnumItem" then
		return false
	end
	if input.UserInputType == Enum.UserInputType.Keyboard then
		return key.EnumType == Enum.KeyCode and input.KeyCode == key
	end
	if key.EnumType == Enum.UserInputType then
		return input.UserInputType == key
	end
	return false
end

local function eachBinding(callback)
	if not Settings or type(Settings.store) ~= "table" then
		return
	end
	for flag, value in pairs(Settings.store) do
		if type(flag) == "string" and isBinding(value) then
			callback(flag, value)
		end
	end
end

local function refresh(flag, bind)
	local signature = tostring(bind.key) .. "|" .. tostring(bind.mode)
	if signatures[flag] ~= signature then
		signatures[flag] = signature
		toggled[flag] = false
	end
end

-- True while the binding is active for the current frame.
function Keybinds.active(flag)
	local bind = bindingOf(flag)
	if not bind then
		return false
	end
	refresh(flag, bind)

	local mode = bind.mode
	if mode == "always" then
		return true
	end
	if mode == "toggle" then
		return toggled[flag] == true
	end

	local key = bind.key
	if typeof(key) ~= "EnumItem" then
		return false
	end
	if key.EnumType == Enum.KeyCode then
		local ok, down = pcall(function()
			return Input:IsKeyDown(key)
		end)
		return ok and down == true
	end
	if MOUSE[key] then
		local ok, down = pcall(function()
			return Input:IsMouseButtonPressed(key)
		end)
		return ok and down == true
	end
	return false
end

-- Monotonic count of physical key downs for this binding. Callers compare it
-- against their own last value to get a one-shot pulse per press.
function Keybinds.presses(flag)
	return presses[flag] or 0
end

-- Exposed for UI labels: the raw key and mode of a binding.
function Keybinds.key(flag)
	local bind = bindingOf(flag)
	return bind and bind.key or nil
end

function Keybinds.mode(flag)
	local bind = bindingOf(flag)
	return bind and bind.mode or nil
end

local function focusFree()
	local focused = nil
	pcall(function()
		focused = Input:GetFocusedTextBox()
	end)
	return focused == nil
end

function Keybinds.Init()
	Settings = ctx.modules.settings

	connections[#connections + 1] = Input.InputBegan:Connect(function(input, processed)
		if processed or not focusFree() then
			return
		end

		eachBinding(function(flag, bind)
			if not keyMatches(bind.key, input) then
				return
			end
			presses[flag] = (presses[flag] or 0) + 1
			if bind.mode == "toggle" then
				toggled[flag] = not toggled[flag]
			end
		end)
	end)

	-- A toggle that was left latched must not survive losing focus.
	connections[#connections + 1] = Input.WindowFocusReleased:Connect(function()
		for flag in pairs(toggled) do
			toggled[flag] = false
		end
	end)
end

function Keybinds.Unload()
	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	connections = {}
	toggled = {}
	presses = {}
	signatures = {}
end

return Keybinds
