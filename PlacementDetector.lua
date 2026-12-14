-- PlacementDetector: recognizes when the player places a tracked camp object.
-- Pure module: no WoW API is used here. Time is injected through New{ now }.
--
-- Placing a station casts a spell named like the station and consumes its item.
-- The cast event and the bag count change arrive in either order, a moment apart.
-- Crafting the item casts a same-name spell but raises the count, and trading or
-- selling lowers the count without a cast, so only a matching cast plus a count
-- drop within `window` seconds counts as a placement.
local _, ns = ...

local Data = ns.Data

local PlacementDetector = {}
ns.PlacementDetector = PlacementDetector

local Detector = {}
Detector.__index = Detector

-- opts.now: function returning the current time in seconds.
-- opts.window: max seconds between the cast and the count drop (default 2).
-- opts.onPlacement: function(id, spellID) called once per detected placement.
function PlacementDetector.New(opts)
	opts = opts or {}
	assert(type(opts.now) == "function", "PlacementDetector.New: now must be a function")
	return setmetatable({
		now = opts.now,
		window = opts.window or 2,
		onPlacement = opts.onPlacement,
		counts = {}, -- [id] = last known item count
		casts = {}, -- [id] = { spellID, at }
		drops = {}, -- [id] = at
	}, Detector)
end

-- True if something recorded at `at` is still within the window.
function Detector:Fresh(at)
	return self.now() - at <= self.window
end

-- Forget pending casts and drops older than the window.
function Detector:Expire()
	for id, cast in pairs(self.casts) do
		if not self:Fresh(cast.at) then
			self.casts[id] = nil
		end
	end
	for id, at in pairs(self.drops) do
		if not self:Fresh(at) then
			self.drops[id] = nil
		end
	end
end

function Detector:Fire(id, spellID)
	if type(spellID) == "number" then
		-- Learn the placement spell so later casts resolve even without a name.
		Data.AddSpellID(id, spellID)
	end
	self.casts[id] = nil
	self.drops[id] = nil
	if self.onPlacement then
		self.onPlacement(id, spellID)
	end
end

-- Set the baseline item counts ([id] = n, missing ids are 0) without firing.
function Detector:SetCounts(counts)
	self:Expire()
	self.counts = {}
	for id, n in pairs(counts or {}) do
		self.counts[id] = n
	end
end

-- A successful player spell cast. Casts that match no station are ignored.
function Detector:OnCast(spellID, spellName)
	self:Expire()
	local def = Data.BySpell(spellID) or Data.ByName(spellName)
	if not def then
		return
	end
	if self.drops[def.id] then
		self:Fire(def.id, spellID)
	else
		self.casts[def.id] = { spellID = spellID, at = self.now() }
	end
end

-- New item counts ([id] = n, missing ids are 0). Each decrease is a candidate placement.
function Detector:OnCounts(counts)
	self:Expire()
	counts = counts or {}
	local seen = {}
	for id in pairs(self.counts) do
		seen[id] = true
	end
	for id in pairs(counts) do
		seen[id] = true
	end
	local old = self.counts
	self.counts = {}
	for id in pairs(seen) do
		local n = counts[id] or 0
		self.counts[id] = n
		if n < (old[id] or 0) then
			local cast = self.casts[id]
			if cast then
				self:Fire(id, cast.spellID)
			else
				self.drops[id] = self.now()
			end
		end
	end
end
