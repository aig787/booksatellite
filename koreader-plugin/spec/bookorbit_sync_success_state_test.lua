package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path
for _, name in ipairs({ "device", "dispatcher", "ui/widget/infomessage", "ui/network/manager",
    "ui/widget/notification", "pluginshare", "ui/trapper", "ui/uimanager", "logger",
    "libs/libkoreader-lfs", "ffi/sha2", "ffi/util", "booksatellite.bookorbit_annotations",
    "booksatellite.bookorbit_bookmarks", "booksatellite.bookorbit_api", "booksatellite.bookorbit_book_sync", "booksatellite.bookorbit_catalog",
    "booksatellite.bookorbit_highlight_summary", "booksatellite.bookorbit_lifecycle_outbox", "booksatellite.bookorbit_open_annotation_scheduler",
    "booksatellite.bookorbit_state", "booksatellite.bookorbit_state_manager", "booksatellite.bookorbit_stats_reader",
    "booksatellite.bookorbit_sync_coordinator", "booksatellite.bookorbit_sync_job_runner", "booksatellite.bookorbit_menu_pin", "booksatellite.bookorbit_sweep",
    "booksatellite.bookorbit_sidecar" }) do
    package.loaded[name] = {}
end
package.loaded["gettext"] = function(text) return text end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end }
package.loaded["ui/uimanager"].scheduleIn = function() end
package.loaded["booksatellite.bookorbit_state_manager"].setAccount = function() end
package.loaded["booksatellite.bookorbit_board_metrics"] = { setUserScale = function(scale) return scale end }
package.loaded["booksatellite.bookorbit_menu_pin"].ensure = function() end
for _, name in ipairs({ "booksatellite.bookorbit_main_menu", "booksatellite.bookorbit_progress_sync", "booksatellite.bookorbit_updater" }) do
    package.loaded[name] = { install = function() end }
end
local recorded = {}
package.loaded["booksatellite.bookorbit_activity"] = { recordSuccess = function(_, event) table.insert(recorded, event) end,
    recordError = function(_, event) table.insert(recorded, event) end,
    detail = function(key, ...) return { key = key, args = { ... } } end,
    detailText = function(value) return type(value) == "table" and value.key or value end,
    errorLabel = function(err) return tostring(err) end }
local flushes = 0
G_reader_settings = { flush = function() flushes = flushes + 1 end }
local Plugin = dofile("koreader-plugin/booksatellite.koplugin/main.lua")
assert(Plugin.name == "booksatellite", "BookSatellite uses its own KOReader plugin identifier")
assert(Plugin.PLUGIN_VERSION == dofile("koreader-plugin/booksatellite.koplugin/_meta.lua").version,
    "KOReader and the updater use the same BookSatellite version")
assert(Plugin.UPSTREAM_VERSION:match("^%d+%.%d+%.%d+$") and #Plugin.UPSTREAM_COMMIT == 40
    and Plugin.UPSTREAM_COMMIT:match("^%x+$"), "About identifies the upstream plugin and revision")
do
    local plugin = setmetatable({ settings = { auto_update_check = false } }, { __index = Plugin })
    assert(plugin:apiOpts().plugin_version == Plugin.UPSTREAM_VERSION, "BookOrbit receives its plugin compatibility version")
    function plugin:isLoggedIn() error("GitHub updates must not access BookOrbit account state") end
    local manual, automatic = 0, 0
    function plugin:runInSyncCoroutine(fn) fn() end
    function plugin:doCheckForUpdate(interactive) assert(interactive) manual = manual + 1 end
    function plugin:maybeCheckForUpdate() automatic = automatic + 1 end
    function plugin:getSyncCoordinator() return { isBusy = function() return false end } end
    local network = package.loaded["ui/network/manager"]
    network.runWhenConnected = function(_, fn) fn() end
    network.isConnected = function() return true end
    package.loaded["ui/uimanager"].nextTick = function(_, fn) fn() end
    plugin:requestUpdateCheck(false, "startup")
    plugin:requestUpdateCheck(true, "manual")
    assert(manual == 1 and automatic == 0, "manual checks work with automatic updates off")
    plugin.settings.auto_update_check = nil
    plugin:requestUpdateCheck(false, "startup")
    assert(automatic == 1, "automatic checks default to on for existing installations")
end

do
    local official = { username = "upstream-reader", auto_sync = true, catalog_recent_searches = { "official" } }
    local stored = { bookorbit = official, device_id = "reader" }
    G_reader_settings.readSetting = function(_, key) return stored[key] end
    G_reader_settings.saveSetting = function(_, key, value) stored[key] = value end
    local actions = { bookorbit_open_dashboard = { event = "BookOrbitOpenDashboard" } }
    package.loaded["dispatcher"].registerAction = function(_, id, action) actions[id] = action end
    local ready_callback
    local reader = {
        document = {},
        menu = { registerToMainMenu = function() end },
        registerPostReaderReadyCallback = function(_, callback) ready_callback = callback end,
        getCurrentPage = function() return 1 end,
    }
    local satellite = setmetatable({ ui = reader, applyProvision = function() end }, { __index = Plugin })
    local stamped = 0
    package.loaded["booksatellite.bookorbit_note_stamp"].install = function() stamped = stamped + 1 end
    satellite:init()
    assert(satellite.settings == stored.booksatellite, "BookSatellite persisted separate settings")
    assert(satellite.settings.username == nil and satellite.settings.auto_sync == false, "BookSatellite starts signed out")
    satellite.settings.catalog_recent_searches[1] = "satellite"
    assert(stored.bookorbit == official and official.catalog_recent_searches[1] == "official",
        "BookSatellite preferences do not mutate existing settings")
    assert(actions.bookorbit_open_dashboard.event == "BookOrbitOpenDashboard", "BookSatellite preserves the official gesture")
    local open_action = assert(actions.booksatellite_open_dashboard)
    assert(open_action.event == "BookSatelliteOpenDashboard" and type(satellite.onBookSatelliteOpenDashboard) == "function",
        "BookSatellite has its own gesture handler")
    assert(ready_callback, "BookSatellite schedules a fallback when another plugin consumes ReaderReady")
    ready_callback()
    assert(stamped == 1, "the fallback initializes BookSatellite when ReaderReady was consumed")
    assert(not satellite:onReaderReady(), "BookSatellite does not consume ReaderReady")
    assert(stamped == 1, "BookSatellite initializes the reader once")

    flushes = 0
end

local previous_sync = { event = "progress_push", at = 1 }
local previous_error = { event = "annotation_sync", at = 2 }
local plugin = setmetatable({ settings = { last_sync = previous_sync, last_error = previous_error } }, { __index = Plugin })
plugin:recordSyncSuccess("connection_test", "Connected")
assert(plugin.settings.last_sync == previous_sync, "connection check preserves actual sync timestamp")
assert(plugin.settings.last_error == previous_error, "connection check preserves unrelated sync failure")
plugin.settings.last_error = { event = "connection_test" }
plugin:recordSyncSuccess("connection_test", "Connected")
assert(plugin.settings.last_error == nil, "successful connection clears previous connection failure")
plugin.settings.last_sync = nil
plugin:recordSyncSuccess("connection_test", "Connected")
assert(plugin.settings.last_sync == nil, "connection check cannot imply first sync")
plugin.settings.last_error = previous_error
plugin:recordSyncSuccess("progress_push", "Synced")
assert(plugin.settings.last_sync.event == "progress_push", "actual sync records event")
assert(plugin.settings.last_error == nil, "actual sync clears failure")
plugin.settings.last_error = previous_error
plugin:recordSyncError("connection_test", "network", "Connection refused")
assert(plugin.settings.last_error == previous_error, "connection failure cannot overwrite a sync failure")
plugin.settings.last_error = nil
plugin:recordSyncError("connection_test", "auth", "Login failed")
assert(plugin.settings.last_error.event == "connection_test", "connection failure remains available for diagnosis")
assert(#recorded == 6 and flushes == 6, "all actions persist activity")
print("bookorbit_sync_success_state_test.lua: ok")
