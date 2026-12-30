# Promptas OpenCode – įdiegti Cargo Earth Co-op (host)

Nukopijuok visą žemiau esantį tekstą į OpenCode, kuris veikia tavo kompiuteryje (šalia šio aplanko).

---

Įdiek Cargo Earth Co-op modifikaciją šiame kompiuteryje. Šis promptas yra aplanke `CargoEarthCoop-0.15.0-coop.3` – jame jau yra
visi reikalingi failai (`Resources/Server/CargoEarthCoop/main.lua`, `Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip`,
`INSTALIAVIMAS-LT.md`, `ACCEPTANCE.md`, `README.md`, `LICENSE`). Naudokis jais, nieko nesiųsk ir neištrink svetimų failų.

Tai bandomasis pre-release: įdiek tik šį vietinį paketą, nepakeisk jo senu
`releases/latest` leidimu. Gyvas dviejų klientų testas dar neatliktas. Net jei
įdiegta versija irgi `.3`, palygink failų SHA-256. Išsaugok `state.json`, karjeras
ir atsargines kopijas; serverį bei klientus atnaujink kartu.

## Ką padaryti

1. **Rask BeamMP serverio aplanką** – katalogą, kuriame yra `BeamMP-Server.exe` (arba `BeamMP-Server`, jei Linux) ir
   `Resources` aplankas. Ieškok tipiškose vietose (`C:\BeamMP-Server`, Desktop, Documents, Downloads, kiti diskai).
   Jei randami keli kandidatai arba nerandi nė vieno – paklausk manęs, kurį naudoti, ir nesustok ties vienu spėjimu.
2. **Atsarginė kopija**: prieš ką nors keisdamas, nukopijuok esamus `Resources\Server\CargoEarthCoop` (jei yra) ir
   `Resources\Client\cargo_earth_coop_*.zip` į to paties serverio aplanko `backup-coop-<data>\` arba šalia esantį
   atsarginį aplanką. Nepaliestk kitų serverio pluginų ir BeamNG.Earth serverio paketo.
3. **Įdiek serverio pusę**: nukopijuok iš šio aplanko:
   - `Resources/Server/CargoEarthCoop/main.lua` → `<BeamMP serveris>/Resources/Server/CargoEarthCoop/main.lua`
    - `Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip` → `<BeamMP serveris>/Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip`
   - sukurk `<BeamMP serveris>/Resources/Server/CargoEarthCoop/data/` (jei nėra).
   Patikrink, kad `<BeamMP serveris>/Resources/Server/` jau turi BeamNG.Earth serverio pluginą; jei jo nėra – nebandyk
   jo įdiegti savavališkai, tik pranešk man.
4. **Paleidimas / restartas**: jei BeamMP serveris šiuo metu paleistas, paklausk manęs prieš jį stabdydamas. Paleisk jį iš
   serverio aplanko (kad `state.json` atsirastų `Resources\Server\CargoEarthCoop\data\`), arba paaiškink, kaip paleisti.
   Patikrink serverio logą: turi būti įkelta `CargoEarthCoop` ir neturi būti Lua klaidų iš `CargoEarthCoop` / `main.lua`.
   Jei logas rodo, kad `state.json` kuriamas kitur – pranešk kelią.
5. **Parašyk man trumpą reziumė**: kur įdiegė, kokius failus pakeitė, ar serveris paleistas, ar logas švarus, ir ką dar
   reikia padaryti rankomis (pvz., restartuoti serverį ar įsidėti modą klientams).
6. **Nekeisk** `main.lua` turinio (nebent aš aiškiai paprašysiu). Jei `CE.config.stateFile` reikia koreguoti dėl
   serverio paleidimo katalogo – tik pasiūlyk pakeitimą, bet pirma paklausk.

## Papildomai (tik jei šiame kompiuteryje yra ir BeamNG.drive žaidimas)

7. Jei randi BeamNG vartotojo aplanką (`%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\current\mods` arba
   `Documents\BeamNG.drive\...\mods`) ir jame yra originalus `cargo_earth*.zip` ar išpakuotas `cargo_earth` modas:
   - daryk tų failų atsarginę kopiją ir **pašalink / išjunk originalą** (kad nesikrautų abu),
    - įdėk `Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip` į tą `mods` aplanką,
   - patikrink, ar įdiegtas Cargo Earth helper (per `CargoEarthSetup` arba atskirai) – jei ne, tik pranešk, neįdiek
     savavališkai.
8. Nepaleisk BeamNG iš naujo be mano sutikimo; tiesiog pasakyk, kad reikia visiškai restartuoti BeamNG.

## Automatiniai atnaujinimai (GitHub repo `topofarasakatower/cargo-earth-coop`)

9. Šis pre-release automatiškai neatnaujinamas. Nesukurk scheduled task ir nepaleisk
   updaterio diegimo vien dėl šio prompto. Jei atskirai paprašau įjungti būsimų
   stabilių leidimų auto-atnaujinimus, šalia yra `host-updater.py`,
   `host-updater.example.json`, `UPDATES.md`; tuomet:
   - sukurk `%LOCALAPPDATA%\CargoEarth\coop-updater\`, nukopijuok ten `host-updater.py`;
   - sukurk `updater.json` pagal `host-updater.example.json`: `server_dir` = rastas BeamMP serverio aplankas,
     `repo` = `topofarasakatower/cargo-earth-coop`, `restart_command` palik tuščią (arba įrašyk serverio restarto
     komandą, jei žinai, kaip jis paleidžiamas); `interval_seconds` 900, `keep_backups` 3, `log_file`
     `coop-updater.log`;
   - paleisk `python host-updater.py --config updater.json --check` ir parodyk man rezultatą;
   - jei `--check` veikia, įregistruok Windows scheduled task kas 15 min (komanda yra `UPDATES.md`), paleisk jį kartą
     ir pranešk, ar įregistravo.
   Jei kas nors nepavyksta (pvz., `server_dir` nerastas), nesukurk scheduled task ir pasakyk, ko trūksta.

## Ko NEDARYTI

- Neįdiek originalaus (nepakeisto) `cargo_earth` modo kartu su pakeistuoju.
- Neištrink BeamNG.Earth serverio paketo, kitų modų ar serverio `Resources` failų.
- Neperrašyk `state.json`, jei jau yra – tik pranešk, kur jis yra; nunulinti galima tik man paprašius (sustabdžius serverį
  ištrinti `state.json`, `.bak`, `.tmp`).
- Nekeisk serverio portų, konfigūracijos ar BeamMP versijos.
