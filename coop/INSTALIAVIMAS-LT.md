# Cargo Earth Co-op – kaip įsidiegti serveryje (hostui)

Šis aplankas skirtas BeamMP serverio savininkui. Jame yra Cargo Earth co-op modifikacija serveriui ir klientams.
Modo versija: `0.15.0-coop.3` (bandomasis pre-release).

Gyvas dviejų klientų BeamMP testas ir realus tuningo pirkimas dar nepatikrinti.
Šį leidimą atsisiųsk rankomis iš jo GitHub puslapio: automatinis updateris
pre-release leidimų neįdiegia. Serverį ir visus klientus atnaujink kartu.

## Ką gavai

```
Resources/Server/CargoEarthCoop/main.lua                  – BeamMP serverio plugin (vienas failas)
Resources/Server/CargoEarthCoop/data/.keep                – direktorija skelbimo būsenai (state.json)
Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip       – pakeistas Cargo Earth modas klientams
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

- Įkelk šaką į savo GitHub repo ir pažymėk versiją: `git tag v0.15.0-coop.3`, `git push origin v0.15.0-coop.3`. GitHub Actions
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
    - `<BeamMP serveris>\Resources\Client\cargo_earth_coop_0.15.0-coop.3.zip`

   Jei siuntiesi ZIP failą (`CargoEarthCoop-0.15.0-coop.3.zip`), išpakuok jį tiesiai į serverio aplanką – ZIP viduje esantys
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
3. **Pakeisto Cargo Earth modo** `cargo_earth_coop_0.15.0-coop.3.zip`.
   - Geriausia: serveris pats išsiunčia jį iš `Resources\Client` per BeamMP (standartinis BeamMP modų platinimas).
   - Jei per serverį neatsiunčia: žaidėjas turi **ištrinti / išjungti originalų `cargo_earth` modą** ir įsidėti šį
     `cargo_earth_coop_0.15.0-coop.3.zip` į BeamNG `mods` aplanką. **Abiejų vienu metu neturi būti.**
4. Prisijungęs prie serverio ir būdamas savo mašinoje be aktyvaus darbo, telefone → **Work** → pamatys
   **Co-op shared board** kortelę su kito žaidėjo skelbiamais darbais ir **Convoys** sąrašu.

## Ką verta patikrinti drauge su žaidėju (pilnas sąrašas – ACCEPTANCE.md)

- [ ] Žaidėjas A skelbia courier / trucking / tow / taxi pasiūlymus, žaidėjas B juos mato telefone.
- [ ] B paima darbą – darbas atsiranda B telefone, A mato „claimed“; B pristato ir gauna pinigus į savo piniginę.
- [ ] Bendras darbas: A paima darbą, B paspaudžia **Join**, abu mato tą patį darbo ID ir etapą; pabaigoje kiekvienas gauna tik savo serverio paskirtą atlygio dalį.
- [ ] Atšaukimas vienam žaidėjui atsinaujina kitam; atsijungimas/grįžimas susitvarko; serverio restartas išsaugo skelbimą.
- [ ] Serveris be plugino: asmeninė karjera veikia, kortelė rodo „Co-op server unavailable“; bendras trafikas laukia suderinamo serverio.
- [ ] Vieno žaidėjo (solo) režimas veikia kaip stock.

## Dažni klausimai

- **Naujos programėlės?** Telefone yra Progress, Marketplace su nuotraukomis ir savas tuningas.
- **Sniegas ir trafikas?** Settings → Environment. Originalius Snow Anywhere ir Ghost Traffic modus įsidiek atskirai. Ghost Traffic talpyklą paruošk solo režime, tada išjunk originalų valdiklį; Snow originalus valdiklis irgi turi būti išjungtas. Sniegas tik kosmetinis ir asmeninis. Bendras trafikas neturi susidūrimų, apima vieną 900 m zoną aplink šaltinio žaidėją ir iki 150 automobilių; toli esantys žaidėjai nemato atskiro privataus srauto. Kiekvienoje sesijoje efektus reikia įjungti iš naujo.

- **Ar reikia diegti ką nors papildomai serveryje?** Ne – plugin yra vienas `main.lua` failas, papildomų BeamMP pluginų nereikia.
- **Kur saugomas skelbimas?** `Resources\Server\CargoEarthCoop\data\state.json` (šalia `.bak` ir `.tmp`).
- **Kaip atnaujinti modą?** Pakeisk `main.lua` ir `Resources\Client\cargo_earth_coop_<versija>.zip` naujomis versijomis
  abiejuose serveriuose ir pas žaidėjus vienu metu (serveris atmeta nesutampančią versiją ir telefone parodo
  „Mod version not supported by this server“).
- **Ar žaidėjų progresas bendras?** Ne – kiekvienas turi savo karjerą, piniginę, garažą ir išsaugojimus; bendri tik
  skelbiami darbai ir konvojai.
- **Bus / coach / įmonės pamainos?** Jos lieka asmeninės ir į bendrą skelbimą nepatenka.
