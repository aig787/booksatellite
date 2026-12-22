-- Closes queued while offline wait in the lifecycle outbox. The reader's
-- instance drains it when Wi-Fi returns, but after closing a book KOReader shows
-- the file browser, whose instance never listened for the network, so the queue
-- waited for a book open or a manual sync (S-45).

package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path

for _, name in ipairs({ "device", "dispatcher", "ui/widget/infomessage", "ui/network/manager",
    "pluginshare", "ui/trapper", "ui/uimanager", "logger", "libs/libkoreader-lfs", "ffi/sha2",
    "booksatellite.bookorbit_api", "booksatellite.bookorbit_catalog", "booksatellite.bookorbit_lifecycle_outbox", "booksatellite.bookorbit_open_annotation_scheduler",
    "booksatellite.bookorbit_state", "booksatellite.bookorbit_stats_reader", "booksatellite.bookorbit_sync_coordinator", "booksatellite.bookorbit_sync_job_runner",
    "booksatellite.bookorbit_menu_pin" }) do
    package.loaded[name] = {}
end
package.loaded["logger"] = { dbg = function() end, err = function() end }
package.loaded["ffi/util"] = { template = function(text) return text end }
package.loaded["ui/widget/notification"] = { notify = function() end }
package.loaded["gettext"] = function(text) return text end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end }
for _, name in ipairs({ "booksatellite.bookorbit_main_menu", "booksatellite.bookorbit_progress_sync", "booksatellite.bookorbit_updater", "booksatellite.bookorbit_activity" }) do
    package.loaded[name] = { install = function() end }
end
package.loaded["booksatellite.bookorbit_book_sync"] = { isRunning = function() return false end }
package.loaded["booksatellite.bookorbit_sweep"] = { isRunning = function() return false end }
package.loaded["booksatellite.bookorbit_state_manager"] = {
    session = function()
        return { getBook = function() return {} end, flush = function() end }
    end,
}
package.loaded["booksatellite.bookorbit_highlight_summary"] = {
    add = function(summary) return summary end,
    addBookmarks = function(summary) return summary end,
    hasRemoteChanges = function() return false end,
    hasRemoteBookmarkChanges = function() return false end,
}
package.loaded["booksatellite.bookorbit_sidecar"] = {}

package.loaded["booksatellite.bookorbit_annotations"] = {}
package.loaded["booksatellite.bookorbit_bookmarks"] = {}
G_reader_settings = { flush = function() end }

package.loaded["booksatellite.bookorbit_sync_coordinator"].PRIORITY = { auto = 100, manual = 200 }
local Plugin = dofile("koreader-plugin/booksatellite.koplugin/main.lua")

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

local function instance(in_reader, auto_sync)
    return setmetatable({ in_reader = in_reader, settings = { auto_sync = auto_sync } }, { __index = Plugin })
end

local browser = instance(false, true)
browser:registerEvents()
assertEqual(browser.onNetworkConnected, Plugin._onNetworkConnected, "the file browser drains the outbox when Wi-Fi returns")
assertEqual(rawget(browser, "onCloseDocument"), nil, "the file browser takes no reader events")
assertEqual(rawget(browser, "onSuspend"), nil, "nor suspend")

local quiet = instance(false, false)
quiet:registerEvents()
assertEqual(rawget(quiet, "onNetworkConnected"), nil, "auto sync off leaves the network alone")

local reader = instance(true, true)
reader:registerEvents()
assertEqual(reader.onNetworkConnected, Plugin._onNetworkConnected, "the reader still drains on reconnect")
assertEqual(reader.onCloseDocument, Plugin._onCloseDocument, "and keeps its reader events")

-- Exercise the real reconnect and manual sweep paths with the transport
-- boundary stubbed. A reconnect right after a sync should not run it twice.
local config, runs = { selected = { ["collections:7"] = "Trips" }, stop = {} }, 0
package.loaded["booksatellite.bookorbit_collections"] = {
    config = function() return config end,
    run = function(_, _, progress)
        runs = runs + 1
        if progress then progress("1/3 · Trips") end
        config.last_sync = os.time()
        return true, "3 on device"
    end,
}
package.loaded["ui/uimanager"].scheduleIn = function(_, _, fn) fn() end
package.loaded["ui/network/manager"].isConnected = function() return true end
package.loaded["ui/network/manager"].willRerunWhenConnected = function() return false end
package.loaded["booksatellite.bookorbit_sweep"].run = function(opts)
    opts.on_finish(opts.sync_collections(opts.on_progress))
end
browser.settings.server_url, browser.settings.username, browser.settings.userkey = "server", "user", "key"
browser.settings.synced_collections = { config }
browser.requestLifecycleOutboxDrain = function() end
browser.requestProgressPull = function() end
browser.requestUpdateCheck = function() end
browser.apiOpts = function() return {} end
browser.runInSyncCoroutine = function(_, fn) fn() end
browser.submitSyncJob = function(_, job) job.run(function() end) end
browser:onNetworkConnected()
browser:onNetworkConnected()
assertEqual(runs, 1, "duplicate reconnects share a collection refresh")
browser.settings.auto_sync = false
config.last_sync = nil
browser:requestCollectionSync("startup")
assertEqual(runs, 1, "auto-sync off leaves subscriptions alone")
local finished_at, progress, summary
browser:startSweep({
    on_progress = function(message) progress = message end,
    on_done = function(err, result) assert(not err); finished_at, summary = runs, result end,
})
assertEqual(progress, "1/3 · Trips", "a manual sync reports collection progress")
assertEqual(summary, "3 on device", "the calling page gets collection results")
assertEqual(finished_at, 2, "manual sync waits for collections")
assertEqual(runs, 2, "manual library sync still includes collections")

print("bookorbit_browser_network_drain_test: ok")
