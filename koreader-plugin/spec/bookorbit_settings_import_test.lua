package.path = "koreader-plugin/booksatellite.koplugin/?.lua;koreader-plugin/spec/helpers/?.lua;" .. package.path

local fs = require("temp_filesystem").new()
local satellite_key = "booksatellite"
local pending_key = "booksatellite_pending_import"
local module_name = "booksatellite.bookorbit_settings_import"
local account = "https://books.example/api/v1|reader"
local other_account = "https://books.example/api/v1|other"
local official_primary = fs.path .. "/bookorbit_sync_state.lua"
local satellite_primary = fs.path .. "/booksatellite_sync_state.lua"
local write_failed
local flush_failed

local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, item in pairs(value) do copy[key] = deepCopy(item) end
    return copy
end

package.loaded["datastorage"] = { getSettingsDir = function() return fs.path end }
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, attr) return fs:attributes(path, attr) end,
}
package.loaded["util"] = { tableDeepCopy = deepCopy }
package.loaded["ffi/util"] = {}
package.loaded["dump"] = {}
package.loaded["ffi/sha2"] = { md5 = function(value) return value:gsub("[^%w]", "_") end }
package.loaded["booksatellite.bookorbit_api"] = {
    normalizeServerUrl = function(url) return type(url) == "string" and url:gsub("/+$", "") or nil end,
    sameServer = function(a, b) return a == b end,
}
package.loaded["luasettings"] = {
    open = function(_, path)
        assert(path ~= official_primary, "import may read but must never open the official file for writing")
        local data = fs:attributes(path) and dofile(path) or {}
        return {
            readSetting = function(_, key, default)
                if data[key] == nil then data[key] = default end
                return data[key]
            end,
            saveSetting = function(_, key, value) data[key] = value end,
            atomicFlush = function()
                if write_failed then return nil, "injected_write_error" end
                return fs:write(fs:serialize(data), path)
            end,
        }
    end,
}
local State = require("booksatellite.bookorbit_state")
local function restart()
    package.loaded[module_name] = nil
    return require(module_name)
end

local official = {
    server_url = "https://books.example/api/v1",
    username = "reader",
    userkey = "saved-login",
    custom_headers = { ["X-Gateway"] = "official" },
    custom_headers_server_url = "https://books.example/api/v1",
    auto_sync = true,
    catalog_prefer_plain_epubs = false,
    catalog_board = { preset = "library" },
    catalog_downloaded_variants = {
        [account .. "|20|original"] = { path = "/books/read.epub" },
        [other_account .. "|20|original"] = { path = "/books/other.epub" },
    },
    catalog_detail_cache = { stale = true },
    gestures = { hold = "official" },
}
local satellite = { username = "previous", download_dir = "/satellite", catalog_detail_cache = { stale = true } }
satellite.custom_headers = { ["X-Gateway"] = "previous" }
satellite.custom_headers_server_url = "https://other.example/api/v1"
local gestures = { hold = "existing" }
local stored = { bookorbit = official, [satellite_key] = satellite, gestures = gestures, download_dir = "/global" }
G_reader_settings = {
    readSetting = function(_, key) return stored[key] end,
    saveSetting = function(_, key, value) stored[key] = value end,
    delSetting = function(_, key) stored[key] = nil end,
    flush = function() return not flush_failed end,
}

local Import = restart()
assert(Import.hasSource() and Import.stage())
assert(stored[satellite_key] == satellite, "staging must not change the live BookSatellite settings")
assert(Import.apply(satellite_key, satellite) == nil, "the current process keeps its settings")
official.catalog_board.preset = "stats"
local primary = { account_identity = account, books = { read = { bookId = 20, statsWatermark = 75 } } }
assert(fs:write(fs:serialize(primary), official_primary))
local imported, status = restart().apply(satellite_key, satellite)
assert(status == "state" and stored[pending_key] == nil)
assert(imported.username == "reader" and imported.userkey == "saved-login", "saved sign-in is copied")
assert(not imported.custom_headers and not imported.custom_headers_server_url, "gateway credentials stay with the original installation and server")
assert(imported.catalog_board.preset == "library" and imported.catalog_prefer_plain_epubs == false)
assert(imported.auto_sync and imported.download_dir == "/satellite")
assert(imported.catalog_downloaded_variants[account .. "|20|original"].path == "/books/read.epub")
assert(imported.catalog_downloaded_variants[other_account .. "|20|original"] == nil)
assert(imported.catalog_detail_cache == nil and imported.gestures == nil)
assert(stored.bookorbit == official and official.catalog_board.preset == "stats")
assert(stored.gestures == gestures and stored.download_dir == "/global", "KOReader settings stay untouched")
assert(dofile(official_primary).books.read.statsWatermark == 75)
assert(dofile(satellite_primary).books.read.statsWatermark == 75)

official.username = "other"
imported.custom_headers = { ["X-Gateway"] = "satellite" }
imported.custom_headers_server_url = imported.server_url
local scoped = fs.path .. "/" .. State.scopedFilename("bookorbit_sync_state", other_account)
assert(fs:write("return false\n", scoped))
assert(fs:write(fs:serialize({ books = { separate = { bookId = 42 } }, unmatched = { unknown = 12 } }), scoped .. ".old"))
assert(restart().stage())
write_failed = true
local failed, err = restart().apply(satellite_key, imported)
assert(failed == nil and err == "save_failed", "failed state writes keep the import pending")
assert(stored[satellite_key] == imported and stored[pending_key] ~= nil, "the new account is not activated")
write_failed = false
local second
second, status = restart().apply(satellite_key, imported)
assert(status == "state" and second.username == "other")
assert(second.custom_headers["X-Gateway"] == "satellite", "same-server imports keep BookSatellite's gateway settings")
local satellite_other_state = dofile(fs.path .. "/" .. State.scopedFilename("booksatellite_sync_state", other_account))
assert(satellite_other_state.books.separate.bookId == 42 and satellite_other_state.unmatched.unknown == 12)
assert(satellite_other_state.books.read == nil and dofile(satellite_primary).books.read.bookId == 20)
assert(dofile(scoped) == false, "reading the backup does not repair or touch upstream files")

official.username = "new"
assert(restart().stage())
local no_state
no_state, status = restart().apply(satellite_key, second)
assert(no_state.username == "new" and status == "no_state", "a different owner is never imported as the active account")

official.userkey = nil
official.menu_bar_icon = false
assert(restart().stage())
local preferences
preferences, status = restart().apply(satellite_key, no_state)
assert(status == "preferences" and preferences.menu_bar_icon == false)
assert(preferences.username == no_state.username and preferences.userkey == no_state.userkey)

flush_failed = true
assert(restart().stage() == nil and stored[pending_key] == nil, "failed staging does not queue an import")
stored.bookorbit = nil
Import = restart()
assert(not Import.hasSource() and Import.stage() == nil)

local confirmation, notice, restart_code
package.loaded["booksatellite.bookorbit_gettext"] = function(msg) return msg end
package.loaded["booksatellite.bookorbit_dialog_ui"] = {
    confirm = function(opts) confirmation = opts end,
    notice = function(opts) notice = opts end,
}
package.loaded["ui/uimanager"] = { RETURN_CODE_REBOOT = 85, quit = function(_, code) restart_code = code end }

Import.prompt()
assert(notice and not confirmation and not restart_code, "missing BookOrbit settings are explained")
stored.bookorbit, notice = official, nil
Import.prompt()
assert(confirmation and not stored[pending_key] and not restart_code, "replacing BookSatellite data waits for confirmation")
confirmation.on_ok()
assert(notice and not restart_code and not stored[pending_key], "a staging failure is shown without restarting")

flush_failed, notice, confirmation = false, nil, nil
Import.prompt()
assert(confirmation.ok_label == "Import and restart" and not stored[pending_key])
confirmation.on_ok()
assert(stored[pending_key] and restart_code == 85 and not notice, "confirming queues the import and restarts")

fs:cleanup()
print("bookorbit_settings_import_test.lua: ok")
