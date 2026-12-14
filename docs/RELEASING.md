# Releasing

Releases are built and uploaded by the BigWigs packager in `.github/workflows/release.yml` when an annotated `v*` tag is pushed.
The changelog is generated from commit messages, so PR titles use Conventional Commit form and no one edits a changelog file by hand.

## One-time CurseForge setup

1. Sign in at https://authors.curseforge.com and create a project.
   Game: World of Warcraft. Categories: Professions, Map & Minimap. License: MIT.
   Add a 400x400 logo, the summary and the description from `docs/curseforge-description.md`, and the GitHub repo as the source link.
2. Leave "Package all commits" off. Uploads come only from tagged releases.
3. Copy the project ID into `ForeverCraftingStations.toc` as `## X-Curse-Project-ID: <id>` (in a PR).
4. Create an API token at https://authors.curseforge.com/#/settings/api-tokens (signed in, open your avatar menu, then API Tokens).
   Save it in the GitHub repo under Settings > Secrets and variables > Actions as `CF_API_TOKEN`.

The release workflow fails with a clear error if the token or the project ID is missing.
The first upload waits for CurseForge review, which can take a day or more.

## Cutting a release

1. Make sure `main` is green.
2. Tag it: `git tag -a v0.1.0-beta.1 -m v0.1.0-beta.1` and `git push origin v0.1.0-beta.1`.
   Tags containing `alpha` or `beta` go to those CurseForge channels; plain `vX.Y.Z` is a release.
3. Watch the Release workflow in GitHub Actions. To retry, run it manually with the tag name.

## Before the first public release

Run these in game on a debug build (the repo linked with `scripts/link-addon.ps1`):

- `/console scriptErrors 1`, then `/reload`: no Lua errors.
- `/fcs probe`: every line PASS or an expected INFO. Record the output in `docs/probe-results.md`.
- `/fcs debug on`, place a real station: the cast and the item drop are logged, the station is shared, and the pin appears.
- `/fcs sim 5`: pins on the map and minimap, rows on the board, search, filters and the type picker work, waypoints set, and pins vanish at expiry.
- Channel `/1` is still General after logging in.
- With a second player: Join, auto-invite, auto-accept, the layer change, using the station, and Leave Group.
