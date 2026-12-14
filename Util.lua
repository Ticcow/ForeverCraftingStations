-- Util: small pure helpers for names, untrusted text and rate limiting.
-- Uses no WoW API, so busted can test it outside the client.
local _, ns = ...

local Util = {}
ns.Util = Util

local DEFAULT_MAX_BYTES = 64

-- Strip leading and trailing whitespace. Non-strings become "".
function Util.Trim(s)
	if type(s) ~= "string" then
		return ""
	end
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Comparison key for a character name: "  Aria   Stormsong-Realm " -> "aria stormsong".
-- Bytes outside ASCII are kept as-is, so UTF-8 names stay intact.
function Util.NameKey(name)
	if type(name) ~= "string" then
		return ""
	end
	local base = name:gsub("%-.*$", "") -- drop "-Realm" (everything from the first "-")
	base = base:gsub("%s+", " ")
	return Util.Trim(base):lower()
end

function Util.SameName(a, b)
	return Util.NameKey(a) == Util.NameKey(b)
end

-- Make untrusted text safe to display: removes "|" (WoW escape sequences) and
-- control characters, trims, and caps it at maxBytes (default 64) without
-- splitting a UTF-8 character. Non-strings become "".
function Util.Sanitize(s, maxBytes)
	if type(s) ~= "string" then
		return ""
	end
	maxBytes = maxBytes or DEFAULT_MAX_BYTES
	s = Util.Trim((s:gsub("[|%c]", "")))
	if #s <= maxBytes then
		return s
	end
	-- Back off while the first dropped byte is a UTF-8 continuation byte
	-- (0x80-0xBF), so the cut lands before the lead byte of that character.
	local cut = math.max(maxBytes, 0)
	while cut > 0 do
		local nextByte = s:byte(cut + 1)
		if nextByte < 0x80 or nextByte > 0xBF then
			break
		end
		cut = cut - 1
	end
	return Util.Trim(s:sub(1, cut))
end

-- Token bucket rate limiter, one bucket per key.
-- Buckets start full and refill continuously at perSecond tokens per second,
-- up to capacity. now() returns the current time in seconds.
local RateLimiter = {}
RateLimiter.__index = RateLimiter

function Util.NewRateLimiter(opts)
	assert(type(opts) == "table" and type(opts.now) == "function", "NewRateLimiter needs opts.now")
	return setmetatable({
		capacity = opts.capacity or 1,
		perSecond = opts.perSecond or 1,
		now = opts.now,
		buckets = {}, -- [key] = { tokens = n, time = t }
	}, RateLimiter)
end

-- Bring a bucket up to date and return its current token count.
function RateLimiter:refill(bucket, now)
	local elapsed = math.max(now - bucket.time, 0)
	bucket.tokens = math.min(self.capacity, bucket.tokens + elapsed * self.perSecond)
	bucket.time = now
	return bucket.tokens
end

-- Spend one token for key. Returns true if one was available, false otherwise.
function RateLimiter:Allow(key)
	local now = self.now()
	local bucket = self.buckets[key]
	if not bucket then
		bucket = { tokens = self.capacity, time = now }
		self.buckets[key] = bucket
	end
	if self:refill(bucket, now) < 1 then
		return false
	end
	bucket.tokens = bucket.tokens - 1
	return true
end

-- Drop buckets that have refilled completely. A dropped key starts full again,
-- so this changes no outcome and only bounds memory.
function RateLimiter:Prune()
	local now = self.now()
	for key, bucket in pairs(self.buckets) do
		if self:refill(bucket, now) >= self.capacity then
			self.buckets[key] = nil
		end
	end
end

-- Group points ({ x, y, instance }, in yards) that lie close together.
-- Each point not yet grouped, in input order, starts a group and takes every later
-- ungrouped point on the same instance within radius of it. Grouping is not chained:
-- a point near a member but too far from the first point starts its own group.
-- Returns a list of groups in input order, each a list of points in input order.
function Util.Cluster(points, radius)
	local maxSq = radius * radius
	local grouped, groups = {}, {}
	for i, first in ipairs(points) do
		if not grouped[i] then
			grouped[i] = true
			local group = { first }
			for j = i + 1, #points do
				local p = points[j]
				if not grouped[j] and p.instance == first.instance then
					local dx, dy = p.x - first.x, p.y - first.y
					if dx * dx + dy * dy <= maxSq then
						grouped[j] = true
						group[#group + 1] = p
					end
				end
			end
			groups[#groups + 1] = group
		end
	end
	return groups
end
