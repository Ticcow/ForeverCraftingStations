-- Settings: the options panel in the game's Settings window and the related slash commands.
local _, ns = ...

local Options = {}
ns.Settings = Options

local CATEGORY_NAME = "Forever Crafting Stations"

-- Every option is a boolean in ns.db.settings. The order here is the panel order.
local OPTIONS = {
	{ key = "share", name = "Share stations I place", tooltip = "Tell other addon users when you place a station." },
	{
		key = "autoInvite",
		name = "Auto-invite players who ask to use my station",
		tooltip = "Invite players who request your station, within the anti-spam limits.",
	},
	{
		key = "raidWhenFull",
		name = "Convert to a raid when my party is full",
		tooltip = "Lets more than 5 players use your station. The group goes back to a party when 5 or fewer remain.",
	},
	{
		key = "autoAccept",
		name = "Auto-accept the invite I asked for",
		tooltip = "Accept a group invite from a station owner you asked for an invite.",
	},
	{
		key = "alerts",
		name = "Alert me about watched stations in my zone",
		tooltip = "Show a toast when a station type you watch is placed in your zone.",
	},
	{ key = "alertSound", name = "Play a sound with alerts", tooltip = "Play a short sound when an alert appears." },
	{
		key = "mapPins",
		name = "Show station pins on the maps",
		tooltip = "Quick toggle: the anvil button on the world map, or right-click the minimap button."
			.. " A station you set a waypoint to always shows.",
	},
	{
		key = "showTier1",
		name = "Show Tier 1 camp buffs",
		tooltip = "Also list and pin tier 1 camp objects such as the Mana Well, Camp Tent and Faction Banner.",
	},
	{
		key = "minimapButton",
		name = "Show the minimap button",
		tooltip = "A button on the minimap edge: left-click opens the Station Board, right-click the settings.",
	},
	{ key = "minimapPins", name = "Show stations on the minimap", tooltip = "Draw station pins on the minimap." },
	{
		key = "showAllOnMap",
		name = "Show all station types on the map",
		tooltip = "Pin every shared station on the maps, with watched types framed in gold."
			.. " When off, only watched types get pins.",
	},
}

local byKey = {}
for _, option in ipairs(OPTIONS) do
	byKey[option.key:lower()] = option
end

local category -- the registered Settings category, or nil without the Settings API
local settingObjects = {} -- [key] = Settings API setting object
local known = {} -- [key] = last value we announced, so a change fires exactly once

-- Announce a changed value. Safe to call more than once per change.
local function notify(key)
	local value = ns.db.settings[key]
	if known[key] == value then
		return
	end
	known[key] = value
	ns:Fire("FCS_SETTINGS_CHANGED", key)
	if key == "showTier1" then
		ns:Fire("FCS_STATIONS_CHANGED")
	elseif
		(key == "mapPins" or key == "minimapPins" or key == "showAllOnMap")
		and ns.MapPins
		and ns.MapPins.Refresh
	then
		ns.MapPins:Refresh()
	end
end

-- Register one boolean. The 11.0+ RegisterAddOnSetting stores the value in ns.db.settings itself;
-- the proxy fallback reads and writes it through closures. Returns the setting object or nil.
local function registerSetting(option, varType)
	local variable = "FCS_" .. option.key
	local default = ns.DEFAULT_SETTINGS[option.key]
	local ok, setting = pcall(
		Settings.RegisterAddOnSetting,
		category,
		variable,
		option.key,
		ns.db.settings,
		varType,
		option.name,
		default
	)
	if not (ok and type(setting) == "table") and Settings.RegisterProxySetting then
		local function getValue()
			return ns.db.settings[option.key]
		end
		local function setValue(value)
			ns.db.settings[option.key] = value
		end
		ok, setting =
			pcall(Settings.RegisterProxySetting, category, variable, varType, option.name, default, getValue, setValue)
	end
	if not (ok and type(setting) == "table") then
		ns:Log("Settings: could not register %s", option.key)
		return nil
	end
	if setting.SetValueChangedCallback then
		setting:SetValueChangedCallback(function()
			notify(option.key)
		end)
	elseif Settings.SetOnValueChangedCallback then
		Settings.SetOnValueChangedCallback(variable, function()
			notify(option.key)
		end)
	end
	return setting
end

local function registerPanel()
	if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnCategory) then
		return
	end
	local layout
	category, layout = Settings.RegisterVerticalLayoutCategory(CATEGORY_NAME)
	if layout and layout.AddInitializer and CreateSettingsListSectionHeaderInitializer then
		layout:AddInitializer(
			CreateSettingsListSectionHeaderInitializer("Share and find tier 2 and 3 crafting stations.")
		)
	end
	local varType = (Settings.VarType and Settings.VarType.Boolean) or "boolean"
	for _, option in ipairs(OPTIONS) do
		local setting = registerSetting(option, varType)
		if setting then
			settingObjects[option.key] = setting
			Settings.CreateCheckbox(category, setting, option.tooltip)
		end
	end
	Settings.RegisterAddOnCategory(category)
end

ns:RegisterEvent("FCS_READY", function()
	for _, option in ipairs(OPTIONS) do
		known[option.key] = ns.db.settings[option.key]
	end
	registerPanel()
end)

-- Change a setting from code or a slash command, keeping an open panel in sync.
function Options:Set(key, value)
	local setting = settingObjects[key]
	if setting and setting.SetValue then
		setting:SetValue(value)
	end
	ns.db.settings[key] = value
	notify(key)
end

local function printOptions()
	ns:Print("Settings (change with /fcs set <key> on|off):")
	for _, option in ipairs(OPTIONS) do
		local state = ns.db.settings[option.key] and "|cff20ff20on|r" or "|cffff2020off|r"
		DEFAULT_CHAT_FRAME:AddMessage(("  %s: %s - %s"):format(option.key, state, option.name))
	end
end

-- Slash commands ---------------------------------------------------------

-- Open this addon's page in the game's Settings window.
function Options:Open()
	if category and Settings.OpenToCategory and category.GetID then
		Settings.OpenToCategory(category:GetID())
	else
		printOptions()
	end
end

ns:RegisterSlash("settings", "open the settings", function()
	Options:Open()
end)

ns:RegisterSlash("set", "<key> on|off - change a setting", function(rest)
	local key, state = strtrim(rest or ""):match("^(%S*)%s*(%S*)$")
	local option = key and byKey[key:lower()]
	state = state and state:lower()
	if not option or (state ~= "on" and state ~= "off") then
		printOptions()
		return
	end
	Options:Set(option.key, state == "on")
	ns:Print(("%s is now %s."):format(option.name, state))
end)

-- Block or unblock a player by name. Blocking also drops their current station.
local function setBlocked(rest, blocked)
	local name = strtrim(rest or "")
	local key = ns.Util.NameKey(name)
	if key == "" then
		ns:Print("Usage: /fcs " .. (blocked and "block" or "unblock") .. " <name>")
		return
	end
	if ns.stations then
		if blocked then
			ns.stations:Block(name)
		else
			ns.stations:Unblock(name)
		end
	else
		ns.db.blocked[key] = blocked or nil
	end
	ns:Print(("%s %s."):format(name, blocked and "is blocked" or "is no longer blocked"))
end

ns:RegisterSlash("block", "<name> - hide a player's stations", function(rest)
	setBlocked(rest, true)
end)

ns:RegisterSlash("unblock", "<name> - show a blocked player's stations again", function(rest)
	setBlocked(rest, false)
end)
