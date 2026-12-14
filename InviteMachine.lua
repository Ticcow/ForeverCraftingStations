-- InviteMachine: pure state machines for station invite requests.
--
-- A requester whispers an owner ("R") to be invited into the owner's party, so
-- they share a layer and can use the station. The owner answers with a status
-- code ("S"): invited, full, not_leader, busy, gone, declined or limit.
--
-- Time windows are half-open: "within N seconds" means elapsed < N, so a
-- window has passed once exactly N seconds have elapsed.
local _, ns = ...

local InviteMachine = {}
ns.InviteMachine = InviteMachine

-- Status codes that end a request without an invite.
local FAILURES = { full = true, not_leader = true, busy = true, gone = true, declined = true, limit = true }

-- Comparison key for a character name: lowercase, trimmed, inner whitespace
-- collapsed, "-Realm" suffix dropped. Local so the module has no load-time
-- dependencies; callers may inject Util.NameKey through opts.nameKey.
local function nameKey(name)
	if type(name) ~= "string" then
		return ""
	end
	name = name:gsub("%-.*$", ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
	return name:lower()
end

-- Requester ----------------------------------------------------------------

local Requester = {}
Requester.__index = Requester

-- opts: now (required), acceptWindow = 60, responseTimeout = 45, nameKey.
function InviteMachine.NewRequester(opts)
	return setmetatable({
		now = opts.now,
		acceptWindow = opts.acceptWindow or 60,
		responseTimeout = opts.responseTimeout or 45,
		nameKey = opts.nameKey or nameKey,
		pending = nil,
	}, Requester)
end

-- Starts a request. Returns true, or false and a reason ("invalid", "pending").
function Requester:Request(owner, stationId)
	if self.nameKey(owner) == "" then
		return false, "invalid"
	end
	if self.pending then
		return false, "pending"
	end
	self.pending = { owner = owner, stationId = stationId, sentAt = self.now(), status = nil }
	return true
end

-- The pending request { owner, stationId, sentAt, status }, or nil.
function Requester:Pending()
	return self.pending
end

function Requester:Cancel()
	self.pending = nil
end

function Requester:isOwner(name)
	return self.pending ~= nil and self.nameKey(name) == self.nameKey(self.pending.owner)
end

-- Handles a status reply. Returns the code when it applies to the pending
-- request ("invited" keeps it pending; failures clear it), otherwise nil.
function Requester:OnStatus(sender, code)
	if not self:isOwner(sender) then
		return nil
	end
	if code == "invited" then
		self.pending.status = code
		return code
	elseif FAILURES[code] then
		self.pending = nil
		return code
	end
	return nil
end

-- True once if the invite comes from the owner we asked within acceptWindow.
function Requester:ShouldAccept(inviterName)
	if not self:isOwner(inviterName) or self.now() - self.pending.sentAt >= self.acceptWindow then
		return false
	end
	self.pending = nil
	return true
end

-- Expires the pending request. Returns "timeout" when the owner never
-- answered within responseTimeout. An "invited" request whose invite never
-- arrived is dropped silently once acceptWindow passes.
function Requester:Tick()
	local pending = self.pending
	if not pending then
		return nil
	end
	local elapsed = self.now() - pending.sentAt
	if pending.status == nil and elapsed >= self.responseTimeout then
		self.pending = nil
		return "timeout"
	elseif pending.status == "invited" and elapsed >= self.acceptWindow then
		self.pending = nil
	end
	return nil
end

-- Owner ----------------------------------------------------------------------

local Owner = {}
Owner.__index = Owner

-- opts: now (required), perRequesterCooldown = 120, windowLimit = 8, window = 900, nameKey.
function InviteMachine.NewOwner(opts)
	return setmetatable({
		now = opts.now,
		cooldown = opts.perRequesterCooldown or 120,
		windowLimit = opts.windowLimit or 8,
		window = opts.window or 900,
		nameKey = opts.nameKey or nameKey,
		lastInvite = {}, -- [nameKey] = time of the last invite
		recent = {}, -- invite times within window, oldest first
	}, Owner)
end

-- Drops invite records that no longer count toward either limit.
function Owner:prune()
	local now = self.now()
	while self.recent[1] and now - self.recent[1] >= self.window do
		table.remove(self.recent, 1)
	end
	for key, at in pairs(self.lastInvite) do
		if now - at >= self.cooldown then
			self.lastInvite[key] = nil
		end
	end
end

-- Decides how to answer a request. ctx: { myStationId, autoInvite, inInstance,
-- canInvite, partyFull, blocked }. Returns "ignore" (no reply), a failure
-- status code, "invite" or "toast" (ask the owner). Does not record anything.
function Owner:Evaluate(requester, stationId, ctx)
	if ctx.blocked then
		return "ignore"
	elseif ctx.myStationId == nil or stationId ~= ctx.myStationId then
		return "gone"
	elseif ctx.inInstance then
		return "busy"
	elseif not ctx.canInvite then
		return "not_leader"
	elseif ctx.partyFull then
		return "full"
	end
	self:prune()
	if self.lastInvite[self.nameKey(requester)] or #self.recent >= self.windowLimit then
		return "limit"
	end
	return ctx.autoInvite and "invite" or "toast"
end

-- Records an invite sent to requester, for both limits.
function Owner:RecordInvite(requester)
	self:prune()
	local now = self.now()
	self.lastInvite[self.nameKey(requester)] = now
	table.insert(self.recent, now)
end
