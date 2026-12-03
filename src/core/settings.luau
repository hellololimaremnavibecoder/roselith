-- Lunyx :: settings
-- Thin typed bridge over the UI pack's flag table. The pack writes plain values
-- into library.flags at element construction; this module attaches that table
-- as the live store so features can read flags without knowing the menu exists.
-- Without the pack (headless / failed fetch) it falls back to its own table and
-- the defaults below, so every feature still runs.

local ctx = ...

local Settings = { __name = "settings" }

local DEFAULTS = {
	-- aim
	aim_enabled = false,
	aim_key = "Mouse 2",
	menu_key = "RightShift",
	aim_part = "head",
	aim_fov = 130,
	aim_smooth = 6,
	aim_maxdist = 900,
	aim_visible = true,
	aim_team = false,
	aim_prediction = 0,
	aim_mode = "camera",
	aim_circle = true,
	aim_random = 0,

	-- silent aim
	silent_enabled = false,
	silent_requirefire = true,
	silent_fov = 12,
	silent_part = "head",
	silent_visible = false,
	silent_chance = 100,
	silent_spread = 0,
	silent_delay = 0.08,

	-- triggerbot
	trigger_enabled = false,
	trigger_key = "always",
	trigger_fov = 14,
	trigger_delay = 60,
	trigger_maxdist = 1000,
	trigger_visible = true,

	-- hitbox
	hitbox_enabled = false,
	hitbox_scale = 2,

	-- ragebot
	rage_enabled = false,
	rage_slot = "Primary",
	rage_firerate = 0.06,
	rage_prediction = 0.12,
	rage_maxdist = 1000,
	rage_visible = false,
	rage_target = "distance",
	rage_aimpart = "head",
	rage_desync = false,
	rage_lock = true,
	rage_hitchance = 100,
	rage_stop_on_move = false,
	rage_emote_enabled = false,
	-- collision drop and world-part editing both destabilise the client's
	-- physics; they are opt-in now instead of on by default.
	rage_invisible = false,
	rage_antihazard = false,
	rage_emote = "83194012641579",
	rage_emote_speed = 1,
	rage_weight = 1,
	rage_fade_in = 0.1,
	rage_fade_out = 0.1,

	-- esp
	esp_enabled = false,
	esp_box = true,
	esp_fill = false,
	esp_name = true,
	esp_health = true,
	esp_distance = true,
	esp_weapon = true,
	esp_chams = false,
	esp_walls = true,
	esp_visible_only = false,
	esp_team = false,
	esp_maxdist = 1200,
	esp_snapline = false,
	esp_headdot = false,
	esp_glow = true,
	esp_gradient = true,
	esp_pulse = true,
	esp_offscreen = true,
	esp_healthtext = true,
	esp_color = Color3.fromRGB(226, 110, 148),
	esp_fillcolor = Color3.fromRGB(226, 110, 148),
	esp_snaplinecolor = Color3.fromRGB(226, 110, 148),

	-- movement
	move_speed_enabled = false,
	move_speed = 34,
	move_jump_enabled = false,
	move_jump = 70,
	move_fly = false,
	move_flyspeed = 48,
	move_noclip = false,

	-- world
	world_fullbright = false,
	world_fov_enabled = false,
	world_fov = 90,
	world_antiafk = false,

	-- cosmetics / skin changer
	skin_enabled = true,

	-- spoof
	spoof_enabled = false,
	spoof_username = "roselith",
	spoof_display = "roselith",
	spoof_avatar = "none",
	spoof_plus = true,
	spoof_verified = true,
}

local store = {}

Settings.defaults = DEFAULTS
Settings.store = store

--------------------------------------------------------------------------------
-- store access
--------------------------------------------------------------------------------

-- Called by ui/window once the pack has loaded. The pack's table becomes the
-- live store, so values it writes at construction are read straight through.
function Settings.attach(flagTable)
	if type(flagTable) == "table" then
		store = flagTable
		Settings.store = store
		return true
	end
	return false
end

function Settings.get(flag)
	local value = store[flag]
	if value ~= nil then
		return value
	end
	return DEFAULTS[flag]
end

function Settings.set(flag, value)
	store[flag] = value
	if type(ctx) == "table" and ctx.replaceFlagValue then
		pcall(ctx.replaceFlagValue, flag, value)
	end
	return value
end

function Settings.defaultFor(flag)
	return DEFAULTS[flag]
end

--------------------------------------------------------------------------------
-- typed reads
--------------------------------------------------------------------------------

function Settings.bool(flag)
	return Settings.get(flag) == true
end

function Settings.number(flag, fallback)
	local value = Settings.get(flag)
	if type(value) == "number" then
		return value
	end
	return type(fallback) == "number" and fallback or 0
end

function Settings.text(flag, fallback)
	local value = Settings.get(flag)
	if type(value) == "string" then
		return value
	end
	if type(fallback) == "string" then
		return fallback
	end
	return ""
end

function Settings.list(flag)
	local value = Settings.get(flag)
	if type(value) == "table" then
		return value
	end
	return {}
end

function Settings.has(value, needle)
	if type(value) ~= "table" then
		return false
	end
	for _, entry in ipairs(value) do
		if entry == needle then
			return true
		end
	end
	return false
end

-- colorpickers land as { Color = Color3, Transparency = number, animation = ... }
function Settings.color(flag)
	local value = Settings.get(flag)
	if typeof(value) == "Color3" then
		return value
	end
	if type(value) == "table" and typeof(value.Color) == "Color3" then
		return value.Color
	end
	local fallback = DEFAULTS[flag]
	if typeof(fallback) == "Color3" then
		return fallback
	end
	return Color3.fromRGB(255, 255, 255)
end

function Settings.transparency(flag)
	local value = Settings.get(flag)
	if type(value) == "table" and type(value.Transparency) == "number" then
		return value.Transparency
	end
	return 0
end

return Settings
