local helpers = require("helpers")

describe("Data", function()
	local Data

	before_each(function()
		Data = helpers.load("Data.lua").Data
	end)

	it("defines 24 objects with unique ids and names", function()
		assert.are.equal(24, #Data.STATIONS)
		local ids, names = {}, {}
		for _, def in ipairs(Data.STATIONS) do
			assert.is_nil(ids[def.id])
			assert.is_nil(names[def.name:lower()])
			ids[def.id] = true
			names[def.name:lower()] = true
		end
	end)

	it("gives every object valid fields", function()
		local kinds = { station = true, utility = true, unknown = true }
		for _, def in ipairs(Data.STATIONS) do
			assert.truthy(def.id:find("^[a-z][a-z0-9_]*$"))
			assert.are.equal("string", type(def.name))
			assert.are.equal("string", type(def.profession))
			assert.is_true(def.tier == 2 or def.tier == 3)
			assert.are.equal("number", type(def.skill))
			assert.is_true(kinds[def.kind])
			assert.are.equal("number", type(def.itemID))
			assert.truthy(def.icon:find("^Interface\\Icons\\[%w_]+$"))
			assert.are.equal(900, def.ttl)
		end
	end)

	it("gives every profession exactly one tier 2 and one tier 3", function()
		assert.are.equal(12, #Data.PROFESSIONS)
		local known = {}
		for _, profession in ipairs(Data.PROFESSIONS) do
			known[profession] = true
			local defs = Data.ForProfession(profession)
			assert.are.equal(2, #defs)
			assert.are.equal(2, defs[1].tier)
			assert.are.equal(3, defs[2].tier)
		end
		for _, def in ipairs(Data.STATIONS) do
			assert.is_true(known[def.profession])
		end
	end)

	it("gives every object a distinct item ID", function()
		local seen = {}
		for _, def in ipairs(Data.STATIONS) do
			assert.is_nil(seen[def.itemID])
			seen[def.itemID] = true
			assert.are.equal(def, Data.ByItem(def.itemID))
		end
	end)

	it("returns icons by def or id, with a fallback", function()
		local loom = Data.Get("loom")
		assert.are.equal("Interface\\Icons\\inv_tailoring_80_tidespraylinen", Data.Icon(loom))
		assert.are.equal(loom.icon, Data.Icon("loom"))
		assert.are.equal("Interface\\Icons\\inv_misc_questionmark", Data.Icon("teleporter"))
		assert.are.equal("Interface\\Icons\\inv_misc_questionmark", Data.Icon(nil))
	end)

	it("looks objects up by id, item and name", function()
		local rack = Data.Get("tanning_rack")
		assert.are.equal("Tanning Rack", rack.name)
		assert.are.equal(125, rack.skill)
		assert.are.equal(rack, Data.ByItem(279941))
		assert.are.equal("spinning_wheel", Data.ByItem(279943).id)
		assert.are.equal(rack, Data.ByName("tanning rack"))
		assert.are.equal(rack, Data.ByName("TANNING RACK"))
		assert.are.equal("anarchists_workbench", Data.ByName("Anarchist's Workbench").id)
	end)

	it("returns nil for unknown lookups", function()
		assert.is_nil(Data.Get("nope"))
		assert.is_nil(Data.ByItem(1))
		assert.is_nil(Data.ByName("Nope"))
		assert.is_nil(Data.ByName(nil))
		assert.is_nil(Data.BySpell(12345))
		assert.are.same({}, Data.ForProfession("Archaeology"))
	end)

	it("records placement spells learned at runtime", function()
		Data.AddSpellID("loom", 12345)
		assert.are.equal(Data.Get("loom"), Data.BySpell(12345))
		Data.AddSpellID("nope", 222)
		Data.AddSpellID("loom", "333")
		assert.is_nil(Data.BySpell(222))
		assert.is_nil(Data.BySpell("333"))
	end)

	it("tells stations from other kinds", function()
		assert.is_true(Data.IsStation(Data.Get("loom")))
		assert.is_false(Data.IsStation(Data.Get("fishing_hut")))
		assert.is_false(Data.IsStation(Data.Get("greenhouse")))
		assert.is_false(Data.IsStation(nil))
	end)
end)
