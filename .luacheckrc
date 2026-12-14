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
	"C_AddOns",
	"CreateFrame",
	"DEFAULT_CHAT_FRAME",
	"geterrorhandler",
	"GetTime",
	"UIParent",
	"UISpecialFrames",
}

files["tests/"] = { std = "+busted" }
