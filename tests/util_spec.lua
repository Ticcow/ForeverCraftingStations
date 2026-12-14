local helpers = require("helpers")

describe("Util", function()
	local Util

	before_each(function()
		Util = helpers.load("Util.lua").Util
	end)

	describe("Trim", function()
		it("strips surrounding whitespace only", function()
			assert.are.equal("a  b", Util.Trim(" \t a  b \n"))
			assert.are.equal("", Util.Trim("   "))
		end)

		it("turns non-strings into an empty string", function()
			assert.are.equal("", Util.Trim(nil))
			assert.are.equal("", Util.Trim(42))
		end)
	end)

	describe("NameKey", function()
		it("lowercases, trims, collapses whitespace and drops the realm", function()
			assert.are.equal("aria stormsong", Util.NameKey("  Aria   Stormsong-Realm "))
			assert.are.equal("aria stormsong", Util.NameKey("Aria\tStormsong"))
			assert.are.equal("bob", Util.NameKey("Bob-Some-Realm"))
		end)

		it("keeps UTF-8 bytes", function()
			assert.are.equal("zoë", Util.NameKey("Zoë"))
		end)

		it("returns an empty key for nil and non-strings", function()
			assert.are.equal("", Util.NameKey(nil))
			assert.are.equal("", Util.NameKey({}))
		end)
	end)

	describe("SameName", function()
		it("compares by NameKey", function()
			assert.is_true(Util.SameName("Aria Stormsong", " aria  STORMSONG-Realm"))
			assert.is_false(Util.SameName("Aria", "Arian"))
		end)
	end)

	describe("Sanitize", function()
		it("removes pipes from escape sequences", function()
			assert.are.equal("cffff0000xr", Util.Sanitize("|cffff0000x|r"))
			assert.are.equal("Hitem:1h", Util.Sanitize("|Hitem:1|h"))
		end)

		it("removes control characters and trims", function()
			assert.are.equal("ab", Util.Sanitize(" a\0\1\127b\n "))
		end)

		it("turns non-strings into an empty string", function()
			assert.are.equal("", Util.Sanitize(nil))
			assert.are.equal("", Util.Sanitize(12))
		end)

		it("caps at 64 bytes by default", function()
			assert.are.equal(string.rep("x", 64), Util.Sanitize(string.rep("x", 100)))
		end)

		it("caps at maxBytes", function()
			assert.are.equal("abc", Util.Sanitize("abcdef", 3))
			assert.are.equal("abc", Util.Sanitize("abc", 3))
		end)

		it("never splits a UTF-8 character", function()
			-- "é" is 2 bytes (C3 A9), "€" is 3 bytes (E2 82 AC).
			assert.are.equal("a", Util.Sanitize("aé", 2))
			assert.are.equal("aé", Util.Sanitize("aé", 3))
			assert.are.equal("a", Util.Sanitize("a€", 2))
			assert.are.equal("a", Util.Sanitize("a€", 3))
			assert.are.equal("a€", Util.Sanitize("a€b", 4))
			assert.are.equal("", Util.Sanitize("€", 2))
		end)

		it("trims whitespace exposed by the cut", function()
			assert.are.equal("ab", Util.Sanitize("ab cd", 3))
		end)
	end)

	describe("NewRateLimiter", function()
		local clock, limiter

		before_each(function()
			clock = helpers.clock()
			limiter = Util.NewRateLimiter({ capacity = 3, perSecond = 0.5, now = clock.now })
		end)

		it("allows a full burst, then refuses", function()
			assert.is_true(limiter:Allow("a"))
			assert.is_true(limiter:Allow("a"))
			assert.is_true(limiter:Allow("a"))
			assert.is_false(limiter:Allow("a"))
		end)

		it("refills continuously over time", function()
			for _ = 1, 3 do
				limiter:Allow("a")
			end
			clock.advance(1) -- half a token
			assert.is_false(limiter:Allow("a"))
			clock.advance(1) -- one token in total
			assert.is_true(limiter:Allow("a"))
			assert.is_false(limiter:Allow("a"))
		end)

		it("never refills beyond capacity", function()
			limiter:Allow("a")
			clock.advance(1000)
			for _ = 1, 3 do
				assert.is_true(limiter:Allow("a"))
			end
			assert.is_false(limiter:Allow("a"))
		end)

		it("keeps keys independent", function()
			for _ = 1, 3 do
				limiter:Allow("a")
			end
			assert.is_false(limiter:Allow("a"))
			assert.is_true(limiter:Allow("b"))
		end)

		it("prunes only buckets that are full again", function()
			limiter:Allow("a")
			for _ = 1, 3 do
				limiter:Allow("b")
			end
			clock.advance(2) -- "a" is full again, "b" has one token
			limiter:Prune()
			assert.is_nil(limiter.buckets.a)
			assert.truthy(limiter.buckets.b)

			-- A pruned key starts with a full bucket.
			for _ = 1, 3 do
				assert.is_true(limiter:Allow("a"))
			end
			assert.is_false(limiter:Allow("a"))
		end)
	end)

	describe("Cluster", function()
		local function pt(name, x, y, instance)
			return { name = name, x = x, y = y, instance = instance or 0 }
		end

		local function names(groups)
			local out = {}
			for i, group in ipairs(groups) do
				local list = {}
				for _, p in ipairs(group) do
					list[#list + 1] = p.name
				end
				out[i] = table.concat(list, ",")
			end
			return out
		end

		it("returns no groups for no points", function()
			assert.are.same({}, Util.Cluster({}, 500))
		end)

		it("groups points within the radius and keeps far ones apart", function()
			local groups = Util.Cluster({ pt("a", 0, 0), pt("b", 300, 400), pt("c", 2000, 0) }, 500)
			assert.are.same({ "a,b", "c" }, names(groups))
		end)

		it("includes a point exactly on the radius", function()
			assert.are.same({ "a,b" }, names(Util.Cluster({ pt("a", 0, 0), pt("b", 0, 500) }, 500)))
		end)

		it("never groups points on different instances", function()
			local groups = Util.Cluster({ pt("a", 0, 0, 0), pt("b", 0, 0, 1) }, 500)
			assert.are.same({ "a", "b" }, names(groups))
		end)

		it("does not chain through members", function()
			local groups = Util.Cluster({ pt("a", 0, 0), pt("b", 400, 0), pt("c", 800, 0) }, 500)
			assert.are.same({ "a,b", "c" }, names(groups))
		end)

		it("keeps input order inside and across groups", function()
			local groups = Util.Cluster({ pt("a", 0, 0), pt("far", 5000, 0), pt("b", 10, 0), pt("near", 5010, 0) }, 500)
			assert.are.same({ "a,b", "far,near" }, names(groups))
		end)
	end)
end)
