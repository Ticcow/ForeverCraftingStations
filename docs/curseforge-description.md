# CurseForge project text

## Summary (one line)

Find live camp crafting stations (Tanning Rack, Spinning Wheel, Loom, Master Forge...) on the map and join the owner's group in one click.

## Description

**Forever Crafting Stations** helps you find the camp crafting stations other players have placed in WoW: Forever.

Stations like the Tanning Rack and Spinning Wheel last about 15 minutes, and each player can place one only once an hour.
When you need one, this addon shows you where the live ones are.

**What it does**

- When you place a tier 2 or tier 3 camp object, it is shared with players on your faction who run the addon.
- Shared stations appear on your world map and minimap.
- The Station Board (click the minimap button, or type `/fcs`) lists them, with search and a watch list of the types you care about.
- Click **Join** and the owner's addon invites you, and yours accepts the invite. Joining their group moves you to their layer so you can use the station.
- Owners invite automatically by default. You can switch to a one-click Invite button in the settings.
- A full party becomes a raid so more than 5 players can share a station, and turns back into a party when 5 or fewer remain.

**Light by design**

No libraries beyond LibStub, CallbackHandler and HereBeDragons, no constant background work, and only a few small messages per station.

**Privacy**

Every camp object you place is shared automatically with addon users on your faction, including your character name and its location.
There is no setting to turn this off, but `/fcs remove` takes down your current station.
Nothing is shared from instances, and you can block any player at any time.

Commands: `/fcs`, `/fcs settings`, `/fcs report <station>`, `/fcs remove`, `/fcs block <name>`.
