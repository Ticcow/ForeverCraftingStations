-- Debug (debug builds only): ring-buffer log, verbose cast/bag tracing, API probe and dump window.
-- Every game API is looked up and pcall'd: the Forever client runs the Mainline 12.x API with secret values.
local addonName, ns = ...

local LOG_CAP = 200
local BAG_SCAN_INTERVAL = 5

local pending = {} -- lines logged before FCS_READY
local store -- ns.charDB.log once ready

-- Resolve a dotted global path such as "C_Map.GetMapInfo"; nil if any part is missing.
local function api(path)
	local value = _G
	for key in path:gmatch("[^.]+") do
		value = type(value) == "table" and value[key] or nil
	end
	return value
end

-- pcall a global API by path. Returns false, "missing" when it does not exist.
local function callApi(path, ...)
	local fn = api(path)
	if type(fn) ~= "function" then
		return false, "missing"
	end
	return pcall(fn, ...)
end

-- True when the value is a Midnight secret value (or the check itself fails).
local function isSecret(value)
	local check = api("issecretvalue")
	if type(check) ~= "function" then
		return false
	end
	local ok, secret = pcall(check, value)
	return not ok or secret == true
end

local function show(value)
	return isSecret(value) and "<secret>" or tostring(value)
end

local function append(list, line)
	table.insert(list, line)
	while #list > LOG_CAP do
		table.remove(list, 1)
	end
end

local function verbose()
	return ns.charDB ~= nil and ns.charDB.debugVerbose == true
end

-- Store a finished line without echoing it.
local function record(line)
	local stamp = type(date) == "function" and date("%H:%M:%S") or "--:--:--"
	append(store or pending, stamp .. " " .. line)
end

function ns:Log(fmt, ...)
	local ok, message = pcall(string.format, tostring(fmt), ...)
	if not ok then
		message = tostring(fmt) .. " [format error: " .. tostring(message) .. "]"
	end
	record(message)
	if verbose() then
		DEFAULT_CHAT_FRAME:AddMessage("|cff999999[FCS]|r " .. message)
	end
end

-- Verbose tracing ----------------------------------------------------------

local function onCast(unit, _, spellID)
	if unit ~= "player" or isSecret(spellID) or spellID == nil then
		return
	end
	local ok, name = callApi("C_Spell.GetSpellName", spellID)
	ns:Log("cast %s %s", tostring(spellID), ok and show(name) or "?")
end

-- Log every bag item that has a use spell, one line per item ID.
local function scanBags()
	local numBags = tonumber(api("NUM_BAG_SLOTS")) or 4
	local seen, found = {}, 0
	for bag = 0, numBags do
		local okSlots, slots = callApi("C_Container.GetContainerNumSlots", bag)
		for slot = 1, (okSlots and tonumber(slots)) or 0 do
			local okInfo, info = callApi("C_Container.GetContainerItemInfo", bag, slot)
			local itemID = okInfo and type(info) == "table" and info.itemID
			if not isSecret(itemID) and itemID and not seen[itemID] then
				seen[itemID] = true
				local okSpell, spellName, spellID = callApi("C_Item.GetItemSpell", itemID)
				if okSpell and spellName then
					local okName, itemName = callApi("C_Item.GetItemNameByID", itemID)
					itemName = info.itemName or (okName and itemName) or "?"
					local use = show(spellName) .. " (" .. show(spellID) .. ")"
					ns:Log("bag item %s %s x%s -> %s", show(itemID), show(itemName), show(info.stackCount), use)
					found = found + 1
				end
			end
		end
	end
	ns:Log("bag scan: %d usable item(s)", found)
end

local lastScan = -math.huge

-- BAG_UPDATE_DELAYED can fire in bursts; scan at most once per BAG_SCAN_INTERVAL.
local function onBags()
	local now = GetTime()
	if now - lastScan >= BAG_SCAN_INTERVAL then
		lastScan = now
		scanBags()
	end
end

local tracing = false

local function setTracing(on)
	if on == tracing then
		return
	end
	tracing = on
	local method = on and "RegisterEvent" or "UnregisterEvent"
	ns[method](ns, "UNIT_SPELLCAST_SUCCEEDED", onCast)
	ns[method](ns, "BAG_UPDATE_DELAYED", onBags)
end

ns:RegisterEvent("FCS_READY", function()
	if type(ns.charDB.log) ~= "table" then
		ns.charDB.log = {}
	end
	store = ns.charDB.log
	for _, line in ipairs(pending) do
		append(store, line)
	end
	pending = {}
	setTracing(verbose())
end)

ns:RegisterSlash("debug", "[on|off] toggle verbose debug logging", function(arg)
	arg = (arg or ""):lower()
	local on = arg == "on" or (arg ~= "off" and not verbose())
	ns.charDB.debugVerbose = on
	setTracing(on)
	ns:Print("verbose debug " .. (on and "on" or "off"))
end)

-- Probe ------------------------------------------------------------------

local COLORS = { PASS = "|cff33ff33", FAIL = "|cffff3333", INFO = "|cffffd100" }

local function report(status, label, detail)
	local text = label .. ": " .. tostring(detail or "")
	DEFAULT_CHAT_FRAME:AddMessage((COLORS[status] or "") .. status .. "|r " .. text)
	record("probe " .. status .. " " .. text)
end

-- Run fn (returning status, detail) under pcall so one broken API cannot stop the probe.
local function check(label, fn)
	local ok, status, detail = pcall(fn)
	report(ok and status or "FAIL", label, ok and detail or ("error: " .. tostring(status)))
end

local function info(label, path, ...)
	local results = { callApi(path, ...) } -- already pcall'd
	check(label, function()
		if not results[1] then
			return "FAIL", results[2]
		end
		local parts = {}
		for i = 2, #results do
			parts[#parts + 1] = show(results[i])
		end
		return "INFO", table.concat(parts, ", ")
	end)
end

local function probe()
	ns:Print("probe (" .. addonName .. ")")
	check("Interface", function()
		local ok, _, _, _, build = callApi("GetBuildInfo")
		return ok and (build == 16001 and "PASS" or "INFO") or "FAIL", show(build)
	end)
	check("WOW_PROJECT_ID", function()
		return "INFO", show(api("WOW_PROJECT_ID"))
	end)
	local mapID
	check("HereBeDragons-2.0", function()
		local libStub = api("LibStub")
		local hbd = libStub and libStub("HereBeDragons-2.0", true)
		if not hbd then
			return "FAIL", "library missing"
		end
		local x, y, zone = hbd:GetPlayerZonePosition()
		mapID = not isSecret(zone) and zone or nil
		return zone and "PASS" or "FAIL", string.format("mapID %s x %s y %s", show(zone), show(x), show(y))
	end)
	check("C_Map.GetMapInfo mapType", function()
		local ok, mapInfo = callApi("C_Map.GetMapInfo", mapID)
		return (ok and mapInfo) and "INFO" or "FAIL", ok and mapInfo and show(mapInfo.mapType) or "no map info"
	end)
	info("GetSubZoneText", "GetSubZoneText")
	for _, path in ipairs({
		"issecretvalue",
		"C_Spell.GetSpellName",
		"C_Item.GetItemSpell",
		"C_Map.SetUserWaypoint",
		"C_SuperTrack.SetSuperTrackedUserWaypoint",
		"Settings.RegisterVerticalLayoutCategory",
		"AddonCompartmentFrame",
		"CanGroupInvite",
		"C_PartyInfo.InviteUnit",
		"AcceptGroup",
	}) do
		check(path, function()
			local present = api(path) ~= nil
			return present and "PASS" or "FAIL", present and "present" or "missing"
		end)
	end
	check("RegisterAddonMessagePrefix", function()
		local ok, result = callApi("C_ChatInfo.RegisterAddonMessagePrefix", "FCStations")
		-- true (older API), 0 Success or 1 DuplicatePrefix (Comm.lua registered it first) are fine.
		local good = ok and (result == true or result == 0 or result == 1)
		return good and "PASS" or "FAIL", show(result)
	end)
	check("Professions", function()
		-- Up to five indices (prof1, prof2, archaeology, fishing, cooking); any may be nil.
		local results, names = { callApi("GetProfessions") }, {}
		if not results[1] then
			return "FAIL", results[2]
		end
		for i = 2, 6 do
			if results[i] then
				local okInfo, name = callApi("GetProfessionInfo", results[i])
				names[#names + 1] = okInfo and show(name) or "?"
			end
		end
		return "INFO", #names > 0 and table.concat(names, ", ") or "none"
	end)
	info("UnitFactionGroup", "UnitFactionGroup", "player")
	info("UnitName", "UnitName", "player")
	info("UnitGUID", "UnitGUID", "player")
	info("GetServerTime", "GetServerTime")
	info("IsInInstance", "IsInInstance")
	info("GetChannelList", "GetChannelList")
	check("Memory", function()
		local update = api("C_AddOns.UpdateAddOnMemoryUsage") or api("UpdateAddOnMemoryUsage")
		local get = api("C_AddOns.GetAddOnMemoryUsage") or api("GetAddOnMemoryUsage")
		if type(update) ~= "function" or type(get) ~= "function" then
			return "FAIL", "memory API missing"
		end
		update()
		return "INFO", string.format("%.1f KB", tonumber(get(addonName)) or 0)
	end)
end

ns:RegisterSlash("probe", "report which game APIs this client supports", probe)

-- Dump window ------------------------------------------------------------

local dumpFrame

local function createDumpFrame()
	local f = CreateFrame("Frame", "ForeverCraftingStationsDebugDump", UIParent, "BackdropTemplate")
	f:SetSize(620, 420)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:EnableMouse(true)
	f:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true,
		tileSize = 32,
		edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	})
	local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOP", 0, -18)
	title:SetText("Forever Crafting Stations - Debug log")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -6, -6)
	local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 20, -44)
	scroll:SetPoint("BOTTOMRIGHT", -38, 20)
	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject("GameFontHighlightSmall")
	edit:SetWidth(560)
	edit:SetScript("OnEscapePressed", function()
		f:Hide()
	end)
	scroll:SetScrollChild(edit)
	f.edit = edit
	table.insert(UISpecialFrames, f:GetName())
	return f
end

ns:RegisterSlash("dump", "show the debug log in a copyable window", function()
	dumpFrame = dumpFrame or createDumpFrame()
	dumpFrame.edit:SetText(table.concat(store or pending, "\n"))
	dumpFrame:Show()
	dumpFrame.edit:SetFocus()
	dumpFrame.edit:HighlightText()
end)
