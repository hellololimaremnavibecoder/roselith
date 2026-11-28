-- Roselith :: targets
-- Single candidate collector. Aimbot, silent aim and triggerbot all score the
-- same way, so behaviour stays consistent when settings change mid-fight.

local ctx = ...

local Targets = { __name = "targets" }

local Runtime, Settings

local PART_ALIASES = {
	head = "Head",
	torso = "UpperTorso",
	chest = "UpperTorso",
	body = "UpperTorso",
	root = "HumanoidRootPart",
	closest = "Closest",
}

local RETRY_TORSO = { "UpperTorso", "Torso", "HumanoidRootPart" }

local function resolvePartName(preference)
	if type(preference) ~= "string" then
		return "Head"
	end
	return PART_ALIASES[string.lower(preference)] or preference
end

local function partFor(character, preference, fromPosition)
	local resolved = resolvePartName(preference)
	if resolved == "Closest" then
		return Runtime.aimPart(character, "Closest", fromPosition)
	end
	local direct = character:FindFirstChild(resolved)
	if direct and direct:IsA("BasePart") then
		return direct
	end
	for _, name in ipairs(RETRY_TORSO) do
		local fallback = character:FindFirstChild(name)
		if fallback and fallback:IsA("BasePart") then
			return fallback
		end
	end
	return nil
end

function Targets.Init()
	Runtime = ctx.modules.runtime
	Settings = ctx.modules.settings
end

--- Collect scored candidates.
-- options:
--   part          "head" | "torso" | "root" | "closest"
--   center        Vector2 aim origin on screen (defaults to viewport centre)
--   fov           pixel radius filter
--   teamCheck     skip teammates
--   visibleOnly   require line of sight
--   maxDistance   studs
--   sortBy        "screen" (default) | "distance"
function Targets.collect(options)
	options = options or {}
	local player = Runtime.localPlayer()
	local camera = Runtime.camera()
	if not player or not camera then
		return {}
	end

	local center = options.center or Runtime.screenCenter()
	local fov = options.fov
	local maxDistance = options.maxDistance or math.huge
	local localCharacter = player.Character
	local cameraPosition = camera.CFrame.Position
	local results = {}

	for _, other in ipairs(Runtime.Players:GetPlayers()) do
		if other ~= player then
			local include = true
			if options.teamCheck and Runtime.sameTeam(other, player) then
				include = false
			end
			if include then
				local character, humanoid, root = Runtime.alive(other)
				if character and root then
					local part = partFor(character, options.part, cameraPosition) or root
					local distance = (part.Position - cameraPosition).Magnitude
					if distance <= maxDistance then
						local screen, onScreen = Runtime.worldToScreen(part.Position)
						local offset = math.huge
						if screen then
							offset = Runtime.pixelDelta(screen, center)
						end
						if (not fov or offset <= fov) and (onScreen or not fov) then
							local entry = {
								player = other,
								character = character,
								humanoid = humanoid,
								root = root,
								part = part,
								position = part.Position,
								screen = screen,
								offset = offset,
								distance = distance,
								visible = nil,
							}
							if options.visibleOnly then
								entry.visible = Runtime.visible(part, { localCharacter, character })
							else
								entry.visible = true
							end
							if entry.visible then
								results[#results + 1] = entry
							end
						end
					end
				end
			end
		end
	end

	local sortBy = options.sortBy or "screen"
	table.sort(results, function(a, b)
		if sortBy == "distance" then
			if a.distance == b.distance then
				return a.offset < b.offset
			end
			return a.distance < b.distance
		end
		if a.offset == b.offset then
			return a.distance < b.distance
		end
		return a.offset < b.offset
	end)

	return results
end

function Targets.best(options)
	local candidates = Targets.collect(options)
	return candidates[1], candidates
end

--- Closest candidate to a world-space ray, for silent aim.
-- maxAngle is in degrees off the ray direction.
function Targets.bestForRay(origin, direction, maxAngle, options)
	options = options or {}
	local player = Runtime.localPlayer()
	if not player then
		return nil
	end

	local unit = direction.Unit
	local localCharacter = player.Character
	local best, bestScore = nil, math.huge

	for _, other in ipairs(Runtime.Players:GetPlayers()) do
		if other ~= player and not (options.teamCheck and Runtime.sameTeam(other, player)) then
			local character, humanoid, root = Runtime.alive(other)
			if character and root then
				local part = partFor(character, options.part, origin) or root
				local delta = part.Position - origin
				if delta.Magnitude > 0.1 then
					local angle = Runtime.angleBetween(unit, delta)
					if angle <= maxAngle then
						local visible = true
						if options.visibleOnly then
							visible = Runtime.visible(part, { localCharacter, character })
						end
						if visible and angle < bestScore then
							bestScore = angle
							best = {
								player = other,
								character = character,
								humanoid = humanoid,
								root = root,
								part = part,
								position = part.Position,
								distance = delta.Magnitude,
								angle = angle,
								visible = visible,
							}
						end
					end
				end
			end
		end
	end

	return best
end

--- Every living player (teammates included), for ESP bookkeeping.
function Targets.players()
	local player = Runtime.localPlayer()
	local list = {}
	for _, other in ipairs(Runtime.Players:GetPlayers()) do
		if other ~= player then
			local character, humanoid, root = Runtime.alive(other)
			if character and root then
				list[#list + 1] = {
					player = other,
					character = character,
					humanoid = humanoid,
					root = root,
					friendly = Runtime.sameTeam(other, player),
				}
			end
		end
	end
	return list
end

Targets.resolvePartName = resolvePartName

return Targets
