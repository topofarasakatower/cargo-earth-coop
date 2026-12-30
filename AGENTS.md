# Cargo Earth Co-op project guidance

## Architecture and invariants

- The BeamMP server plugin is the portable, single-file Lua module at `coop/server/CargoEarthCoop/main.lua`.
- `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` handles client events and local projections; `coop_protocol.lua` sanitizes network-safe job data.
- A co-op job has one server-owned ID, stage and revision. Clients simulate it in their own Cargo Earth career; the server coordinates membership and transitions.
- Wallets, cars, garage, progression and career saves remain personal and local. The server issues stable per-member grants; never send a player's balance or career state to the server.
- Keep solo behavior and the existing local `core.takeJob` path unchanged. Shared completion must not pay the full contract locally; only the member's server grant is posted, using its grant ID for economy idempotency.
- Client-reported physical milestones are not cheat-proof evidence. Do not describe the protocol as authoritative proof that a player drove a route.
- Preserve schema-1 save compatibility. Do not discard legacy board/convoy data or infer missing shared progress.
- Unsupported shared projections must fail clearly; never silently downgrade them to independent copies.

## Working and verification

- Use test-driven development for behavior changes: add a focused failing test, run it to confirm the intended failure, implement the smallest fix, then run the full suite.
- `npm test` runs the Lua/Fengari career, phone, co-op and build checks.
- `python -m unittest tests.test_coop_updater` runs updater tests.
- `npm run build` creates local bundles under `dist/`; it does not publish or install them.
- Verify generated bundle contents and version consistency after release/version changes.
- Automated tests use simulated BeamMP/BeamNG adapters. They do not replace the two-client real BeamMP acceptance checklist in `coop/ACCEPTANCE.md`; never claim a live test unless one was actually performed.

## Scope safety

- Work in the requested branch/worktree and preserve unrelated user changes.
- Do not publish, push, install, or deploy unless explicitly requested.
