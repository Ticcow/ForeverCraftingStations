-- Comm: the faction addon channel, a paced send queue and (in a later PR) message receive.
-- WoW-facing. Messages are tables encoded by ns.Protocol; see docs/ARCHITECTURE.md.
local _, ns = ...

local Protocol = ns.Protocol

local Comm = {}
ns.Comm = Comm

local SEND_INTERVAL = 0.25 -- seconds between two sends
local QUEUE_CAP = 50 -- oldest message is dropped beyond this
local BROADCAST_TTL = 30 -- seconds a broadcast may wait for the channel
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

local function sendNow(item)
	local target = item.chatType == "CHANNEL" and channelNumber or item.target
	local result = C_ChatInfo.SendAddonMessage(Protocol.PREFIX, item.text, item.chatType, target)
	if not (result == nil or result == true or result == RESULT_SUCCESS) then
		ns:Log("comm: send %s to %s failed (%s)", item.text, tostring(target), tostring(result))
	end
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
	sendNow(item)
	C_Timer.After(SEND_INTERVAL, drain)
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
-- Added in a later PR: CHAT_MSG_ADDON decoding into ns.stations, FCS_MESSAGE,
-- replies to "Q" and /fcs sim. It uses Comm:GetChannel() to recognize the
-- faction channel and Comm:Whisper() for replies.
