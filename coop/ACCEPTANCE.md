# Cargo Earth Co-op - two-client acceptance checklist (phase 4)

Run this once on the real host before inviting players. Use two BeamNG instances (or two PCs) with BeamMP and
BeamNG.Earth on the same map; both clients must run the patched client mod.

## Host setup

1. Build: `npm install`, `npm run build`. Output: `dist/cargo-earth-coop-0.15.0-coop.1/` and `.zip`.
2. Extract `cargo-earth-coop-0.15.0-coop.1.zip` into the BeamMP server directory (it contains `Resources/Server/CargoEarthCoop/main.lua`,
   `Resources/Client/cargo_earth_coop_0.15.0-coop.1.zip`, `README.md`, `ACCEPTANCE.md`, `LICENSE`).
3. Make sure the BeamNG.Earth **server** package is installed alongside it and the server starts both plugins.
4. Check the server log for `CargoEarthCoop` loading and no Lua errors; the state file is
   `Resources/Server/CargoEarthCoop/data/state.json` relative to the server working directory (with `.bak`/`.tmp` beside it).
   Keep the `data/` directory present.
5. Reset the board: stop the server and delete `state.json`, `state.json.bak`, `state.json.tmp`.
6. Start two BeamMP clients. Each player needs BeamNG.Earth, BeamMP, the local helper (stock `CargoEarthSetup` or the
   helper bundled with the mod), and the patched client mod. The patched zip is offered from the server's
   `Resources/Client`; if it is not delivered automatically, remove/disable the original `cargo_earth` mod and install
   `cargo_earth_coop_0.15.0-coop.1.zip` manually. Never enable both.

## Acceptance checks (record pass/fail and notes)

- [ ] **Board shows offers**: player A is online, in their own car, idle, in Courier or Trucking mode with offers;
      player B's phone Work tab shows the "Co-op shared board" card with A's offers, online player names and no errors.
- [ ] **Courier claim**: B takes one of A's courier offers; B's job appears in Work with the coop copy; A sees the offer
      claimed by B; B can pick up and deliver it with stock flow and is paid into B's own wallet only.
- [ ] **Trucking claim**: same for a trucking/freight offer (trailer/vehicle requirements checked per claimer; wrong
      equipment is refused with a notice and the offer closes as failed).
- [ ] **Tow claim**: A publishes a tow offer; B without a trailer gets the workshop/borrowed-trailer legs in their job;
      B with their own trailer gets the plain roadside pickup; a convoy joiner's copy never changes the board copy.
- [ ] **Taxi claim (solo)**: A in Taxi mode publishes a ride; B claims it from another mode and is switched to Taxi only
      when eligible with enough seats; the offer creates no convoy and cannot be joined.
- [ ] **Convoy join**: A claims a convoyable offer, B joins the convoy (button on the Work tab); both get their own job
      copy with separate payment ids; both deliver and are paid separately; the convoy ends and disappears.
- [ ] **Cancel propagates**: A cancels a claimed convoyable job or a convoy joiner cancels; the board/convoy updates for
      the other client; a canceled leader offer returns to the board with a fresh TTL.
- [ ] **Disconnect/rejoin**: B disconnects and reconnects; after rejoin the board and convoys reconcile (a job finished
      while away is reported, no stuck membership); offline members show offline and the TTL sweep removes stale convoys.
- [ ] **Server restart**: restart the BeamMP server; board and convoys are restored from `state.json` (or `.bak`);
      clients reconnect and see the same state; stale expiry resumes.
- [ ] **Stock server fallback**: run a client against a BeamMP server without the CargoEarthCoop plugin; the co-op card
      shows "Co-op server unavailable", the mod otherwise behaves like stock Cargo Earth and never blocks normal play.
- [ ] **Version refusal**: run a client with a different mod addon version; the server refuses it and the phone shows
      "Mod version not supported by this server - update Cargo Earth Co-op".
- [ ] **Payload notice**: publish a large board; if it exceeds the server cap, the publisher sees "Offers are too large
      to publish." and the server stays healthy (no truncated or invalid state).
- [ ] **Single-player**: without BeamMP globals the patched mod behaves as stock; the Work tab co-op card is absent or
      unavailable and all stock careers/garage/dealer features work.

## Still to verify on the real host (in-game unknowns)

- BeamMP server working directory when started from a service/shortcut: the default `stateFile` is relative to it.
- BeamMP event payload size limit versus `maxPublishBytes` (65536) and the size of 30 full trucking/tow jobs.
- Client `jsonEncode`/`jsonDecode` availability on the BeamMP + BeamNG.Earth setup (used by `coop.send`/`decode`).
- `AddEventHandler(name, fn, tag)` signature, `onPlayerDisconnect` payload, `MP.CreateEventTimer`,
  `MP.GetPlayerIdentifiers(pid).ip`, `MP.GetPlayerName(pid)`, `MP.TriggerClientEvent`, `MP.SendChatMessage`.
