-- Run by the game's mod manager once the mod is mounted: keep the cargo career loaded across level changes.
setExtensionUnloadMode('cargoEarth_core', 'manual')
-- The mod manager loads every 'manual' extension right after the modScripts (loadManualUnloadExtensions). Loading it
-- here as well makes the career start even if that list is rebuilt or this modScript is picked up late; the second
-- load is a no-op because the extension is already loaded.
log('I', 'cargoEarthCoop', 'modScript ran, loading cargoEarth_core')
local okLoad, errLoad = pcall(extensions.load, 'cargoEarth_core')
if not okLoad then log('E', 'cargoEarthCoop', 'cargoEarth_core failed: ' .. tostring(errLoad)) end
