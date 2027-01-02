# Changelog

What changes for an extension or a repo that uses this one (docs/extensions.md). The extension
API is the integer in `STATION_API`; it goes up only when something below breaks an extension,
and that entry says how to migrate. Tags `vX.Y.Z` name commits; they are never moved.

## Unreleased

### Added (station API 1)
- Extensions: `personal/extensions.txt`, `station ext fetch|check|list|verify|remove`, the lock
  `personal/extensions.lock` with the exported extensions in `personal/extensions/`, the bootstrap
  step `extensions` (after `tailnet`), the journal for removal, the checks in `station verify`.
- `station ext fetch --file <list>`: a repo that has this one as a submodule keeps its list.
- The stick paths keep the lock: `station stick` fetches, `prepare-stick.sh` checks before the
  wipe, `update-stick.sh` keeps a stick whose extensions the new repo's API does not accept.
- `examples/extensions/hello` (the test fixture) and `examples/extensions/office-box`.
- `tools/ext-test.sh`, run by CI; `tools/vm-test.sh` applies, removes and re-applies the fixture.
