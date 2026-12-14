-- Invite: asks station owners for a party invite and answers such requests.
-- WoW-facing. The pure state machines live in InviteMachine.lua; this file
-- wires them to addon whispers ("R" and "S"), party invites and toasts.
local addonName, ns = ...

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
		ns.MapPins.ClearWaypoint(entry)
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
	-- The GUID's position differs between client versions; find it by shape.
	local inviterGuid
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if type(value) == "string" and not isSecret(value) and value:find("^Player%-") then
			inviterGuid = value
			break
		end
	end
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
	-- Guide the player to the station with the map waypoint and arrow.
	ns.MapPins.SetWaypoint(entry)
end)

-- Leaving the group ends the joined station; drop its expiry reminder.
ns:RegisterEvent("GROUP_LEFT", function()
	if joinedEntry then
		ns.MapPins.ClearWaypoint(joinedEntry)
	end
	joinedEntry = nil
	if expiryTimer then
		expiryTimer:Cancel()
		expiryTimer = nil
	end
end)

-- Owner side -------------------------------------------------------------------
-- Answers "R" requests for the player's own station: auto-invites, or asks the
-- player with a toast, or replies with a status code ("S").

-- A raid lets many players share one station, so the overall cap is generous.
local owner = ns.InviteMachine.NewOwner({ now = GetTime, nameKey = Util.NameKey, windowLimit = 30 })

local TOAST_TIMEOUT = 30 -- seconds the "wants to join" toast stays up
local BLOCKED_GRACE = 5 -- seconds after an auto-invite in which a block is attributed to it

local autoInviteBlocked = false -- set for the session once the game blocks InviteUnit
local lastAutoInvite -- { name, stationId, at } of the last auto-invite, for the block fallback

local function stationNameById(stationId)
	local def = ns.Data.Get(stationId)
	return def and def.name or tostring(stationId)
end

local function stationIcon(stationId)
	local def = ns.Data.Get(stationId)
	if def and def.itemID and C_Item and C_Item.GetItemIconByID then
		return C_Item.GetItemIconByID(def.itemID)
	end
	return nil
end

-- The id of the player's own station while it is live, or nil.
local function liveStationId()
	local mine = ns.charDB and ns.charDB.myStation
	if mine and ns.db.settings.share and (mine.expiresAt or 0) > GetServerTime() then
		return mine.id
	end
	return nil
end

-- CanGroupInvite may be missing or conservative; leaders, assistants and
-- ungrouped players can always invite.
local function canInvite()
	if CanGroupInvite and CanGroupInvite() then
		return true
	end
	return not IsInGroup() or UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
end

-- Group size ------------------------------------------------------------------
-- A full party becomes a raid (when allowed) so more players can join, and goes
-- back to a party once 5 or fewer remain. Invites still waiting for an answer
-- count toward the size, so two quick requests cannot overfill a party.

local PARTY_SIZE, RAID_SIZE = 5, 40
local PENDING_INVITE_TTL = 60 -- seconds an unanswered invite still holds a spot

local pendingInvites = {} -- [name key] = GetTime() of the invite
local convertedToRaid = false -- we made the raid, so we may turn it back

local function inGroup(name)
	local unit = IsInRaid() and "raid" or "party"
	for i = 1, GetNumGroupMembers() do
		local memberName = UnitName(unit .. i)
		if memberName and not isSecret(memberName) and Util.SameName(memberName, name) then
			return true
		end
	end
	return false
end

-- Group members plus invites that may still be accepted.
local function expectedSize()
	local now, pending = GetTime(), 0
	for key, at in pairs(pendingInvites) do
		if now - at > PENDING_INVITE_TTL or inGroup(key) then
			pendingInvites[key] = nil
		else
			pending = pending + 1
		end
	end
	return math.max(GetNumGroupMembers(), 1) + pending
end

local function convert(toRaid)
	local fn = C_PartyInfo and (toRaid and C_PartyInfo.ConvertToRaid or C_PartyInfo.ConvertToParty)
	local ok = fn ~= nil and pcall(fn)
	if not ok then
		ns:Log("convert to %s failed", toRaid and "raid" or "party")
	end
	return ok
end

-- True when no one else can join: a full raid, or a full party that may not
-- become a raid.
local function canRaid()
	return ns.db.settings.raidWhenFull and IsInGroup() and UnitIsGroupLeader("player")
end

local function groupFull()
	local size = expectedSize()
	if IsInRaid() then
		return size >= RAID_SIZE
	end
	return size >= PARTY_SIZE and not canRaid()
end

-- Turn a full party into a raid right before inviting into it.
local function makeRoom(stationId)
	if IsInRaid() or expectedSize() < PARTY_SIZE or not canRaid() or not convert(true) then
		return
	end
	convertedToRaid = true
	ns:Print(
		("Your group is now a raid so more players can use your %s."):format(stationNameById(stationId))
			.. " It goes back to a party when 5 or fewer remain."
	)
end

-- Back to a party once our raid has room for everyone in one.
ns:RegisterEvent("GROUP_ROSTER_UPDATE", function()
	if not convertedToRaid then
		return
	end
	if not IsInRaid() then
		convertedToRaid = false
	elseif UnitIsGroupLeader("player") and expectedSize() <= PARTY_SIZE and convert(false) then
		convertedToRaid = false
		ns:Print("Your group is back to a party.")
	end
end)

ns:RegisterEvent("GROUP_LEFT", function()
	convertedToRaid = false
	for key in pairs(pendingInvites) do
		pendingInvites[key] = nil
	end
end)

local function sendInvite(name)
	if C_PartyInfo and C_PartyInfo.InviteUnit then
		return pcall(C_PartyInfo.InviteUnit, name)
	end
	return pcall(InviteUnit, name)
end

local function doInvite(name, stationId)
	makeRoom(stationId)
	local ok, err = sendInvite(name)
	if not ok then
		ns:Log("InviteUnit(%s) failed: %s", name, tostring(err))
	end
	owner:RecordInvite(name)
	pendingInvites[Util.NameKey(name)] = GetTime()
	ns:Fire("FCS_INVITED", name, stationId)
	ns.Comm:Whisper(name, { type = "S", code = "invited" })
	ns:Print(("Invited %s to use your %s."):format(name, stationNameById(stationId)))
end

-- Asks the player whether to invite the requester.
local function showRequestToast(name, stationId)
	local station = stationNameById(stationId)
	ns.Toast:Show({
		title = ("%s wants to join"):format(name),
		text = ("%s asked to use your %s. Invite them to your group?"):format(name, station),
		icon = stationIcon(stationId),
		buttons = {
			{
				text = "Invite",
				onClick = function()
					doInvite(name, stationId)
				end,
			},
			{
				text = "Decline",
				onClick = function()
					ns.Comm:Whisper(name, { type = "S", code = "declined" })
				end,
			},
		},
		timeout = TOAST_TIMEOUT,
		-- Timed out or closed: tell the requester instead of leaving them waiting.
		onUnanswered = function()
			ns.Comm:Whisper(name, { type = "S", code = "declined" })
		end,
		sound = ns.db.settings.alertSound and SOUNDKIT and SOUNDKIT.READY_CHECK or nil,
	})
end

ns:RegisterEvent("FCS_MESSAGE", function(sender, msg)
	if msg.type ~= "R" then
		return
	end
	local ctx = {
		myStationId = liveStationId(),
		autoInvite = ns.db.settings.autoInvite and not autoInviteBlocked,
		inInstance = (IsInInstance()) and true or false,
		canInvite = canInvite(),
		partyFull = groupFull(),
		blocked = ns.db.blocked[Util.NameKey(sender)] == true,
	}
	local decision = owner:Evaluate(sender, msg.id, ctx)
	if decision == "ignore" then
		return
	elseif decision == "invite" then
		lastAutoInvite = { name = sender, stationId = msg.id, at = GetTime() }
		doInvite(sender, msg.id)
	elseif decision == "toast" then
		showRequestToast(sender, msg.id)
	else
		ns.Comm:Whisper(sender, { type = "S", code = decision })
		ns:Log("Request from %s for %s: %s", sender, tostring(msg.id), decision)
	end
end)

-- The game may require a hardware click for InviteUnit. When it blocks our
-- auto-invite, switch to toasts for the session and re-offer the last request.
local function onActionBlocked(blockedAddon, functionName)
	if blockedAddon ~= addonName or type(functionName) ~= "string" or not functionName:find("InviteUnit") then
		return
	end
	if not autoInviteBlocked then
		autoInviteBlocked = true
		ns:Print("The game requires a click to invite. Requests will show an Invite button instead.")
	end
	local last = lastAutoInvite
	lastAutoInvite = nil
	if last and GetTime() - last.at < BLOCKED_GRACE then
		showRequestToast(last.name, last.stationId)
	end
end

ns:RegisterEvent("ADDON_ACTION_BLOCKED", onActionBlocked)
ns:RegisterEvent("ADDON_ACTION_FORBIDDEN", onActionBlocked)
