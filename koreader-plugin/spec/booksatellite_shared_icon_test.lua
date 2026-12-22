-- Exercise the real startup and removal hooks against a temporary KOReader data directory.
local root = "koreader-plugin/booksatellite.koplugin"
package.path = root .. "/?.lua;koreader-plugin/spec/helpers/?.lua;" .. package.path
local fs = require("temp_filesystem").new()
local plugin_dir = fs.path .. "/booksatellite.koplugin"
local source = plugin_dir .. "/assets/booksatellite.tab.svg"
local icon = fs.path .. "/icons/booksatellite.svg"
local png = fs.path .. "/icons/booksatellite.png"
local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end
local svg = assert(read(root .. "/assets/booksatellite.tab.svg"))

for _, name in ipairs({ "device", "dispatcher", "ui/widget/infomessage", "ui/network/manager",
    "pluginshare", "ui/trapper", "ui/uimanager", "ffi/util", "booksatellite.bookorbit_annotations",
    "booksatellite.bookorbit_bookmarks", "booksatellite.bookorbit_api", "booksatellite.bookorbit_book_sync",
    "booksatellite.bookorbit_catalog", "booksatellite.bookorbit_highlight_diagnostics",
    "booksatellite.bookorbit_highlight_summary", "booksatellite.bookorbit_lifecycle_outbox",
    "booksatellite.bookorbit_open_annotation_scheduler", "booksatellite.bookorbit_state",
    "booksatellite.bookorbit_state_manager", "booksatellite.bookorbit_stats_reader",
    "booksatellite.bookorbit_sync_coordinator", "booksatellite.bookorbit_sync_job_runner",
    "booksatellite.bookorbit_menu_pin", "booksatellite.bookorbit_sweep", "booksatellite.bookorbit_sidecar" }) do
    package.loaded[name] = {}
end
for _, name in ipairs({ "booksatellite.bookorbit_progress_sync", "booksatellite.bookorbit_updater", "booksatellite.bookorbit_activity" }) do
    package.loaded[name] = { install = function() end }
end
package.loaded["gettext"] = function(text) return text end
package.loaded["logger"] = { warn = function(_, err) error(err) end }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end }
package.loaded["ffi/sha2"] = { md5 = function(data) return data end }
package.loaded["datastorage"] = { getDataDir = function() return fs.path end }
local function attributes(path, key) return fs:attributes(path, key) end
package.loaded["libs/libkoreader-lfs"] = {
    attributes = attributes, symlinkattributes = attributes,
    mkdir = function(path) return fs:makePath(path) end,
}

local saved = { bookorbit = {}, booksatellite = { menu_bar_icon = false } }
G_reader_settings = {
    readSetting = function(_, key) return saved[key] end,
    delSetting = function(_, key) saved[key] = nil end,
    flush = function() end,
}
local Plugin = dofile(root .. "/main.lua")
local function start()
    package.loaded["pluginshare"].booksatellite_auto_open_done = nil
    local instance = setmetatable({ path = plugin_dir, settings = saved.booksatellite }, { __index = Plugin })
    instance:onStart()
    return instance
end

assert(fs:makePath(plugin_dir))
assert(fs:makePath(plugin_dir .. "/assets"))
fs:write(svg, source)
fs.fail_make_path = true
start()
assert(not read(icon) and not saved.booksatellite.shared_icon_md5, "failed exports are not claimed")
fs.fail_make_path = false
local plugin = start()
assert(read(icon) == svg, "startup shares the bundled SVG even with the menu tab hidden")
plugin:onCloseWidget()
plugin:stopPlugin()
assert(read(icon) == svg, "closing a book and disabling the plugin keep the icon")

plugin = start()
assert(os.remove(source))
assert(os.remove(plugin_dir .. "/assets"))
assert(os.remove(plugin_dir))
fs.directories[plugin_dir] = nil
plugin:stopPlugin()
assert(not read(icon) and not saved.booksatellite.shared_icon_md5, "uninstall works after the plugin folder is gone")
assert(saved.booksatellite.menu_bar_icon == false, "ordinary removal preserves preferences")

assert(fs:makePath(plugin_dir .. "/assets"))
fs:write(svg, source)
fs:write("custom", png)
start()
assert(not read(icon) and read(png) == "custom", "an SVG must not shadow a custom PNG")
assert(os.remove(png))
fs:write(svg, icon)
start()
assert(not saved.booksatellite.shared_icon_md5, "even an identical pre-existing icon belongs to the user")
Plugin:deletePluginSettings()
assert(read(icon) == svg)
assert(os.remove(icon))

saved.booksatellite = {}
start()
fs:write("replacement", icon)
start()
Plugin:deletePluginSettings()
assert(read(icon) == "replacement", "a user replacement survives restart and cleanup")
assert(os.remove(icon))

saved.booksatellite = {}
saved.booksatellite_pending_import = { login = {} }
start()
assert(os.remove(source))
Plugin:deletePluginSettings() -- ZenPM can call the module without an active instance.
assert(not read(icon) and not saved.booksatellite and not saved.booksatellite_pending_import)
assert(saved.bookorbit, "settings cleanup leaves the official plugin alone")
fs:cleanup()
print("booksatellite_shared_icon_test: ok")
