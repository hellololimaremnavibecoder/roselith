-- Roselith :: skins
-- Rivals client-side weapon skin swapper.
--
-- The menu cannot know which skins a player owns: that list lives in the game's
-- own memory. This module walks the ViewModels tree, lists every skin model the
-- client has loaded, and swaps the model contents of the weapon you are holding
-- with the skin you pick. Everything is undone on unload or on "restore".
--
-- It needs an executor with memory_read / memory_write. Without them the module
-- stays dormant and the menu says so instead of erroring every frame.

local ctx = ...

local Skins = { __name = "skins" }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

-- Offsets from the current Rivals/Luau build. They are only read through pcall;
-- a wrong address fails the check instead of taking the client down.
local O = {
	children = 0x70,
	parent = 0x60,
	name = 0x68,
	primary = 0x240,
	scale = 0x12c,
}

local Settings, Window

local hasMemory = false
local running = true
local catalog = {}          -- [skinName] = { folder, addr }
local weapons = {}          -- weapon names, sorted
local applied = {}          -- [weapon] = record
local extraApplied = {}     -- [fromName] = record for charms / finishers
local gui = nil
local selectedWeapon = nil
local mode = "skins"
local lastScan = 0

local function memoryApi(name)
	local fn = nil
	local ok, value = pcall(function()
		return rawget(getfenv(), name)
	end)
	if ok then
		fn = value
	end
	if type(fn) ~= "function" and type(getgenv) == "function" then
		local env = getgenv()
		fn = env and env[name]
	end
	return fn
end

local readPtr = memoryApi("memory_read")
local writePtr = memoryApi("memory_write")

local function rp(address)
	if not readPtr then
		return 0
	end
	local ok, value = pcall(readPtr, "uintptr", address)
	if ok and type(value) == "number" then
		return value
	end
	return 0
end

local function wp(address, value)
	if not writePtr then
		return false
	end
	local ok = pcall(writePtr, "uintptr", address, value)
	return ok
end

local function rb(address)
	if not readPtr then
		return 0
	end
	local ok, value = pcall(readPtr, "byte", address)
	if ok and type(value) == "number" then
		return value
	end
	return 0
end

local function validPointer(pointer)
	return type(pointer) == "number"
		and pointer > 0x10000
		and pointer < 0x7FFFFFFFFFFF
end

local function readString(pointer, length)
	local bytes = {}
	for index = 0, length - 1 do
		bytes[index + 1] = string.char(rb(pointer + index))
	end
	return table.concat(bytes)
end

local function nameOf(instance)
	if not validPointer(instance) then
		return ""
	end
	local pointer = rp(instance + O.name)
	if not validPointer(pointer) then
		return ""
	end
	local size = rp(pointer + 0x10)
	local capacity = rp(pointer + 0x18)
	if size == 0 or size > 96 or capacity < size then
		return ""
	end
	local data = pointer
	if capacity > 15 then
		data = rp(pointer)
		if not validPointer(data) then
			return ""
		end
	end
	return readString(data, size)
end

local function readVector(parent)
	if not validPointer(parent) then
		return nil
	end
	local start = rp(parent + O.children)
	if not validPointer(start) then
		return nil
	end
	local first, lastPointer, capacity = rp(start), rp(start + 8), rp(start + 16)
	if not validPointer(first) or lastPointer < first or capacity < lastPointer or (lastPointer - first) % 16 ~= 0 then
		return nil
	end
	local count = (lastPointer - first) / 16
	if count > 4096 then
		return nil
	end
	return { start = start, first = first, last = lastPointer, count = count }
end

local function children(instance)
	local vector = readVector(instance)
	if not vector then
		return {}
	end
	local result = {}
	for index = 0, vector.count - 1 do
		local child = rp(vector.first + index * 16)
		if validPointer(child) then
			result[#result + 1] = { addr = child, name = nameOf(child) }
		end
	end
	return result
end

local function findChild(instance, childName)
	for _, child in ipairs(children(instance)) do
		if child.name == childName then
			return child.addr
		end
	end
	return 0
end

local function swapChildren(a, b, full)
	if not validPointer(a) or not validPointer(b) or a == b then
		return false
	end

	local startA = rp(a + O.children)
	local startB = rp(b + O.children)
	if not validPointer(startA) or not validPointer(startB) then
		return false
	end

	local kidsA = children(a)
	local kidsB = children(b)
	if #kidsA == 0 or #kidsB == 0 then
		return false
	end

	local a0, a1 = rp(startA), rp(startA + 8)
	local b0, b1 = rp(startB), rp(startB + 8)
	if not wp(a + O.children, b0) or not wp(a + O.children + 8, b1) then
		return false
	end
	if not wp(b + O.children, a0) or not wp(b + O.children + 8, a1) then
		wp(a + O.children, a0)
		wp(a + O.children + 8, a1)
		return false
	end

	for _, kid in ipairs(kidsB) do
		wp(kid.addr + O.parent, a)
	end
	for _, kid in ipairs(kidsA) do
		wp(kid.addr + O.parent, b)
	end

	if full ~= false then
		local primaryA = rp(a + O.primary)
		local primaryB = rp(b + O.primary)
		local primaryA2 = rp(a + O.primary + 8)
		local primaryB2 = rp(b + O.primary + 8)
		if validPointer(primaryA) and validPointer(primaryB) then
			wp(a + O.primary, primaryB)
			wp(b + O.primary, primaryA)
			wp(a + O.primary + 8, primaryB2)
			wp(b + O.primary + 8, primaryA2)
		end

		-- The scale lives on the model and is what makes the viewmodel match the
		-- world model. Swap it with the contents, otherwise the skin can look tiny
		-- or giant in first person.
		local scaleA = 0
		local scaleB = 0
		local okA, valueA = pcall(readPtr, "float", a + O.scale)
		local okB, valueB = pcall(readPtr, "float", b + O.scale)
		if okA and type(valueA) == "number" then
			scaleA = valueA
		end
		if okB and type(valueB) == "number" then
			scaleB = valueB
		end
		if writePtr and scaleA > 0 and scaleB > 0 and scaleA ~= scaleB then
			pcall(writePtr, "float", a + O.scale, scaleB)
			pcall(writePtr, "float", b + O.scale, scaleA)
		end
	end
	return true
end

--------------------------------------------------------------------------------
-- world
--------------------------------------------------------------------------------

local function root()
	local player = Players.LocalPlayer
	if not player then
		return nil
	end
	local playerAddress = player.Address or 0
	if not validPointer(playerAddress) then
		return nil
	end

	local scripts = findChild(playerAddress, "PlayerScripts")
	local assets = scripts ~= 0 and findChild(scripts, "Assets") or 0
	local viewmodels = assets ~= 0 and findChild(assets, "ViewModels") or 0
	local weaponModels = viewmodels ~= 0 and findChild(viewmodels, "Weapons") or 0

	if weaponModels == 0 then
		local starter = game:GetService("StarterPlayer")
		local starterScripts = starter and starter.Address or 0
		scripts = starterScripts ~= 0 and findChild(starterScripts, "StarterPlayerScripts") or 0
		assets = scripts ~= 0 and findChild(scripts, "Assets") or 0
		viewmodels = assets ~= 0 and findChild(assets, "ViewModels") or 0
		weaponModels = viewmodels ~= 0 and findChild(viewmodels, "Weapons") or 0
	end

	if weaponModels == 0 then
		return nil
	end
	return {
		scripts = scripts,
		assets = assets,
		viewmodels = viewmodels,
		weapons = weaponModels,
	}
end

local function scan()
	catalog = {}
	weapons = {}

	local world = root()
	if not world then
		return false
	end

	for _, weapon in ipairs(children(world.weapons)) do
		if weapon.name ~= "" and weapon.name ~= "Unobtainable" then
			weapons[#weapons + 1] = weapon.name
		end
	end
	table.sort(weapons)

	for _, folder in ipairs(children(world.viewmodels)) do
		if folder.name ~= "Weapons" and folder.name ~= "WIP" and folder.name ~= "Unobtainable" then
			for _, skin in ipairs(children(folder.addr)) do
				if skin.name ~= "" and not catalog[skin.name] then
					catalog[skin.name] = {
						folder = folder.name,
						addr = skin.addr,
					}
				end
			end
		end
	end
	return true
end

local function weaponForFolder(folder)
	for _, weapon in ipairs(weapons) do
		if weapon == folder then
			return weapon
		end
	end
	for _, weapon in ipairs(weapons) do
		if string.sub(folder, 1, #weapon) == weapon then
			return weapon
		end
	end
	return nil
end

local function skinsFor(weapon)
	local result = {}
	if not weapon then
		return result
	end
	for skinName, info in pairs(catalog) do
		if weaponForFolder(info.folder) == weapon or info.folder == weapon then
			result[#result + 1] = skinName
		end
	end
	table.sort(result)
	return result
end

local function extraFolder(which)
	local world = root()
	if not world then
		return 0
	end
	if which == "charms" then
		local assets = world.assets
		return assets ~= 0 and findChild(assets, "Charms") or 0
	end
	local replicatedAddress = ReplicatedStorage.Address or 0
	local modules = validPointer(replicatedAddress) and findChild(replicatedAddress, "Modules") or 0
	return modules ~= 0 and findChild(modules, "Finishers") or 0
end

local function extraNames(which)
	local folder = extraFolder(which)
	local names = {}
	if folder == 0 then
		return names
	end
	for _, child in ipairs(children(folder)) do
		if child.name ~= "" then
			names[#names + 1] = child.name
		end
	end
	table.sort(names)
	return names
end

local function swapNames(a, b)
	local nameA, nameB = rp(a + O.name), rp(b + O.name)
	if not validPointer(nameA) or not validPointer(nameB) then
		return false
	end
	return wp(a + O.name, nameB) and wp(b + O.name, nameA)
end

local function applyExtra(which, from, to)
	local folder = extraFolder(which)
	if folder == 0 then
		return false, which .. " are not loaded"
	end
	local a, b = findChild(folder, from), findChild(folder, to)
	if a == 0 or b == 0 then
		return false, "that item is not loaded"
	end

	local previous = extraApplied[from]
	if previous then
		if previous.names then
			swapNames(previous.a, previous.b)
		else
			swapChildren(previous.a, previous.b, false)
		end
		extraApplied[from] = nil
	end

	local ok
	if which == "finishers" then
		ok = swapNames(a, b)
		if ok then
			extraApplied[from] = { a = a, b = b, toName = to, names = true }
		end
	else
		ok = swapChildren(a, b, false)
		if ok then
			extraApplied[from] = { a = a, b = b, toName = to }
		end
	end
	if not ok then
		return false, "the client refused the swap"
	end
	return true
end

local function restoreExtra(which, from)
	local record = extraApplied[from]
	if not record then
		return
	end
	if record.names then
		swapNames(record.a, record.b)
	else
		swapChildren(record.a, record.b, false)
	end
	extraApplied[from] = nil
end

local function restoreExtras(which)
	for from in pairs(extraApplied) do
		restoreExtra(which, from)
	end
end

--------------------------------------------------------------------------------
-- apply / restore
--------------------------------------------------------------------------------

local function apply(weapon, skinName)
	local info = catalog[skinName]
	if not info then
		return false, "that skin is not loaded"
	end

	local world = root()
	if not world then
		return false, "join a match first"
	end

	local base = findChild(world.weapons, weapon)
	if base == 0 then
		return false, weapon .. " is not loaded"
	end

	local folder = findChild(world.viewmodels, info.folder)
	local pick = folder ~= 0 and findChild(folder, skinName) or 0
	if pick == 0 then
		return false, skinName .. " is not loaded"
	end

	if applied[weapon] then
		Skins.restore(weapon)
	end

	if not swapChildren(base, pick) then
		return false, "the client refused the swap"
	end

	applied[weapon] = { weapon = weapon, skin = skinName, a = base, b = pick }
	return true
end

function Skins.show(which)
	local nextMode = which or "skins"
	if nextMode ~= mode then
		selectedWeapon = nil
	end
	mode = nextMode
	if gui then
		gui.Enabled = true
		Skins.refresh()
		return
	end
	if not hasMemory then
		if Window and type(Window.notify) == "function" then
			Window.notify("skin changer needs memory_read / memory_write")
		end
		return
	end

	scan()
	local ok, err = pcall(Skins.build)
	if not ok then
		if Window and type(Window.notify) == "function" then
			Window.notify("skin picker failed: " .. tostring(err))
		end
	end
end

function Skins.restore(weapon)
	local record = applied[weapon]
	if not record then
		return
	end
	swapChildren(record.a, record.b)
	applied[weapon] = nil
end

function Skins.restoreAll()
	for weapon in pairs(applied) do
		Skins.restore(weapon)
	end
	restoreExtras("charms")
	restoreExtras("finishers")
end

function Skins.status()
	if not hasMemory then
		return "skin changer needs memory_read / memory_write"
	end
	if not next(catalog) then
		local ok = scan()
		if not ok then
			return "join a match to load the skin catalog"
		end
	end
	return string.format("%d weapons, %d skins loaded", #weapons, (function()
		local count = 0
		for _ in pairs(catalog) do
			count = count + 1
		end
		return count
	end)())
end

--------------------------------------------------------------------------------
-- picker
--------------------------------------------------------------------------------

local ACCENT = Color3.fromRGB(226, 110, 148)
local BG = Color3.fromRGB(16, 9, 13)

local function new(className, properties)
	local instance = Instance.new(className)
	for key, value in pairs(properties or {}) do
		instance[key] = value
	end
	return instance
end

local function row(parent, text, callback)
	local button = new("TextButton", {
		Name = text,
		Size = UDim2.new(1, -8, 0, 22),
		BackgroundColor3 = Color3.fromRGB(27, 16, 22),
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		Text = text,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(232, 220, 226),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = parent,
	})
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = button
	button.MouseButton1Click:Connect(function()
		pcall(callback)
	end)
	button.MouseEnter:Connect(function()
		button.BackgroundColor3 = Color3.fromRGB(42, 23, 33)
	end)
	button.MouseLeave:Connect(function()
		button.BackgroundColor3 = Color3.fromRGB(27, 16, 22)
	end)
	return button
end

local function clear(frame)
	for _, child in ipairs(frame:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
end

local weaponList, skinList, statusLabel

function Skins.refresh()
	if not gui or not gui.Enabled then
		return
	end
	if not weaponList or not skinList then
		return
	end
	clear(weaponList)
	clear(skinList)

	if mode == "skins" and not next(catalog) then
		scan()
	end

	if mode ~= "skins" then
		local names = extraNames(mode)
		for _, itemName in ipairs(names) do
			local picked = itemName
			row(weaponList, itemName, function()
				selectedWeapon = picked
				Skins.refresh()
			end)
		end

		if selectedWeapon then
			local chosenFrom = selectedWeapon
			for _, itemName in ipairs(names) do
				local chosenTo = itemName
				local marker = extraApplied[chosenFrom] and extraApplied[chosenFrom].toName == chosenTo and "  ✓" or ""
				row(skinList, itemName .. marker, function()
					local ok, why = applyExtra(mode, chosenFrom, chosenTo)
					if ok then
						statusLabel.Text = chosenFrom .. " now shows as " .. chosenTo
					else
						statusLabel.Text = tostring(why)
					end
					Skins.refresh()
				end)
			end
		end
		if #names == 0 then
			statusLabel.Text = mode .. " are not loaded yet"
		end
		return
	end

	for _, weapon in ipairs(weapons) do
		local picked = weapon
		row(weaponList, weapon, function()
			selectedWeapon = picked
			Skins.refresh()
		end)
	end

	if selectedWeapon then
		local chosenWeapon = selectedWeapon
		local skins = skinsFor(chosenWeapon)
		for _, skinName in ipairs(skins) do
			local chosenSkin = skinName
			local marker = applied[chosenWeapon] and applied[chosenWeapon].skin == chosenSkin and "  ✓" or ""
			row(skinList, chosenSkin .. marker, function()
				local ok, why = apply(chosenWeapon, chosenSkin)
				if ok then
					statusLabel.Text = chosenSkin .. " -> " .. chosenWeapon
				else
					statusLabel.Text = tostring(why)
				end
				Skins.refresh()
			end)
		end
		if #skins == 0 then
			statusLabel.Text = "no loaded skins for " .. selectedWeapon
		end
	end
end

function Skins.build()
	if gui then
		gui.Enabled = true
		Skins.refresh()
		return
	end

	local screen = new("ScreenGui", {
		Name = "RoselithSkins",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 9999,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	local parented = pcall(function()
		screen.Parent = game:GetService("CoreGui")
	end)
	if not parented or not screen.Parent then
		local playerGui = Players.LocalPlayer and Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if playerGui then
			screen.Parent = playerGui
		else
			screen:Destroy()
			return
		end
	end

	local frame = new("Frame", {
		Size = UDim2.fromOffset(560, 400),
		Position = UDim2.new(0.5, -280, 0.5, -200),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Parent = screen,
	})
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame
	local stroke = new("UIStroke", {
		Color = ACCENT,
		Thickness = 1,
		Transparency = 0.35,
		Parent = frame,
	})

	new("TextLabel", {
		Size = UDim2.new(1, -60, 0, 34),
		Position = UDim2.fromOffset(14, 6),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Color3.fromRGB(255, 235, 242),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "roselith  ·  skin changer",
		Parent = frame,
	})

	local close = new("TextButton", {
		Size = UDim2.fromOffset(28, 24),
		Position = UDim2.new(1, -38, 0, 9),
		BackgroundColor3 = Color3.fromRGB(45, 22, 33),
		BorderSizePixel = 0,
		Text = "×",
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Color3.fromRGB(255, 210, 225),
		Parent = frame,
	})
	close.MouseButton1Click:Connect(function()
		gui.Enabled = false
		pcall(function()
			UserInputService.MouseIconEnabled = true
		end)
	end)

	local left = new("ScrollingFrame", {
		Size = UDim2.new(0.42, -18, 1, -96),
		Position = UDim2.fromOffset(10, 44),
		BackgroundColor3 = Color3.fromRGB(10, 6, 8),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = frame,
	})
	local leftLayout = Instance.new("UIListLayout")
	leftLayout.Padding = UDim.new(0, 2)
	leftLayout.Parent = left

	local right = new("ScrollingFrame", {
		Size = UDim2.new(0.58, -18, 1, -96),
		Position = UDim2.new(0.42, 8, 0, 44),
		BackgroundColor3 = Color3.fromRGB(10, 6, 8),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = frame,
	})
	local rightLayout = Instance.new("UIListLayout")
	rightLayout.Padding = UDim.new(0, 2)
	rightLayout.Parent = right

	local restore = new("TextButton", {
		Size = UDim2.fromOffset(110, 24),
		Position = UDim2.new(0, 10, 1, -32),
		BackgroundColor3 = Color3.fromRGB(45, 22, 33),
		BorderSizePixel = 0,
		Text = "restore all",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(255, 210, 225),
		Parent = frame,
	})
	restore.MouseButton1Click:Connect(function()
		Skins.restoreAll()
		Skins.refresh()
	end)

	local rescan = new("TextButton", {
		Size = UDim2.fromOffset(90, 24),
		Position = UDim2.new(0, 128, 1, -32),
		BackgroundColor3 = Color3.fromRGB(32, 18, 25),
		BorderSizePixel = 0,
		Text = "rescan",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(220, 200, 210),
		Parent = frame,
	})
	rescan.MouseButton1Click:Connect(function()
		scan()
		Skins.refresh()
	end)

	statusLabel = new("TextLabel", {
		Size = UDim2.new(1, -240, 0, 24),
		Position = UDim2.new(0, 224, 1, -32),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = ACCENT,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
		Parent = frame,
	})

	weaponList = left
	skinList = right
	gui = screen
	Skins.refresh()
end

--------------------------------------------------------------------------------
-- lifecycle
--------------------------------------------------------------------------------

function Skins.Init()
	Settings = ctx.modules.settings
	Window = ctx.modules.window

	hasMemory = type(readPtr) == "function" and type(writePtr) == "function"
	if not hasMemory then
		return
	end

	task.spawn(function()
		while running do
			if gui and gui.Enabled then
				pcall(function()
					UserInputService.MouseBehavior = Enum.MouseBehavior.Default
					UserInputService.MouseIconEnabled = true
				end)
			end
			task.wait(0.1)
		end
	end)
end

function Skins.Update()
	if not Settings then
		return
	end
	if not Settings.bool("skin_enabled") then
		if next(applied) or next(extraApplied) then
			Skins.restoreAll()
		end
		if gui then
			gui.Enabled = false
		end
		return
	end
	-- The picker is only shown on demand; this is just a cheap catalog retry.
	if gui and gui.Enabled and not next(catalog) and hasMemory then
		local now = os.clock()
		if now - lastScan >= 2 then
			lastScan = now
			scan()
			Skins.refresh()
		end
	end
end

function Skins.Unload()
	running = false
	Skins.restoreAll()
	if gui then
		pcall(function()
			gui:Destroy()
		end)
		gui = nil
	end
	pcall(function()
		UserInputService.MouseIconEnabled = true
	end)
end

return Skins
