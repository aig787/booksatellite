-- KOReader looks up icons by name here, and ZenOS scans this directory for
-- its picker. The menu tab always uses the bundled file directly.
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5

local SharedIcon = {}
local MAX_ICON_BYTES = 64 * 1024

local function iconsDir()
    return require("datastorage"):getDataDir() .. "/icons"
end

local function readIcon(path)
    -- A replacement file may be much larger than our small SVG.
    local file = io.open(path, "rb")
    if not file then return end
    local data = file:read(MAX_ICON_BYTES + 1)
    file:close()
    if data and #data <= MAX_ICON_BYTES then return data end
end

function SharedIcon.install(source, settings)
    if not source then return end
    local dir = iconsDir()
    local path = dir .. "/booksatellite.svg"
    -- An SVG takes precedence over a user-supplied PNG in IconWidget.
    if lfs.symlinkattributes(path, "mode") or lfs.symlinkattributes(dir .. "/booksatellite.png", "mode") then
        return
    end
    local svg = readIcon(source)
    if not svg then return end
    if not lfs.attributes(dir, "mode") and not lfs.mkdir(dir) then return end
    local file = io.open(path, "wbx")
    if not file then return end
    local written = file:write(svg)
    if not file:close() or not written then
        os.remove(path)
        return
    end
    -- Uninstallers can remove the plugin directory before calling us.
    settings.shared_icon_md5 = md5(svg)
    G_reader_settings:flush()
end

function SharedIcon.remove(settings)
    if type(settings) ~= "table" or not settings.shared_icon_md5 then return end
    local path = iconsDir() .. "/booksatellite.svg"
    if lfs.symlinkattributes(path, "mode") == "file" then
        local svg = readIcon(path)
        if svg and md5(svg) == settings.shared_icon_md5 then
            os.remove(path)
        end
    end
    settings.shared_icon_md5 = nil
end

return SharedIcon
