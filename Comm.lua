-- Comm: the faction addon channel, a paced send queue and message receive.
-- WoW-facing. Messages are tables encoded by ns.Protocol; see docs/ARCHITECTURE.md.
local _, ns = ...

local Protocol = ns.Protocol

local Comm = {}
ns.Comm = Comm

local SEND_INTERVAL = 0.25 -- seconds between two sends
local QUEUE_CAP = 50 -- oldest message is dropped beyond this
local BROADCAST_TTL = 120 -- seconds a broadcast may wait for the channel (longer than a slow join)
local THROTTLE_BACKOFF = 1.5 -- seconds to wait after the server throttles us
local MAX_RETRIES = 5 -- throttled sends of one message before it is dropped
local JOIN_POLL = 2 -- seconds between checks for the world channels
local JOIN_TIMEOUT = 30 -- join anyway after this many seconds

-- SendAddonMessage returns an Enum.SendAddonMessageResult (0 = success) on newer
-- clients, a boolean on older ones and nothing on the oldest.
local RESULT_SUCCESS = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success or 0

local channelName -- "FCSnetA" or "FCSnetH", set on FCS_READY
local channelNumber -- the channel's number, nil while not joined
local readyFired = false
local queue = {} -- { text, chatType, target, queuedAt }, oldest first
local draining = false

C_ChatInfo.RegisterAddonMessagePrefix(Protocol.PREFIX)

-- Channel ------------------------------------------------------------------

-- Keep the channel out of every chat window. The function moved between client versions.
local function hideFromChatFrames()
	for i = 1, NUM_CHAT_WINDOWS or 10 do
		local chatFrame = _G["ChatFrame" .. i]
		if chatFrame then
			if ChatFrame_RemoveChannel then
				ChatFrame_RemoveChannel(chatFrame, channelName)
			elseif ChatFrameUtil and ChatFrameUtil.RemoveChannel then
				ChatFrameUtil.RemoveChannel(chatFrame, channelName)
			elseif chatFrame.RemoveChannel then
				chatFrame:RemoveChannel(channelName)
			end
		end
	end
end

local startDrain -- defined with the queue below

-- Look up the channel number again. Channel numbers shift when other channels
-- are joined or left, so this runs on CHANNEL_UI_UPDATE and before each send.
local function resolveChannel()
	if not channelName then
		return
	end
	local id = GetChannelName(channelName)
	channelNumber = (type(id) == "number" and id > 0) and id or nil
	if not channelNumber then
		return
	end
	if not readyFired then
		readyFired = true
		hideFromChatFrames()
		ns:Log("comm: joined %s as channel %d", channelName, channelNumber)
		ns:Fire("FCS_COMM_READY")
	end
	startDrain()
end

local function joinChannel()
	ns:Log("comm: joining %s", channelName)
	local join = JoinTemporaryChannel or JoinChannelByName
	join(channelName)
	hideFromChatFrames()
	resolveChannel() -- usually still 0 here; CHANNEL_UI_UPDATE resolves it later
end

-- Join only after the world channels exist, so the faction channel never takes
-- slot 1. Poll every JOIN_POLL seconds and give up waiting after JOIN_TIMEOUT.
local function scheduleJoin()
	local elapsed = 0
	C_Timer.NewTicker(JOIN_POLL, function(ticker)
		elapsed = elapsed + JOIN_POLL
		local worldID = GetChannelName(1)
		if (type(worldID) == "number" and worldID > 0) or elapsed >= JOIN_TIMEOUT then
			ticker:Cancel()
			joinChannel()
		end
	end)
end

-- Send queue ---------------------------------------------------------------

-- Throttle results: the message was not sent and can be retried later.
local RESULTS = Enum and Enum.SendAddonMessageResult or {}
local THROTTLED = {}
for _, key in ipairs({ "AddonMessageThrottle", "ChannelThrottle" }) do
	if RESULTS[key] then
		THROTTLED[RESULTS[key]] = true
	end
end

-- Send one message. Returns false when the server throttled it.
local function sendNow(item)
	local target = item.chatType == "CHANNEL" and channelNumber or item.target
	local result = C_ChatInfo.SendAddonMessage(Protocol.PREFIX, item.text, item.chatType, target)
	if result == nil or result == true or result == RESULT_SUCCESS then
		return true
	end
	ns:Log("comm: send %s to %s failed (%s)", item.text, tostring(target), tostring(result))
	return not THROTTLED[result]
end

-- Remove and return the oldest sendable message. Whispers always go out;
-- broadcasts wait for the channel and are dropped once older than BROADCAST_TTL.
local function takeNext()
	local now = GetTime()
	local i = 1
	while i <= #queue do
		local item = queue[i]
		if item.chatType ~= "CHANNEL" or channelNumber then
			return table.remove(queue, i)
		elseif now - item.queuedAt > BROADCAST_TTL then
			ns:Log("comm: dropped stale broadcast %s", item.text)
			table.remove(queue, i)
		else
			i = i + 1
		end
	end
end

-- Send one message, then wait SEND_INTERVAL before the next. Chained timers
-- run only while there is something to send; the chain stops when idle.
local function drain()
	resolveChannel()
	local item = takeNext()
	if not item then
		draining = false
		return
	end
	if sendNow(item) then
		C_Timer.After(SEND_INTERVAL, drain)
		return
	end
	-- Throttled: put it back at the front and slow down.
	item.retries = (item.retries or 0) + 1
	if item.retries <= MAX_RETRIES then
		table.insert(queue, 1, item)
	end
	C_Timer.After(THROTTLE_BACKOFF, drain)
end

function startDrain()
	if not draining then
		draining = true
		drain()
	end
end

local function enqueue(chatType, target, msg)
	if #queue >= QUEUE_CAP then
		local dropped = table.remove(queue, 1)
		ns:Log("comm: queue full, dropped %s", dropped.text)
	end
	table.insert(queue, { text = Protocol.Encode(msg), chatType = chatType, target = target, queuedAt = GetTime() })
	startDrain()
end

-- Public API -----------------------------------------------------------------

-- Send a message table on the faction channel. Queued until the channel is joined.
function Comm:Broadcast(msg)
	enqueue("CHANNEL", nil, msg)
end

-- Send a message table to one player by addon whisper.
function Comm:Whisper(target, msg)
	enqueue("WHISPER", target, msg)
end

-- True once the faction channel is joined.
function Comm:IsReady()
	return channelNumber ~= nil
end

-- The faction channel's name and current number (nil while not joined).
function Comm:GetChannel()
	return channelName, channelNumber
end

ns:RegisterEvent("FCS_READY", function()
	channelName = "FCSnet" .. (UnitFactionGroup("player") == "Horde" and "H" or "A")
	resolveChannel() -- already joined after a /reload
	if not channelNumber then
		scheduleJoin()
	end
end)

ns:RegisterEvent("CHANNEL_UI_UPDATE", resolveChannel)

-- Receive --------------------------------------------------------------------
-- Decodes CHAT_MSG_ADDON into ns.stations, answers "Q" with our own station and
-- fires FCS_MESSAGE for every decoded message (Invite.lua handles "R" and "S").

local Util, Data = ns.Util, ns.Data

local PRUNE_INTERVAL = 15 -- seconds between registry prunes while it has entries
local Q_REPLY_COOLDOWN = 60 -- seconds between two "Q" replies to the same asker
local LIMITER_PRUNE_EVERY = 100 -- received messages between rate limiter prunes
local ZONE_MAP_TYPE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

local limiter = Util.NewRateLimiter({ capacity = 6, perSecond = 0.2, now = GetTime })
local receivedCount = 0
local lastReply = {} -- [name key] = GetTime() of our last "Q" reply
local pruneTicker
local queried = false
local notFoundPattern -- Lua pattern built from ERR_CHAT_PLAYER_NOT_FOUND_S

-- True if any of the values is a secret value (unreadable to addons on this client).
local function anySecret(...)
	if not issecretvalue then
		return false
	end
	for i = 1, select("#", ...) do
		if issecretvalue((select(i, ...))) then
			return true
		end
	end
	return false
end

local function isZoneMap(mapID)
	local info = C_Map.GetMapInfo(mapID)
	return info ~= nil and info.mapType == ZONE_MAP_TYPE
end

-- Drop expired rate limiter buckets and "Q" reply cooldowns to bound memory.
local function pruneLimits()
	limiter:Prune()
	local now = GetTime()
	for key, at in pairs(lastReply) do
		if now - at >= Q_REPLY_COOLDOWN then
			lastReply[key] = nil
		end
	end
end

-- Registry prune ticker: runs only while the registry has entries.
local function updatePruneTicker()
	local count = ns.stations and ns.stations:Count() or 0
	if count > 0 and not pruneTicker then
		pruneTicker = C_Timer.NewTicker(PRUNE_INTERVAL, function()
			ns.stations:Prune()
			pruneLimits()
			updatePruneTicker()
		end)
	elseif count == 0 and pruneTicker then
		pruneTicker:Cancel()
		pruneTicker = nil
	end
end

-- Whisper our live station back to someone who sent "Q", at most once per minute.
local function answerQuery(sender)
	local mine = ns.charDB.myStation
	if not ns.db.settings.share or type(mine) ~= "table" or (mine.expiresAt or 0) <= GetServerTime() then
		return
	end
	local key = Util.NameKey(sender)
	local now = GetTime()
	if lastReply[key] and now - lastReply[key] < Q_REPLY_COOLDOWN then
		return
	end
	lastReply[key] = now
	Comm:Whisper(sender, {
		type = "A",
		id = mine.id,
		mapID = mine.mapID,
		x = mine.x,
		y = mine.y,
		expiresAt = mine.expiresAt,
		thanks = ns.charDB.thanks,
		subzone = mine.subzone,
	})
end

-- Rate limit, decode, validate and dispatch one message from another player.
-- Every message passes through here, simulated ones included.
local function process(sender, text, distribution)
	if not ns.stations then
		return -- before FCS_READY
	end
	receivedCount = receivedCount + 1
	if receivedCount % LIMITER_PRUNE_EVERY == 0 then
		pruneLimits()
	end
	if not limiter:Allow(Util.NameKey(sender)) then
		ns:Log("comm: rate limited %s", sender)
		return
	end
	local msg, reason = Protocol.Decode(text, { now = GetServerTime(), isZoneMap = isZoneMap })
	if not msg then
		ns:Log("comm: dropped %s from %s (%s)", text, sender, tostring(reason))
		return
	end
	if msg.type == "A" then
		ns.stations:Upsert(sender, msg)
	elseif msg.type == "X" then
		local entry = ns.stations:Get(sender)
		if entry and entry.id == msg.id then
			ns.stations:Remove(sender)
		end
	elseif msg.type == "Q" then
		answerQuery(sender)
	end
	ns:Fire("FCS_MESSAGE", sender, msg, distribution)
end

-- True if a CHANNEL message came from our faction channel. Accept when either the
-- channel name or number matches, or when neither field is usable.
local function isOurChannel(localID, name)
	local ourName, ourNumber = Comm:GetChannel()
	local nameUsable = type(name) == "string" and name ~= ""
	local idUsable = type(localID) == "number" and localID > 0
	if not nameUsable and not idUsable then
		return true
	end
	return (nameUsable and ourName ~= nil and name:lower() == ourName:lower()) or (idUsable and localID == ourNumber)
end

ns:RegisterEvent("CHAT_MSG_ADDON", function(prefix, text, distribution, sender, _, _, localID, name)
	if anySecret(prefix, text, sender) or prefix ~= Protocol.PREFIX then
		return
	end
	if Util.SameName(sender, UnitName("player")) then
		return
	end
	if distribution == "CHANNEL" and (anySecret(localID, name) or not isOurChannel(localID, name)) then
		return
	end
	process(sender, text, distribution)
end)

-- Saved items are untrusted: keep only well-formed entries for known stations.
local function validCacheItem(item)
	return type(item) == "table"
		and Data.Get(item.id) ~= nil
		and type(item.mapID) == "number"
		and item.mapID >= 1
		and type(item.x) == "number"
		and item.x >= 0
		and item.x <= 1
		and type(item.y) == "number"
		and item.y >= 0
		and item.y <= 1
end

-- Registered at file load so ns.stations exists before later modules' FCS_READY handlers run.
ns:RegisterEvent("FCS_READY", function()
	ns.stations = ns.Registry.New({
		now = GetServerTime,
		blocked = ns.db.blocked,
		onChange = function()
			updatePruneTicker()
			ns:Fire("FCS_STATIONS_CHANGED")
		end,
	})
	local cached = {}
	for _, item in ipairs(type(ns.charDB.cache) == "table" and ns.charDB.cache or {}) do
		if validCacheItem(item) then
			table.insert(cached, item)
		end
	end
	ns.stations:Load(cached)
end)

ns:RegisterEvent("PLAYER_LOGOUT", function()
	if ns.stations then
		ns.charDB.cache = ns.stations:Serialize()
	end
end)

-- Ask owners already in the channel to whisper their live stations, once per session.
ns:RegisterEvent("FCS_COMM_READY", function()
	if not queried then
		queried = true
		Comm:Broadcast({ type = "Q" })
	end
end)

-- "No player named 'X' is currently playing." means X logged off: forget their station.
ns:RegisterEvent("CHAT_MSG_SYSTEM", function(text)
	if not ns.stations or type(ERR_CHAT_PLAYER_NOT_FOUND_S) ~= "string" or anySecret(text) then
		return
	end
	if not notFoundPattern then
		local escaped = ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
		notFoundPattern = "^" .. escaped:gsub("%%%%s", "(.+)") .. "$"
	end
	local name = type(text) == "string" and text:match(notFoundPattern)
	if name then
		ns.stations:Remove(name)
	end
end)

--@debug@
-- /fcs sim [n | clear]: inject n fake announcements (default 40) through process(),
-- bypassing only the own-sender and channel checks. Stations are spread over every
-- zone in the world, with a crowded spot next to the player and a few elsewhere so
-- map and minimap grouping can be seen. "clear" removes them again.
local SIM_PREFIX = "Simtest"
local simCount = 0

local function zoneMaps()
	local zones, seen = {}, {}
	local function addZonesOf(mapID)
		local children = C_Map.GetMapChildrenInfo and C_Map.GetMapChildrenInfo(mapID, Enum.UIMapType.Zone, true)
		for _, info in ipairs(children or {}) do
			if not seen[info.mapID] and ns.ZoneMapID(info.mapID) == info.mapID then
				seen[info.mapID] = true
				zones[#zones + 1] = info.mapID
			end
		end
	end
	local continents = C_Map.GetMapChildrenInfo and C_Map.GetMapChildrenInfo(947, Enum.UIMapType.Continent)
	for _, info in ipairs(continents or {}) do
		addZonesOf(info.mapID)
	end
	-- Without an Azeroth map, use the player's own continent.
	if #zones == 0 then
		local mapID = C_Map.GetBestMapForUnit("player")
		local info = mapID and C_Map.GetMapInfo(mapID)
		while info and info.mapType and info.mapType > Enum.UIMapType.Continent do
			info = C_Map.GetMapInfo(info.parentMapID)
		end
		if info then
			addZonesOf(info.mapID)
		end
	end
	return zones
end

-- One map unit per yard on mapID, for placing stations a set distance apart.
local function unitsPerYard(mapID)
	local HBD = LibStub("HereBeDragons-2.0", true)
	local width = HBD and HBD:GetZoneSize(mapID)
	return (width and width > 0) and 1 / width or 0.0002
end

-- Station types to simulate: the starred ones, so they all show on the map.
local function simTypes()
	local shown, picked = {}, {}
	for _, def in ipairs(Data.STATIONS) do
		if def.tier >= ns.MinTier() then
			shown[#shown + 1] = def
			if ns.db.watch[def.id] or ns.db.settings.showAllOnMap then
				picked[#picked + 1] = def
			end
		end
	end
	return #picked > 0 and picked or shown
end

local function clamp(v)
	return math.max(0.02, math.min(0.98, v))
end

local function simAnnounce(def, mapID, x, y)
	simCount = simCount + 1
	local info = C_Map.GetMapInfo(mapID)
	local text = Protocol.Encode({
		type = "A",
		id = def.id,
		mapID = mapID,
		x = clamp(x),
		y = clamp(y),
		expiresAt = GetServerTime() + math.random(120, 900),
		subzone = info and info.name or "Simulated",
	})
	process(SIM_PREFIX .. simCount, text, "CHANNEL")
end

local function simClear()
	local removed = 0
	for _, entry in ipairs(ns.stations:Query({})) do
		if tostring(entry.owner):find("^" .. SIM_PREFIX) then
			ns.stations:Remove(entry.owner)
			removed = removed + 1
		end
	end
	simCount = 0
	ns:Print(("sim: removed %d simulated stations"):format(removed))
end

ns:RegisterSlash("sim", "simulate n stations around the world, or 'clear' (debug)", function(rest)
	if Util.Trim(rest) == "clear" then
		simClear()
		return
	end
	local n = math.max(1, math.min(150, tonumber(rest) or 40))
	local zones = zoneMaps()
	local px, py, here = ns.PlayerZonePosition()
	if #zones == 0 and not here then
		ns:Print("sim: no zone maps found")
		return
	end
	local types = simTypes()
	local function pick()
		return types[math.random(#types)]
	end
	-- A crowded spot: count stations within about 150 yards of x, y.
	local function crowd(mapID, x, y, count)
		local spread = 150 * unitsPerYard(mapID)
		for _ = 1, count do
			simAnnounce(pick(), mapID, x + (math.random() - 0.5) * 2 * spread, y + (math.random() - 0.5) * 2 * spread)
		end
		return count
	end

	local placed = 0
	if here then
		placed = placed + crowd(here, px, py, math.min(n, 6))
	end
	for _ = 1, 3 do
		if placed < n and #zones > 0 then
			local zone = zones[math.random(#zones)]
			placed = placed + crowd(zone, 0.3 + math.random() * 0.4, 0.3 + math.random() * 0.4, math.min(n - placed, 5))
		end
	end
	while placed < n and #zones > 0 do
		simAnnounce(pick(), zones[math.random(#zones)], 0.15 + math.random() * 0.7, 0.15 + math.random() * 0.7)
		placed = placed + 1
	end
	ns:Print(
		("sim: %d stations over %d zones (crowds near you and in 3 other zones). /fcs sim clear removes them."):format(
			placed,
			#zones
		)
	)
end)
--@end-debug@
