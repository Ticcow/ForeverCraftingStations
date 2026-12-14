-- Board: the Station Board window, a Classic-style list of shared stations.
-- Opened with /fcs or FCS_TOGGLE_BOARD. Same-zone stations sort first.
local _, ns = ...

local Board = {}
ns.Board = Board

local FRAME_NAME = "ForeverCraftingStationsBoard"
local WIDTH, HEIGHT = 360, 416
local HEADER_HEIGHT = 60
local STATUS_HEIGHT = 16 -- invite status line below the list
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

local FILTER_MODES = { "watched", "stations", "all" }
local FILTER_LABELS = { watched = "Watched", stations = "Stations", all = "All" }
local PICKER_COLUMN_WIDTH = 170
local PICKER_BLOCK_HEIGHT = 58 -- profession label plus two checkboxes
local STATUS_SECONDS = 15
-- Invite progress from FCS_INVITE_STATE; %s is the station owner.
local STATUS_TEXT = {
	requested = "Asked %s for an invite...",
	invited = "%s is inviting you...",
	joined = "Joined %s's group. Your layer changes shortly.",
	full = "%s's group is full.",
	not_leader = "%s is not the group leader and cannot invite.",
	busy = "%s is busy. Try again in a moment.",
	gone = "%s's station is gone.",
	declined = "%s declined the invite request.",
	limit = "%s has had too many requests. Try again later.",
	timeout = "No answer from %s.",
}

Board.rows = {} -- row frames, reused while scrolling
Board.filter = {} -- Registry query filter; mapID is filled in from the player's zone
Board.entries = {} -- entries currently listed
Board.OnRowUpdate = nil -- optional hook fn(row, entry), called after each visible row is filled

local frame, scroll, emptyText, ticker
local filter = {} -- the controls' filter, handed to Board:SetFilter
local filterButtons, picker, pickerChecks, statusText, statusTimer = {}, nil, {}, nil, nil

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
	local entry = { owner = UnitName("player"), mine = true, thanks = ns.charDB.thanks }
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
		query.mapID = ns.PlayerZoneMapID()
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
	local showThanks = ns.Thanks and ns.Thanks.ENABLED and (entry.thanks or 0) > 0
	local thanks = showThanks and (" |cffffd100(thanked %dx)|r"):format(entry.thanks) or ""
	row.info:SetText(entry.owner .. thanks .. " - " .. zoneText(entry))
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

	-- Slot for the Join and waypoint buttons, filled by Board.OnRowUpdate.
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

-- Controls -------------------------------------------------------------------

-- A small red Classic button.
local function smallButton(parent, text, width, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 20)
	button:SetNormalFontObject("GameFontNormalSmall")
	button:SetHighlightFontObject("GameFontHighlightSmall")
	button:SetDisabledFontObject("GameFontDisableSmall")
	button:SetText(text)
	button:SetScript("OnClick", onClick)
	return button
end

local function showTooltip(owner, title, line)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(title)
	if line then
		GameTooltip:AddLine(line, 1, 1, 1, true)
	end
	GameTooltip:Show()
end

local function hideTooltip()
	GameTooltip:Hide()
end

-- Applies "watched", "stations" or "all", remembers it and refreshes the list.
-- The active button is disabled with its highlight locked, so the three act as a radio group.
local function setFilterMode(mode)
	if not FILTER_LABELS[mode] then
		mode = "watched"
	end
	ns.db.board.filterMode = mode
	filter.ids = mode == "watched" and ns.db.watch or nil -- the live watch table
	filter.kind = mode == "stations" and "station" or nil
	for key, button in pairs(filterButtons) do
		button:SetEnabled(key ~= mode)
		if key == mode then
			button:LockHighlight()
		else
			button:UnlockHighlight()
		end
	end
	Board:SetFilter(filter)
end

local function syncPicker()
	for id, check in pairs(pickerChecks) do
		check:SetChecked(ns.db.watch[id] == true)
	end
end

local function setAllWatched(watched)
	for _, def in ipairs(ns.Data.STATIONS) do
		ns.db.watch[def.id] = watched or nil
	end
	ns:Fire("FCS_WATCH_CHANGED")
end

-- Type picker: a dialog-box panel right of the board with one checkbox per station, in two columns.
local function createPicker()
	picker = CreateFrame("Frame", nil, frame, "BackdropTemplate")
	picker:SetPoint("TOPLEFT", frame, "TOPRIGHT", -2, 0)
	picker:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true,
		tileSize = 32,
		edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	})
	local title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOP", 0, -16)
	title:SetText("Watched stations")

	local all = smallButton(picker, "All stations", 90, function()
		setAllWatched(true)
	end)
	all:SetPoint("TOPLEFT", 18, -36)
	local none = smallButton(picker, "None", 60, function()
		setAllWatched(false)
	end)
	none:SetPoint("LEFT", all, "RIGHT", 4, 0)

	local professions = ns.Data.PROFESSIONS
	local perColumn = math.ceil(#professions / 2)
	for i, profession in ipairs(professions) do
		local x = 18 + math.floor((i - 1) / perColumn) * PICKER_COLUMN_WIDTH
		local y = -64 - ((i - 1) % perColumn) * PICKER_BLOCK_HEIGHT
		local label = picker:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		label:SetPoint("TOPLEFT", x, y)
		label:SetText(profession)
		for k, def in ipairs(ns.Data.ForProfession(profession)) do
			local check = CreateFrame("CheckButton", nil, picker, "UICheckButtonTemplate")
			check:SetSize(22, 22)
			check:SetPoint("TOPLEFT", x - 2, y - 12 - (k - 1) * 20)
			check:SetHitRectInsets(0, -(PICKER_COLUMN_WIDTH - 30), 0, 0) -- the name is clickable too
			local text = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			text:SetPoint("LEFT", check, "RIGHT", 0, 1)
			text:SetText(def.name)
			check:SetScript("OnClick", function(self)
				ns.db.watch[def.id] = self:GetChecked() or nil
				ns:Fire("FCS_WATCH_CHANGED")
			end)
			pickerChecks[def.id] = check
		end
	end
	picker:SetSize(36 + 2 * PICKER_COLUMN_WIDTH, 78 + perColumn * PICKER_BLOCK_HEIGHT)
	picker:SetScript("OnShow", syncPicker)
	syncPicker() -- OnShow does not fire for a frame created shown
end

local function togglePicker()
	if not picker then
		createPicker()
		return -- a new frame starts shown
	end
	picker:SetShown(not picker:IsShown())
end

-- Header: search box on top, filter buttons and the Types... button below it.
local function createHeader(header)
	local box = CreateFrame("EditBox", FRAME_NAME .. "Search", header, "InputBoxTemplate")
	box:SetPoint("TOPLEFT", 6, -2)
	box:SetPoint("TOPRIGHT", -2, -2)
	box:SetHeight(20)
	box:SetAutoFocus(false)
	box:SetMaxLetters(40)
	local placeholder = box:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	placeholder:SetPoint("LEFT", 0, 0)
	placeholder:SetText("Search stations, zones, players")
	local function updatePlaceholder()
		placeholder:SetShown(box:GetText() == "" and not box:HasFocus())
	end
	box:HookScript("OnEditFocusGained", updatePlaceholder)
	box:HookScript("OnEditFocusLost", updatePlaceholder)
	box:HookScript("OnTextChanged", function(self)
		updatePlaceholder()
		filter.text = self:GetText()
		Board:Refresh()
	end)

	local previous
	for _, mode in ipairs(FILTER_MODES) do
		local button = smallButton(header, FILTER_LABELS[mode], 70, function()
			setFilterMode(mode)
		end)
		if previous then
			button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
		else
			button:SetPoint("TOPLEFT", 0, -32)
		end
		filterButtons[mode] = button
		previous = button
	end
	local types = smallButton(header, "Types...", 70, togglePicker)
	types:SetPoint("TOPRIGHT", 0, -32)
end

-- Join and waypoint buttons in a row's action slot, created on first use.
local function createActions(row)
	local join = smallButton(row.actions, "Join", 60, function(self)
		if ns.Invite and self.entry then
			ns.Invite:Request(self.entry)
		end
	end)
	join:SetPoint("RIGHT", -2, 0)
	join:SetScript("OnEnter", function(self)
		local owner = self.entry and self.entry.owner or "the owner"
		if IsInGroup() then
			local line = "Click to be offered to leave your group and ask " .. owner .. " for an invite."
			showTooltip(self, "Already in a group", line)
		else
			showTooltip(self, "Join", "Ask " .. owner .. " for a group invite to reach this station's layer.")
		end
	end)
	join:SetScript("OnLeave", hideTooltip)

	local waypoint = CreateFrame("Button", nil, row.actions)
	waypoint:SetSize(20, 20)
	waypoint:SetPoint("RIGHT", join, "LEFT", -4, 0)
	waypoint:SetNormalTexture("Interface\\Minimap\\Tracking\\None")
	waypoint:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	waypoint:SetScript("OnClick", function(self)
		if self.entry then
			ns.MapPins.SetWaypoint(self.entry)
		end
	end)
	waypoint:SetScript("OnEnter", function(self)
		showTooltip(self, "Set waypoint")
	end)
	waypoint:SetScript("OnLeave", hideTooltip)
	row.join, row.waypoint = join, waypoint
end

function Board.OnRowUpdate(row, entry)
	if not row.join then
		createActions(row)
	end
	row.join.entry, row.waypoint.entry = entry, entry
	local own = entry.mine or ns.Util.SameName(entry.owner, UnitName("player"))
	row.join:SetShown(not own and ns.Invite ~= nil)
	-- In a group the button looks disabled but stays clickable: Invite offers to leave and request.
	row.join:SetNormalFontObject(IsInGroup() and "GameFontDisableSmall" or "GameFontNormalSmall")
end

-- Shows invite progress in the status line and clears it after STATUS_SECONDS.
local function setStatus(state, entry)
	local text = STATUS_TEXT[state]
	if not statusText or not text then
		return
	end
	statusText:SetText(text:format(entry and entry.owner or "the owner"))
	if statusTimer then
		statusTimer:Cancel()
	end
	statusTimer = C_Timer.NewTimer(STATUS_SECONDS, function()
		statusText:SetText("")
		statusTimer = nil
	end)
end

local function savePosition()
	local point, _, relativePoint, x, y = frame:GetPoint()
	local saved = ns.db.board -- also holds filterMode, so update it in place
	saved.point, saved.relativePoint, saved.x, saved.y = point, relativePoint, x, y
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

	-- Header area: search box, filter buttons and the type picker toggle.
	Board.header = CreateFrame("Frame", nil, frame)
	Board.header:SetPoint("TOPLEFT", 10, -28)
	Board.header:SetPoint("TOPRIGHT", -10, -28)
	Board.header:SetHeight(HEADER_HEIGHT)
	createHeader(Board.header)

	-- List area.
	scroll = CreateFrame("ScrollFrame", FRAME_NAME .. "Scroll", frame, "FauxScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", Board.header, "BOTTOMLEFT", 0, -4)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -32, 10 + STATUS_HEIGHT)

	statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	statusText:SetPoint("BOTTOMLEFT", 14, 10)
	statusText:SetPoint("BOTTOMRIGHT", -14, 10)
	statusText:SetHeight(STATUS_HEIGHT)
	statusText:SetJustifyH("LEFT")
	statusText:SetWordWrap(false)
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

	setFilterMode(ns.db.board.filterMode)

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
function Board:SetFilter(newFilter)
	self.filter = newFilter or {}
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
-- Rebuild the filter in case the watch table was replaced, and keep the picker in sync.
ns:RegisterEvent("FCS_WATCH_CHANGED", function()
	if frame then
		setFilterMode(ns.db.board.filterMode)
	end
	if picker then
		syncPicker()
	end
end)
-- Join buttons look different while in a group.
ns:RegisterEvent("GROUP_ROSTER_UPDATE", function()
	Board:Refresh()
end)
ns:RegisterEvent("FCS_INVITE_STATE", setStatus)
