-- Roselith :: hook
-- One namecall gate for the whole script. Handlers register by method name and
-- may return a replacement argument table; anything else falls through to the
-- original. Calls made by our own code pass through untouched (checkcaller), so
-- internal raycasts never fight the silent aim.

local ctx = ...

local Hook = { __name = "hook" }

Hook.methods = {}
Hook.available = false
Hook.installed = false

local originalNamecall = nil
local gameMeta = nil
local hookedVia = nil

local function firstFunction(...)
	for _, candidate in ipairs({ ... }) do
		if type(candidate) == "function" then
			return candidate
		end
	end
	return nil
end

local unpackArgs = table.unpack or unpack

local function resolveMetatable()
	local rawmeta = firstFunction(getrawmetatable)
	if not rawmeta then
		return nil, "executor has no getrawmetatable"
	end
	local ok, mt = pcall(rawmeta, game)
	if not ok or type(mt) ~= "table" then
		return nil, "could not read the game metatable"
	end
	if type(mt.__namecall) ~= "function" then
		return nil, "no __namecall on the game metatable"
	end
	return mt, nil
end

function Hook.register(method, handler)
	Hook.methods[method] = handler
end

function Hook.unregister(method)
	Hook.methods[method] = nil
end

function Hook.install()
	if Hook.installed then
		return true
	end

	local mt, reason = resolveMetatable()
	if not mt then
		return false, reason
	end

	local checkcallerFn = firstFunction(checkcaller)
	if not checkcallerFn then
		return false, "executor has no checkcaller"
	end

	local methodNameFn = firstFunction(getnamecallmethod)
	if not methodNameFn then
		return false, "executor has no getnamecallmethod"
	end

	local newcclosureFn = firstFunction(newcclosure) or function(fn)
		return fn
	end

	gameMeta = mt
	originalNamecall = mt.__namecall

	local function dispatch(self, ...)
		if checkcallerFn() then
			return originalNamecall(self, ...)
		end

		local method = methodNameFn()
		local handler = method and Hook.methods[method]
		if handler then
			local ok, replacement = pcall(handler, self, ...)
			if ok and type(replacement) == "table" then
				local count = replacement.n or #replacement
				return originalNamecall(self, unpackArgs(replacement, 1, count))
			end
		end

		return originalNamecall(self, ...)
	end

	-- hookmetamethod is the executor-supported path and is far less likely to
	-- take the client down than editing the metatable by hand.
	local hookMeta = firstFunction(hookmetamethod)
	if hookMeta then
		local ok, previous = pcall(hookMeta, game, "__namecall", newcclosureFn(dispatch))
		if ok and type(previous) == "function" then
			originalNamecall = previous
			hookedVia = "hookmetamethod"
			Hook.installed = true
			Hook.available = true
			return true
		end
	end

	local setReadonly = firstFunction(setreadonly, setreadonly_)
	if not setReadonly then
		return false, "executor cannot toggle metatable readonly"
	end

	local unlocked = pcall(setReadonly, mt, false)
	if not unlocked then
		return false, "metatable stayed readonly"
	end

	mt.__namecall = newcclosureFn(dispatch)

	pcall(setReadonly, mt, true)

	hookedVia = "setreadonly"
	Hook.installed = true
	Hook.available = true
	return true
end

function Hook.uninstall()
	if not Hook.installed then
		return
	end

	if hookedVia == "hookmetamethod" and originalNamecall then
		local hookMeta = firstFunction(hookmetamethod)
		if hookMeta then
			pcall(hookMeta, game, "__namecall", originalNamecall)
		end
	elseif gameMeta and originalNamecall then
		local setReadonly = firstFunction(setreadonly, setreadonly_)
		if setReadonly then
			pcall(setReadonly, gameMeta, false)
		end
		gameMeta.__namecall = originalNamecall
		if setReadonly then
			pcall(setReadonly, gameMeta, true)
		end
	end

	Hook.installed = false
	Hook.available = false
	hookedVia = nil
	originalNamecall = nil
	gameMeta = nil
end

function Hook.Unload()
	Hook.uninstall()
end

return Hook
