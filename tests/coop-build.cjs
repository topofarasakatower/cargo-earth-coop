'use strict'
// Cargo Earth Co-op phase 4: build script (client zip, server bundle, version check, zip round-trip).
const assert = require('assert')
const fs = require('fs')
const os = require('os')
const path = require('path')
const { VERSION_ERROR, checkVersions, createZip, readZip, buildBundle } = require('../coop/build.cjs')

const root = path.resolve(__dirname, '..')
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ce-coop-build-'))
try {
  // versions agree in the repo
  const version = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8')).version
  assert.strictEqual(checkVersions(root), version)
  assert.strictEqual(version, '0.15.0-coop.3', 'the shared-job release is version .3')
  const projectReadme = fs.readFileSync(path.join(root, 'README.md'), 'utf8')
  const coopReadme = fs.readFileSync(path.join(root, 'coop', 'README.md'), 'utf8')
  const acceptance = fs.readFileSync(path.join(root, 'coop', 'ACCEPTANCE.md'), 'utf8')
  const releaseNotes = fs.readFileSync(path.join(root, '.github', 'coop-release-notes.md'), 'utf8')
  assert.match(projectReadme, /canonical shared job/i)
  assert.match(coopReadme, /server-issued.*grant/i)
  assert.match(acceptance, /shared.*grant/i)
  assert.match(releaseNotes, /canonical shared job/i)
  assert.match(releaseNotes, /pre-release/i)
  assert.match(releaseNotes, /900.*150/s)
  assert.match(releaseNotes, /not.*live.*two-client/is)
  const releaseWorkflow = fs.readFileSync(path.join(root, '.github/workflows/coop-release.yml'), 'utf8')
  assert.match(releaseWorkflow, /prerelease:\s*true/, 'untested in-game features must not become the automatic latest release')
  assert.match(releaseWorkflow, /npm ci --ignore-scripts/, 'release uses the lockfile without dependency install scripts')
  for (const doc of ['INSTALIAVIMAS-LT.md', 'PROMPT-OPENCODE-LT.md']) {
    const text = fs.readFileSync(path.join(root, 'coop', doc), 'utf8')
    assert(!text.includes('0.15.0-coop.2'), doc + ' must not install the previous release')
    assert(text.includes(version), doc + ' identifies this release')
  }
  assert.match(projectReadme, /co-op marketplace/i)
  assert.match(coopReadme, /transaction metadata/i)
  assert.match(acceptance, /marketplace listing/i)
  assert.match(acceptance, /disconnect recovery/i)
  assert.ok(fs.existsSync(path.join(root, 'AGENTS.md')), 'developer rules document exists')
  // version drift fails loudly
  const fake = path.join(tmp, 'fake')
  const put = (rel, text) => { fs.mkdirSync(path.dirname(path.join(fake, rel)), { recursive: true }); fs.writeFileSync(path.join(fake, rel), text) }
  put('package.json', '{"version":"1.0.0"}')
  put('mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua', "M.VERSION = '1.0.0'\n")
  put('mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua', "local coop = { VERSION = '1.0.0', PROTO = 1 }\n")
  put('coop/server/CargoEarthCoop/main.lua', "CE.config = { proto = 1, addon = '0.9.0' }\n")
  assert.throws(() => checkVersions(fake), e => e.message.includes(VERSION_ERROR) && e.message.includes('0.9.0'))
  // zip round-trip: text + binary, forward slashes only
  const zip = createZip([{ name: 'a/b.txt', data: 'hello' }, { name: 'bin/x.dat', data: Buffer.from([0, 1, 2, 255]) }])
  const back = readZip(zip)
  assert.strictEqual(back['a/b.txt'].toString(), 'hello')
  assert.deepStrictEqual(Array.from(back['bin/x.dat']), [0, 1, 2, 255])
  assert(Object.keys(back).every(n => !n.includes('\\') && !n.startsWith('/')))
  assert.throws(() => createZip([{ name: '../evil', data: 'x' }]), /bad zip path/)
  assert.deepStrictEqual(Object.keys(readZip(createZip([{ name: 'a\\b', data: 'x' }]))), ['a/b'], 'backslashes are normalised')
  // full bundle into temp dir
  const out = path.join(tmp, 'bundle')
  const res = buildBundle(root, out)
  const name = 'cargo_earth_coop_' + res.version + '.zip'
  const clientFile = path.join(out, 'Resources', 'Client', name)
  assert(fs.existsSync(clientFile), 'client zip written')
  const client = readZip(fs.readFileSync(clientFile))
  for (const need of ['lua/ge/extensions/cargoEarth/core.lua', 'lua/ge/extensions/cargoEarth/coop.lua',
    'lua/ge/extensions/cargoEarth/coop_protocol.lua', 'scripts/cargo_earth/modScript.lua', 'ui/modules/apps/CargoEarthPhone/app.json']) {
    assert(client[need], 'client zip missing ' + need)
  }
  const names = Object.keys(client)
  assert(names.every(n => !n.includes('\\') && !n.startsWith('/') && !n.includes('..')), 'clean zip paths')
  assert(!names.some(n => /(^|\/)cargo_earth\.zip$/.test(n) || /cargo_earth_career/.test(n)), 'no original/stock cargo_earth zip shipped')
  assert(client['lua/ge/extensions/cargoEarth/core.lua'].toString('utf8').includes("M.VERSION = '" + res.version + "'"))
  assert.match(client['lua/ge/extensions/cargoEarth/coop.lua'].toString('utf8'), /ceCoopMarketTransfer/)
  assert.match(client['ui/modules/apps/CargoEarthPhone/app.js'].toString('utf8'), /marketplaceView === \\'coop\\'/)
  // server bundle layout
  for (const rel of ['Resources/Server/CargoEarthCoop/main.lua', 'Resources/Server/CargoEarthCoop/data/.keep',
    'Resources/Client/' + name, 'README.md', 'TECHNICAL.md', 'ACCEPTANCE.md', 'INSTALIAVIMAS-LT.md',
    'PROMPT-OPENCODE-LT.md', 'UPDATES.md', 'host-updater.py', 'host-updater.example.json', 'LICENSE']) {
    assert(fs.existsSync(path.join(out, rel)), 'bundle missing ' + rel)
  }
  const bundleZip = readZip(fs.readFileSync(res.zip))
  for (const rel of ['Resources/Server/CargoEarthCoop/main.lua', 'Resources/Client/' + name, 'README.md', 'TECHNICAL.md',
    'ACCEPTANCE.md', 'INSTALIAVIMAS-LT.md', 'PROMPT-OPENCODE-LT.md', 'UPDATES.md', 'host-updater.py',
    'host-updater.example.json', 'LICENSE']) {
    assert(bundleZip[rel], 'bundle zip missing ' + rel)
  }
  assert(bundleZip['Resources/Client/' + name].equals(fs.readFileSync(clientFile)))
  assert.match(bundleZip['Resources/Server/CargoEarthCoop/main.lua'].toString('utf8'), /onMarketSellerConfirm/)
  // a second build is byte-identical
  const again = buildBundle(root, out)
  assert.strictEqual(fs.readFileSync(again.clientZip, 'utf8'), fs.readFileSync(clientFile, 'utf8'))
  console.log('coop-build ok')
} finally {
  fs.rmSync(tmp, { recursive: true, force: true })
}
