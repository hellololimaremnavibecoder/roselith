-- Roselith :: menu
-- Layout is ours; every control is a pack element bound to a settings flag.
-- Defaults come from settings so the menu and headless mode never disagree.

local ctx = ...

local Menu = { __name = "menu" }

local Window, Settings, packHolder, Keybinds

--------------------------------------------------------------------------------
-- element helpers
--------------------------------------------------------------------------------

local function toggle(section, name, flag, tooltip)
	section:toggle({
		name = name,
		flag = flag,
		default = Settings.defaultFor(flag) == true,
		tooltip = tooltip,
	})
end

local function slider(section, name, flag, minimum, maximum, suffix, interval, tooltip)
	local default = Settings.defaultFor(flag)
	if type(default) ~= "number" then
		default = minimum
	end
	section:slider({
		name = name,
		flag = flag,
		min = minimum,
		max = maximum,
		default = default,
		suffix = suffix or "",
		interval = interval or 1,
		tooltip = tooltip,
	})
end

local function dropdown(section, name, flag, items, tooltip)
	local default = Settings.defaultFor(flag)
	if type(default) ~= "string" then
		default = items[1]
	end
	section:dropdown({
		name = name,
		flag = flag,
		items = items,
		default = default,
		multi = false,
		tooltip = tooltip,
	})
end

local function colour(section, name, flag)
	local default = Settings.defaultFor(flag)
	if typeof(default) ~= "Color3" then
		default = Color3.fromRGB(226, 110, 148)
	end
	section:colorpicker({
		object = name,
		name = name,
		flag = flag,
		color = default,
	})
end

local function textbox(section, name, flag, tooltip)
	local default = Settings.defaultFor(flag)
	if type(default) ~= "string" then
		default = ""
	end
	section:textbox({
		name = name,
		flag = flag,
		default = default,
		placeholder = name,
		tooltip = tooltip,
	})
end

-- Any keyboard key or mouse button. Right-clicking the bind opens the pack's
-- press / hold / always menu.
local function keybind(section, name, flag, defaultKey, mode, tooltip)
	section:keybind({
		name = name,
		flag = flag,
		default = defaultKey,
		mode = mode or "hold",
		display = name,
		keybind_name = name,
		tooltip = tooltip,
	})
end

--------------------------------------------------------------------------------
-- tabs
--------------------------------------------------------------------------------

local function buildAim(window)
	local aim = window:tab({ name = "combat" })

	local bot = aim:section({ name = "aimbot" })
	toggle(bot, "enabled", "aim_enabled", "camera assist while the activation key is held")
	keybind(bot, "activation", "aim_key", Enum.UserInputType.MouseButton2, "hold", "any key; right-click the bind for always / toggle / hold")
	slider(bot, "fov", "aim_fov", 10, 400, "px", 1, "pixel radius from the crosshair")
	slider(bot, "smoothing", "aim_smooth", 1, 30, "", 1, "lower is faster")
	dropdown(bot, "hit part", "aim_part", { "head", "torso", "root", "closest" })
	slider(bot, "max distance", "aim_maxdist", 100, 3000, "st", 50)
	slider(bot, "prediction", "aim_prediction", 0, 1, "s", 0.01, "lead the target by its velocity")
	slider(bot, "randomisation", "aim_random", 0, 10, "st", 0.1, "jitter the aim point")
	toggle(bot, "visible only", "aim_visible", "require line of sight")
	toggle(bot, "team check", "aim_team")
	toggle(bot, "fov circle", "aim_circle")
	dropdown(bot, "aim mode", "aim_mode", { "camera", "mouse" }, "camera writes cframe, mouse moves the cursor")

	local rage = aim:section({ name = "ragebot" })
	toggle(rage, "enabled", "rage_enabled", "drive the fighter remote directly at the closest enemy")
	dropdown(rage, "weapon slot", "rage_slot", { "Primary", "Secondary", "Melee" }, "slot re-equipped while active")
	dropdown(rage, "hit part", "rage_aimpart", { "head", "torso", "root", "closest" }, "part the shot is aimed at")
	dropdown(rage, "priority", "rage_target", { "distance", "health", "screen" }, "how the next target is chosen")
	slider(rage, "fire rate", "rage_firerate", 0.05, 0.5, "s", 0.01, "delay between UseItem pushes; 0.06 is ~16/s")
	slider(rage, "prediction", "rage_prediction", 0, 0.5, "s", 0.01, "lead a moving target by its velocity")
	slider(rage, "max distance", "rage_maxdist", 100, 3000, "st", 50)
	toggle(rage, "visible only", "rage_visible", "require a clear line of sight")
	toggle(rage, "target lock", "rage_lock", "stay on one player for a moment instead of twitching between targets")
	slider(rage, "hit chance", "rage_hitchance", 0, 100, "%", 1)
	toggle(rage, "desync", "rage_desync", "step onto the target for the single frame each shot is sent; off fires without moving you")

	local extra = aim:section({ name = "rage extras", side = "right" })
	toggle(extra, "invisible", "rage_invisible", "hide locally and drop body collision; feet stay solid")
	toggle(extra, "anti hazard", "rage_antihazard", "sink kill bricks, lava and tripmines")
	toggle(extra, "play emote", "rage_emote_enabled", "loop the emote while the ragebot is on")
	toggle(extra, "stop emote on move", "rage_stop_on_move")
	textbox(extra, "emote id", "rage_emote", "rbxassetid numeric id")
	slider(extra, "emote speed", "rage_emote_speed", 0.1, 3, "x", 0.1)
	slider(extra, "emote weight", "rage_weight", 0, 2, "", 0.05)
	slider(extra, "fade in", "rage_fade_in", 0, 1, "s", 0.01)
	slider(extra, "fade out", "rage_fade_out", 0, 1, "s", 0.01)

	local silent = aim:section({ name = "silent aim", side = "right" })
	toggle(silent, "enabled", "silent_enabled", "send the game's own shot at a target near your crosshair")
	slider(silent, "fov", "silent_fov", 0, 90, "°", 1, "cone around the camera direction")
	dropdown(silent, "hit part", "silent_part", { "head", "torso", "root", "closest" })
	slider(silent, "hit chance", "silent_chance", 0, 100, "%", 1)
	slider(silent, "spread", "silent_spread", 0, 20, "st", 0.5, "0 aims dead centre")
	slider(silent, "fire interval", "silent_delay", 0.03, 0.5, "s", 0.01, "keep above your weapon's real fire rate")
	toggle(silent, "require fire", "silent_requirefire", "only while the fire button is held")
	toggle(silent, "visible only", "silent_visible")

	local trigger = aim:section({ name = "triggerbot", side = "right" })
	toggle(trigger, "enabled", "trigger_enabled")
	keybind(trigger, "activation", "trigger_key", Enum.UserInputType.MouseButton1, "always", "any key; right-click the bind for always / toggle / hold")
	slider(trigger, "fov", "trigger_fov", 0, 100, "px", 1, "ring of alternate rays around the crosshair")
	slider(trigger, "reaction", "trigger_delay", 0, 300, "ms", 5)
	slider(trigger, "max distance", "trigger_maxdist", 50, 2000, "st", 50)
	toggle(trigger, "alive check", "trigger_visible")
end

local function buildVisuals(window)
	local visuals = window:tab({ name = "visuals" })

	local esp = visuals:section({ name = "esp" })
	toggle(esp, "enabled", "esp_enabled")
	toggle(esp, "bounding box", "esp_box")
	colour(esp, "box colour", "esp_color")
	toggle(esp, "filled box", "esp_fill")
	colour(esp, "fill colour", "esp_fillcolor")
	toggle(esp, "name", "esp_name")
	toggle(esp, "health bar", "esp_health")
	toggle(esp, "distance", "esp_distance")
	toggle(esp, "weapon", "esp_weapon")
	toggle(esp, "head dot", "esp_headdot")
	toggle(esp, "snap lines", "esp_snapline")
	colour(esp, "snap colour", "esp_snaplinecolor")
	slider(esp, "max distance", "esp_maxdist", 100, 3000, "st", 50)
	toggle(esp, "visible only", "esp_visible_only")
	toggle(esp, "show teammates", "esp_team")
	toggle(esp, "glow", "esp_glow", "soft bloom around every box")
	toggle(esp, "animated gradient", "esp_gradient", "cycle the border and fill colours")
	toggle(esp, "pulse", "esp_pulse", "breathe the glow and stroke")
	toggle(esp, "offscreen arrows", "esp_offscreen", "point at targets outside your view")
	toggle(esp, "health text", "esp_healthtext", "show the exact health number")

	local chams = visuals:section({ name = "chams", side = "right" })
	toggle(chams, "chams", "esp_chams", "highlight through walls")
	toggle(chams, "through walls", "esp_walls")

	local hitbox = visuals:section({ name = "hitbox", side = "right" })
	toggle(hitbox, "enabled", "hitbox_enabled", "expand enemy hit volumes locally")
	slider(hitbox, "scale", "hitbox_scale", 1, 4, "x", 0.05)
end

local function buildPlayer(window)
	local player = window:tab({ name = "player" })

	local move = player:section({ name = "movement" })
	toggle(move, "walk speed", "move_speed_enabled")
	slider(move, "speed", "move_speed", 8, 200, "", 1)
	toggle(move, "jump power", "move_jump_enabled")
	slider(move, "jump", "move_jump", 20, 300, "", 1)
	toggle(move, "noclip", "move_noclip")

	local fly = player:section({ name = "fly", side = "right" })
	toggle(fly, "enabled", "move_fly", "wasd to fly, space up, left ctrl down")
	slider(fly, "speed", "move_flyspeed", 5, 300, "", 1)
end

local function buildWorld(window)
	local world = window:tab({ name = "world" })

	local light = world:section({ name = "lighting" })
	toggle(light, "fullbright", "world_fullbright")

	local camera = world:section({ name = "camera", side = "right" })
	toggle(camera, "override fov", "world_fov_enabled")
	slider(camera, "fov", "world_fov", 40, 120, "", 1)

	local client = world:section({ name = "client", side = "right" })
	toggle(client, "anti afk", "world_antiafk")
end

local function buildCosmetics(window)
	local tab = window:tab({ name = "cosmetics" })

	local skins = tab:section({ name = "skin changer" })
	toggle(skins, "enabled", "skin_enabled", "client-side skin swaps; needs an executor with memory_read / memory_write")
	skins:button({
		name = "open skin picker",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.show) == "function" then
				module.show("skins")
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})
	skins:button({
		name = "unlock all weapon skins",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.show) == "function" then
				module.show("skins")
				Window.notify("every loaded skin is selectable in the picker")
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})
	skins:button({
		name = "unlock all charms",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.show) == "function" then
				module.show("charms")
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})
	skins:button({
		name = "unlock all finishers",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.show) == "function" then
				module.show("finishers")
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})

	local restore = tab:section({ name = "restore", side = "right" })
	restore:button({
		name = "restore everything",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.restoreAll) == "function" then
				module.restoreAll()
				Window.notify("skins and cosmetics restored")
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})
	restore:button({
		name = "skin changer status",
		callback = function()
			local module = ctx.modules.skins
			if module and type(module.status) == "function" then
				Window.notify(module.status())
			else
				Window.notify("skin changer unavailable in this executor")
			end
		end,
	})
end

local function buildSpoof(window)
	local tab = window:tab({ name = "spoof" })

	local identity = tab:section({ name = "identity" })
	toggle(identity, "enabled", "spoof_enabled", "client-side only: other players never see this")
	textbox(identity, "username", "spoof_username", "drawn on your overhead tag")
	textbox(identity, "display name", "spoof_display")
	dropdown(identity, "avatar", "spoof_avatar", { "none", "headless", "korblox", "neon", "shadow" }, "local appearance preset")
	toggle(identity, "roblox plus", "spoof_plus", "adds a PLUS badge to the tag")
	toggle(identity, "verified", "spoof_verified", "adds a verified check to the tag")

	local actions = tab:section({ name = "actions", side = "right" })
	actions:button({
		name = "apply now",
		callback = function()
			local module = ctx.modules.spoof
			if module and type(module.refresh) == "function" then
				module.refresh(true)
			end
		end,
	})
	actions:button({
		name = "reset avatar",
		callback = function()
			local module = ctx.modules.spoof
			if module and type(module.reset) == "function" then
				module.reset()
			end
		end,
	})
	actions:button({
		name = "preview tag",
		callback = function()
			local module = ctx.modules.spoof
			if module and type(module.preview) == "function" then
				module.preview()
			end
		end,
	})
end

local function buildConfig(window)
	local config = window:tab({ name = "config" })

	local api = config:section({ name = "script" })
	keybind(api, "menu bind", "menu_key", Enum.KeyCode.RightShift, "toggle", "any key; right-click the bind for always / toggle / hold")
	api:button({
		name = "unload roselith",
		callback = function()
			local root = type(getgenv) == "function" and getgenv().Roselith or nil
			if root and type(root.unload) == "function" then
				root.unload()
			else
				Window.Unload()
			end
		end,
	})

	if packHolder then
		local store = config:section({ name = "configs", side = "right" })
		packHolder.config_holder = store:dropdown({ name = "saved", items = {}, flag = "config_name_list" })
		store:textbox({ flag = "config_name_text_box" })
		store:button({
			name = "save",
			callback = function()
				local pack = Window.pack()
				local name = Settings.text("config_name_text_box", "")
				if pack and name ~= "" and type(writefile) == "function" then
					local ok = pcall(function()
						writefile(pack.directory .. "/configs/" .. name .. ".cfg", pack:get_config())
					end)
					if ok then
						pack:config_list_update()
						Window.notify("saved " .. name)
					end
				end
			end,
		})
		store:button({
			name = "load",
			callback = function()
				local pack = Window.pack()
				local name = Settings.text("config_name_list", "")
				if pack and name ~= "" and type(readfile) == "function" then
					local ok, body = pcall(readfile, pack.directory .. "/configs/" .. name .. ".cfg")
					if ok and type(body) == "string" then
						pcall(function()
							pack:load_config(body)
						end)
						Window.notify("loaded " .. name)
					end
				end
			end,
		})
		store:button({
			name = "delete",
			callback = function()
				local pack = Window.pack()
				local name = Settings.text("config_name_list", "")
				if pack and name ~= "" and type(delfile) == "function" then
					pcall(delfile, pack.directory .. "/configs/" .. name .. ".cfg")
					pack:config_list_update()
					Window.notify("deleted " .. name)
				end
			end,
		})
		pcall(function()
			packHolder:config_list_update()
		end)
	end
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

local menuOpen = true
local lastPresses = 0

function Menu.Init()
	Window = ctx.modules.window
	Settings = ctx.modules.settings
	Keybinds = ctx.modules.keybinds

	if not Window.ready() then
		return
	end

	packHolder = Window.pack()
	local window = Window.object()

	buildAim(window)
	buildVisuals(window)
	buildPlayer(window)
	buildWorld(window)
	buildCosmetics(window)
	buildSpoof(window)
	buildConfig(window)
end

function Menu.isOpen()
	return menuOpen
end

-- Edge-triggered on the physical press, not on the latched state, so one press
-- always means one open/close no matter which mode the bind is set to.
function Menu.Update()
	if not Keybinds then
		return
	end
	local count = Keybinds.presses("menu_key")
	if count ~= lastPresses then
		lastPresses = count
		menuOpen = not menuOpen
		Window.setVisible(menuOpen)
	end
end

return Menu
