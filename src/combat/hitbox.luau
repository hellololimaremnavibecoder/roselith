-- Roselith :: hitbox
-- Enlarges enemy hit volumes locally. Client-side only: the parts never
-- replicate, so the server still sees normal sizes while our own raycasts and
-- the game's client hit detection see the expanded hull.

local ctx = ...

local Hitbox = { __name = "hitbox" }

local Runtime, Settings, Targets, Notify

local originals = {}   -- [part] = Vector3
local SCALED_PARTS = { "Head", "UpperTorso", "LowerTorso", "Torso", "HumanoidRootPart" }

local function restorePart(part)
	local size = originals[part]
	if size then
		pcall(function()
			part.Size = size
		end)
		originals[part] = nil
	end
end

local function restoreAll()
	for part in pairs(originals) do
		restorePart(part)
	end
end

local function scaleCharacter(character, scale)
	for _, name in ipairs(SCALED_PARTS) do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local baseline = originals[part]
			if not baseline then
				baseline = part.Size
				originals[part] = baseline
			end
			local target = baseline * scale
			if part.Size ~= target then
				pcall(function()
					part.Size = target
				end)
			end
		end
	end
end

function Hitbox.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
	Targets = ctx.modules.targets
	Notify = ctx.modules.notify
end

function Hitbox.Update()
	if not Targets then
		return
	end
	if not Settings.bool("hitbox_enabled") then
		if next(originals) then
			restoreAll()
		end
		return
	end

	local scale = Settings.number("hitbox_scale", 2)
	if scale < 1 then
		scale = 1
	end

	local active = {}
	for _, entry in ipairs(Targets.players()) do
		if not entry.friendly or Settings.bool("esp_team") then
			active[entry.character] = true
			scaleCharacter(entry.character, scale)
		end
	end

	for part in pairs(originals) do
		local character = part.Parent
		if not part.Parent or not active[character] then
			restorePart(part)
		end
	end
end

function Hitbox.Unload()
	restoreAll()
end

return Hitbox
