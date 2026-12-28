#!/usr/bin/env node
'use strict'
// Cargo Earth Co-op build: patched client mod zip + server bundle (Resources/Server/CargoEarthCoop, Resources/Client).
// No dependencies beyond Node built-ins. Usage: node coop/build.cjs [--out <bundle dir>]
const fs = require('fs')
const path = require('path')
const zlib = require('zlib')

const ROOT = path.resolve(__dirname, '..')
const VERSION_ERROR = 'VERSION_ERROR'
const CRC_TABLE = (() => {
  const table = new Uint32Array(256)
  for (let n = 0; n < 256; n++) {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    table[n] = c >>> 0
  }
  return table
})()
function crc32(buf) {
  let c = 0xffffffff
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}
function readText(root, rel) { return fs.readFileSync(path.join(root, rel), 'utf8') }
function versions(root) {
  const pkg = JSON.parse(readText(root, 'package.json')).version
  const pick = (rel, re) => { const m = re.exec(readText(root, rel)); return m ? m[1] : null }
  return {
    package: pkg,
    core: pick('mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua', /M\.VERSION\s*=\s*'([^']+)'/),
    coop: pick('mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua', /local\s+coop\s*=\s*\{\s*VERSION\s*=\s*'([^']+)'/),
    server: pick('coop/server/CargoEarthCoop/main.lua', /proto\s*=\s*1\s*,\s*addon\s*=\s*'([^']+)'/),
  }
}
function checkVersions(root) {
  const v = versions(root)
  if (!v.package || Object.entries(v).some(([, x]) => x !== v.package)) {
    throw new Error(VERSION_ERROR + ': version mismatch ' + JSON.stringify(v))
  }
  return v.package
}
function listFiles(dir, base) {
  const out = []
  const walk = (d) => {
    for (const name of fs.readdirSync(d).sort()) {
      const full = path.join(d, name)
      const st = fs.statSync(full)
      if (st.isDirectory()) walk(full)
      else out.push(path.relative(base || dir, full).replace(/\\/g, '/'))
    }
  }
  walk(dir)
  return out.sort()
}
function zipName(name) {
  const n = String(name).replace(/\\/g, '/')
  if (!n || n.startsWith('/') || /^[A-Za-z]:/.test(n) || n.split('/').includes('..')) throw new Error('bad zip path: ' + name)
  return n
}
// Minimal zip writer (deflate, UTF-8 names, fixed 1980-01-01 timestamp so repeated builds are byte-identical).
function createZip(entries) {
  const locals = [], centrals = []
  let offset = 0
  for (const entry of entries) {
    const name = Buffer.from(zipName(entry.name), 'utf8')
    const data = Buffer.isBuffer(entry.data) ? entry.data : Buffer.from(String(entry.data), 'utf8')
    const packed = zlib.deflateRawSync(data, { level: 9 })
    const crc = crc32(data)
    const local = Buffer.alloc(30 + name.length)
    local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(0x0800, 6)
    local.writeUInt16LE(8, 8); local.writeUInt16LE(0, 10); local.writeUInt16LE(0x21, 12)
    local.writeUInt32LE(crc, 14); local.writeUInt32LE(packed.length, 18); local.writeUInt32LE(data.length, 22)
    local.writeUInt16LE(name.length, 26); local.writeUInt16LE(0, 28); name.copy(local, 30)
    locals.push(local, packed)
    const central = Buffer.alloc(46 + name.length)
    central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(20, 4); central.writeUInt16LE(20, 6)
    central.writeUInt16LE(0x0800, 8); central.writeUInt16LE(8, 10); central.writeUInt16LE(0, 12); central.writeUInt16LE(0x21, 14)
    central.writeUInt32LE(crc, 16); central.writeUInt32LE(packed.length, 20); central.writeUInt32LE(data.length, 24)
    central.writeUInt16LE(name.length, 28); central.writeUInt16LE(0, 30); central.writeUInt16LE(0, 32)
    central.writeUInt16LE(0, 34); central.writeUInt16LE(0, 36); central.writeUInt32LE(0, 38); central.writeUInt32LE(offset, 42)
    name.copy(central, 46)
    centrals.push(central)
    offset += local.length + packed.length
  }
  const cd = Buffer.concat(centrals)
  const end = Buffer.alloc(22)
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(0, 4); end.writeUInt16LE(0, 6)
  end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10)
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(offset, 16); end.writeUInt16LE(0, 20)
  return Buffer.concat([...locals, cd, end])
}
function readZip(buf) {
  let eocd = -1
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65535); i--) if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break }
  if (eocd < 0) throw new Error('not a zip file')
  const count = buf.readUInt16LE(eocd + 10)
  let p = buf.readUInt32LE(eocd + 16)
  const out = {}
  for (let i = 0; i < count; i++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) throw new Error('bad central directory')
    const method = buf.readUInt16LE(p + 10), csize = buf.readUInt32LE(p + 20), usize = buf.readUInt32LE(p + 24)
    const nlen = buf.readUInt16LE(p + 28), elen = buf.readUInt16LE(p + 30), clen = buf.readUInt16LE(p + 32)
    const localOff = buf.readUInt32LE(p + 42)
    const name = buf.slice(p + 46, p + 46 + nlen).toString('utf8')
    p += 46 + nlen + elen + clen
    if (buf.readUInt32LE(localOff) !== 0x04034b50) throw new Error('bad local header')
    const lnlen = buf.readUInt16LE(localOff + 26), lelen = buf.readUInt16LE(localOff + 28)
    const start = localOff + 30 + lnlen + lelen
    const raw = buf.slice(start, start + csize)
    const data = method === 8 ? zlib.inflateRawSync(raw) : Buffer.from(raw)
    if (data.length !== usize) throw new Error('size mismatch: ' + name)
    out[name] = data
  }
  return out
}
function writeZip(file, entries) {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, createZip(entries))
}
function buildClientZip(root, outFile) {
  const modDir = path.join(root, 'mod', 'cargo_earth')
  const files = listFiles(modDir)
  writeZip(outFile, files.map(name => ({ name, data: fs.readFileSync(path.join(modDir, name)) })))
  return { file: outFile, entries: files.length }
}
function buildBundle(root, outDir) {
  const version = checkVersions(root)
  const dir = path.resolve(outDir)
  fs.rmSync(dir, { recursive: true, force: true })
  fs.mkdirSync(path.join(dir, 'Resources', 'Server', 'CargoEarthCoop', 'data'), { recursive: true })
  fs.writeFileSync(path.join(dir, 'Resources', 'Server', 'CargoEarthCoop', 'data', '.keep'),
    'Co-op board state (state.json, .bak, .tmp) is written here relative to the server working directory.\n')
  fs.copyFileSync(path.join(root, 'coop', 'server', 'CargoEarthCoop', 'main.lua'),
    path.join(dir, 'Resources', 'Server', 'CargoEarthCoop', 'main.lua'))
  const clientZip = path.join(dir, 'Resources', 'Client', 'cargo_earth_coop_' + version + '.zip')
  buildClientZip(root, clientZip)
  for (const [from, to] of [['README.md', 'README.md'], ['coop/README.md', 'TECHNICAL.md'],
    ['coop/ACCEPTANCE.md', 'ACCEPTANCE.md'], ['coop/INSTALIAVIMAS-LT.md', 'INSTALIAVIMAS-LT.md'],
    ['coop/PROMPT-OPENCODE-LT.md', 'PROMPT-OPENCODE-LT.md'], ['coop/UPDATES.md', 'UPDATES.md'],
    ['coop/host-updater.py', 'host-updater.py'], ['coop/host-updater.example.json', 'host-updater.example.json'],
    ['LICENSE', 'LICENSE']]) {
    fs.copyFileSync(path.join(root, from), path.join(dir, to))
  }
  const files = listFiles(dir)
  const zip = dir + '.zip'
  writeZip(zip, files.map(name => ({ name, data: fs.readFileSync(path.join(dir, name)) })))
  return { version, dir, zip, clientZip, files }
}
function main(argv) {
  const args = argv || process.argv.slice(2)
  const i = args.indexOf('--out')
  const version = checkVersions(ROOT)
  const out = i >= 0 && args[i + 1] ? path.resolve(args[i + 1]) : path.join(ROOT, 'dist', 'cargo-earth-coop-' + version)
  const res = buildBundle(ROOT, out)
  console.log('Cargo Earth Co-op ' + res.version)
  console.log('client mod: ' + path.relative(ROOT, res.clientZip).replace(/\\/g, '/') + ' (' + res.files.filter(f => f.startsWith('Resources/Client/')).length + ' zip)')
  console.log('bundle: ' + path.relative(ROOT, res.dir).replace(/\\/g, '/') + ' (' + res.files.length + ' files)')
  console.log('bundle zip: ' + path.relative(ROOT, res.zip).replace(/\\/g, '/'))
  return res
}
module.exports = { VERSION_ERROR, versions, checkVersions, listFiles, createZip, readZip, buildClientZip, buildBundle, main }
if (require.main === module) {
  try { main() } catch (e) { console.error(e.message); process.exit(1) }
}
