-- Thanks: players thank a station owner after using the station.
-- The owner counts one thanks per player they invited, and shares the total
-- in their announcements so others can see who shares reliably.
local _, ns = ...

local Util = ns.Util

local Thanks = {}
ns.Thanks = Thanks

-- Thanks and tips are paused for now: no prompts, no counting, no counts shown.
-- Flip to true to bring them back (Tip.lua is only reached from the thanks toast).
Thanks.ENABLED = false

local THANKS_WINDOW = 2 * 60 * 60 -- seconds after an invite in which a thanks still counts

-- Owner side -------------------------------------------------------------------

local invited = {} -- [name key] = { stationId, at } for players we invited this session

ns:RegisterEvent("FCS_INVITED", function(name, stationId)
	if not Thanks.ENABLED then
		return
	end
	invited[Util.NameKey(name)] = { stationId = stationId, at = GetServerTime() }
end)

-- Count a thanks only from a player we invited to that station, once per invite.
ns:RegisterEvent("FCS_MESSAGE", function(sender, msg, distribution)
	if not Thanks.ENABLED or msg.type ~= "T" or distribution ~= "WHISPER" then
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
		("%s thanked you for your %s (%d so far)."):format(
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

-- "Thanked N times" for tooltips, or nil when an owner has no thanks yet.
function Thanks.Label(count)
	count = tonumber(count) or 0
	if not Thanks.ENABLED or count < 1 then
		return nil
	end
	return count == 1 and "Thanked once" or ("Thanked %d times"):format(count)
end

-- Requester side ---------------------------------------------------------------
-- After using someone's station, offer to thank them: when the crafting window
-- closes while in their group, or when leaving their group, whichever is first.

local PROMPT_DELAY = 10 -- seconds in the group before closing a crafting window counts as done
local PROMPT_TIMEOUT = 60 -- seconds the thanks toast stays up

local joined -- entry whose owner's group we joined
local joinedAt -- GetTime() when we joined
local prompted = {} -- [station key] = true once offered
local thanked = {} -- [station key] = true once sent

-- One placement of one owner's station.
local function stationKey(entry)
	return Util.NameKey(entry.owner) .. ":" .. tostring(entry.expiresAt)
end

local function stationName(entry)
	local def = ns.Data.Get(entry.id)
	return def and def.name or tostring(entry.id)
end

-- Whisper a thanks to the entry's owner, once per placement.
function Thanks:Send(entry)
	local key = stationKey(entry)
	if thanked[key] then
		return
	end
	thanked[key] = true
	ns.Comm:Whisper(entry.owner, { type = "T", id = entry.id })
	ns:Print(("You thanked %s for their %s."):format(entry.owner, stationName(entry)))
end

local function stationIcon(entry)
	local def = ns.Data.Get(entry.id)
	if def and def.itemID and C_Item and C_Item.GetItemIconByID then
		return C_Item.GetItemIconByID(def.itemID)
	end
end

local function prompt(entry)
	local key = stationKey(entry)
	if prompted[key] or thanked[key] then
		return
	end
	prompted[key] = true
	ns.Toast:Show({
		title = "Thank the owner?",
		text = ("%s shared their %s with you. Send them a thanks?"):format(entry.owner, stationName(entry)),
		icon = stationIcon(entry),
		buttons = {
			{
				text = "Thanks",
				onClick = function()
					Thanks:Send(entry)
				end,
			},
			{
				text = "Thanks + tip",
				onClick = function()
					Thanks:Send(entry)
					ns.Tip:Offer(entry)
				end,
			},
		},
		timeout = PROMPT_TIMEOUT,
	})
end

ns:RegisterEvent("FCS_INVITE_STATE", function(state, entry)
	if Thanks.ENABLED and state == "joined" and entry then
		joined, joinedAt = entry, GetTime()
	end
end)

ns:RegisterEvent("TRADE_SKILL_CLOSE", function()
	if joined and IsInGroup() and GetTime() - joinedAt >= PROMPT_DELAY then
		prompt(joined)
	end
end)

ns:RegisterEvent("GROUP_LEFT", function()
	if joined then
		prompt(joined)
		joined = nil
	end
end)
