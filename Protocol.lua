-- Protocol: encodes and validates the addon messages players exchange.
-- Pure module: no WoW API is used here. Everything decoded is untrusted input.
-- The wire format is documented in docs/ARCHITECTURE.md ("Wire protocol").
local _, ns = ...

local Util, Data = ns.Util, ns.Data

local Protocol = {}
ns.Protocol = Protocol

Protocol.PREFIX = "FCStations"
Protocol.VERSION = 1
Protocol.MAX_BYTES = 255 -- addon message size limit
Protocol.SUBZONE_MAX = 32 -- bytes

-- Reply codes for "S" messages.
Protocol.STATUS = {
	invited = true,
	full = true,
	not_leader = true,
	busy = true,
	gone = true,
	declined = true,
	limit = true,
}

-- Seconds of clock skew tolerated beyond a station's ttl.
local EXPIRY_SLACK = 60
local COORD_SCALE = 10000
local COORD_MAX = COORD_SCALE - 1
Protocol.THANKS_MAX = 99999

-- Exact field count per message type, version and type included.
local FIELD_COUNT = { A = 9, X = 3, Q = 2, R = 3, S = 3, T = 3 }

-- 0..1 -> integer 0..9999, rounded to nearest and clamped.
local function encodeCoord(v)
	local n = math.floor((tonumber(v) or 0) * COORD_SCALE + 0.5)
	return math.max(0, math.min(COORD_MAX, n))
end

-- Strict integer parse: optional minus sign and digits only (no hex, exponent or spaces).
-- At most 10 digits, so every accepted value is an exact integer well within a double.
local function parseInt(s)
	if type(s) ~= "string" or #s > 11 or not s:find("^%-?%d+$") then
		return nil
	end
	return tonumber(s)
end

-- Split on "|", keeping empty fields ("1|A||" has four fields).
local function split(text)
	local fields = {}
	for field in (text .. "|"):gmatch("([^|]*)|") do
		fields[#fields + 1] = field
	end
	return fields
end

-- Build the wire string for a message table. Errors on an unknown type.
function Protocol.Encode(msg)
	local kind = type(msg) == "table" and msg.type or nil
	assert(FIELD_COUNT[kind], "Protocol.Encode: unknown message type " .. tostring(kind))
	local fields = { tostring(Protocol.VERSION), kind }
	if kind == "A" then
		fields[3] = tostring(msg.id)
		fields[4] = tostring(math.floor(msg.mapID))
		fields[5] = tostring(encodeCoord(msg.x))
		fields[6] = tostring(encodeCoord(msg.y))
		fields[7] = tostring(math.floor(msg.expiresAt))
		fields[8] = tostring(math.max(0, math.min(Protocol.THANKS_MAX, math.floor(tonumber(msg.thanks) or 0))))
		fields[9] = Util.Sanitize(msg.subzone, Protocol.SUBZONE_MAX)
	elseif kind == "X" or kind == "R" or kind == "T" then
		fields[3] = tostring(msg.id)
	elseif kind == "S" then
		fields[3] = tostring(msg.code)
	end
	local text = table.concat(fields, "|")
	assert(#text <= Protocol.MAX_BYTES, "Protocol.Encode: message too long")
	return text
end

-- Field validation for "A" messages. Returns the message or nil, reason.
local function decodeAnnounce(f, opts)
	local def = Data.Get(f[3])
	if not def then
		return nil, "id"
	end
	local mapID = parseInt(f[4])
	if not mapID or mapID < 1 then
		return nil, "mapID"
	end
	if opts.isZoneMap and not opts.isZoneMap(mapID) then
		return nil, "zone"
	end
	local x, y = parseInt(f[5]), parseInt(f[6])
	if not x or not y or x < 0 or y < 0 or x > COORD_MAX or y > COORD_MAX then
		return nil, "coords"
	end
	local now = opts.now
	local expiresAt = parseInt(f[7])
	if not expiresAt or expiresAt < now or expiresAt > now + def.ttl + EXPIRY_SLACK then
		return nil, "expiresAt"
	end
	local thanks = parseInt(f[8])
	if not thanks or thanks < 0 or thanks > Protocol.THANKS_MAX then
		return nil, "thanks"
	end
	return {
		type = "A",
		id = def.id,
		mapID = mapID,
		x = x / COORD_SCALE,
		y = y / COORD_SCALE,
		expiresAt = expiresAt,
		thanks = thanks,
		subzone = Util.Sanitize(f[9], Protocol.SUBZONE_MAX),
	}
end

-- Parse and validate an untrusted wire string.
-- opts.now: current server time in seconds (required for "A").
-- opts.isZoneMap(mapID): optional check that mapID is a zone map.
-- Returns the message table, or nil and a short reason.
function Protocol.Decode(text, opts)
	opts = opts or {}
	if type(text) ~= "string" then
		return nil, "type"
	end
	if #text > Protocol.MAX_BYTES then
		return nil, "length"
	end
	local f = split(text)
	if f[1] ~= tostring(Protocol.VERSION) then
		return nil, "version"
	end
	local kind = f[2]
	if not FIELD_COUNT[kind] then
		return nil, "type"
	end
	if #f ~= FIELD_COUNT[kind] then
		return nil, "fields"
	end
	if kind == "A" then
		assert(type(opts.now) == "number", "Protocol.Decode: opts.now is required")
		return decodeAnnounce(f, opts)
	elseif kind == "Q" then
		return { type = "Q" }
	elseif kind == "S" then
		if not Protocol.STATUS[f[3]] then
			return nil, "code"
		end
		return { type = "S", code = f[3] }
	end
	-- "X", "R" and "T" carry only a station id.
	local def = Data.Get(f[3])
	if not def then
		return nil, "id"
	end
	return { type = kind, id = def.id }
end
