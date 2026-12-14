# Architecture

Forever Crafting Stations (FCS) shares tier 2 and tier 3 camp objects in WoW: Forever.
The client is Interface 16001 with the Mainline (retail 12.x) API, including secret values and no combat log for addons.
`GetRealmName()` returns "" and layer IDs are not readable, so nothing here depends on realms or layers.

## Conventions

- Every file starts with `local addonName, ns = ...` (or `local _, ns = ...`) and publishes one table on `ns`, for example `ns.Util`.
- Pure modules (`Util`, `Data`, `Protocol`, `Registry`, `PlacementDetector`, `InviteMachine`) use no WoW API, at load time or later.
  Time and game lookups are injected through constructor options, so busted tests them with `tests/helpers.lua`.
- WoW-facing modules use `ns:RegisterEvent(event, fn)` for game events and `ns:Fire("FCS_NAME", ...)` / `ns:RegisterEvent("FCS_NAME", fn)` for internal messages (see `Core.lua`).
- `FCS_READY` fires once after saved variables load and the player logs in. Use it, not `PLAYER_LOGIN`, to start a module.
- `ns:Log(fmt, ...)` writes a debug line. It is a no-op unless `Debug.lua` (stripped from release builds) replaces it.
- Times sent between players are `GetServerTime()` seconds. Local timers use `C_Timer`.
- No `OnUpdate` handlers. Timers run only while there is something to time.
- UI follows the WoW Classic look: dialog-box borders and backgrounds or `BasicFrameTemplateWithInset`, gold `GameFontNormal` headers, white `GameFontHighlight` text, red `UIPanelButtonTemplate` buttons, `InputBoxTemplate` inputs, tooltip-style toasts.
- Lua 5.1, tabs, StyLua-formatted, luacheck clean. New WoW globals go in `.luacheckrc` `read_globals`.

## Module contracts

### Util (pure)

- `Util.Trim(s)`.
- `Util.NameKey(name)`: comparison key for a character name. Lowercase, trimmed, inner whitespace collapsed (names can be "FirstName Surname"). A `-Realm` suffix is dropped.
- `Util.SameName(a, b)`: `NameKey(a) == NameKey(b)`.
- `Util.Sanitize(s, maxBytes)`: removes `|` and control characters, trims, and caps the length without splitting a UTF-8 character. Non-strings become "".
- `Util.NewRateLimiter{ capacity, perSecond, now }`: token bucket per key. `:Allow(key)` returns true and spends a token, or false. `:Prune()` drops full buckets.

### Data (pure)

- `Data.STATIONS`: array of `{ id, name, profession, tier, skill, kind, itemID, ttl }`.
  `id` is a stable lowercase string used on the wire (for example `"tanning_rack"`).
  `kind` is `"station"` (gates recipes), `"utility"` or `"unknown"`.
  `itemID` may be nil. `ttl` is the seconds a placed object lasts (900 by default).
- `Data.PROFESSIONS`: ordered profession names.
- `Data.Get(id)`, `Data.ByItem(itemID)`, `Data.ByName(name)` (case-insensitive), `Data.BySpell(spellID)`.
- `Data.AddSpellID(id, spellID)`: records a placement spell learned at runtime.
- `Data.ForProfession(profession)`: defs of one profession.

### Protocol (pure)

- `Protocol.PREFIX = "FCStations"`, `Protocol.VERSION = 1`.
- Messages are tables: `{ type = "A", id, mapID, x, y, expiresAt, thanks, subzone }`, `{ type = "X", id }`, `{ type = "Q" }`, `{ type = "R", id }`, `{ type = "S", code }`, `{ type = "T", id }`.
  `x` and `y` are 0..1 and travel as integers 0..9999.
- `Protocol.Encode(msg)` returns a string of at most 255 bytes.
- `Protocol.Decode(text, opts)` returns `msg` or `nil, reason`.
  `opts.now` is the current server time. `opts.isZoneMap(mapID)` is optional.
- `Protocol.STATUS`: set of reply codes `invited`, `full`, `not_leader`, `busy`, `gone`, `declined`, `limit`.

### Registry (pure)

- `Registry.New{ now, cap = 300, blocked = {}, onChange }`.
- Entries: `{ owner, ownerKey, id, mapID, x, y, expiresAt, subzone }`, one per owner.
- `:Upsert(owner, msg)`, `:Remove(owner)`, `:Get(owner)`, `:Prune()`, `:Count()`, `:All()`.
- `:Query{ text, ids, kind, mapID }` returns entries sorted with `mapID` matches first, then most time left.
- `:Serialize()` and `:Load(list)` for saved variables.

### PlacementDetector (pure)

- `PlacementDetector.New{ now, window = 2, onPlacement }`.
- `:SetCounts(counts)` sets the baseline station-item counts (`[id] = n`).
- `:OnCast(spellID, spellName)` and `:OnCounts(counts)` may arrive in either order.
  A placement fires `onPlacement(id, spellID)` when a cast that matches a station (by spell ID or name) and a drop in that station's item count happen within `window` seconds.

### InviteMachine (pure)

- `InviteMachine.NewRequester{ now, acceptWindow = 60, responseTimeout = 45 }`.
- `InviteMachine.NewOwner{ now, perRequesterCooldown = 120, windowLimit = 8, window = 900 }`.
  Details are in `InviteMachine.lua`.

## Wire protocol

Addon messages use prefix `FCStations`.
Fields are separated by `|`, and the first field is the protocol version.

| Message | Channel | Meaning |
|---|---|---|
| `1\|A\|id\|mapID\|x\|y\|expiresAt\|thanks\|subzone` | faction channel, or whisper reply to `Q` | Station placed; `thanks` is the owner's thanks count (0-99999) |
| `1\|X\|id` | faction channel | Station removed |
| `1\|Q` | faction channel | Asks owners to whisper their live station |
| `1\|R\|id` | whisper | Invite request |
| `1\|S\|code` | whisper | Reply to a request |
| `1\|T\|id` | whisper | Thanks from a player the owner invited to station `id` |

The owner of a station is always the sender name supplied by the game, never a field in the message.

## Runtime wiring

These shared objects and messages connect the WoW-facing modules.

- `ns.stations`: the `Registry` instance, created by `Comm.lua` on `FCS_READY` with `now = GetServerTime`, `blocked = ns.db.blocked`, and an `onChange` that fires `FCS_STATIONS_CHANGED`.
  It is loaded from `ns.charDB.cache` on ready and saved back on `PLAYER_LOGOUT`.
  Other modules read it only inside handlers that run after `FCS_READY`.
- `ns.Comm:Broadcast(msg)` sends an encoded message on the faction channel; `ns.Comm:Whisper(target, msg)` sends one by addon whisper.
  Every decoded message from another player fires `FCS_MESSAGE(sender, msg, distribution)`.
  `Comm.lua` itself handles `A`, `X` and `Q`; `Invite.lua` handles `R` and `S`.
- `Detect.lua` owns the player's own station in `ns.charDB.myStation` (`{ id, mapID, x, y, expiresAt, subzone }`) and fires `FCS_MY_STATION_CHANGED` when it is set or cleared.
- `ns.db.watch` is the watch list (`[stationId] = true`). Whoever changes it fires `FCS_WATCH_CHANGED`.
- `ns.MapPins.SetWaypoint(entry)` sets and super-tracks a waypoint to a registry entry (used by pins and the board).
- `Invite.lua` fires `FCS_INVITED(name, stationId)` when the owner invites a requester; `Thanks.lua` only counts thanks from those players.
- `ns.Invite:Request(entry)` asks the entry's owner for an invite. `Invite.lua` fires `FCS_INVITE_STATE(state, entry)` so the board can show progress.
- `ns.Toast:Show{ title, text, icon, buttons = { { text, onClick } }, timeout, sound, onUnanswered }` shows the shared toast. `onUnanswered` runs when it times out or is closed without a button click.
- `FCS_TOGGLE_BOARD` opens or closes the Station Board.
