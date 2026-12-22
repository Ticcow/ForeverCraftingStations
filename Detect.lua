-- Detect: wires PlacementDetector to game events and owns the player's own station.
-- WoW-facing. The station lives in ns.charDB.myStation ({ id, mapID, x, y, expiresAt, subzone })
-- and every change fires FCS_MY_STATION_CHANGED. See docs/ARCHITECTURE.md, "Runtime wiring".
local _, ns = ...

local Data = ns.Data

local Detect = {}
ns.Detect = Detect

local detector -- PlacementDetector instance, created on FCS_READY
local expiryTimer -- C_Timer handle that clears myStation when it expires
local nameCache = {} -- [itemID] = def or false, filled once an item name is known

-- Bags ---------------------------------------------------------------------

-- Station def for a bag item: by item ID first, then by the item's name.
local function defForItem(itemID, hyperlink)
	local def = Data.ByItem(itemID)
	if def then
		return def
	end
	if nameCache[itemID] ~= nil then
		return nameCache[itemID] or nil
	end
	local name = C_Item.GetItemNameByID(itemID) or (hyperlink and hyperlink:match("%[(.-)%]"))
	if not name then
		return nil -- item not cached yet; try again on the next scan
	end
	nameCache[itemID] = Data.ByName(name) or false
	return nameCache[itemID] or nil
end

-- Count station items in the backpack and bags: returns [id] = n.
local function scanBags()
	local counts = {}
	for bag = 0, NUM_BAG_SLOTS or 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local def = info and info.itemID and defForItem(info.itemID, info.hyperlink)
			if def then
				counts[def.id] = (counts[def.id] or 0) + (info.stackCount or 1)
			end
		end
	end
	return counts
end

-- Own station ----------------------------------------------------------------

local function stationName(id)
	local def = Data.Get(id)
	return def and def.name or tostring(id)
end

local function cancelExpiry()
	if expiryTimer then
		expiryTimer:Cancel()
		expiryTimer = nil
	end
end

-- Clear myStation when it runs out. No "X" is sent: everyone else expires it too.
local function scheduleExpiry(expiresAt)
	cancelExpiry()
	expiryTimer = C_Timer.NewTimer(math.max(0, expiresAt - GetServerTime()), function()
		expiryTimer = nil
		Detect:Clear(true)
	end)
end

-- Forget the player's station. Unless silent, tell the faction it is gone.
function Detect:Clear(silent)
	cancelExpiry()
	local station = ns.charDB.myStation
	if not station then
		return
	end
	ns.charDB.myStation = nil
	ns:Fire("FCS_MY_STATION_CHANGED")
	if not silent then
		ns.Comm:Broadcast({ type = "X", id = station.id })
	end
end

local function playerPosition()
	return ns.PlayerZonePosition()
end

-- The "A" message announcing a station.
local function announcement(station)
	local msg = { type = "A" }
	for key, value in pairs(station) do
		msg[key] = value
	end
	msg.thanks = ns.charDB.thanks
	return msg
end

-- First share ever: explain what sharing does and how to withdraw a station.
local function showShareNotice()
	ns.db.shareNoticeShown = true
	ns.Toast:Show({
		title = "Station shared",
		text = "Forever Crafting Stations shares the stations you place with players on your faction "
			.. "so they can find you and ask to join. Type /fcs remove to take one down.",
		buttons = { { text = "OK" } },
	})
end

-- The player placed (or reported) station `id`: record it and share it.
local function onPlacement(id)
	local def = Data.Get(id)
	if not def then
		return
	end
	if IsInInstance() then
		ns:Log("detect: %s placed in an instance, ignored", id)
		return
	end
	local x, y, mapID = playerPosition()
	if not (x and y and mapID) then
		ns:Print("Couldn't read your position; station not shared.")
		return
	end
	local station = {
		id = id,
		mapID = mapID,
		x = x,
		y = y,
		expiresAt = GetServerTime() + def.ttl,
		subzone = GetSubZoneText() or "",
	}
	ns.charDB.myStation = station
	scheduleExpiry(station.expiresAt)
	ns:Fire("FCS_MY_STATION_CHANGED")
	ns.Comm:Broadcast(announcement(station))
	ns:Print(("Shared your %s with your faction (about %d min)."):format(def.name, math.floor(def.ttl / 60)))
	if not ns.db.shareNoticeShown then
		showShareNotice()
	end
end

-- Events ---------------------------------------------------------------------

ns:RegisterEvent("FCS_READY", function()
	detector = ns.PlacementDetector.New({ now = GetTime, window = 2, onPlacement = onPlacement })
	detector:SetCounts(scanBags())

	-- Learn placement spells from the station items where the client knows them.
	if C_Item.GetItemSpell then
		for _, def in ipairs(Data.STATIONS) do
			if def.itemID then
				local ok, _, spellID = pcall(C_Item.GetItemSpell, def.itemID)
				if ok and type(spellID) == "number" then
					Data.AddSpellID(def.id, spellID)
				end
			end
		end
	end

	-- Restore a station placed before a /reload or relog, if it is still standing.
	local station = ns.charDB.myStation
	if station and (station.expiresAt or 0) > GetServerTime() then
		scheduleExpiry(station.expiresAt)
	elseif station then
		ns.charDB.myStation = nil
		ns:Fire("FCS_MY_STATION_CHANGED")
	end
end)

ns:RegisterEvent("BAG_UPDATE_DELAYED", function()
	if detector then
		detector:OnCounts(scanBags())
	end
end)

ns:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
	if unit ~= "player" or not detector then
		return
	end
	if issecretvalue and issecretvalue(spellID) then
		return
	end
	detector:OnCast(spellID, C_Spell.GetSpellName(spellID))
end)

-- Slash commands ---------------------------------------------------------------

-- Station def by exact name, id, or a case-insensitive unique name prefix.
local function findStation(text)
	local def = Data.ByName(text) or Data.Get(text:lower())
	if def or text == "" then
		return def
	end
	local prefix, match = text:lower(), nil
	for _, candidate in ipairs(Data.STATIONS) do
		if candidate.name:lower():sub(1, #prefix) == prefix then
			if match then
				return nil -- ambiguous
			end
			match = candidate
		end
	end
	return match
end

ns:RegisterSlash("report", "<station> - share a station you placed that wasn't detected", function(arg)
	local def = findStation(strtrim(arg or ""))
	if not def then
		ns:Print("Unknown or ambiguous station. Example: /fcs report tanning rack")
		return
	end
	onPlacement(def.id)
end)

ns:RegisterSlash("remove", "take down your current station so others no longer see it", function()
	local station = ns.charDB.myStation
	if not station then
		ns:Print("You have no station placed.")
		return
	end
	Detect:Clear(false)
	ns:Print(("Removed your %s."):format(stationName(station.id)))
end)
