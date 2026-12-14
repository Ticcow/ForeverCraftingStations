-- Toast: a tooltip-style notification with a small queue, plus alerts for
-- watched stations placed in the player's zone and the default watch list.
local _, ns = ...

local Toast = {}
ns.Toast = Toast

local WIDTH = 280
local PAD = 10
local ICON_SIZE = 32
local BUTTON_WIDTH, BUTTON_HEIGHT = 100, 22
local DEFAULT_TIMEOUT = 20
local MAX_QUEUED = 3
local ALERT_THROTTLE = 20 -- seconds between two station alerts
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_Gear_01"

local queue = {} -- pending toast specs, oldest first
local current -- spec on screen, or nil
local timer -- C_Timer handle of the auto-dismiss
local frame -- built on first use

local function color(global, r, g, b)
	if global then
		return global.r, global.g, global.b
	end
	return r, g, b
end

local function buildFrame()
	local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	f:SetWidth(WIDTH)
	f:SetPoint("TOP", UIParent, "TOP", 0, -140)
	f:SetFrameStrata("DIALOG")
	f:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		tile = true,
		tileSize = 16,
		edgeSize = 16,
		insets = { left = 4, right = 4, top = 4, bottom = 4 },
	})
	local r, g, b = color(TOOLTIP_DEFAULT_BACKGROUND_COLOR, 0.09, 0.09, 0.19)
	f:SetBackdropColor(r, g, b, 0.95)
	f:SetBackdropBorderColor(color(TOOLTIP_DEFAULT_COLOR, 1, 1, 1))
	f:Hide()

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(ICON_SIZE, ICON_SIZE)
	f.icon:SetPoint("TOPLEFT", PAD, -PAD)

	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetSize(24, 24)
	f.close:SetPoint("TOPRIGHT", -2, -2)
	f.close:SetScript("OnClick", function()
		Toast:Dismiss()
	end)

	local textWidth = WIDTH - PAD - ICON_SIZE - 8 - 26
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 8, 0)
	f.title:SetWidth(textWidth)
	f.title:SetJustifyH("LEFT")

	f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.text:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4)
	f.text:SetWidth(textWidth)
	f.text:SetJustifyH("LEFT")
	f.text:SetWordWrap(true)

	f.buttons = {}
	for i = 1, 2 do
		local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		button:SetSize(BUTTON_WIDTH, BUTTON_HEIGHT)
		button:SetScript("OnClick", function(self)
			local onClick = self.onClick
			if onClick then
				xpcall(onClick, geterrorhandler())
			end
			Toast:Dismiss(true)
		end)
		f.buttons[i] = button
	end
	return f
end

-- Lay out and show one toast spec.
local function display(spec)
	frame = frame or buildFrame()
	frame.icon:SetTexture(spec.icon or DEFAULT_ICON)
	frame.title:SetText(spec.title or "")
	frame.text:SetText(spec.text or "")

	local buttons = spec.buttons or {}
	local count = math.min(#buttons, 2)
	for i, button in ipairs(frame.buttons) do
		local def = i <= count and buttons[i]
		button:ClearAllPoints()
		button.onClick = def and def.onClick
		button:SetShown(def and true or false)
		if def then
			button:SetText(def.text or "")
		end
	end
	if count == 1 then
		frame.buttons[1]:SetPoint("BOTTOM", frame, "BOTTOM", 0, PAD)
	elseif count == 2 then
		frame.buttons[1]:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -4, PAD)
		frame.buttons[2]:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, PAD)
	end

	local body = frame.title:GetStringHeight() + 4 + frame.text:GetStringHeight()
	local height = PAD + math.max(ICON_SIZE, body) + PAD
	if count > 0 then
		height = height + BUTTON_HEIGHT + 6
	end
	frame:SetHeight(height)
	frame:Show()

	if spec.sound then
		PlaySound(spec.sound)
	end
	timer = C_Timer.NewTimer(spec.timeout or DEFAULT_TIMEOUT, function()
		timer = nil
		Toast:Dismiss()
	end)
end

local function showNext()
	current = table.remove(queue, 1)
	if current then
		display(current)
	end
end

-- Queue a toast. Only one is visible; at most MAX_QUEUED wait, dropping the oldest.
function Toast:Show(spec)
	table.insert(queue, spec)
	if #queue > MAX_QUEUED then
		table.remove(queue, 1)
	end
	if not current then
		showNext()
	end
end

-- Hide the visible toast and show the next queued one.
-- Hide the current toast and show the next. answered is true when one of its
-- buttons was clicked; otherwise (timeout, close button) spec.onUnanswered runs.
function Toast:Dismiss(answered)
	local spec = current
	if spec and not answered and spec.onUnanswered then
		xpcall(spec.onUnanswered, geterrorhandler())
	end
	if timer then
		timer:Cancel()
		timer = nil
	end
	if frame then
		frame:Hide()
	end
	current = nil
	showNext()
end

-- Watched-station alerts ---------------------------------------------------

local seen = {} -- [ownerKey:id:expiresAt] = true for every entry already considered
local lastAlert -- GetTime() of the last alert shown

local function entryKey(entry)
	return tostring(entry.ownerKey) .. ":" .. tostring(entry.id) .. ":" .. tostring(entry.expiresAt)
end

local function placeName(entry)
	if entry.subzone and entry.subzone ~= "" then
		return entry.subzone
	end
	local info = entry.mapID and C_Map.GetMapInfo(entry.mapID)
	return info and info.name or "your zone"
end

local function shouldAlert(entry)
	local settings = ns.db.settings
	return settings.alerts
		and ns.db.watch[entry.id]
		and entry.mapID == C_Map.GetBestMapForUnit("player")
		and not ns.Util.SameName(entry.owner, UnitName("player"))
end

local function alert(entry)
	local now = GetTime()
	if lastAlert and now - lastAlert < ALERT_THROTTLE then
		return
	end
	lastAlert = now
	local def = ns.Data.Get(entry.id)
	local name = def and def.name or entry.id
	local minutes = math.max(1, math.ceil(((entry.expiresAt or 0) - GetServerTime()) / 60))
	local sound
	if ns.db.settings.alertSound then
		sound = (SOUNDKIT and SOUNDKIT.UI_BNET_TOAST) or 18019
	end
	local icon = def and def.itemID and C_Item and C_Item.GetItemIconByID(def.itemID)
	Toast:Show({
		title = name .. " nearby",
		text = ("%s placed one in %s, about %d min left."):format(entry.owner, placeName(entry), minutes),
		icon = icon or nil,
		sound = sound,
		buttons = {
			{
				text = "Join",
				onClick = function()
					if ns.Invite then
						ns.Invite:Request(entry)
					end
				end,
			},
			{
				text = "Waypoint",
				onClick = function()
					if ns.MapPins then
						ns.MapPins.SetWaypoint(entry)
					end
				end,
			},
		},
	})
end

-- Rebuild the seen set from the registry, alerting for entries not seen before.
-- Rebuilding (rather than only adding) forgets removed and expired entries.
local function scan(notify)
	if not ns.stations then
		return
	end
	local live = {}
	for _, entry in ipairs(ns.stations:All()) do
		local key = entryKey(entry)
		live[key] = true
		if notify and not seen[key] and shouldAlert(entry) then
			alert(entry)
		end
	end
	seen = live
end

-- False until FCS_READY finishes, so stations restored from the cache (which
-- fire FCS_STATIONS_CHANGED during FCS_READY) never alert.
local ready = false

ns:RegisterEvent("FCS_STATIONS_CHANGED", function()
	scan(ready)
end)

-- Default watch list ---------------------------------------------------------

-- The player's professions that Data knows, as a set of Data.PROFESSIONS names.
local function playerProfessions()
	local known = {}
	for _, name in ipairs(ns.Data.PROFESSIONS) do
		known[name:lower()] = name
	end
	local found = {}
	if not (GetProfessions and GetProfessionInfo) then
		return found
	end
	local ok, err = pcall(function()
		-- GetProfessions() returns indices with nil gaps, so walk up to table.maxn.
		local indices = { GetProfessions() }
		for i = 1, table.maxn(indices) do
			local index = indices[i]
			local name = index and GetProfessionInfo(index)
			local canonical = type(name) == "string" and known[name:lower()]
			if canonical then
				found[canonical] = true
			end
		end
	end)
	if not ok then
		ns:Log("GetProfessions failed: %s", tostring(err))
	end
	return found
end

local function initWatchList()
	local watch, matched = ns.db.watch, false
	for profession in pairs(playerProfessions()) do
		for _, def in ipairs(ns.Data.ForProfession(profession)) do
			if def.kind == "station" then
				watch[def.id] = true
				matched = true
			end
		end
	end
	if not matched then
		for _, def in ipairs(ns.Data.STATIONS) do
			if def.kind == "station" then
				watch[def.id] = true
			end
		end
	end
	ns.db.watchInitialized = true
	ns:Fire("FCS_WATCH_CHANGED")
end

ns:RegisterEvent("FCS_READY", function()
	if not ns.db.watchInitialized then
		initWatchList()
	end
	-- Entries restored from the cache were placed before this session; do not alert for them.
	scan(false)
	ready = true
end)
