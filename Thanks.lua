-- Thanks: players thank a station owner after using the station.
-- The owner counts one thanks per player they invited, and shares the total
-- in their announcements so others can see who shares reliably.
local _, ns = ...

local Util = ns.Util

local Thanks = {}
ns.Thanks = Thanks

local THANKS_WINDOW = 2 * 60 * 60 -- seconds after an invite in which a thanks still counts

-- Owner side -------------------------------------------------------------------

local invited = {} -- [name key] = { stationId, at } for players we invited this session

ns:RegisterEvent("FCS_INVITED", function(name, stationId)
	invited[Util.NameKey(name)] = { stationId = stationId, at = GetServerTime() }
end)

-- Count a thanks only from a player we invited to that station, once per invite.
ns:RegisterEvent("FCS_MESSAGE", function(sender, msg, distribution)
	if msg.type ~= "T" or distribution ~= "WHISPER" then
		return
	end
	local key = Util.NameKey(sender)
	local invite = invited[key]
	if not invite or invite.stationId ~= msg.id or GetServerTime() - invite.at > THANKS_WINDOW then
		ns:Log("thanks: ignored from %s for %s", sender, tostring(msg.id))
		return
	end
	invited[key] = nil
	ns.charDB.thanks = math.min((ns.charDB.thanks or 0) + 1, ns.Protocol.THANKS_MAX)
	local def = ns.Data.Get(msg.id)
	ns:Print(
		("%s thanked you for your %s (%d thanks so far)."):format(
			sender,
			def and def.name or tostring(msg.id),
			ns.charDB.thanks
		)
	)
end)

-- The player's thanks total, as shared in announcements.
function Thanks:Count()
	return ns.charDB and ns.charDB.thanks or 0
end
