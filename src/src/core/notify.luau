-- Lunyx :: notify
-- Message bus. Features never reach into the UI pack directly: they push here
-- and this module forwards to the pack's notification API once the window is up.
-- Anything raised before the window exists is queued and flushed on the next
-- push, so startup reports are never dropped.

local ctx = ...

local Notify = { __name = "notify" }

local QUEUE_MAX = 32

local queue = {}
local window = nil

local function resolveWindow()
	if window then
		return window
	end
	window = ctx.modules.window
	return window
end

local function deliver(text)
	local module = resolveWindow()
	if not module or type(module.notify) ~= "function" then
		return false
	end
	local ok = pcall(module.notify, text)
	return ok
end

local function flush()
	local remaining = {}
	for _, text in ipairs(queue) do
		if not deliver(text) then
			remaining[#remaining + 1] = text
		end
	end
	queue = remaining
end

local function enqueue(text)
	if #queue >= QUEUE_MAX then
		table.remove(queue, 1)
	end
	queue[#queue + 1] = text
end

function Notify.push(text)
	local message = tostring(text)
	if deliver(message) then
		flush()
		return true
	end
	enqueue(message)
	return false
end

function Notify.flush()
	flush()
end

function Notify.Init()
	resolveWindow()
	flush()
end

function Notify.Unload()
	queue = {}
	window = nil
end

return Notify
