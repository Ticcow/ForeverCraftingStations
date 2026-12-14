-- Data: static definitions of the tier 2 and tier 3 camp objects FCS tracks.
-- Pure module: no WoW API is used here.
local _, ns = ...

local Data = {}
ns.Data = Data

-- Placed camp objects last about 15 minutes according to community reports.
-- Unverified in game; adjust once confirmed.
local DEFAULT_TTL = 900

Data.PROFESSIONS = {
	"Alchemy",
	"Blacksmithing",
	"Enchanting",
	"Engineering",
	"Leatherworking",
	"Tailoring",
	"Mining",
	"Herbalism",
	"Skinning",
	"Cooking",
	"First Aid",
	"Fishing",
}

-- One row per object: id, name, profession, tier, skill, kind, itemID, icon.
-- kind: "station" gates recipes, "utility" helps otherwise, "unknown" not yet researched.
-- Item IDs and icons come from the warcraft.wiki.gg camping pages (patch 1.60.1).
-- Placement spell IDs are learned at runtime via Data.AddSpellID.
local ROWS = {
	{ "fermenter", "Fermenter", "Alchemy", 2, 140, "station", 279970, "inv_alchemy_90_cauldron" },
	{
		"alchemy_laboratory",
		"Alchemy Laboratory",
		"Alchemy",
		3,
		300,
		"station",
		279990,
		"10prof_portabletable_alchemy01",
	},
	{ "anvil", "Anvil", "Blacksmithing", 2, 140, "station", 279988, "inv_blacksmith_anvil" },
	{
		"master_forge",
		"Master Forge",
		"Blacksmithing",
		3,
		300,
		"station",
		279955,
		"inv_mace_1h_blacksmithing_b_01_black",
	},
	{ "arcane_salvager", "Arcane Salvager", "Enchanting", 2, 140, "unknown", 279985, "inv_eng_bottledelements" },
	{
		"arcane_forge",
		"Arcane Forge",
		"Enchanting",
		3,
		300,
		"station",
		279987,
		"inv_enchanting_modifiedcraftingreagent_indigo",
	},
	{ "repair_bot", "Repair Bot", "Engineering", 2, 140, "utility", 279949, "inv_robotpet" },
	{
		"anarchists_workbench",
		"Anarchist's Workbench",
		"Engineering",
		3,
		300,
		"station",
		279989,
		"inv_10_specialization_professionbook_engineering_color1",
	},
	{
		"tanning_rack",
		"Tanning Rack",
		"Leatherworking",
		2,
		125,
		"station",
		279941,
		"inv_10_skinning_leather_rarehide_color1",
	},
	{
		"sewing_machine",
		"Sewing Machine",
		"Leatherworking",
		3,
		300,
		"station",
		279945,
		"inv_tailoring_modifiedcraftingreagent_orange",
	},
	{ "spinning_wheel", "Spinning Wheel", "Tailoring", 2, 140, "station", 279943, "10prof_table_tailoring01" },
	{ "loom", "Loom", "Tailoring", 3, 300, "station", 279959, "inv_tailoring_80_tidespraylinen" },
	{ "rock_garden", "Rock Garden", "Mining", 2, 140, "unknown", 279948, "inv_misc_powder_iron" },
	{ "molten_foundry", "Molten Foundry", "Mining", 3, 300, "station", 279952, "inv_blacksmithingalloys_red" },
	{ "greenhouse", "Greenhouse", "Herbalism", 2, 140, "unknown", 279964, "inv_misc_herb_08" },
	{ "seed_hybridizer", "Seed Hybridizer", "Herbalism", 3, 300, "utility", 279947, "inv_farm_herbseed" },
	{ "field_guide", "Field Guide", "Skinning", 2, 140, "unknown", 279969, "inv_misc_book_03" },
	{
		"trappers_workbench",
		"Trapper's Workbench",
		"Skinning",
		3,
		300,
		"unknown",
		279938,
		"inv_misc_kobysstools_knifetrap_color3",
	},
	{ "cookies_feast", "Cookie's Feast", "Cooking", 2, 140, "unknown", 279957, "inv_cooking_80_majorfeast" },
	{ "iron_oven", "Iron Oven", "Cooking", 3, 300, "station", 279982, "achievement_cooking_masteroftheoven" },
	{ "toxin_study", "Toxin Study", "First Aid", 2, 140, "unknown", 279940, "inv_misc_potiona3" },
	{
		"plague_doctors_laboratory",
		"Plague Doctor's Laboratory",
		"First Aid",
		3,
		300,
		"utility",
		279951,
		"inv_10_alchemy_incenseholder_color1",
	},
	{ "fishing_rack", "Fishing Rack", "Fishing", 2, 140, "utility", 279965, "inv_misc_2h_draenorfishingpole_a_01" },
	{ "fishing_hut", "Fishing Hut", "Fishing", 3, 300, "utility", 279966, "inv_fishingchair" },
}

local ICON_PATH = "Interface\\Icons\\"
local DEFAULT_ICON = ICON_PATH .. "inv_misc_questionmark"

Data.STATIONS = {}

local byId, byItem, byName, bySpell, byProfession = {}, {}, {}, {}, {}

for i, row in ipairs(ROWS) do
	local def = {
		id = row[1],
		name = row[2],
		profession = row[3],
		tier = row[4],
		skill = row[5],
		kind = row[6],
		itemID = row[7],
		icon = row[8] and (ICON_PATH .. row[8]) or DEFAULT_ICON,
		ttl = DEFAULT_TTL,
	}
	Data.STATIONS[i] = def
	byId[def.id] = def
	byName[def.name:lower()] = def
	if def.itemID then
		byItem[def.itemID] = def
	end
	-- ROWS lists tier 2 before tier 3, so each profession list is in tier order.
	byProfession[def.profession] = byProfession[def.profession] or {}
	table.insert(byProfession[def.profession], def)
end

function Data.Get(id)
	return byId[id]
end

function Data.ByItem(itemID)
	return byItem[itemID]
end

-- Case-insensitive lookup by display name.
function Data.ByName(name)
	if type(name) ~= "string" then
		return nil
	end
	return byName[name:lower()]
end

function Data.BySpell(spellID)
	return bySpell[spellID]
end

-- Record a placement spell learned at runtime. Unknown ids and non-number spell IDs are ignored.
function Data.AddSpellID(id, spellID)
	local def = byId[id]
	if def and type(spellID) == "number" then
		bySpell[spellID] = def
	end
end

-- Defs of one profession in tier order, as a new array (empty for an unknown profession).
function Data.ForProfession(profession)
	local list = {}
	for i, def in ipairs(byProfession[profession] or {}) do
		list[i] = def
	end
	return list
end

-- The texture path of a station's icon (a def or an id); a question mark if unknown.
function Data.Icon(defOrId)
	local def = type(defOrId) == "table" and defOrId or byId[defOrId]
	return def and def.icon or DEFAULT_ICON
end

-- True when the object gates recipes.
function Data.IsStation(def)
	return def ~= nil and def.kind == "station"
end
