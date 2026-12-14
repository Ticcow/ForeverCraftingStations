-- Invite: asks station owners for a party invite and answers such requests.
-- WoW-facing. The pure state machines live in InviteMachine.lua; this file
-- wires them to addon whispers ("R" and "S"), party invites and toasts.
local _, ns = ...

local Util = ns.Util

local Invite = {}
ns.Invite = Invite

local TICK_INTERVAL = 5 -- seconds between two requester:Tick() calls
local MIN_TIME_LEFT = 60 -- do not ask for a station with less time left than this
local REJOIN_DELAY = 1 -- seconds between leaving a group and asking again

-- Shared helpers -------------------------------------------------------------

-- True when the value is a secret value (or the check itself fails).
local function isSecret(value)
	if type(issecretvalue) ~= "function" then
		return false
	end
	local ok, secret = pcall(issecretvalue, value)
	return not ok or secret == true
end

local function stationName(entry)
	local def = ns.Data.Get(entry.id)
	return def and def.name or tostring(entry.id)
end

local function leaveGroup()
	if C_PartyInfo and C_PartyInfo.LeaveParty then
		C_PartyInfo.LeaveParty()
	else
		LeaveParty()
	end
end

-- Requester side ---------------------------------------------------------------

local requester = ns.InviteMachine.NewRequester({ now = GetTime, nameKey = Util.NameKey })

local requestedEntry -- registry entry of the pending request
local ticker -- C_Timer ticker that expires the pending request
local joinedEntry -- entry whose owner's group we joined
local expiryTimer -- C_Timer that offers to leave once joinedEntry expires

-- Readable chat lines for status replies; %s is the owner.
local STATUS_TEXT = {
	invited = "%s is inviting you...",
	full = "%s's group is full.",
	not_leader = "%s can't invite right now (not the group leader).",
	busy = "%s is busy (in an instance).",
	gone = "%s's station is gone.",
	declined = "%s declined.",
	limit = "%s is getting a lot of requests. Try again in a couple of minutes.",
}

local function stopTickerIfIdle()
	if ticker and not requester:Pending() then
		ticker:Cancel()
		ticker = nil
	end
end

local function onTick()
	if requester:Tick() == "timeout" then
		ns:Fire("FCS_INVITE_STATE", "timeout", requestedEntry)
		ns:Print(("%s didn't answer."):format(requestedEntry.owner))
	end
	stopTickerIfIdle()
end

function Invite:Request(entry)
	if not entry or not entry.owner then
		return
	end
	if Util.SameName(entry.owner, UnitName("player")) then
		return
	end
	if (entry.expiresAt or 0) - GetServerTime() < MIN_TIME_LEFT then
		ns:Print("That station is about to expire.")
		return
	end
	if IsInGroup() then
		ns.Toast:Show({
			title = "Leave your group?",
			text = ("To use %s's %s, you need to join their group. Leave your current group and ask?"):format(
				entry.owner,
				stationName(entry)
			),
			buttons = {
				{
					text = "Leave & ask",
					onClick = function()
						leaveGroup()
						C_Timer.After(REJOIN_DELAY, function()
							Invite:Request(entry)
						end)
					end,
				},
				{ text = "Cancel" },
			},
		})
		return
	end
	local ok, reason = requester:Request(entry.owner, entry.id)
	if not ok then
		if reason == "pending" then
			ns:Print(("Already waiting for a reply from %s."):format(requester:Pending().owner))
		end
		return
	end
	ns.Comm:Whisper(entry.owner, { type = "R", id = entry.id })
	requestedEntry = entry
	ns:Fire("FCS_INVITE_STATE", "requested", entry)
	ns:Print(("Asked %s for an invite to use their %s."):format(entry.owner, stationName(entry)))
	if not ticker then
		ticker = C_Timer.NewTicker(TICK_INTERVAL, onTick)
	end
end

-- The pending request { owner, stationId, sentAt, status } and its entry, or nil.
function Invite:Pending()
	local pending = requester:Pending()
	if pending then
		return pending, requestedEntry
	end
end

function Invite:LeaveGroup()
	leaveGroup()
end

-- Offer to leave the group once the joined station has expired.
local function scheduleExpiry(entry)
	if expiryTimer then
		expiryTimer:Cancel()
	end
	local delay = math.max((entry.expiresAt or 0) - GetServerTime(), 0)
	expiryTimer = C_Timer.NewTimer(delay, function()
		expiryTimer = nil
		if joinedEntry ~= entry or not IsInGroup() then
			return
		end
		ns.Toast:Show({
			title = "Station expired",
			text = ("%s's %s has expired. Leave the group?"):format(entry.owner, stationName(entry)),
			buttons = {
				{ text = "Leave group", onClick = leaveGroup },
				{ text = "Stay" },
			},
		})
	end)
end

ns:RegisterEvent("FCS_MESSAGE", function(sender, msg)
	if msg.type ~= "S" then
		return
	end
	local entry = requestedEntry
	local result = requester:OnStatus(sender, msg.code)
	if not result then
		return
	end
	ns:Fire("FCS_INVITE_STATE", result, entry)
	ns:Print(STATUS_TEXT[result]:format(entry.owner))
	stopTickerIfIdle()
end)

-- The inviter name as a plain string from the GUID, or nil.
local function nameFromGuid(guid)
	if type(guid) ~= "string" or isSecret(guid) or not GetPlayerInfoByGUID then
		return nil
	end
	local name = select(6, GetPlayerInfoByGUID(guid))
	if type(name) ~= "string" or isSecret(name) then
		return nil
	end
	return name
end

ns:RegisterEvent("PARTY_INVITE_REQUEST", function(name, ...)
	if not ns.db.settings.autoAccept or not requester:Pending() then
		return
	end
	local inviterGuid = select(7, ...)
	local entry = requestedEntry
	local accept = type(name) == "string" and not isSecret(name) and requester:ShouldAccept(name)
	if not accept then
		local guidName = nameFromGuid(inviterGuid)
		accept = guidName ~= nil and requester:ShouldAccept(guidName)
	end
	if not accept then
		return
	end
	stopTickerIfIdle()
	AcceptGroup()
	StaticPopup_Hide("PARTY_INVITE")
	joinedEntry = entry
	ns:Fire("FCS_INVITE_STATE", "joined", entry)
	ns:Print(
		("Joined %s's group to use their %s. Your layer changes shortly"):format(entry.owner, stationName(entry))
			.. " (the game allows about one layer change every 5 minutes)."
	)
	scheduleExpiry(entry)
end)

-- Leaving the group ends the joined station; drop its expiry reminder.
ns:RegisterEvent("GROUP_LEFT", function()
	joinedEntry = nil
	if expiryTimer then
		expiryTimer:Cancel()
		expiryTimer = nil
	end
end)

-- Owner side -------------------------------------------------------------------
-- Added in a later PR: handles incoming "R" requests (ns.InviteMachine.NewOwner),
-- auto-invites or asks the owner with a toast, and replies with "S" codes.
