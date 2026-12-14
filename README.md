# Forever Crafting Stations

A light WoW: Forever addon for camp crafting stations.
When you place a Tanning Rack, Spinning Wheel, Loom, Master Forge or any other tier 2 or tier 3 camp object, players on your faction who run the addon see it on their map.
They can ask to join your group to use it, and you can invite them automatically or with one click.

## Features

- **Automatic sharing:** placing a station shares it with your faction, with its zone and about how long it has left.
- **Map pins:** every shared station shows on the world map (zone, continent and Azeroth views) and the minimap, with watched types framed in gold.
  Hide or show them in one click with the anvil button in the world map's top-left corner, or right-click the minimap button. Click a pin to ask for an invite, or shift-click to set a waypoint.
- **Station Board** (minimap button, or `/fcs`): search by station, zone or player, filter to the types you watch, and join or set a waypoint from the list.
- **Watch list:** pick the station types you care about. You get a quiet alert when one appears in your zone. By default it watches the stations your professions use.
- **Invites:** asking sends a request to the owner. Their addon invites you (automatically by default), and yours accepts that invite only. Joining the owner's group moves you to their layer.
  When the owner's party is full, it becomes a raid so more players can join, and turns back into a party when 5 or fewer remain.
- **Thanks and tips:** after using a station you can thank the owner, and optionally tip them through the trade window (you still click Trade yourself). Owners' thanks counts show on the Board and map.

## Commands

| Command | What it does |
|---|---|
| `/fcs` | Open the Station Board |
| `/fcs settings` | Open the settings (or right-click the minimap button) |
| `/fcs share on\|off` | Share the stations you place |
| `/fcs report <station>` | Share a station the addon did not detect |
| `/fcs remove` | Stop sharing your current station |
| `/fcs block <name>` / `/fcs unblock <name>` | Hide or show a player's stations |

## Privacy and limits

- Only players on your faction with the addon see your station. Nothing is shared from dungeons, raids or battlegrounds.
- Invites are rate-limited, and you can block anyone.
- The game allows about one layer change every 5 minutes, so joining a group may take a moment to move you.

## Development

1. `powershell -File scripts/fetch-libs.ps1` downloads the libraries into `Libs/`.
2. `powershell -File scripts/link-addon.ps1` links the repo into `_forever_\Interface\AddOns`.
3. In game, `/reload` after changes. Debug builds add `/fcs probe`, `/fcs debug`, `/fcs dump` and `/fcs sim`.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the design and [docs/RELEASING.md](docs/RELEASING.md) for publishing.

## License

MIT
