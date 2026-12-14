local helpers = require("helpers")
local InviteMachine = helpers.load("InviteMachine.lua").InviteMachine

describe("InviteMachine requester", function()
	local clock, req

	before_each(function()
		clock = helpers.clock()
		req = InviteMachine.NewRequester({ now = clock.now })
	end)

	it("keeps one pending request at a time", function()
		assert.is_true(req:Request("Owner", "forge"))
		assert.are.same({ owner = "Owner", stationId = "forge", sentAt = 1000 }, req:Pending())
		local ok, reason = req:Request("Other", "anvil")
		assert.is_false(ok)
		assert.are.equal("pending", reason)
		assert.are.same({ false, "invalid" }, { InviteMachine.NewRequester({ now = clock.now }):Request(" ", "x") })
		req:Cancel()
		assert.is_nil(req:Pending())
		assert.is_true(req:Request("Other", "anvil"))
	end)

	it("matches the owner across case, spacing and realm suffix", function()
		req:Request("First  Last", "forge")
		assert.is_nil(req:OnStatus("Someone", "full"))
		assert.are.equal("invited", req:OnStatus(" first last-SomeRealm ", "invited"))
		assert.are.equal("invited", req:Pending().status)
		assert.is_true(req:ShouldAccept("FIRST LAST-Realm"))
	end)

	it("clears the request on every failure code", function()
		for _, code in ipairs({ "full", "not_leader", "busy", "gone", "declined", "limit" }) do
			req:Request("Owner", "forge")
			assert.are.equal(code, req:OnStatus("owner", code))
			assert.is_nil(req:Pending())
		end
	end)

	it("ignores unknown codes and statuses with nothing pending", function()
		assert.is_nil(req:OnStatus("Owner", "invited"))
		req:Request("Owner", "forge")
		assert.is_nil(req:OnStatus("Owner", "bogus"))
		assert.is_nil(req:Pending().status)
	end)

	it("accepts once, only from the owner, before acceptWindow ends", function()
		req:Request("Owner", "forge")
		assert.is_false(req:ShouldAccept("Stranger"))
		assert.is_true(req:ShouldAccept("Owner"))
		assert.is_false(req:ShouldAccept("Owner"))

		req:Request("Owner", "forge")
		clock.advance(59)
		assert.is_true(req:ShouldAccept("Owner"))
		req:Request("Owner", "forge")
		clock.advance(60)
		assert.is_false(req:ShouldAccept("Owner"))
	end)

	it("times out without a reply at responseTimeout", function()
		req:Request("Owner", "forge")
		clock.advance(44)
		assert.is_nil(req:Tick())
		assert.truthy(req:Pending())
		clock.advance(1)
		assert.are.equal("timeout", req:Tick())
		assert.is_nil(req:Pending())
		assert.is_nil(req:Tick())
	end)

	it("waits for the invite after invited, then drops it silently", function()
		req:Request("Owner", "forge")
		req:OnStatus("Owner", "invited")
		clock.advance(59)
		assert.is_nil(req:Tick())
		assert.truthy(req:Pending())
		clock.advance(1)
		assert.is_nil(req:Tick())
		assert.is_nil(req:Pending())
	end)
end)

describe("InviteMachine owner", function()
	local clock, owner, ctx

	before_each(function()
		clock = helpers.clock()
		owner = InviteMachine.NewOwner({ now = clock.now })
		ctx = { myStationId = "forge", autoInvite = true, canInvite = true }
	end)

	it("invites or toasts depending on autoInvite", function()
		assert.are.equal("invite", owner:Evaluate("Req", "forge", ctx))
		ctx.autoInvite = false
		assert.are.equal("toast", owner:Evaluate("Req", "forge", ctx))
	end)

	it("checks blocked, gone, busy, not_leader, full, limit in that order", function()
		owner:RecordInvite("Req")
		ctx = { myStationId = "forge", blocked = true, inInstance = true, canInvite = false, partyFull = true }
		local expected = { "ignore", "gone", "busy", "not_leader", "full", "limit" }
		-- Each step lifts the reason for the previous answer.
		local steps = {
			{ "blocked", nil },
			{ "myStationId", "anvil" },
			{ "inInstance", nil },
			{ "canInvite", true },
			{ "partyFull", nil },
		}
		assert.are.equal(expected[1], owner:Evaluate("Req", "anvil", ctx))
		for i, step in ipairs(steps) do
			ctx[step[1]] = step[2]
			assert.are.equal(expected[i + 1], owner:Evaluate("Req", "anvil", ctx))
		end
	end)

	it("answers gone when no station or another station is live", function()
		assert.are.equal("gone", owner:Evaluate("Req", "anvil", ctx))
		ctx.myStationId = nil
		assert.are.equal("gone", owner:Evaluate("Req", nil, ctx))
	end)

	it("limits a requester until perRequesterCooldown passes", function()
		owner:RecordInvite("First Last-Realm")
		assert.are.equal("limit", owner:Evaluate("first  last", "forge", ctx))
		assert.are.equal("invite", owner:Evaluate("Other", "forge", ctx))
		clock.advance(119)
		assert.are.equal("limit", owner:Evaluate("FIRST LAST", "forge", ctx))
		clock.advance(1)
		assert.are.equal("invite", owner:Evaluate("First Last", "forge", ctx))
	end)

	it("limits everyone after windowLimit invites until the window slides", function()
		for i = 1, 8 do
			assert.are.equal("invite", owner:Evaluate("P" .. i, "forge", ctx))
			owner:RecordInvite("P" .. i)
			clock.advance(i == 1 and 100 or 1)
		end
		assert.are.equal("limit", owner:Evaluate("New", "forge", ctx))
		clock.advance(900 - 107 - 1)
		assert.are.equal("limit", owner:Evaluate("New", "forge", ctx))
		clock.advance(1)
		assert.are.equal("invite", owner:Evaluate("New", "forge", ctx))
	end)
end)
