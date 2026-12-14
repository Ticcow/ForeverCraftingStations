-- MinimapButton: the round button on the minimap edge, via LibDBIcon-1.0.
-- Left-click opens the Station Board, right-click the settings. It can be
-- dragged around the minimap and hidden in the settings, and minimap button
-- collectors pick it up like any other LibDBIcon button.
local addonName, ns = ...

local ICON = "Interface\\Icons\\Trade_BlackSmithing"

local function counts()
	local live, watched = 0, 0
	if ns.stations and ns.stations.Query then
		for _, entry in ipairs(ns.stations:Query({})) do
			live = live + 1
			if ns.db.watch[entry.id] then
				watched = watched + 1
			end
		end
	end
	return live, watched
end

local function onClick(_, button)
	if button == "RightButton" then
		ns.Settings:Open()
	else
		ns:Fire("FCS_TOGGLE_BOARD")
	end
end

local function onTooltipShow(tooltip)
	local live, watched = counts()
	tooltip:AddLine("Forever Crafting Stations", 1, 0.82, 0)
	tooltip:AddLine(("%d stations shared, %d you watch"):format(live, watched), 1, 1, 1)
	tooltip:AddLine("Left-click: Station Board", 0.6, 0.6, 0.6)
	tooltip:AddLine("Right-click: Settings", 0.6, 0.6, 0.6)
	tooltip:AddLine("Drag: move around the minimap", 0.6, 0.6, 0.6)
end

local function apply()
	local icon = LibStub("LibDBIcon-1.0", true)
	if not icon then
		return
	end
	ns.db.minimapIcon.hide = not ns.db.settings.minimapButton
	if ns.db.minimapIcon.hide then
		icon:Hide(addonName)
	else
		icon:Show(addonName)
	end
end

ns:RegisterEvent("FCS_READY", function()
	local ldb = LibStub("LibDataBroker-1.1", true)
	local icon = LibStub("LibDBIcon-1.0", true)
	if not (ldb and icon) then
		ns:Log("MinimapButton: LibDataBroker-1.1 or LibDBIcon-1.0 not found")
		return
	end
	local launcher = ldb:NewDataObject(addonName, {
		type = "launcher",
		label = "Forever Crafting Stations",
		icon = ICON,
		OnClick = onClick,
		OnTooltipShow = onTooltipShow,
	})
	ns.db.minimapIcon.hide = not ns.db.settings.minimapButton
	icon:Register(addonName, launcher, ns.db.minimapIcon)
end)

ns:RegisterEvent("FCS_SETTINGS_CHANGED", function(key)
	if key == "minimapButton" then
		apply()
	end
end)
