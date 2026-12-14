local helpers = require("helpers")

describe("Registry", function()
	local Registry, clock, blocked, changes, reg

	-- A decoded "A" message that expires ttl seconds from the clock's now.
	local function announce(id, ttl, subzone)
		return { type = "A", id = id, mapID = 1429, x = 0.5, y = 0.25, expiresAt = clock.now() + ttl, subzone = subzone }
	end

	before_each(function()
		local ns = helpers.loadAll({ "Util.lua", "Data.lua", "Registry.lua" })
		Registry = ns.Registry
		clock = helpers.clock(1000)
		blocked = {}
		changes = 0
		reg = Registry.New({
			now = clock.now,
			blocked = blocked,
			onChange = function()
				changes = changes + 1
			end,
		})
	end)

	describe("Upsert", function()
		it("stores one entry per owner with the message fields", function()
			assert.is_true(reg:Upsert("Aria", announce("loom", 900, "Goldshire")))
			assert.are.same({
				owner = "Aria",
				ownerKey = "aria",
				id = "loom",
				mapID = 1429,
				x = 0.5,
				y = 0.25,
				expiresAt = 1900,
				subzone = "Goldshire",
				updatedAt = 1000,
			}, reg:Get("Aria"))
			assert.are.equal(1, reg:Count())
		end)

		it("replaces the owner's previous station", function()
			reg:Upsert("Aria", announce("loom", 900))
			clock.advance(10)
			assert.is_true(reg:Upsert("Aria", announce("tanning_rack", 900)))
			assert.are.equal(1, reg:Count())
			assert.are.equal("tanning_rack", reg:Get("Aria").id)
			assert.are.equal(1010, reg:Get("Aria").updatedAt)
			assert.are.equal(2, changes)
		end)

		it("normalizes owner names by case, whitespace and realm suffix", function()
			reg:Upsert("Aria  Stormsong-Realm", announce("loom", 900))
			reg:Upsert(" aria stormsong ", announce("anvil", 900))
			assert.are.equal(1, reg:Count())
			assert.are.equal("anvil", reg:Get("ARIA STORMSONG").id)
			assert.are.equal("aria stormsong", reg:Get("Aria Stormsong-Other").ownerKey)
		end)

		it("rejects empty owners, expired stations and blocked owners", function()
			assert.is_false(reg:Upsert("  ", announce("loom", 900)))
			assert.is_false(reg:Upsert(nil, announce("loom", 900)))
			assert.is_false(reg:Upsert("Aria", announce("loom", 0)))
			assert.is_false(reg:Upsert("Aria", announce("loom", -5)))
			blocked["bob"] = true
			assert.is_false(reg:Upsert("Bob-Realm", announce("loom", 900)))
			assert.are.equal(0, reg:Count())
			assert.are.equal(0, changes)
		end)

		it("does not call onChange for an identical re-announce", function()
			local msg = announce("loom", 900)
			reg:Upsert("Aria", msg)
			clock.advance(30)
			assert.is_true(reg:Upsert("Aria", msg))
			assert.are.equal(1, changes)
			assert.are.equal(1000, reg:Get("Aria").updatedAt)
		end)

		it("evicts the earliest expiring entry when a new owner exceeds the cap", function()
			reg = Registry.New({ now = clock.now, cap = 3 })
			reg:Upsert("A", announce("loom", 600))
			reg:Upsert("B", announce("loom", 300))
			reg:Upsert("C", announce("loom", 900))
			reg:Upsert("D", announce("loom", 800))
			assert.are.equal(3, reg:Count())
			assert.is_nil(reg:Get("B"))
			reg:Upsert("E", announce("loom", 700))
			assert.is_nil(reg:Get("A"))
			assert.truthy(reg:Get("C") and reg:Get("D") and reg:Get("E"))
			-- An existing owner replacing their station evicts nobody.
			reg:Upsert("C", announce("anvil", 100))
			assert.are.equal(3, reg:Count())
			assert.truthy(reg:Get("D") and reg:Get("E"))
		end)
	end)

	describe("Remove", function()
		it("removes by normalized name and reports whether it did", function()
			reg:Upsert("Aria", announce("loom", 900))
			assert.is_true(reg:Remove("ARIA-Realm"))
			assert.is_false(reg:Remove("Aria"))
			assert.are.equal(0, reg:Count())
			assert.are.equal(2, changes)
		end)
	end)

	describe("All", function()
		it("returns a new array of every entry", function()
			reg:Upsert("A", announce("loom", 900))
			reg:Upsert("B", announce("anvil", 900))
			local all = reg:All()
			assert.are.equal(2, #all)
			all[1] = nil
			assert.are.equal(2, #reg:All())
		end)
	end)

	describe("Prune", function()
		it("removes entries expiring at or before now and calls onChange once", function()
			reg:Upsert("A", announce("loom", 100))
			reg:Upsert("B", announce("loom", 200))
			reg:Upsert("C", announce("loom", 300))
			changes = 0
			clock.advance(200)
			assert.are.equal(2, reg:Prune())
			assert.are.equal(1, changes)
			assert.are.equal(1, reg:Count())
			assert.truthy(reg:Get("C"))
			assert.are.equal(0, reg:Prune())
			assert.are.equal(1, changes)
		end)
	end)

	describe("Block", function()
		it("removes the owner's entry and rejects later announcements", function()
			reg:Upsert("Bob", announce("loom", 900))
			reg:Block("Bob-Realm")
			assert.is_true(blocked["bob"])
			assert.is_true(reg:IsBlocked("BOB"))
			assert.is_nil(reg:Get("Bob"))
			assert.are.equal(2, changes)
			assert.is_false(reg:Upsert("Bob", announce("loom", 900)))
		end)

		it("reads the shared blocked set live and can unblock", function()
			blocked["aria"] = true
			assert.is_true(reg:IsBlocked("Aria"))
			reg:Unblock("Aria")
			assert.is_nil(blocked["aria"])
			assert.is_false(reg:IsBlocked("Aria"))
			assert.is_true(reg:Upsert("Aria", announce("loom", 900)))
		end)
	end)

	describe("Query", function()
		-- Owners of the entries returned by a query, in order.
		local function owners(filter)
			local list = {}
			for i, entry in ipairs(reg:Query(filter)) do
				list[i] = entry.owner
			end
			return list
		end

		before_each(function()
			reg:Upsert("Aria", announce("loom", 300, "Goldshire"))
			reg:Upsert("Bob", announce("anvil", 900, "Lakeshire"))
			reg:Upsert("Cid", announce("repair_bot", 600))
		end)

		it("returns every live entry sorted by most time left", function()
			assert.are.same({ "Bob", "Cid", "Aria" }, owners())
			assert.are.same({ "Bob", "Cid", "Aria" }, owners({ text = "   " }))
		end)

		it("excludes entries expiring at or before now", function()
			clock.advance(300)
			assert.are.same({ "Bob", "Cid" }, owners({}))
		end)

		it("filters by a set of station ids", function()
			assert.are.same({ "Bob", "Aria" }, owners({ ids = { loom = true, anvil = true } }))
			assert.are.same({}, owners({ ids = {} }))
		end)

		it("filters by kind", function()
			assert.are.same({ "Bob", "Aria" }, owners({ kind = "station" }))
		end)

		it("filters out lower tiers", function()
			reg:Upsert("Dee", announce("camp_tent", 700))
			assert.are.same({ "Bob", "Dee", "Cid", "Aria" }, owners({ minTier = 1 }))
			assert.are.same({ "Bob", "Cid", "Aria" }, owners({ minTier = 2 }))
			assert.are.same({ "Bob", "Dee", "Cid", "Aria" }, owners({}))
		end)

		it("matches text case-insensitively against name, profession, subzone and owner", function()
			assert.are.same({ "Aria" }, owners({ text = "LOOM" }))
			assert.are.same({ "Bob" }, owners({ text = "blacksmith" }))
			assert.are.same({ "Aria" }, owners({ text = "goldSHIRE" }))
			assert.are.same({ "Cid" }, owners({ text = " cid " }))
			assert.are.same({ "Bob", "Aria" }, owners({ text = "shire" }))
			assert.are.same({}, owners({ text = "%a" }))
		end)

		it("combines filters", function()
			assert.are.same({ "Aria" }, owners({ text = "shire", ids = { loom = true, repair_bot = true } }))
			assert.are.same({}, owners({ text = "cid", kind = "station" }))
		end)

		it("sorts entries on the given map first, then by time left, then by owner", function()
			local here = announce("loom", 100)
			here.mapID = 1453
			reg:Upsert("Dee", here)
			reg:Upsert("Eve", announce("loom", 900))
			assert.are.same({ "Dee", "Bob", "Eve", "Cid", "Aria" }, owners({ mapID = 1453 }))
			assert.are.same({ "Bob", "Eve", "Cid", "Aria", "Dee" }, owners({}))
		end)
	end)

	describe("Serialize and Load", function()
		it("round trips live entries into a new registry", function()
			reg:Upsert("Aria", announce("loom", 900, "Goldshire"))
			reg:Upsert("Bob", announce("anvil", 100))
			clock.advance(100)
			local saved = reg:Serialize()
			assert.are.same({
				{
					owner = "Aria",
					id = "loom",
					mapID = 1429,
					x = 0.5,
					y = 0.25,
					expiresAt = 1900,
					subzone = "Goldshire",
				},
			}, saved)

			local loaded = 0
			local copy = Registry.New({
				now = clock.now,
				onChange = function()
					loaded = loaded + 1
				end,
			})
			copy:Load(saved)
			assert.are.equal(1, copy:Count())
			assert.are.equal("aria", copy:Get("Aria").ownerKey)
			assert.are.same(saved, copy:Serialize())
			assert.are.equal(1, loaded)
		end)

		it("ignores garbage, blocked and expired items and fires onChange once", function()
			blocked["bob"] = true
			local expired = announce("loom", 0)
			expired.owner = "Cid"
			local list = { "junk", 42, false, { owner = "Dee" }, expired }
			for _, owner in ipairs({ "Aria", "Bob", "Eve" }) do
				local item = announce("loom", 900)
				item.owner = owner
				list[#list + 1] = item
			end
			reg:Load(list)
			assert.are.equal(2, reg:Count())
			assert.truthy(reg:Get("Aria") and reg:Get("Eve"))
			assert.are.equal(1, changes)
		end)

		it("does not fire onChange when nothing is stored", function()
			reg:Load({ "junk" })
			reg:Load(nil)
			assert.are.equal(0, changes)
		end)
	end)
end)
