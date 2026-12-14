-- Tip: give a station owner some gold through the normal trade window.
-- The addon asks for an amount, opens a trade with the owner and fills in the
-- gold. The player still clicks Trade to send it, so no money moves without
-- their own click, and the owner sees it like any other trade.
local _, ns = ...

local Util = ns.Util

local Tip = {}
ns.Tip = Tip

local POPUP = "FOREVERCRAFTINGSTATIONS_TIP"
local TRADE_TIMEOUT = 30 -- seconds to wait for the trade window to open
local TRADE_RANGE = 2 -- CheckInteractDistance index for trading

local pending -- { name, copper, at } while waiting for the trade window

local function stationName(entry)
	local def = ns.Data.Get(entry.id)
	return def and def.name or tostring(entry.id)
end

local function plainName(unit)
	local name = UnitName(unit)
	if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then
		return nil
	end
	return name
end

-- A unit token for the named player: the target, or a group member.
local function unitFor(name)
	if UnitExists("target") and Util.SameName(plainName("target"), name) then
		return "target"
	end
	local prefix = IsInRaid() and "raid" or "party"
	for i = 1, GetNumGroupMembers() do
		local unit = prefix .. i
		if Util.SameName(plainName(unit), name) then
			return unit
		end
	end
	return nil
end

-- Open a trade with the owner; the amount is filled in on TRADE_SHOW.
local function startTrade(entry, copper)
	local unit = unitFor(entry.owner)
	local reason
	if not unit then
		reason = ("Target %s to give them a tip."):format(entry.owner)
	elseif CheckInteractDistance and CheckInteractDistance(unit, TRADE_RANGE) == false then
		reason = ("Move closer to %s to trade them a tip."):format(entry.owner)
	end
	if reason then
		ns.Toast:Show({
			title = "Tip",
			text = reason,
			buttons = {
				{
					text = "Try again",
					onClick = function()
						startTrade(entry, copper)
					end,
				},
				{ text = "Cancel" },
			},
			timeout = 60,
		})
		return
	end
	pending = { name = entry.owner, copper = copper, at = GetTime() }
	InitiateTrade(unit)
end

StaticPopupDialogs[POPUP] = {
	text = "Tip %s for their %s:",
	button1 = "Tip",
	button2 = CANCEL,
	hasMoneyInputFrame = 1,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	OnShow = function(self)
		local input = self.moneyInputFrame or (self.GetMoneyInputFrame and self:GetMoneyInputFrame())
		if input then
			MoneyInputFrame_SetCopper(input, ns.db.tipCopper or 0)
		end
	end,
	OnAccept = function(self, entry)
		local input = self.moneyInputFrame or (self.GetMoneyInputFrame and self:GetMoneyInputFrame())
		local copper = input and MoneyInputFrame_GetCopper(input) or 0
		if copper <= 0 then
			return
		end
		if copper > GetMoney() then
			ns:Print("You don't have that much money.")
			return
		end
		ns.db.tipCopper = copper
		startTrade(entry, copper)
	end,
}

-- Ask how much to tip the entry's owner, then open a trade with them.
function Tip:Offer(entry)
	StaticPopup_Show(POPUP, entry.owner, stationName(entry), entry)
end

ns:RegisterEvent("TRADE_SHOW", function()
	local tip = pending
	pending = nil
	if not tip or GetTime() - tip.at > TRADE_TIMEOUT or not Util.SameName(plainName("NPC"), tip.name) then
		return
	end
	local money = GetCoinTextureString(tip.copper)
	if pcall(SetTradeMoney, tip.copper) then
		ns:Print(("Added %s to the trade. Click Trade to give it to %s."):format(money, tip.name))
	else
		ns:Print(("Enter %s in the trade window to tip %s."):format(money, tip.name))
	end
end)
