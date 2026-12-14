local helpers = require("helpers")

describe("Protocol", function()
	local Protocol
	local NOW = 1000000
	local opts = { now = NOW }

	before_each(function()
		Protocol = helpers.loadAll({ "Util.lua", "Data.lua", "Protocol.lua" }).Protocol
	end)

	local function announce(overrides)
		local msg = {
			type = "A",
			id = "tanning_rack",
			mapID = 1429,
			x = 0.4231,
			y = 0.6578,
			expiresAt = NOW + 900,
			thanks = 0,
			subzone = "Goldshire",
		}
		for k, v in pairs(overrides or {}) do
			msg[k] = v
		end
		return msg
	end

	local function rejects(text, reason, decodeOpts)
		local msg, why = Protocol.Decode(text, decodeOpts or opts)
		assert.is_nil(msg)
		assert.are.equal(reason, why)
	end

	describe("round trips", function()
		it("encodes and decodes every message type", function()
			local cases = {
				{ announce(), "1|A|tanning_rack|1429|4231|6578|1000900|0|Goldshire" },
				{ { type = "X", id = "loom" }, "1|X|loom" },
				{ { type = "Q" }, "1|Q" },
				{ { type = "R", id = "anvil" }, "1|R|anvil" },
				{ { type = "S", code = "not_leader" }, "1|S|not_leader" },
				{ { type = "T", id = "loom" }, "1|T|loom" },
			}
			for _, case in ipairs(cases) do
				local text = Protocol.Encode(case[1])
				assert.are.equal(case[2], text)
				assert.are.same(case[1], Protocol.Decode(text, opts))
			end
		end)

		it("keeps an empty subzone as an empty trailing field", function()
			local msg = announce()
			msg.subzone = nil
			local text = Protocol.Encode(msg)
			assert.are.equal("1|A|tanning_rack|1429|4231|6578|1000900|0|", text)
			assert.are.equal("", Protocol.Decode(text, opts).subzone)
		end)

		it("strips escape sequences from the subzone so it stays one field", function()
			local text = Protocol.Encode(announce({ subzone = "|cffff0000Red|r Hill|Hh" }))
			assert.are.equal("1|A|tanning_rack|1429|4231|6578|1000900|0|cffff0000Redr HillHh", text)
			assert.are.equal("cffff0000Redr HillHh", Protocol.Decode(text, opts).subzone)
		end)

		it("errors on an unknown type", function()
			assert.has_error(function()
				Protocol.Encode({ type = "Z" })
			end)
		end)
	end)

	describe("coordinates", function()
		it("rounds to the nearest 1/10000 and clamps to 0..9999", function()
			local function coords(x, y)
				return Protocol.Encode(announce({ x = x, y = y })):match("^1|A|[^|]+|%d+|(%d+)|(%d+)|")
			end
			assert.are.same({ "1235", "1234" }, { coords(0.12346, 0.12344) })
			assert.are.same({ "9999", "0" }, { coords(1, -0.5) })
			assert.are.same({ "9999", "0" }, { coords(1.7, 0) })
		end)
	end)

	describe("length", function()
		it("caps a long UTF-8 subzone at 32 bytes without splitting a character", function()
			-- Byte 32 is the lead byte of the 16th "ë", so the cut lands at 31 bytes.
			local text = Protocol.Encode(announce({ subzone = "a" .. string.rep("ë", 100) }))
			assert.is_true(#text <= Protocol.MAX_BYTES)
			local subzone = Protocol.Decode(text, opts).subzone
			assert.are.equal("a" .. string.rep("ë", 15), subzone)
		end)

		it("rejects input over 255 bytes", function()
			rejects("1|Q" .. string.rep("|", 300), "length")
		end)
	end)

	describe("rejects malformed input", function()
		local base = "1|A|tanning_rack|1429|4231|6578|"

		it("rejects bad envelopes", function()
			rejects(nil, "type")
			rejects(42, "type")
			rejects("", "version")
			rejects("2|Q", "version")
			rejects("1|Z", "type")
			rejects("1|A", "fields")
			rejects(base .. "1000900|0", "fields")
			rejects(base .. "1000900|0|Goldshire|extra", "fields")
			rejects("1|Q|", "fields")
			rejects("1|X", "fields")
		end)

		it("rejects unknown station ids", function()
			rejects("1|A|teleporter|1429|4231|6578|1000900|0|", "id")
			rejects("1|X|Tanning_Rack", "id")
			rejects("1|R|", "id")
		end)

		it("rejects bad map IDs", function()
			local bad = { "0", "-1", "1.5", "abc", "", "0x10", "1e3", " 14", "123456789012" }
			for _, mapID in ipairs(bad) do
				rejects("1|A|tanning_rack|" .. mapID .. "|4231|6578|1000900|0|", "mapID")
			end
		end)

		it("rejects maps that isZoneMap refuses", function()
			local function isZoneMap(mapID)
				return mapID == 1429
			end
			rejects("1|A|tanning_rack|947|4231|6578|1000900|0|", "zone", { now = NOW, isZoneMap = isZoneMap })
			assert.truthy(Protocol.Decode(base .. "1000900|0|", { now = NOW, isZoneMap = isZoneMap }))
		end)

		it("rejects out-of-range coordinates", function()
			rejects("1|A|tanning_rack|1429|10000|6578|1000900|0|", "coords")
			rejects("1|A|tanning_rack|1429|4231|-1|1000900|0|", "coords")
			rejects("1|A|tanning_rack|1429|42.5|6578|1000900|0|", "coords")
		end)

		it("rejects expiry times in the past or too far ahead", function()
			rejects(base .. (NOW - 1) .. "|0|", "expiresAt")
			rejects(base .. (NOW + 900 + 61) .. "|0|", "expiresAt")
			rejects(base .. "soon|0|", "expiresAt")
			assert.truthy(Protocol.Decode(base .. NOW .. "|0|", opts))
			assert.truthy(Protocol.Decode(base .. (NOW + 960) .. "|0|", opts))
		end)

		it("rejects bad thanks counts", function()
			rejects(base .. "1000900|-1|", "thanks")
			rejects(base .. "1000900|100000|", "thanks")
			rejects(base .. "1000900|lots|", "thanks")
			rejects(base .. "1000900||", "thanks")
			assert.are.equal(99999, Protocol.Decode(base .. "1000900|99999|", opts).thanks)
		end)

		it("rejects thanks for unknown stations", function()
			rejects("1|T|teleporter", "id")
			rejects("1|T", "fields")
		end)

		it("rejects unknown status codes", function()
			rejects("1|S|ok", "code")
			rejects("1|S|", "code")
		end)

		it("strips control characters from a decoded subzone", function()
			local msg = Protocol.Decode(base .. "1000900|0|Gold\27shire\n", opts)
			assert.are.equal("Goldshire", msg.subzone)
		end)
	end)
end)
