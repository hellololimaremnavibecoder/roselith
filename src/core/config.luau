-- Lunyx :: config
-- Flat flag persistence. Serialises the live settings store to a Lua literal and
-- restores it through Settings.set, so the menu, the headless fallbacks and the
-- saved files never disagree. Independent of the UI pack's own config panel:
-- if the pack is missing, this still saves and loads.

local ctx = ...

local Config = { __name = "config" }

local Settings

local FOLDER = "Roselith/configs"
local MAX_BYTES = 512 * 1024

local function filesystem()
	return type(readfile) == "function"
		and type(writefile) == "function"
		and type(isfolder) == "function"
		and type(makefolder) == "function"
end

local function sanitise(name)
	if type(name) ~= "string" then
		return nil
	end
	local cleaned = string.gsub(name, "[^%w_%-]", "")
	if cleaned == "" or #cleaned > 48 then
		return nil
	end
	return cleaned
end

local function pathFor(name)
	local cleaned = sanitise(name)
	if not cleaned then
		return nil
	end
	return FOLDER .. "/" .. cleaned .. ".cfg"
end

local function ensureFolder()
	if not filesystem() then
		return false
	end
	local ok, exists = pcall(isfolder, FOLDER)
	if ok and exists then
		return true
	end
	local created = pcall(makefolder, FOLDER)
	return created
end

--------------------------------------------------------------------------------
-- serialisation
--------------------------------------------------------------------------------

local function encodeValue(value)
	local kind = typeof(value)
	if kind == "boolean" then
		return tostring(value)
	end
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return nil
		end
		return string.format("%.14g", value)
	end
	if kind == "string" then
		return string.format("%q", value)
	end
	if kind == "Color3" then
		return string.format(
			"Color3.fromRGB(%d, %d, %d)",
			math.floor(value.R * 255 + 0.5),
			math.floor(value.G * 255 + 0.5),
			math.floor(value.B * 255 + 0.5)
		)
	end
	-- keybinds are { key = EnumItem, mode = "hold"|"toggle"|"always", active }
	if kind == "table" and typeof(value.key) == "EnumItem" and type(value.mode) == "string" then
		return string.format("{ key = %q, mode = %q }", tostring(value.key), value.mode)
	end
	return nil
end

local function encodeStore()
	local keys = {}
	for key in pairs(Settings.store) do
		if type(key) == "string" then
			keys[#keys + 1] = key
		end
	end
	table.sort(keys)

	local lines = { "return {" }
	for _, key in ipairs(keys) do
		local encoded = encodeValue(Settings.store[key])
		if encoded then
			lines[#lines + 1] = string.format("\t%s = %s,", string.format("%q", key), encoded)
		end
	end
	lines[#lines + 1] = "}"
	return table.concat(lines, "\n")
end

local function decodeBody(body)
	local compiler = loadstring
	if type(compiler) ~= "function" then
		return nil
	end
	local ok, chunk = pcall(compiler, body, "=config")
	if not ok or type(chunk) ~= "function" then
		return nil
	end
	local ran, table_ = pcall(chunk)
	if not ran or type(table_) ~= "table" then
		return nil
	end
	return table_
end

-- "Enum.KeyCode.Q" -> Enum.KeyCode.Q. Config files store enum items as text
-- because a keybind table cannot be serialised any other way.
local function toEnum(text)
	if type(text) ~= "string" then
		return nil
	end
	local parts = {}
	for part in string.gmatch(text, "[%w_]+") do
		parts[#parts + 1] = part
	end
	if #parts < 3 or parts[1] ~= "Enum" then
		return nil
	end
	local group = Enum[parts[2]]
	if not group then
		return nil
	end
	local item = group[parts[3]]
	if typeof(item) ~= "EnumItem" then
		return nil
	end
	return item
end

local function isKeybind(value)
	return type(value) == "table" and value.key ~= nil and type(value.mode) == "string"
end

local function applyFlags(flags)
	local applied = 0
	for key, value in pairs(flags) do
		local default = Settings.defaultFor(key)
		if default ~= nil then
			if isKeybind(value) then
				local enum = toEnum(value.key) or (typeof(value.key) == "EnumItem" and value.key or nil)
				if enum then
					Settings.set(key, { key = enum, mode = value.mode, active = false })
					applied = applied + 1
				end
			elseif typeof(value) == typeof(default) then
				Settings.set(key, value)
				applied = applied + 1
			end
		end
	end
	return applied
end

--------------------------------------------------------------------------------
-- api
--------------------------------------------------------------------------------

function Config.save(name)
	if not filesystem() or not ensureFolder() then
		return false, "no filesystem"
	end
	local path = pathFor(name)
	if not path then
		return false, "bad name"
	end
	local body = encodeStore()
	local ok = pcall(writefile, path, body)
	if not ok then
		return false, "write failed"
	end
	return true, path
end

function Config.load(name)
	if not filesystem() then
		return false, "no filesystem"
	end
	local path = pathFor(name)
	if not path then
		return false, "bad name"
	end
	local ok, body = pcall(readfile, path)
	if not ok or type(body) ~= "string" or #body == 0 or #body > MAX_BYTES then
		return false, "read failed"
	end
	local flags = decodeBody(body)
	if not flags then
		return false, "parse failed"
	end
	local applied = applyFlags(flags)
	return true, applied
end

function Config.delete(name)
	if not filesystem() or type(delfile) ~= "function" then
		return false, "no filesystem"
	end
	local path = pathFor(name)
	if not path then
		return false, "bad name"
	end
	local ok = pcall(delfile, path)
	return ok
end

function Config.list()
	local names = {}
	if not filesystem() or type(listfiles) ~= "function" then
		return names
	end
	local ok, files = pcall(listfiles, FOLDER)
	if not ok or type(files) ~= "table" then
		return names
	end
	for _, full in ipairs(files) do
		local base = string.match(full, "([^/\\]+)%.cfg$")
		if base then
			names[#names + 1] = base
		end
	end
	table.sort(names)
	return names
end

function Config.Init()
	Settings = ctx.modules.settings
end

return Config
