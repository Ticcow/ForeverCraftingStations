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

-- One row per object: id, name, profession, tier, skill, kind, itemID.
-- kind: "station" gates recipes, "utility" helps otherwise, "unknown" not yet researched.
-- Only the Tanning Rack (279941) and Spinning Wheel (279943) item IDs are known so far; the rest are nil.
-- Placement spell IDs are learned at runtime via Data.AddSpellID.
local ROWS = {
	{ "fermenter", "Fermenter", "Alchemy", 2, 140, "station" },
	{ "alchemy_laboratory", "Alchemy Laboratory", "Alchemy", 3, 300, "station" },
	{ "anvil", "Anvil", "Blacksmithing", 2, 140, "station" },
	{ "master_forge", "Master Forge", "Blacksmithing", 3, 300, "station" },
	{ "arcane_salvager", "Arcane Salvager", "Enchanting", 2, 140, "unknown" },
	{ "arcane_forge", "Arcane Forge", "Enchanting", 3, 300, "station" },
	{ "repair_bot", "Repair Bot", "Engineering", 2, 140, "utility" },
	{ "anarchists_workbench", "Anarchist's Workbench", "Engineering", 3, 300, "station" },
	{ "tanning_rack", "Tanning Rack", "Leatherworking", 2, 125, "station", 279941 },
	{ "sewing_machine", "Sewing Machine", "Leatherworking", 3, 300, "station" },
	{ "spinning_wheel", "Spinning Wheel", "Tailoring", 2, 140, "station", 279943 },
	{ "loom", "Loom", "Tailoring", 3, 300, "station" },
	{ "rock_garden", "Rock Garden", "Mining", 2, 140, "unknown" },
	{ "molten_foundry", "Molten Foundry", "Mining", 3, 300, "station" },
	{ "greenhouse", "Greenhouse", "Herbalism", 2, 140, "unknown" },
	{ "seed_hybridizer", "Seed Hybridizer", "Herbalism", 3, 300, "utility" },
	{ "field_guide", "Field Guide", "Skinning", 2, 140, "unknown" },
	{ "trappers_workbench", "Trapper's Workbench", "Skinning", 3, 300, "unknown" },
	{ "cookies_feast", "Cookie's Feast", "Cooking", 2, 140, "unknown" },
	{ "iron_oven", "Iron Oven", "Cooking", 3, 300, "station" },
	{ "toxin_study", "Toxin Study", "First Aid", 2, 140, "unknown" },
	{ "plague_doctors_laboratory", "Plague Doctor's Laboratory", "First Aid", 3, 300, "utility" },
	{ "fishing_rack", "Fishing Rack", "Fishing", 2, 140, "utility" },
	{ "fishing_hut", "Fishing Hut", "Fishing", 3, 300, "utility" },
}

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

-- True when the object gates recipes.
function Data.IsStation(def)
	return def ~= nil and def.kind == "station"
end
