# Forever Crafting Stations

A light WoW: Forever addon that shares camp crafting stations (Tanning Rack, Spinning Wheel, Loom, Master Forge and the other tier 2 and tier 3 camp objects).
When you place one, other addon users on your faction see it on the map and can join your group to use it.

## Development

1. `powershell -File scripts/fetch-libs.ps1` downloads the libraries into `Libs/`.
2. `powershell -File scripts/link-addon.ps1` links the repo into `_forever_\Interface\AddOns`.
3. In game, `/reload` after changes.

Releases are built by the BigWigs packager from annotated `v*` tags.
The changelog is generated from commit messages.

## License

MIT
