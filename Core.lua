-- Core: namespace, event bus, saved variables and slash commands.
local addonName, ns = ...

ns.name = addonName
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata(addonName, "Version")) or "dev"

local SCHEMA = 3

local ACCOUNT_DEFAULTS = {
	schema = SCHEMA,
	settings = {
		autoInvite = true, -- invite players who request my station
		autoAccept = true, -- accept the invite I asked for
		raidWhenFull = true, -- turn a full party into a raid so more players can join
		alerts = true, -- toast for watched stations in my zone
		alertSound = true,
		mapPins = true, -- master switch for station pins on the world map and minimap
		minimapPins = true,
		showAllOnMap = true, -- false: only watched types get map pins
		showTier1 = false, -- also show tier 1 camp buffs (Mana Well, Camp Tent...)
		minimapButton = true, -- the minimap button that opens the Station Board
	},
	watch = {}, -- [stationId] = true
	watchInitialized = false,
	blocked = {}, -- [normalized name] = true
	board = {}, -- saved window position
	shareNoticeShown = false,
	minimapIcon = {}, -- LibDBIcon position, kept in sync with settings.minimapButton
	tipCopper = 1000, -- last tip amount, offered again next time (10 silver)
}

-- Default values for the Settings panel's "Defaults" button.
ns.DEFAULT_SETTINGS = ACCOUNT_DEFAULTS.settings

local CHAR_DEFAULTS = {
	schema = SCHEMA,
	thanks = 0, -- thanks received for my stations, shared in announcements
	myStation = nil, -- { id, mapID, x, y, expiresAt, subzone }
	cache = {}, -- remote stations persisted across /reload
	log = {}, -- debug ring buffer
}

-- Schema migrations: MIGRATIONS[n] upgrades a table from schema n - 1 to n.
local MIGRATIONS = {}

-- 2: the maps are the main way to find stations, so they show every type by default.
MIGRATIONS[2] = function(db)
	if type(db.settings) == "table" then
		db.settings.showAllOnMap = true
	end
end

-- 3: placed stations are always shared. Anyone who had sharing off sees the notice again.
MIGRATIONS[3] = function(db)
	if type(db.settings) == "table" then
		if db.settings.share == false then
			db.shareNoticeShown = false
		end
		db.settings.share = nil
	end
end

local function applyDefaults(target, defaults)
	for key, value in pairs(defaults) do
		if target[key] == nil then
			target[key] = type(value) == "table" and applyDefaults({}, value) or value
		elseif type(value) == "table" and type(target[key]) == "table" then
			applyDefaults(target[key], value)
		end
	end
	return target
end

local function migrate(db)
	for version = (db.schema or SCHEMA) + 1, SCHEMA do
		if MIGRATIONS[version] then
			MIGRATIONS[version](db)
		end
		db.schema = version
	end
end

-- Output -----------------------------------------------------------------

function ns:Print(message)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Crafting Stations|r: " .. tostring(message))
end

-- Zone maps -------------------------------------------------------------------
-- Stations are always shared on zone-level maps, so caves and sub-maps
-- (Dungeon, Micro, Orphan map types) are translated up to their zone.

local ZONE_MAP_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3

-- The zone map containing mapID, or nil when mapID is above zone level.
function ns.ZoneMapID(mapID)
	for _ = 1, 10 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if not info or (info.mapType or 0) < ZONE_MAP_TYPE then
			return nil
		elseif info.mapType == ZONE_MAP_TYPE then
			return mapID
		end
		mapID = info.parentMapID
	end
	return nil
end

-- The player's zone map ID.
function ns.PlayerZoneMapID()
	return ns.ZoneMapID(C_Map.GetBestMapForUnit("player"))
end

-- The player's position on their zone map: x, y, zoneMapID, or nil.
function ns.PlayerZonePosition()
	local HBD = LibStub("HereBeDragons-2.0", true)
	local x, y, mapID
	if HBD then
		x, y, mapID = HBD:GetPlayerZonePosition()
	end
	if not (x and y and mapID) then
		mapID = C_Map.GetBestMapForUnit("player")
		local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
		if pos then
			x, y = pos:GetXY()
		end
	end
	local zone = ns.ZoneMapID(mapID)
	if not (x and y and zone) then
		return nil
	end
	if zone ~= mapID then
		if not HBD then
			return nil
		end
		x, y = HBD:TranslateZoneCoordinates(x, y, mapID, zone)
		if not (x and y) then
			return nil
		end
	end
	return x, y, zone
end

-- Lowest object tier to show: 1 when tier 1 camp buffs are turned on, else 2.
function ns.MinTier()
	return (ns.db and ns.db.settings.showTier1) and 1 or 2
end

-- Debug log line. A no-op unless Debug.lua (debug builds only) replaces it.
function ns:Log() end

-- Event bus --------------------------------------------------------------
-- WoW events and internal messages share one dispatcher. Internal message
-- names start with "FCS_" and are never registered with the game.

local frame = CreateFrame("Frame")
local handlers = {}

local function dispatch(name, ...)
	local list = handlers[name]
	if not list then
		return
	end
	for i = 1, #list do
		xpcall(list[i], geterrorhandler(), ...)
	end
end

function ns:RegisterEvent(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		if not event:find("^FCS_") then
			frame:RegisterEvent(event)
		end
	end
	table.insert(handlers[event], fn)
end

function ns:UnregisterEvent(event, fn)
	local list = handlers[event]
	if not list then
		return
	end
	for i = #list, 1, -1 do
		if list[i] == fn then
			table.remove(list, i)
		end
	end
	if #list == 0 then
		handlers[event] = nil
		if not event:find("^FCS_") then
			frame:UnregisterEvent(event)
		end
	end
end

-- Fire an internal message, for example ns:Fire("FCS_STATIONS_CHANGED").
function ns:Fire(message, ...)
	dispatch(message, ...)
end

frame:SetScript("OnEvent", function(_, event, ...)
	dispatch(event, ...)
end)

-- Saved variables --------------------------------------------------------

ns:RegisterEvent("ADDON_LOADED", function(loaded)
	if loaded ~= addonName then
		return
	end
	ForeverCraftingStationsDB = ForeverCraftingStationsDB or {}
	ForeverCraftingStationsCharDB = ForeverCraftingStationsCharDB or {}
	ns.db = ForeverCraftingStationsDB
	ns.charDB = ForeverCraftingStationsCharDB
	migrate(ns.db)
	migrate(ns.charDB)
	applyDefaults(ns.db, ACCOUNT_DEFAULTS)
	applyDefaults(ns.charDB, CHAR_DEFAULTS)
end)

-- FCS_READY fires once, after saved variables load and the player is in the world.
ns:RegisterEvent("PLAYER_LOGIN", function()
	ns:Fire("FCS_READY")
end)

-- Slash commands ---------------------------------------------------------

local commands = {}
local commandOrder = {}

-- Register "/fcs <name> ..." with a one-line help text.
function ns:RegisterSlash(name, help, fn)
	if not commands[name] then
		table.insert(commandOrder, name)
	end
	commands[name] = { help = help, fn = fn }
end

local function printHelp()
	ns:Print("v" .. ns.version .. " commands:")
	DEFAULT_CHAT_FRAME:AddMessage("  /fcs - open the Station Board")
	for _, name in ipairs(commandOrder) do
		DEFAULT_CHAT_FRAME:AddMessage("  /fcs " .. name .. " - " .. commands[name].help)
	end
end

SLASH_FOREVERCRAFTINGSTATIONS1 = "/fcs"
SLASH_FOREVERCRAFTINGSTATIONS2 = "/stations"
SlashCmdList.FOREVERCRAFTINGSTATIONS = function(input)
	local name, rest = strtrim(input or ""):match("^(%S*)%s*(.-)$")
	name = name:lower()
	if name == "" then
		ns:Fire("FCS_TOGGLE_BOARD")
	elseif commands[name] then
		commands[name].fn(rest)
	else
		printHelp()
	end
end

-- Referenced by "## AddonCompartmentFunc" in the TOC.
function ForeverCraftingStations_OnAddonCompartmentClick()
	ns:Fire("FCS_TOGGLE_BOARD")
end
