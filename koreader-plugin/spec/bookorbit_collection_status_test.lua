-- Sync status uses only the active account's saved snapshot, even offline.
package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path
package.loaded["gettext"] = function(msg) return msg end
package.loaded["ffi/util"] = { template = function(msg, ...)
    local args = { ... }
    return (msg:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
for _, name in ipairs({ "libs/libkoreader-lfs", "util", "ui/uimanager", "booksatellite.bookorbit_state_manager",
    "booksatellite.bookorbit_board_metrics", "booksatellite.bookorbit_board_ui", "booksatellite.bookorbit_menu_page" }) do
    package.loaded[name] = {}
end
package.loaded["ui/network/manager"] = { isConnected = function() return false end }
package.loaded["booksatellite.bookorbit_menu_ui"] = {
    ago = function(at) if at then return "just now" end end,
    serverHost = function(url) return url end,
}
package.loaded["booksatellite.bookorbit_sweep"] = { syncStatus = function() return {} end }

local Status = require("booksatellite.bookorbit_status_page")
local Collections = require("booksatellite.bookorbit_collections")
local now = os.time()
local config = {
    selected = { ["collections:7"] = "Travel", ["smart-scopes:7"] = "Travel", ["collections:2"] = "Empty" },
    stop = {},
    last_sync = now,
    status = {
        ["collections:7"] = { on_device = 2, total = 3 },
        ["smart-scopes:7"] = { on_device = 3, total = 3 },
        ["collections:2"] = { on_device = 0, total = 0 },
    },
}
local plugin = {
    settings = { server_url = "server", username = "reader", userkey = "key",
        synced_collections = { ["server|reader"] = config } },
    isLoggedIn = function(self) return self.settings.userkey ~= nil end,
}
local data = Status.data(plugin)
assert(not data.online and #data.collections == 3)
assert(data.collections[1].title == "Empty" and data.collections[1].sub == "Synced just now · 0/0 on device")
assert(data.collections[2].key == "collections:7" and data.collections[2].sub == "Some books unavailable · 2/3 on device")
assert(data.collections[3].key == "smart-scopes:7" and data.collections[3].sub == "Synced just now · 3/3 on device")

config.sync_error = { code = "missing_collection", key = "smart-scopes:7" }
data = Status.data(plugin)
assert(data.collections[3].sub:find("unavailable · Last sync · 3/3 on device", 1, true))
assert(data.collections[2].sub:find("Waiting for sync", 1, true), "a failed listing holds back the entire snapshot")
G_reader_settings = { flush = function() end }
Collections.select(plugin, "collections:2", nil, "keep")
data = Status.data(plugin)
assert(data.collection_waiting and not data.collection_error)
assert(data.collections[1].title == "Empty" and data.collections[1].sub == "Waiting to keep locally")
plugin.settings.username = "other"
assert(#Status.data(plugin).collections == 0)
plugin.settings.username, plugin.settings.userkey = "reader", nil
assert(#Status.data(plugin).collections == 0)
print("bookorbit_collection_status_test.lua: ok")
