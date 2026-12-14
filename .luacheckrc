-- luacheck configuration. WoW API names are listed here as each module starts using them.
std = "lua51"
max_line_length = 120
exclude_files = { "Libs/", ".release/", ".lua/", ".luarocks/", ".install/" }
ignore = {
	"212/self", -- unused self in methods
}

globals = {
	"ForeverCraftingStationsDB",
	"ForeverCraftingStationsCharDB",
	"ForeverCraftingStations_OnAddonCompartmentClick",
	"SLASH_FOREVERCRAFTINGSTATIONS1",
	"SLASH_FOREVERCRAFTINGSTATIONS2",
	"SlashCmdList",
}

read_globals = {
	-- Lua extensions in the WoW client
	"date",
	"strtrim",
	-- WoW API
	"AcceptGroup",
	"C_AddOns",
	"CanGroupInvite",
	"C_ChatInfo",
	"C_Container",
	"C_Item",
	"C_Map",
	"C_PartyInfo",
	"C_Spell",
	"C_SuperTrack",
	"C_Timer",
	"ChatFrame_RemoveChannel",
	"ChatFrameUtil",
	"CreateFrame",
	"CreateSettingsListSectionHeaderInitializer",
	"DEFAULT_CHAT_FRAME",
	"Enum",
	"ERR_CHAT_PLAYER_NOT_FOUND_S",
	"FauxScrollFrame_GetOffset",
	"FauxScrollFrame_OnVerticalScroll",
	"FauxScrollFrame_Update",
	"GameTooltip",
	"GetChannelName",
	"GetNumGroupMembers",
	"geterrorhandler",
	"GetPlayerInfoByGUID",
	"GetProfessionInfo",
	"GetProfessions",
	"GetServerTime",
	"GetSubZoneText",
	"GetTime",
	"HBD_PINS_WORLDMAP_SHOW_PARENT",
	"InviteUnit",
	"IsInGroup",
	"IsInInstance",
	"IsInRaid",
	"issecretvalue",
	"IsInGroup",
	"IsShiftKeyDown",
	"JoinChannelByName",
	"JoinTemporaryChannel",
	"LeaveParty",
	"LibStub",
	"MenuUtil",
	"CreateFramePool",
	"CreateFromMixins",
	"CreateUnsecuredRegionPoolInstance",
	"MapCanvasDataProviderMixin",
	"MapCanvasPinMixin",
	"Mixin",
	-- WorldMapPins registers its pin pool the way HereBeDragons does.
	WorldMapFrame = { other_fields = true, fields = { pinPools = { read_only = false, other_fields = true } } },
	"NUM_BAG_SLOTS",
	"NUM_CHAT_WINDOWS",
	"PlaySound",
	"Settings",
	"SOUNDKIT",
	"StaticPopup_Hide",
	"TOOLTIP_DEFAULT_BACKGROUND_COLOR",
	"TOOLTIP_DEFAULT_COLOR",
	"UiMapPoint",
	"UIParent",
	"UISpecialFrames",
	"UnitFactionGroup",
	"UnitIsGroupAssistant",
	"UnitIsGroupLeader",
	"UnitName",
}

files["tests/"] = { std = "+busted" }
