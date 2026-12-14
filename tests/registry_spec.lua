local helpers = require("helpers")

describe("Registry", function()
	local Registry, clock, blocked, changes, reg

	-- A decoded "A" message that expires ttl seconds from the clock's now.
	local function announce(id, ttl, subzone)
		return { type = "A", id = id, mapID = 1429, x = 0.5, y = 0.25, expiresAt = clock.now() + ttl, subzone = subzone }
	end

	before_each(function()
		local ns = helpers.loadAll({ "Util.lua", "Registry.lua" })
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
end)
