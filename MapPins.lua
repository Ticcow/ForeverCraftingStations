-- MapPins: world map and minimap pins for shared stations, via HereBeDragons-Pins.
local _, ns = ...

local MapPins = {}
ns.MapPins = MapPins

local MINIMAP_PIN_SIZE = 20 -- about the size of the player arrow
-- Pins whose stations lie within this many yards of each other share one pin.
local CLUSTER_RADIUS = 10
MapPins.TOGGLE_ICON = "Interface\\Icons\\Trade_BlackSmithing" -- the addon's anvil, also on the minimap button
local FALLBACK_ICON = "Interface\\Icons\\Trade_Engineering"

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
local pools = { minimap = {}, minimapCluster = {} }
-- The station the player last set a waypoint to. Always shown, on both maps, by itself.
local waypoint

local function iconFor(def)
	if def and def.itemID and C_Item and C_Item.GetItemIconByID then
		local icon = C_Item.GetItemIconByID(def.itemID)
		if icon then
			return icon
		end
	end
	return (def and PROFESSION_ICONS[def.profession]) or FALLBACK_ICON
end

local function minutesLeft(expiresAt)
	return math.max(0, math.ceil(((expiresAt or 0) - GetServerTime()) / 60))
end

local function timeLeftText(expiresAt)
	if (expiresAt or 0) - GetServerTime() < 60 then
		return "Under 1 min left"
	end
	return ("About %d min left"):format(minutesLeft(expiresAt))
end

local function stationName(entry)
	local def = ns.Data and ns.Data.Get(entry.id)
	return def and def.name or tostring(entry.id)
end

-- "|T...|t Tanning Rack", for tooltips and menus.
local function iconLabel(entry)
	return ("|T%s:14:14:0:0:64:64:5:59:5:59|t %s"):format(
		tostring(iconFor(ns.Data and ns.Data.Get(entry.id))),
		stationName(entry)
	)
end

local function onEnter(self)
	local entry = self.entry
	if not entry then
		return
	end
	local def = ns.Data and ns.Data.Get(entry.id)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(stationName(entry), 1, 0.82, 0)
	GameTooltip:AddLine("Owner: " .. tostring(entry.owner), 1, 1, 1)
	local thanks = ns.Thanks and ns.Thanks.Label(entry.thanks)
	if thanks then
		GameTooltip:AddLine(thanks, 1, 0.82, 0)
	end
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
local function createPin(size)
	local pin = CreateFrame("Button", nil, UIParent)
	pin:SetSize(size, size)
	pin:Hide()
	pin.border = pin:CreateTexture(nil, "BACKGROUND")
	pin.border:SetAllPoints()
	pin.icon = pin:CreateTexture(nil, "ARTWORK")
	pin.icon:SetPoint("TOPLEFT", 1, -1)
	pin.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local highlight = pin:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(pin.icon)
	highlight:SetColorTexture(1, 1, 1, 0.25)
	pin:RegisterForClicks("LeftButtonUp")
	pin:SetScript("OnLeave", onLeave)
	return pin
end

local function createStationPin(size)
	local pin = createPin(size)
	pin:SetScript("OnEnter", onEnter)
	pin:SetScript("OnClick", onClick)
	return pin
end

-- Gold frame for stations the player cares about (watched, own, waypoint), silver otherwise.
local function setBorder(pin, gold)
	if gold then
		pin.border:SetColorTexture(0.85, 0.7, 0.25, 0.9)
	else
		pin.border:SetColorTexture(0.55, 0.55, 0.55, 0.9)
	end
	-- The second card behind a group pin, a shade darker.
	if pin.card then
		if gold then
			pin.card:SetColorTexture(0.55, 0.42, 0.12, 0.9)
		else
			pin.card:SetColorTexture(0.33, 0.33, 0.33, 0.9)
		end
	end
end

local function isHighlighted(entry, isMine)
	return isMine
		or ns.db.watch[entry.id] == true
		or (waypoint ~= nil and entry.id == waypoint.id and ns.Util.SameName(entry.owner, waypoint.owner))
end

-- The pool's index-th station pin, created on first use, bound to an entry.
local function acquire(pool, index, size, entry, isMine)
	local pin = pool[index]
	if not pin then
		pin = createStationPin(size)
		pool[index] = pin
	end
	pin:SetSize(size, size)
	pin.entry = entry
	pin.isMine = isMine
	pin.icon:SetTexture(iconFor(ns.Data and ns.Data.Get(entry.id)))
	setBorder(pin, isHighlighted(entry, isMine))
	return pin
end

-- Cluster pins --------------------------------------------------------------

local function onClusterEnter(self)
	local items = self.items
	if not items then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(("%d stations nearby"):format(#items), 1, 0.82, 0)
	for _, item in ipairs(items) do
		local entry = item.entry
		GameTooltip:AddDoubleLine(
			iconLabel(entry),
			("%s, %d min"):format(tostring(entry.owner), minutesLeft(entry.expiresAt)),
			1,
			1,
			1,
			0.8,
			0.8,
			0.8
		)
	end
	GameTooltip:AddLine("Click: choose a station", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- A menu with one submenu per station: request an invite or set a waypoint.
local function onClusterClick(self)
	local items = self.items
	if not items then
		return
	end
	onLeave(self)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		ns:Fire("FCS_TOGGLE_BOARD")
		return
	end
	MenuUtil.CreateContextMenu(self, function(_, root)
		root:CreateTitle(("%d stations nearby"):format(#items))
		for _, item in ipairs(items) do
			local entry = item.entry
			local label = ("%s - %s (%d min)"):format(
				iconLabel(entry),
				tostring(entry.owner),
				minutesLeft(entry.expiresAt)
			)
			local station = root:CreateButton(label)
			if not item.isMine then
				station:CreateButton("Request invite", function()
					if ns.Invite and ns.Invite.Request then
						ns.Invite:Request(entry)
					end
				end)
			end
			station:CreateButton("Set waypoint", function()
				MapPins.SetWaypoint(entry)
			end)
		end
	end)
end

-- The index-th cluster pin: the first station's icon on a stacked card, with a count.
local function acquireCluster(pool, index, size, items)
	local pin = pool[index]
	if not pin then
		pin = createPin(size)
		pin.card = pin:CreateTexture(nil, "BACKGROUND", nil, -1)
		pin.card:SetPoint("TOPLEFT", 3, 3)
		pin.card:SetPoint("BOTTOMRIGHT", 3, 3)
		pin.count = pin:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		pin.count:SetPoint("BOTTOMRIGHT", 3, -2)
		pin:SetScript("OnEnter", onClusterEnter)
		pin:SetScript("OnClick", onClusterClick)
		pool[index] = pin
	end
	pin.items = items
	pin.icon:SetTexture(iconFor(ns.Data and ns.Data.Get(items[1].entry.id)))
	local gold = false
	for _, item in ipairs(items) do
		gold = gold or isHighlighted(item.entry, item.isMine)
	end
	setBorder(pin, gold)
	pin.count:SetText(#items)
	return pin
end

-- Refresh -------------------------------------------------------------------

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
		thanks = ns.charDB.thanks,
		subzone = mine.subzone,
	}
end

local function isPlaceable(entry)
	return type(entry.mapID) == "number" and type(entry.x) == "number" and type(entry.y) == "number"
end

local function isWaypoint(entry)
	return waypoint ~= nil and entry.id == waypoint.id and ns.Util.SameName(entry.owner, waypoint.owner)
end

-- Stations to draw, in order: mine, then watched, then the rest.
local function visibleStations()
	local settings, watch = ns.db.settings, ns.db.watch
	local pinsOn = settings.mapPins ~= false
	local mine = myEntry(GetServerTime())
	local first, rest = {}, {}
	if mine and isPlaceable(mine) and (pinsOn or isWaypoint(mine)) then
		first[1] = { entry = mine, isMine = true }
	end
	if ns.stations and ns.stations.Query then
		for _, entry in ipairs(ns.stations:Query({})) do
			local isSelf = mine and ns.Util.SameName(entry.owner, mine.owner)
			if not isSelf and isPlaceable(entry) then
				if pinsOn and watch[entry.id] then
					first[#first + 1] = { entry = entry }
				elseif (pinsOn and settings.showAllOnMap) or isWaypoint(entry) then
					rest[#rest + 1] = { entry = entry }
				end
			end
		end
	end
	for _, item in ipairs(rest) do
		first[#first + 1] = item
	end
	return first
end

-- World positions for grouping. A station without world coordinates is never grouped.
local function toPoints(items)
	local HBD = LibStub("HereBeDragons-2.0", true)
	local points = {}
	for i, item in ipairs(items) do
		local entry = item.entry
		local wx, wy, instance
		if HBD then
			wx, wy, instance = HBD:GetWorldCoordinatesFromZone(entry.x, entry.y, entry.mapID)
		end
		points[i] = { x = wx or 0, y = wy or 0, instance = wx and instance or entry, item = item }
	end
	return points
end

-- Split items into the waypoint station, lone stations and groups of nearby stations.
-- Each group is { items, instance, x, y } with x, y the group's world-coordinate centre.
local function layout(items)
	local waypointItem, rest = nil, {}
	for _, item in ipairs(items) do
		if isWaypoint(item.entry) then
			waypointItem = item
		else
			rest[#rest + 1] = item
		end
	end
	local singles, groups = {}, {}
	for _, group in ipairs(ns.Util.Cluster(toPoints(rest), CLUSTER_RADIUS)) do
		if #group == 1 then
			singles[#singles + 1] = group[1].item
		else
			local members, sx, sy = {}, 0, 0
			for i, point in ipairs(group) do
				members[i] = point.item
				sx, sy = sx + point.x, sy + point.y
			end
			groups[#groups + 1] = { items = members, instance = group[1].instance, x = sx / #group, y = sy / #group }
		end
	end
	return waypointItem, singles, groups
end

-- Keep minimap pins above the minimap's own blips, and the waypoint above the rest.
local function raise(pin, levels)
	pin:SetFrameLevel(pin:GetParent():GetFrameLevel() + levels)
end

local function drawMinimap(items)
	local waypointItem, singles, groups = layout(items)
	for i, item in ipairs(singles) do
		local pin = acquire(pools.minimap, i, MINIMAP_PIN_SIZE, item.entry, item.isMine)
		pins:AddMinimapIconMap(MapPins, pin, item.entry.mapID, item.entry.x, item.entry.y, true, true)
		raise(pin, 5)
	end
	for i, group in ipairs(groups) do
		local pin = acquireCluster(pools.minimapCluster, i, MINIMAP_PIN_SIZE, group.items)
		pins:AddMinimapIconWorld(MapPins, pin, group.instance, group.x, group.y, true)
		raise(pin, 5)
	end
	if waypointItem then
		local entry = waypointItem.entry
		local pin = acquire(pools.minimap, #singles + 1, MINIMAP_PIN_SIZE, entry, waypointItem.isMine)
		pins:AddMinimapIconMap(MapPins, pin, entry.mapID, entry.x, entry.y, true, true)
		raise(pin, 10)
	end
	return #singles + (waypointItem and 1 or 0), #groups
end

-- Remove every pin and add the visible ones again.
function MapPins:Refresh()
	if not pins or not ns.db then
		return
	end
	pins:RemoveAllMinimapIcons(MapPins)
	for _, pool in pairs(pools) do
		for _, pin in ipairs(pool) do
			pin.entry, pin.items = nil, nil
			pin:Hide()
		end
	end

	local shown = visibleStations()
	-- A waypoint to a station that is gone is forgotten.
	local hasWaypoint = false
	for _, item in ipairs(shown) do
		hasWaypoint = hasWaypoint or isWaypoint(item.entry)
	end
	if not hasWaypoint then
		waypoint = nil
	end

	local onMinimap = {}
	for _, item in ipairs(shown) do
		if ns.db.settings.minimapPins or isWaypoint(item.entry) then
			onMinimap[#onMinimap + 1] = item
		end
	end
	local miniPins, miniGroups = drawMinimap(onMinimap)
	ns:Log("MapPins: %d stations, minimap %d + %d groups", #shown, miniPins, miniGroups)
	if ns.WorldMapPins then
		ns.WorldMapPins:Refresh()
	end
end

-- Set and super-track a user waypoint at a registry entry, and pin the station on both
-- maps. Falls back to printing /way-style coordinates when the waypoint API
-- is missing or refuses the map.
function MapPins.SetWaypoint(entry)
	if type(entry) ~= "table" or not isPlaceable(entry) then
		return
	end
	local label = stationName(entry)
	local mapID, x, y = entry.mapID, entry.x, entry.y
	waypoint = { owner = entry.owner, id = entry.id, mapID = mapID, x = x, y = y }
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
	MapPins:Refresh()
end

-- Remove the game waypoint and arrow if they still point at this station.
function MapPins.ClearWaypoint(entry)
	if not (entry and isWaypoint(entry)) then
		return
	end
	waypoint = nil
	if C_Map and C_Map.ClearUserWaypoint and C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
		C_Map.ClearUserWaypoint()
	end
	MapPins:Refresh()
end

-- Clearing or moving the game's waypoint also drops the station's minimap pin.
local function onUserWaypointUpdated()
	if not waypoint or not (C_Map and C_Map.HasUserWaypoint) then
		return
	end
	local point = C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint()
	local pos = point and point.position
	local same = pos
		and point.uiMapID == waypoint.mapID
		and math.abs(pos.x - waypoint.x) < 0.001
		and math.abs(pos.y - waypoint.y) < 0.001
	if not same then
		waypoint = nil
		MapPins:Refresh()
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
ns:RegisterEvent("USER_WAYPOINT_UPDATED", onUserWaypointUpdated)

-- Show or hide all station pins (the waypoint station always shows).
function MapPins.SetShown(shown)
	ns.Settings:Set("mapPins", shown and true or false)
end

function MapPins.IsShown()
	return ns.db.settings.mapPins ~= false
end

-- Shared with WorldMapPins.
MapPins.AcquireStation = acquire
MapPins.AcquireCluster = acquireCluster
MapPins.VisibleStations = visibleStations
MapPins.IsWaypoint = isWaypoint
