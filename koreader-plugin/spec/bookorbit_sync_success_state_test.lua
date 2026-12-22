package.path = "koreader-plugin/bookorbit-edge.koplugin/?.lua;" .. package.path
for _, name in ipairs({ "device", "dispatcher", "ui/widget/infomessage", "ui/network/manager",
    "ui/widget/notification", "pluginshare", "ui/trapper", "ui/uimanager", "logger",
    "libs/libkoreader-lfs", "ffi/sha2", "ffi/util", "bookorbit_edge.bookorbit_annotations",
    "bookorbit_edge.bookorbit_bookmarks", "bookorbit_edge.bookorbit_api", "bookorbit_edge.bookorbit_book_sync", "bookorbit_edge.bookorbit_catalog",
    "bookorbit_edge.bookorbit_highlight_summary", "bookorbit_edge.bookorbit_lifecycle_outbox", "bookorbit_edge.bookorbit_open_annotation_scheduler",
    "bookorbit_edge.bookorbit_state", "bookorbit_edge.bookorbit_state_manager", "bookorbit_edge.bookorbit_stats_reader",
    "bookorbit_edge.bookorbit_sync_coordinator", "bookorbit_edge.bookorbit_sync_job_runner", "bookorbit_edge.bookorbit_menu_pin", "bookorbit_edge.bookorbit_sweep",
    "bookorbit_edge.bookorbit_sidecar" }) do
    package.loaded[name] = {}
end
package.loaded["gettext"] = function(text) return text end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end }
package.loaded["ui/uimanager"].scheduleIn = function() end
package.loaded["bookorbit_edge.bookorbit_state_manager"].setAccount = function() end
package.loaded["bookorbit_edge.bookorbit_board_metrics"] = { setUserScale = function(scale) return scale end }
package.loaded["bookorbit_edge.bookorbit_menu_pin"].ensure = function() end
for _, name in ipairs({ "bookorbit_edge.bookorbit_main_menu", "bookorbit_edge.bookorbit_progress_sync", "bookorbit_edge.bookorbit_updater" }) do
    package.loaded[name] = { install = function() end }
end
local recorded = {}
package.loaded["bookorbit_edge.bookorbit_activity"] = { recordSuccess = function(_, event) table.insert(recorded, event) end,
    recordError = function(_, event) table.insert(recorded, event) end,
    detail = function(key, ...) return { key = key, args = { ... } } end,
    detailText = function(value) return type(value) == "table" and value.key or value end,
    errorLabel = function(err) return tostring(err) end }
local flushes = 0
G_reader_settings = { flush = function() flushes = flushes + 1 end }
local Plugin = dofile("koreader-plugin/bookorbit-edge.koplugin/main.lua")
assert(Plugin.name == "bookorbit-edge", "Edge uses its own KOReader plugin identifier")
local update_plugin = setmetatable({}, { __index = Plugin })
function update_plugin:isLoggedIn()
    error("Edge must skip server update checks before accessing account state")
end
update_plugin:requestUpdateCheck(false, "startup")
update_plugin:requestUpdateCheck(true, "manual")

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
    local edge = setmetatable({ ui = reader, applyProvision = function() end }, { __index = Plugin })
    local stamped = 0
    package.loaded["bookorbit_edge.bookorbit_note_stamp"].install = function() stamped = stamped + 1 end
    edge:init()
    assert(edge.settings == stored.bookorbit_edge, "Edge persisted separate settings")
    assert(edge.settings.username == nil and edge.settings.auto_sync == false, "Edge starts signed out")
    edge.settings.catalog_recent_searches[1] = "edge"
    assert(stored.bookorbit == official and official.catalog_recent_searches[1] == "official",
        "Edge preferences do not mutate existing settings")
    assert(actions.bookorbit_open_dashboard.event == "BookOrbitOpenDashboard", "Edge preserves the official gesture")
    local edge_action = assert(actions.bookorbit_edge_open_dashboard)
    assert(type(edge["on" .. edge_action.event]) == "function", "Edge has its own gesture handler")
    assert(ready_callback, "Edge schedules a fallback when another plugin consumes ReaderReady")
    ready_callback()
    assert(stamped == 1, "the fallback initializes Edge when ReaderReady was consumed")
    assert(not edge:onReaderReady(), "Edge does not consume ReaderReady")
    assert(stamped == 1, "Edge initializes the reader once")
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
