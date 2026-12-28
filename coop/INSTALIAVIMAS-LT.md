# Cargo Earth Co-op – kaip įsidiegti serveryje (hostui)

Šis aplankas skirtas BeamMP serverio savininkui. Jame yra Cargo Earth co-op modifikacija serveriui ir klientams.
Modo versija: `0.15.0-coop.1`.

## Ką gavai

```
Resources/Server/CargoEarthCoop/main.lua                  – BeamMP serverio plugin (vienas failas)
Resources/Server/CargoEarthCoop/data/.keep                – direktorija skelbimo būsenai (state.json)
Resources/Client/cargo_earth_coop_0.15.0-coop.1.zip       – pakeistas Cargo Earth modas klientams
INSTALIAVIMAS-LT.md                                       – ši instrukcija
README.md                                                 – projekto aprašymas su ekrano nuotraukomis (anglų k.)
TECHNICAL.md                                              – pilnas techninis aprašymas (protokolas, konfigūracija, testai)
ACCEPTANCE.md                                             – dviejų klientų patikros sąrašas (anglų k.)
UPDATES.md                                                – kaip išleisti naują versiją ir įjungti auto-atnaujinimą
host-updater.py + host-updater.example.json               – serverio auto-atnaujintuvas (Python 3.9+)
PROMPT-OPENCODE-LT.md                                     – promptas OpenCode, kad viską įdiegtų automatiškai
LICENSE                                                   – MIT licencija
```

## Auto-atnaujinimai (kai turi GitHub repo)

- Įkelk šaką į savo GitHub repo ir pažymėk versiją: `git tag v0.15.0-coop.2`, `git push --tags`. GitHub Actions
  (`.github/workflows/coop-release.yml`) pats paleis testus, surinks bundle ir paskelbs GitHub Release su zip + SHA-256.
- Serverio savininko PC: `host-updater.py` su `updater.json` (`server_dir`, `repo: "topofarasakatower/cargo-earth-coop"`,
  nebūtinai `restart_command`) kas 15 min patikrina GitHub Releases, atsisiunčia, patikrina SHA-256, padaro atsarginę
  kopiją ir pakeičia `main.lua` bei `Resources\Client` zip'ą. Žaidėjai naują modą gauna iš serverio `Resources\Client`.
- Detaliau – `UPDATES.md`. `PROMPT-OPENCODE-LT.md` jau paruoštas su šiuo repo vardu – gali tiesiog įmesti jį draugo
  OpenCode, kad įdiegtų serverį ir įjungtų auto-atnaujinimą.

## Įdiegimas serveryje (5 min.)

1. **Nustatyk BeamMP serverį.** Turi būti įprastai veikiantis BeamMP serveris su įdiegtu **BeamNG.Earth serverio paketu**
   (tame pačiame serveryje turi veikti ir Earth).
2. **Nukopijuok šio aplanko turinį į BeamMP serverio aplanką** – ten, kur yra `BeamMP-Server.exe` (arba kur nurodytas
   serverio `Resources` aplankas). Po kopijavimo turi atsirasti:
   - `<BeamMP serveris>\Resources\Server\CargoEarthCoop\main.lua`
   - `<BeamMP serveris>\Resources\Server\CargoEarthCoop\data\`
   - `<BeamMP serveris>\Resources\Client\cargo_earth_coop_0.15.0-coop.1.zip`

   Jei siuntiesi ZIP failą (`CargoEarthCoop-Host.zip`), išpakuok jį tiesiai į serverio aplanką – ZIP viduje esantys
   `Resources\...` susijungs su esamais serverio aplankais.
3. **Paleisk / restartuok BeamMP serverį** kaip įprastai (iš serverio aplanko, kad būsenos failas atsidurtų
   `Resources\Server\CargoEarthCoop\data\`).
4. **Patikrink serverio logą:** turi būti įkeltas `CargoEarthCoop` ir neturi būti Lua klaidų iš jo.
   Jei serveris paleistas iš kito darbinio katalogo, `state.json` atsiras ten; geriausia paleisti iš serverio aplanko.
   Prireikus kelią galima pakeisti `CE.config.stateFile` `main.lua` pradžioje.
5. **Nunulinti skelbimą:** sustabdyk serverį ir ištrink `Resources\Server\CargoEarthCoop\data\state.json`
   (bei `.bak`, `.tmp`, jei yra).

## Ką turi padaryti žaidėjai

Kiekvienam žaidėjui reikia:

1. **BeamNG.drive + BeamMP + BeamNG.Earth** (atitinkanti serverio versiją).
2. **Cargo Earth helper** – įprastai įdiegiamas per `CargoEarthSetup` (arba kartu su modu).
3. **Pakeisto Cargo Earth modo** `cargo_earth_coop_0.15.0-coop.1.zip`.
   - Geriausia: serveris pats išsiunčia jį iš `Resources\Client` per BeamMP (standartinis BeamMP modų platinimas).
   - Jei per serverį neatsiunčia: žaidėjas turi **ištrinti / išjungti originalų `cargo_earth` modą** ir įsidėti šį
     `cargo_earth_coop_0.15.0-coop.1.zip` į BeamNG `mods` aplanką. **Abiejų vienu metu neturi būti.**
4. Prisijungęs prie serverio ir būdamas savo mašinoje be aktyvaus darbo, telefone → **Work** → pamatys
   **Co-op shared board** kortelę su kito žaidėjo skelbiamais darbais ir **Convoys** sąrašu.

## Ką verta patikrinti drauge su žaidėju (pilnas sąrašas – ACCEPTANCE.md)

- [ ] Žaidėjas A skelbia courier / trucking / tow / taxi pasiūlymus, žaidėjas B juos mato telefone.
- [ ] B paima darbą – darbas atsiranda B telefone, A mato „claimed“; B pristato ir gauna pinigus į savo piniginę.
- [ ] Konvojus: A paima konvojinį darbą, B paspaudžia **Join**, abu važiuoja savo kopijas ir gauna atlygį atskirai.
- [ ] Atšaukimas vienam žaidėjui atsinaujina kitam; atsijungimas/grįžimas susitvarko; serverio restartas išsaugo skelbimą.
- [ ] Serveris be plugino: modas veikia kaip stock Cargo Earth, kortelė rodo „Co-op server unavailable“.
- [ ] Vieno žaidėjo (solo) režimas veikia kaip stock.

## Dažni klausimai

- **Ar reikia diegti ką nors papildomai serveryje?** Ne – plugin yra vienas `main.lua` failas, papildomų BeamMP pluginų nereikia.
- **Kur saugomas skelbimas?** `Resources\Server\CargoEarthCoop\data\state.json` (šalia `.bak` ir `.tmp`).
- **Kaip atnaujinti modą?** Pakeisk `main.lua` ir `Resources\Client\cargo_earth_coop_<versija>.zip` naujomis versijomis
  abiejuose serveriuose ir pas žaidėjus vienu metu (serveris atmeta nesutampančią versiją ir telefone parodo
  „Mod version not supported by this server“).
- **Ar žaidėjų progresas bendras?** Ne – kiekvienas turi savo karjerą, piniginę, garažą ir išsaugojimus; bendri tik
  skelbiami darbai ir konvojai.
- **Bus / coach / įmonės pamainos?** Jos lieka asmeninės ir į bendrą skelbimą nepatenka.
