-- MapPins: world map and minimap pins for shared stations, via HereBeDragons-Pins.
local _, ns = ...

local MapPins = {}
ns.MapPins = MapPins

local PIN_SIZE = 16
local FALLBACK_ICON = "Interface\\Icons\\Trade_Engineering"
-- HBD_PINS_WORLDMAP_SHOW_PARENT is defined by HereBeDragons-Pins; 1 is its value.
local SHOW_PARENT = HBD_PINS_WORLDMAP_SHOW_PARENT or 1

-- Classic trade icons, used when a station has no known item ID.
local PROFESSION_ICONS = {
	["Alchemy"] = "Interface\\Icons\\Trade_Alchemy",
	["Blacksmithing"] = "Interface\\Icons\\Trade_BlackSmithing",
	["Enchanting"] = "Interface\\Icons\\Trade_Engraving",
	["Engineering"] = "Interface\\Icons\\Trade_Engineering",
	["Leatherworking"] = "Interface\\Icons\\INV_Misc_ArmorKit_17",
	["Tailoring"] = "Interface\\Icons\\Trade_Tailoring",
	["Mining"] = "Interface\\Icons\\Trade_Mining",
	["Herbalism"] = "Interface\\Icons\\Spell_Nature_NatureTouchGrow",
	["Skinning"] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
	["Cooking"] = "Interface\\Icons\\INV_Misc_Food_15",
	["First Aid"] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
	["Fishing"] = "Interface\\Icons\\Trade_Fishing",
}

local pins -- HereBeDragons-Pins-2.0, resolved on FCS_READY
-- World map and minimap pins must be distinct frames, so each has its own pool.
-- A pool only grows to the largest number of pins shown at once.
local pools = { world = {}, minimap = {} }

local function iconFor(def)
	if def and def.itemID and C_Item and C_Item.GetItemIconByID then
		local icon = C_Item.GetItemIconByID(def.itemID)
		if icon then
			return icon
		end
	end
	return (def and PROFESSION_ICONS[def.profession]) or FALLBACK_ICON
end

local function timeLeftText(expiresAt)
	local left = (expiresAt or 0) - GetServerTime()
	if left < 60 then
		return "Under 1 min left"
	end
	return ("About %d min left"):format(math.ceil(left / 60))
end

local function onEnter(self)
	local entry = self.entry
	if not entry then
		return
	end
	local def = ns.Data and ns.Data.Get(entry.id)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(def and def.name or tostring(entry.id), 1, 0.82, 0)
	GameTooltip:AddLine("Owner: " .. tostring(entry.owner), 1, 1, 1)
	if def then
		GameTooltip:AddLine(("%s - Tier %d"):format(def.profession, def.tier), 1, 1, 1)
	end
	if entry.subzone and entry.subzone ~= "" then
		GameTooltip:AddLine(entry.subzone, 1, 1, 1)
	end
	GameTooltip:AddLine(timeLeftText(entry.expiresAt), 1, 1, 1)
	if not self.isMine then
		GameTooltip:AddLine("Click: request invite", 0.6, 0.6, 0.6)
	end
	GameTooltip:AddLine("Shift-click: set waypoint", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function onLeave(self)
	if GameTooltip:IsOwned(self) then
		GameTooltip:Hide()
	end
end

local function onClick(self)
	local entry = self.entry
	if not entry then
		return
	end
	if IsShiftKeyDown() then
		MapPins.SetWaypoint(entry)
	elseif not self.isMine and ns.Invite and ns.Invite.Request then
		ns.Invite:Request(entry)
	end
end

-- A small Classic-style icon: thin gold frame with the cropped icon inset by 1 pixel.
local function createPin()
	local pin = CreateFrame("Button", nil, UIParent)
	pin:SetSize(PIN_SIZE, PIN_SIZE)
	pin:Hide()
	local border = pin:CreateTexture(nil, "BACKGROUND")
	border:SetAllPoints()
	border:SetColorTexture(0.85, 0.7, 0.25, 0.9)
	pin.icon = pin:CreateTexture(nil, "ARTWORK")
	pin.icon:SetPoint("TOPLEFT", 1, -1)
	pin.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local highlight = pin:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(pin.icon)
	highlight:SetColorTexture(1, 1, 1, 0.25)
	pin:RegisterForClicks("LeftButtonUp")
	pin:SetScript("OnEnter", onEnter)
	pin:SetScript("OnLeave", onLeave)
	pin:SetScript("OnClick", onClick)
	return pin
end

-- The pool's index-th pin, created on first use, bound to an entry.
local function acquire(pool, index, entry, isMine)
	local pin = pool[index]
	if not pin then
		pin = createPin()
		pool[index] = pin
	end
	pin.entry = entry
	pin.isMine = isMine
	pin.icon:SetTexture(iconFor(ns.Data and ns.Data.Get(entry.id)))
	return pin
end

-- The player's own live station as a registry-shaped entry, or nil.
local function myEntry(now)
	local mine = ns.charDB and ns.charDB.myStation
	if type(mine) ~= "table" or type(mine.expiresAt) ~= "number" or mine.expiresAt <= now then
		return nil
	end
	return {
		owner = UnitName("player"),
		id = mine.id,
		mapID = mine.mapID,
		x = mine.x,
		y = mine.y,
		expiresAt = mine.expiresAt,
		subzone = mine.subzone,
	}
end

local function isPlaceable(entry)
	return type(entry.mapID) == "number" and type(entry.x) == "number" and type(entry.y) == "number"
end

-- Remove every pin and add one per visible entry.
function MapPins:Refresh()
	if not pins or not ns.db then
		return
	end
	pins:RemoveAllWorldMapIcons(MapPins)
	pins:RemoveAllMinimapIcons(MapPins)
	for _, pool in pairs(pools) do
		for _, pin in ipairs(pool) do
			pin.entry = nil
			pin:Hide()
		end
	end

	local settings, watch = ns.db.settings, ns.db.watch
	local shown = {}
	local mine = myEntry(GetServerTime())
	if mine then
		shown[1] = { entry = mine, isMine = true }
	end
	if ns.stations and ns.stations.Query then
		for _, entry in ipairs(ns.stations:Query({})) do
			local isSelf = mine and ns.Util and ns.Util.SameName(entry.owner, mine.owner)
			if not isSelf and (settings.showAllOnMap or watch[entry.id]) then
				shown[#shown + 1] = { entry = entry, isMine = false }
			end
		end
	end

	local count = 0
	for _, item in ipairs(shown) do
		local entry = item.entry
		if isPlaceable(entry) then
			count = count + 1
			local worldPin = acquire(pools.world, count, entry, item.isMine)
			pins:AddWorldMapIconMap(MapPins, worldPin, entry.mapID, entry.x, entry.y, SHOW_PARENT)
			if settings.minimapPins then
				local miniPin = acquire(pools.minimap, count, entry, item.isMine)
				pins:AddMinimapIconMap(MapPins, miniPin, entry.mapID, entry.x, entry.y, true, true)
			end
		end
	end
	ns:Log("MapPins: %d pins", count)
end

-- Set and super-track a user waypoint at a registry entry. Falls back to printing
-- /way-style coordinates when the waypoint API is missing or refuses the map.
function MapPins.SetWaypoint(entry)
	if type(entry) ~= "table" or not isPlaceable(entry) then
		return
	end
	local def = ns.Data and ns.Data.Get(entry.id)
	local label = def and def.name or tostring(entry.id)
	local mapID, x, y = entry.mapID, entry.x, entry.y
	local canSet = C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates
	if canSet and C_Map.CanSetUserWaypointOnMap then
		canSet = C_Map.CanSetUserWaypointOnMap(mapID)
	end
	if canSet then
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		end
		ns:Print(("Waypoint set to %s (%s) at %.1f, %.1f."):format(label, tostring(entry.owner), x * 100, y * 100))
	else
		ns:Print(("%s (%s): /way #%d %.1f %.1f"):format(label, tostring(entry.owner), mapID, x * 100, y * 100))
	end
end

local function refresh()
	MapPins:Refresh()
end

ns:RegisterEvent("FCS_READY", function()
	pins = LibStub and LibStub("HereBeDragons-Pins-2.0", true)
	if not pins then
		ns:Log("MapPins: HereBeDragons-Pins-2.0 not found")
		return
	end
	refresh()
end)
ns:RegisterEvent("FCS_STATIONS_CHANGED", refresh)
ns:RegisterEvent("FCS_WATCH_CHANGED", refresh)
ns:RegisterEvent("FCS_MY_STATION_CHANGED", refresh)
