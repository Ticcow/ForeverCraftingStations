-- Registry: the stations other players have announced, one per owner.
-- Uses no WoW API, so busted can test it outside the client.
local _, ns = ...

local Util = ns.Util

local Registry = {}
ns.Registry = Registry

local DEFAULT_CAP = 300

-- Message fields copied into an entry. A re-announce that matches on all of
-- them (and the owner's display name) changes nothing.
local FIELDS = { "id", "mapID", "x", "y", "expiresAt", "subzone" }

local Store = {}
Store.__index = Store

-- opts.now() returns server seconds. opts.blocked is a set keyed by
-- Util.NameKey, shared with saved variables, so it is read live and never
-- copied. opts.onChange() is called with no arguments after any mutation that
-- changed the stored entries.
function Registry.New(opts)
	assert(type(opts) == "table" and type(opts.now) == "function", "Registry.New needs opts.now")
	assert(opts.cap == nil or opts.cap >= 1, "Registry.New needs opts.cap >= 1")
	return setmetatable({
		now = opts.now,
		cap = opts.cap or DEFAULT_CAP,
		blocked = opts.blocked or {},
		onChange = opts.onChange or function() end,
		entries = {}, -- [ownerKey] = entry
		count = 0,
	}, Store)
end

-- Remove an entry by key without notifying. Returns true if one was removed.
function Store:drop(key)
	if not self.entries[key] then
		return false
	end
	self.entries[key] = nil
	self.count = self.count - 1
	return true
end

-- Key of the entry that expires first, or nil when empty.
function Store:earliest()
	local bestKey, bestExpires
	for key, entry in pairs(self.entries) do
		if not bestExpires or entry.expiresAt < bestExpires then
			bestKey, bestExpires = key, entry.expiresAt
		end
	end
	return bestKey
end

local function sameEntry(entry, owner, msg)
	if entry.owner ~= owner then
		return false
	end
	for _, field in ipairs(FIELDS) do
		if entry[field] ~= msg[field] then
			return false
		end
	end
	return true
end

-- Store the owner's station from a decoded "A" message, replacing any station
-- they had. Returns true if the message is stored (even when nothing changed),
-- false if the owner is empty or blocked or the station has already expired.
-- When a new owner would exceed the cap, the entry that expires first is evicted.
-- updatedAt is the server time of the last stored change.
function Store:Upsert(owner, msg)
	local key = Util.NameKey(owner)
	if key == "" or self.blocked[key] or type(msg) ~= "table" then
		return false
	end
	local now = self.now()
	if type(msg.expiresAt) ~= "number" or msg.expiresAt <= now then
		return false
	end
	owner = Util.Trim(owner)
	local existing = self.entries[key]
	if existing and sameEntry(existing, owner, msg) then
		return true
	end
	if not existing then
		while self.count >= self.cap and self.count > 0 do
			self:drop(self:earliest())
		end
		self.count = self.count + 1
	end
	local entry = { owner = owner, ownerKey = key, updatedAt = now }
	for _, field in ipairs(FIELDS) do
		entry[field] = msg[field]
	end
	self.entries[key] = entry
	self.onChange()
	return true
end

-- Remove the owner's station. Returns true if there was one.
function Store:Remove(owner)
	if not self:drop(Util.NameKey(owner)) then
		return false
	end
	self.onChange()
	return true
end

-- The owner's entry, or nil. Treat it as read-only.
function Store:Get(owner)
	return self.entries[Util.NameKey(owner)]
end

function Store:Count()
	return self.count
end

-- A new array of all entries, in no particular order. Treat entries as read-only.
function Store:All()
	local list = {}
	for _, entry in pairs(self.entries) do
		list[#list + 1] = entry
	end
	return list
end

-- Remove entries whose expiresAt is at or before now. Returns how many were removed.
function Store:Prune()
	local now = self.now()
	local removed = 0
	for key, entry in pairs(self.entries) do
		if entry.expiresAt <= now then
			-- Clearing a field during pairs() is allowed in Lua.
			self:drop(key)
			removed = removed + 1
		end
	end
	if removed > 0 then
		self.onChange()
	end
	return removed
end

-- Block an owner: their announcements are rejected and their station is removed.
-- onChange fires only if a station was removed.
function Store:Block(owner)
	local key = Util.NameKey(owner)
	if key == "" then
		return
	end
	self.blocked[key] = true
	self:Remove(owner)
end

function Store:Unblock(owner)
	self.blocked[Util.NameKey(owner)] = nil
end

function Store:IsBlocked(owner)
	return self.blocked[Util.NameKey(owner)] == true
end
