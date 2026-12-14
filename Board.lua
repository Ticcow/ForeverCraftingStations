-- Board: the Station Board window, a Classic-style list of shared stations.
-- Opened with /fcs or FCS_TOGGLE_BOARD. Same-zone stations sort first.
local _, ns = ...

local Board = {}
ns.Board = Board

local FRAME_NAME = "ForeverCraftingStationsBoard"
local WIDTH, HEIGHT = 360, 400
local HEADER_HEIGHT = 60
local ROW_HEIGHT = 36
local NUM_ROWS = 8
local ACTION_WIDTH = 90 -- right-side slot on each row, reserved for Join/Waypoint buttons
local EMPTY_TEXT = "No stations shared nearby yet. When someone on your faction places a crafting station, "
	.. "it appears here."

-- Classic trade icons, used when a station has no known item icon.
local PROFESSION_ICONS = {
	["Alchemy"] = "Interface\\Icons\\Trade_Alchemy",
	["Blacksmithing"] = "Interface\\Icons\\Trade_BlackSmithing",
	["Enchanting"] = "Interface\\Icons\\Trade_Engraving",
	["Engineering"] = "Interface\\Icons\\Trade_Engineering",
	["Leatherworking"] = "Interface\\Icons\\Trade_LeatherWorking",
	["Tailoring"] = "Interface\\Icons\\Trade_Tailoring",
	["Mining"] = "Interface\\Icons\\Trade_Mining",
	["Herbalism"] = "Interface\\Icons\\Trade_Herbalism",
	["Skinning"] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
	["Cooking"] = "Interface\\Icons\\INV_Misc_Food_15",
	["First Aid"] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
	["Fishing"] = "Interface\\Icons\\Trade_Fishing",
}
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

Board.rows = {} -- row frames, reused while scrolling
Board.filter = {} -- Registry query filter; mapID is filled in from the player's zone
Board.entries = {} -- entries currently listed
Board.OnRowUpdate = nil -- optional hook fn(row, entry), called after each visible row is filled

local frame, scroll, emptyText, ticker

local function stationIcon(def)
	if not def then
		return DEFAULT_ICON
	end
	local icon = def.itemID and C_Item.GetItemIconByID(def.itemID)
	return icon or PROFESSION_ICONS[def.profession] or DEFAULT_ICON
end

local function zoneText(entry)
	local info = entry.mapID and C_Map.GetMapInfo(entry.mapID)
	local zone = info and info.name or "Unknown zone"
	if entry.subzone and entry.subzone ~= "" and entry.subzone ~= zone then
		return zone .. ", " .. entry.subzone
	end
	return zone
end

-- Writes the time left into a row's time text. Returns false once the entry has expired.
local function setTimeLeft(row, entry)
	local left = entry.expiresAt - GetServerTime()
	row.time:SetText(left < 60 and "<1m" or (math.floor(left / 60) .. "m"))
	if left < 120 then
		row.time:SetTextColor(0.5, 0.5, 0.5)
	else
		row.time:SetTextColor(1, 1, 1)
	end
	return left > 0
end

-- The player's own live station as a list entry, or nil.
local function myEntry(now)
	local mine = ns.charDB and ns.charDB.myStation
	if not mine or not mine.expiresAt or mine.expiresAt <= now then
		return nil
	end
	local entry = { owner = UnitName("player"), mine = true }
	for key, value in pairs(mine) do
		entry[key] = value
	end
	return entry
end

-- Rebuilds Board.entries: own station first, then the registry query.
local function collect()
	local now = GetServerTime()
	local list = {}
	local own = myEntry(now)
	if own then
		list[1] = own
	end
	if ns.stations then
		local query = {}
		for key, value in pairs(Board.filter) do
			query[key] = value
		end
		query.mapID = C_Map.GetBestMapForUnit("player")
		for _, entry in ipairs(ns.stations:Query(query)) do
			-- Skip our own echo and anything that expired since the last prune.
			if entry.expiresAt > now and not (own and ns.Util.SameName(entry.owner, own.owner)) then
				list[#list + 1] = entry
			end
		end
	end
	Board.entries = list
end

local function fillRow(row, entry)
	local def = ns.Data.Get(entry.id)
	row.entry = entry
	row.icon:SetTexture(stationIcon(def))
	local name = def and def.name or entry.id
	row.name:SetText(entry.mine and (name .. " (yours)") or name)
	row.info:SetText(entry.owner .. " - " .. zoneText(entry))
	setTimeLeft(row, entry)
	row:Show()
	if Board.OnRowUpdate then
		Board.OnRowUpdate(row, entry)
	end
end

-- Lays the current entries onto the row pool at the scroll offset.
local function layout()
	local entries = Board.entries
	FauxScrollFrame_Update(scroll, #entries, NUM_ROWS, ROW_HEIGHT)
	local offset = FauxScrollFrame_GetOffset(scroll)
	for i, row in ipairs(Board.rows) do
		local entry = entries[offset + i]
		if entry then
			fillRow(row, entry)
		else
			row.entry = nil
			row:Hide()
		end
	end
	emptyText:SetShown(#entries == 0)
end

-- Ticker: updates the time-left texts and rebuilds the list once something expires.
local function tick()
	for _, row in ipairs(Board.rows) do
		if row.entry and not setTimeLeft(row, row.entry) then
			Board:Refresh()
			return
		end
	end
end

local function createRow(index)
	local row = CreateFrame("Button", nil, scroll:GetParent())
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
	row:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(28, 28)
	row.icon:SetPoint("LEFT", 4, 0)

	-- Empty slot the controls PR fills with Join/Waypoint buttons.
	row.actions = CreateFrame("Frame", nil, row)
	row.actions:SetSize(ACTION_WIDTH, ROW_HEIGHT)
	row.actions:SetPoint("RIGHT", 0, 0)

	row.time = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.time:SetPoint("RIGHT", row.actions, "LEFT", -4, 0)
	row.time:SetJustifyH("RIGHT")

	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 0)
	row.name:SetPoint("RIGHT", row.time, "LEFT", -4, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)

	row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.info:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, 0)
	row.info:SetPoint("RIGHT", row.time, "LEFT", -4, 0)
	row.info:SetJustifyH("LEFT")
	row.info:SetWordWrap(false)
	return row
end

local function savePosition()
	local point, _, relativePoint, x, y = frame:GetPoint()
	ns.db.board = { point = point, relativePoint = relativePoint, x = x, y = y }
end

local function create()
	frame = CreateFrame("Frame", FRAME_NAME, UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetFrameStrata("DIALOG")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	local pos = ns.db.board
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relativePoint, pos.x, pos.y)
	else
		frame:SetPoint("CENTER")
	end
	frame:Hide()
	table.insert(UISpecialFrames, FRAME_NAME) -- Escape closes the board

	local title = frame.TitleText or frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetText("Crafting Stations")
	if not frame.TitleText then
		title:SetPoint("TOP", 0, -5)
	end

	-- Drag handle over the title bar, left of the close button.
	local drag = CreateFrame("Frame", nil, frame)
	drag:SetPoint("TOPLEFT", 0, 0)
	drag:SetPoint("TOPRIGHT", -28, 0)
	drag:SetHeight(24)
	drag:EnableMouse(true)
	drag:RegisterForDrag("LeftButton")
	drag:SetScript("OnDragStart", function()
		frame:StartMoving()
	end)
	drag:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		savePosition()
	end)

	-- Header area: reserved for the search box, filter dropdown and type picker.
	Board.header = CreateFrame("Frame", nil, frame)
	Board.header:SetPoint("TOPLEFT", 10, -28)
	Board.header:SetPoint("TOPRIGHT", -10, -28)
	Board.header:SetHeight(HEADER_HEIGHT)

	-- List area.
	scroll = CreateFrame("ScrollFrame", FRAME_NAME .. "Scroll", frame, "FauxScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", Board.header, "BOTTOMLEFT", 0, -4)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -32, 10)
	scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, layout)
	end)
	for i = 1, NUM_ROWS do
		Board.rows[i] = createRow(i)
	end

	emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
	emptyText:SetWidth(WIDTH - 80)
	emptyText:SetText(EMPTY_TEXT)

	-- The ticker runs only while the board is visible.
	frame:SetScript("OnShow", function()
		Board:Refresh()
		ticker = C_Timer.NewTicker(1, tick)
	end)
	frame:SetScript("OnHide", function()
		if ticker then
			ticker:Cancel()
			ticker = nil
		end
	end)
end

-- Re-queries the registry and redraws the rows. Does nothing while hidden.
function Board:Refresh()
	if not frame or not frame:IsShown() then
		return
	end
	collect()
	layout()
end

-- Stores a Registry query filter ({ text, ids, kind }) and refreshes. mapID is always the player's zone.
function Board:SetFilter(filter)
	self.filter = filter or {}
	self:Refresh()
end

function Board:Toggle()
	if not frame then
		create()
	end
	frame:SetShown(not frame:IsShown())
end

ns:RegisterEvent("FCS_TOGGLE_BOARD", function()
	Board:Toggle()
end)
ns:RegisterEvent("FCS_STATIONS_CHANGED", function()
	Board:Refresh()
end)
ns:RegisterEvent("FCS_MY_STATION_CHANGED", function()
	Board:Refresh()
end)
