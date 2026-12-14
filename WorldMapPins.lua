-- WorldMapPins: stations on the world map at every zoom level (zone, continent, Azeroth).
-- A small map data provider places each station on whatever map is open and groups
-- pins that would overlap at that map's scale, so the whole world fits on one screen.
local _, ns = ...

local WorldMapPins = {}
ns.WorldMapPins = WorldMapPins

local TEMPLATE = "ForeverCraftingStationsPinTemplate"
local PIN_SIZE = 16
local WAYPOINT_SIZE = 22 -- frames the game's own waypoint marker at the same spot
-- Pins closer than this many canvas units overlap and are grouped, on any map.
local OVERLAP = 22

local provider -- registered with WorldMapFrame on FCS_READY
local pools = { station = {}, cluster = {} }

-- Pin frames: the canvas position holder that carries one of our icon buttons.
local pinMixin = {}

function pinMixin:OnAcquired(icon, x, y, frameLevelType)
	self:UseFrameLevelType(frameLevelType or "PIN_FRAME_LEVEL_AREA_POI")
	self:SetPosition(x, y)
	self.icon = icon
	icon:SetParent(self)
	icon:ClearAllPoints()
	icon:SetPoint("CENTER", self, "CENTER")
	icon:Show()
end

function pinMixin:OnReleased()
	if self.icon then
		self.icon:Hide()
		self.icon:SetParent(UIParent)
		self.icon:ClearAllPoints()
		self.icon = nil
	end
end

-- Entering combat must not touch pass-through buttons on these plain frames.
pinMixin.SetPassThroughButtons = function() end

local function createPinPool()
	local pool
	if CreateUnsecuredRegionPoolInstance then
		pool = CreateUnsecuredRegionPoolInstance(TEMPLATE)
	else
		pool = CreateFramePool("FRAME")
	end
	pool.parent = WorldMapFrame:GetCanvas()
	pool.createFunc = function()
		local frame = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
		frame:SetSize(1, 1)
		return Mixin(frame, MapCanvasPinMixin, pinMixin)
	end
	pool.resetFunc = function(_, pin)
		pin:Hide()
		pin:ClearAllPoints()
		pin:OnReleased()
		pin.pinTemplate = nil
		pin.owningMap = nil
	end
	-- Pre-11.x names.
	pool.creationFunc = pool.createFunc
	pool.resetterFunc = pool.resetFunc
	return pool
end

-- Where a station sits on the open map (0-1 coordinates), or nil when it is not on it.
local function positionOn(HBD, entry, uiMapID)
	if entry.mapID == uiMapID then
		return entry.x, entry.y
	end
	local wx, wy, instance = HBD:GetWorldCoordinatesFromZone(entry.x, entry.y, entry.mapID)
	if not wx then
		return nil
	end
	return HBD:GetZoneCoordinatesFromWorldInstance(wx, wy, instance, uiMapID)
end

-- Grouping distance in canvas units: no overlapping pins, and on zone maps
-- nothing closer than the minimap's 500 yards either.
local function groupRadius(HBD, uiMapID, width)
	local yardsWide = HBD:GetZoneSize(uiMapID)
	if yardsWide and yardsWide > 0 then
		return math.max(OVERLAP, ns.MapPins.CLUSTER_RADIUS * width / yardsWide)
	end
	return OVERLAP
end

local function draw(map)
	local uiMapID = map:GetMapID()
	local HBD = LibStub("HereBeDragons-2.0", true)
	if not (uiMapID and HBD and ns.db) then
		return 0, 0
	end
	local width, height = map:GetCanvas():GetSize()
	if not (width and height and width > 0 and height > 0) then
		return 0, 0
	end

	local points, waypointItem, wx, wy = {}, nil, nil, nil
	for _, item in ipairs(ns.MapPins.VisibleStations()) do
		local x, y = positionOn(HBD, item.entry, uiMapID)
		if x and y then
			if ns.MapPins.IsWaypoint(item.entry) then
				waypointItem, wx, wy = item, x, y
			else
				points[#points + 1] = { x = x * width, y = y * height, instance = 0, item = item }
			end
		end
	end

	local singles, groups = 0, 0
	for _, group in ipairs(ns.Util.Cluster(points, groupRadius(HBD, uiMapID, width))) do
		if #group == 1 then
			local item = group[1].item
			singles = singles + 1
			local icon = ns.MapPins.AcquireStation(pools.station, singles, PIN_SIZE, item.entry, item.isMine)
			map:AcquirePin(TEMPLATE, icon, group[1].x / width, group[1].y / height)
		else
			local items, sx, sy = {}, 0, 0
			for i, point in ipairs(group) do
				items[i] = point.item
				sx, sy = sx + point.x, sy + point.y
			end
			groups = groups + 1
			local icon = ns.MapPins.AcquireCluster(pools.cluster, groups, PIN_SIZE, items)
			map:AcquirePin(TEMPLATE, icon, sx / #group / width, sy / #group / height)
		end
	end
	if waypointItem then
		singles = singles + 1
		local icon =
			ns.MapPins.AcquireStation(pools.station, singles, WAYPOINT_SIZE, waypointItem.entry, waypointItem.isMine)
		-- Acquired last, so it draws above the other station pins.
		map:AcquirePin(TEMPLATE, icon, wx, wy)
	end
	return singles, groups
end

local function releaseIcons()
	for _, pool in pairs(pools) do
		for _, icon in ipairs(pool) do
			icon.entry, icon.items = nil, nil
			icon:Hide()
		end
	end
end

local function newProvider()
	local p = CreateFromMixins(MapCanvasDataProviderMixin)

	function p:RemoveAllData()
		self:GetMap():RemoveAllPinsByTemplate(TEMPLATE)
		releaseIcons()
	end

	function p:RefreshAllData()
		self:RemoveAllData()
		local singles, groups = draw(self:GetMap())
		ns:Log("WorldMapPins: map %s, %d pins + %d groups", tostring(self:GetMap():GetMapID()), singles, groups)
	end

	return p
end

-- Redraw the open world map after the stations, watch list or waypoint changed.
function WorldMapPins:Refresh()
	if provider and WorldMapFrame:IsShown() then
		provider:RefreshAllData()
	end
end

-- Show/hide toggle -------------------------------------------------------------
-- A round minimap-style button in the map's top-left corner. Grey when pins are hidden.

local toggle

local function updateToggle()
	if not toggle then
		return
	end
	local shown = ns.MapPins.IsShown()
	toggle.icon:SetDesaturated(not shown)
	toggle.icon:SetAlpha(shown and 1 or 0.6)
end

local function onToggleEnter(self)
	local shown = ns.MapPins.IsShown()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Crafting stations", 1, 0.82, 0)
	GameTooltip:AddLine(shown and "Station pins are shown." or "Station pins are hidden.", 1, 1, 1)
	GameTooltip:AddLine(shown and "Click to hide them." or "Click to show them.", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function createToggle()
	local parent = WorldMapFrame.ScrollContainer or WorldMapFrame
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(31, 31)
	button:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -4)
	button:SetFrameLevel(parent:GetFrameLevel() + 20)
	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	background:SetSize(24, 24)
	background:SetPoint("CENTER")
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetTexture(ns.MapPins.TOGGLE_ICON)
	button.icon:SetSize(18, 18)
	button.icon:SetPoint("CENTER")
	button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(50, 50)
	border:SetPoint("TOPLEFT")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
	button:SetScript("OnClick", function(self)
		ns.MapPins.SetShown(not ns.MapPins.IsShown())
		onToggleEnter(self)
	end)
	button:SetScript("OnEnter", onToggleEnter)
	button:SetScript("OnLeave", function(self)
		if GameTooltip:IsOwned(self) then
			GameTooltip:Hide()
		end
	end)
	return button
end

ns:RegisterEvent("FCS_SETTINGS_CHANGED", function(key)
	if key == "mapPins" then
		updateToggle()
	end
end)

ns:RegisterEvent("FCS_READY", function()
	local supported = WorldMapFrame
		and WorldMapFrame.AddDataProvider
		and WorldMapFrame.pinPools
		and MapCanvasDataProviderMixin
		and MapCanvasPinMixin
	if not supported then
		ns:Log("WorldMapPins: world map data providers are not available")
		return
	end
	toggle = createToggle()
	updateToggle()
	WorldMapFrame.pinPools[TEMPLATE] = createPinPool()
	provider = newProvider()
	WorldMapFrame:AddDataProvider(provider)
end)
