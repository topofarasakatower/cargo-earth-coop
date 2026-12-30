# Cargo Earth Co-op - two-client acceptance checklist (Marketplace)

Run this once on the real host before inviting players. Use two BeamNG instances (or two PCs) with BeamMP and
BeamNG.Earth on the same map; both clients must run the patched client mod.

## Host setup

1. Build: `npm ci --ignore-scripts`, `npm run build`. Output: `dist/CargoEarthCoop-0.15.0-coop.3/` and `.zip`.
2. Extract `CargoEarthCoop-0.15.0-coop.3.zip` into the BeamMP server directory (it contains `Resources/Server/CargoEarthCoop/main.lua`,
   `Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip`, `README.md`, `ACCEPTANCE.md`, `LICENSE`).
3. Make sure the BeamNG.Earth **server** package is installed alongside it and the server starts both plugins.
4. Check the server log for `CargoEarthCoop` loading and no Lua errors; the state file is
   `Resources/Server/CargoEarthCoop/data/state.json` relative to the server working directory (with `.bak`/`.tmp` beside it).
   Keep the `data/` directory present.
5. Reset the board: stop the server and delete `state.json`, `state.json.bak`, `state.json.tmp`.
6. Start two BeamMP clients. Each player needs BeamNG.Earth, BeamMP, the local helper (stock `CargoEarthSetup` or the
   helper bundled with the mod), and the patched client mod. The patched zip is offered from the server's
   `Resources/Client`; if it is not delivered automatically, remove/disable the original `cargo_earth` mod and install
   `cargo_earth_coop_0.15.0-coop.3.zip` manually. Never enable both.

## Acceptance checks (record pass/fail and notes)

- [ ] **Board shows offers**: player A is online, in their own car, idle, in Courier or Trucking mode with offers;
      player B's phone Work tab shows the "Co-op shared board" card with A's offers, online player names and no errors.
- [ ] **Canonical shared job:** A takes an offer and B joins it. Both clients show the same job ID, crew and stage; stage/revision changes fan out to both.
- [ ] **Personal split payout:** deliver with two crew members and a total of 101. Each personal wallet receives 50 and the leader receives the extra 1; no client receives the full contract amount.
- [ ] **Grant replay/reconnect:** disconnect a member before grant acknowledgment, reconnect, and confirm their own grant is replayed and credited once. Repeating delivery or ACK does not change wallets again.
- [ ] **Solo unchanged:** complete a non-shared job and confirm its normal local payout, progress and save behavior is unchanged.
- [ ] **Trucking claim:** equipment requirements are checked per member; an invalid local projection is refused rather than silently converted to an independent job.
- [ ] **Taxi/tow/legacy convoy:** exercise the supported adapter behavior and verify older convoy records remain compatible.
- [ ] **Taxi claim (solo)**: A in Taxi mode publishes a ride; B claims it from another mode and is switched to Taxi only
      when eligible with enough seats; the offer creates no convoy and cannot be joined.
- [ ] **Disconnect/rejoin:** reconnect during shared work; the same canonical job and stage return, and only the player's own pending grant is delivered.
- [ ] **Server restart:** restart BeamMP; canonical shared state and unacknowledged grants survive `state.json`/`.bak` recovery.
- [ ] **Cancel propagates**: a shared-job cancellation updates all crew projections and reopens the offer with a fresh TTL
      when the leader cancels; a non-leader cancellation does not pay or duplicate the shared contract.
- [ ] **Legacy compatibility**: existing schema-1 board and convoy data still loads; legacy convoy behavior remains
      separate from canonical shared jobs.
- [ ] **Stock server fallback**: run a client against a BeamMP server without the CargoEarthCoop plugin; the co-op card
      shows "Co-op server unavailable", the mod otherwise behaves like stock Cargo Earth and never blocks normal play.
- [ ] **Version refusal**: run a client with a different mod addon version; the server refuses it and the phone shows
      "Mod version not supported by this server - update Cargo Earth Co-op".
- [ ] **Payload notice**: publish a large board; if it exceeds the server cap, the publisher sees "Offers are too large
      to publish." and the server stays healthy (no truncated or invalid state).
- [ ] **Single-player**: without BeamMP globals the patched mod behaves as stock; the Work tab co-op card is absent or
      unavailable and all stock careers/garage/dealer features work.
- [ ] **Marketplace listing**: A selects a parked owned vehicle and publishes it. B sees the separate Co-op Marketplace card with seller, price, mileage, condition, specs and defects; A can withdraw it, but another player cannot.
- [ ] **Reserve and seller confirmation**: B reserves an open, unexpired listing. Confirm the listing becomes pending/disabled for other buyers, then A confirms the exact reserved transaction.
- [ ] **Successful transfer and local settlement**: B receives/imports the car before commit; B's local wallet is debited and A's local wallet credited once. Confirm B's car has no seller-local fleet ID, damage sidecar, insurance or service state, and the stock local used/new/trailer markets still work unchanged.
- [ ] **Duplicate replay**: repeat reserve, seller-confirm, transfer, commit and receipt messages for the same transaction ID; verify no duplicate imported car, seller removal, debit or credit.
- [ ] **Disconnect recovery**: disconnect either participant at reserve, after seller confirmation, after buyer import, and after commit; reconnect and verify the same transaction resumes without losing the car or settling either wallet twice.

## Still to verify on the real host (in-game unknowns)

- BeamMP server working directory when started from a service/shortcut: the default `stateFile` is relative to it.
- BeamMP event payload size limit versus `maxPublishBytes` (65536) and the size of 30 full trucking/tow jobs.
- Client `jsonEncode`/`jsonDecode` availability on the BeamMP + BeamNG.Earth setup (used by `coop.send`/`decode`).
- `AddEventHandler(name, fn, tag)` signature, `onPlayerDisconnect` payload, `MP.CreateEventTimer`,
  `MP.GetPlayerIdentifiers(pid).ip`, `MP.GetPlayerName(pid)`, `MP.TriggerClientEvent`, `MP.SendChatMessage`.
- Marketplace event delivery/size limits, transaction recovery timing, and real vehicle import/removal behavior still require two-client in-game testing. Automated loopback tests are not live BeamMP acceptance.

## Optional Environment effects (not yet verified in-game)

Install Snow Anywhere and Ghost Traffic 1.7 separately; Cargo does not redistribute their code or assets.
Before joining multiplayer, prepare Ghost Traffic's shape cache in **solo**, then turn its native controller
off and wait for cleanup. Turn Snow Anywhere's native controller off too. Cargo refuses ownership while
either native controller is active; it never runs the native traffic preparation/spawn process.

Use **Phone → Settings → Environment**. Cargo's snow is precipitation only, not snowy road surfaces,
grip, frozen water, vehicle snow or shared weather. Ghosts are local, non-colliding scenery, not synchronized
cars. Population is capped at 150 within 900 m across five zones on loaded roads, not the whole Earth.
Missing cached shapes and incompatible component APIs are shown as errors, not silently replaced with
physical traffic. Effects default off on every session and stop at mission end.

- [ ] Two clients can independently enable/disable effects; no physical cars are spawned/deleted,
      no remote vehicle commands appear, and the other client's weather/vehicle physics stay unchanged.
- [ ] Snow follows external/driver cameras and is sheltered under roofs; ground, grip, sky and ice stay unchanged.
- [ ] Ghosts populate multiple nearby road regions, avoid real players' cars, and remain within the cap.
- [ ] Drive into newly streamed Earth roads, rebase and teleport: roads refresh, invalid old ghosts clear,
      and bounded population resumes without stranded objects or traffic in the old coordinate frame.
- [ ] Pause, leave the map and reload Cargo: no repeated errors, orphan visuals or automatic re-enabling.
- [ ] Re-enable a native controller: Cargo relinquishes ownership without deleting native-owned objects.
- [ ] Test absent mods, absent cache and outdated modules: clear notices, normal career/co-op still usable.
- [ ] Measure frame time and memory with both effects on target hardware; reduce/disable effects if needed.
# Shared cosmetic traffic trial

The shared stream needs this build on **both clients and the server**. Keep the
original Ghost Traffic mod installed separately, prepare matching cached shapes
in solo, and disable its native controller before joining. In Settings >
Environment, enable traffic on both clients. Snow remains personal.

- Multiplayer uses one elected simulation source and one shared 900 m zone,
  capped at 150 non-colliding visuals. Distant players do not get private traffic.
- Status shows waiting, shared source, shared follower, or solo. Old servers
  cause waiting, not silent independent simulation.
- The server only validates and relays cosmetic state; this is not authoritative
  physical AI or cheat-proof driving evidence.

Live checks still required (automated tests do **not** check these boxes):
- [ ] Two real clients beside each other see matching IDs/models/paints/positions.
- [ ] Different Earth anchors, road streaming, rebases and teleports remain aligned.
- [ ] Joining late receives a full frame; Off/disconnect/timeout elects a new source.
- [ ] Packet loss and old frames clear stale visuals without duplicate simulations.
- [ ] Far-away followers see no private replacement; returning restores shared cars.
- [ ] Missing matching caches fails visibly; no arbitrary model substitutions.
- [ ] No physical vehicle spawn/delete/remote command, career or wallet changes.
- [ ] Measure bandwidth, frame time and memory with 150 visuals on real hardware.
