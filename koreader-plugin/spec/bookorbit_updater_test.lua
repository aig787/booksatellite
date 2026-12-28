-- Update extraction and the atomic plugin swap. KOReader dropped
-- `Device:unpackArchive` in July 2026, so the updater probes for the newer
-- `ffi/archiver` module first and falls back to the old helper. Neither is
-- guaranteed to exist: a build that has no extraction support at all must
-- surface an error rather than crash the reader (bookorbit/bookorbit#827).

package.path = "koreader-plugin/booksatellite.koplugin/?.lua;koreader-plugin/spec/?.lua;koreader-plugin/spec/helpers/?.lua;" .. package.path
local runShell = require("run_shell")

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

local function assertTruthy(value, label)
    if not value then
        error(string.format("%s: expected a truthy value, got %s", label, tostring(value)))
    end
end

local function shellQuote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function dirname(path)
    return path:match("^(.*)/[^/]+$")
end

local function pathMode(path)
    if runShell("test -d " .. shellQuote(path)) then return "directory" end
    if runShell("test -f " .. shellQuote(path)) then return "file" end
    return nil
end

local function writeFile(path, content)
    os.execute("mkdir -p " .. shellQuote(dirname(path)))
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
end

local function readFile(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local content = file:read("*a")
    file:close()
    return content
end

-- Minimal lfs backed by the real filesystem: the updater creates and renames
-- directories itself, so a table-tracked fake would not observe its writes.
local lfs = {}

function lfs.attributes(path, attribute)
    local mode = pathMode(path)
    if not mode then return nil end
    if attribute == "mode" then return mode end
    return { mode = mode }
end

function lfs.mkdir(path)
    if pathMode(path) then return nil, "File exists" end
    return runShell("mkdir " .. shellQuote(path)) or nil
end

local Device = {}
local Transfer = {}

package.loaded["ui/widget/confirmbox"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/network/manager"] = {}
package.loaded["ui/trapper"] = {}
package.loaded["ui/uimanager"] = {}
package.loaded["device"] = Device
package.loaded["libs/libkoreader-lfs"] = lfs
package.loaded["logger"] = { dbg = function() end, info = function() end, warn = function() end }
package.loaded["ffi/util"] = { template = function(text) return text end }
package.loaded["gettext"] = function(text) return text end
package.loaded["booksatellite.bookorbit_book_sync"] = {}
package.loaded["booksatellite.bookorbit_api"] = {}
package.loaded["booksatellite.bookorbit_sweep"] = {}
package.loaded["booksatellite.bookorbit_download_transfer"] = Transfer

local BookOrbitUpdater = require("booksatellite.bookorbit_updater")

do
    local plugin = { PLUGIN_VERSION = "1.0.0", UPSTREAM_VERSION = "2.6.1",
        settings = { github_release = { version = "1.0.1", size = 123 } } }
    BookOrbitUpdater.install(plugin)
    assertEqual(plugin:availableUpdate(), "1.0.1", "only the BookSatellite version determines update order")
end

local Releases = require("booksatellite.releases")
local release = { version = "2.6.2", size = 123 }
local updated_main = 'local PLUGIN_VERSION = "2.6.2"\n'
do
    local plugin = { PLUGIN_VERSION = "2.6.1", settings = { update_latest_version = "9.9.9" } }
    BookOrbitUpdater.install(plugin)
    local prompts, requests, errors = 0, 0, 0
    package.loaded["booksatellite.bookorbit_toast"] = {
        loading = function() return { close = function() end } end,
        error = function() errors = errors + 1 end,
        show = function() end,
    }
    package.loaded["booksatellite.bookorbit_update_sheet"] = { open = function(_, opts)
        assertEqual(opts.latest, "2.6.2", "the prompt displays the GitHub version")
        prompts = prompts + 1
    end }
    package.loaded["ui/network/manager"].isConnected = function() return true end
    package.loaded["ui/trapper"].dismissableRunInSubprocess = function(_, fn) return true, fn() end
    package.loaded["booksatellite.bookorbit_book_sync"].isRunning = function() return false end
    package.loaded["booksatellite.bookorbit_sweep"].isRunning = function() return false end
    G_reader_settings = { flush = function() end }
    local latest = Releases.latest
    Releases.latest = function() requests = requests + 1 return release end
    assertEqual(plugin:availableUpdate(), nil, "ignores cached upstream updates")
    plugin:applyUpdate("9.9.9")
    assertEqual(errors, 1, "rejects stale update actions")
    plugin:maybeCheckForUpdate()
    assertEqual(plugin:availableUpdate(), "2.6.2", "the release is cached")
    assertEqual(prompts, 1, "automatic check prompts without installing")
    plugin:maybeCheckForUpdate()
    assertEqual(requests, 1, "daily throttle")
    plugin.settings.update_check_last_at = 0
    plugin:maybeCheckForUpdate()
    assertEqual(requests, 2, "checks again after the throttle expires")
    assertEqual(prompts, 1, "does not repeat a dismissed prompt")
    plugin.settings.auto_update_check = false
    plugin.settings.update_check_last_at = 0
    plugin:maybeCheckForUpdate()
    assertEqual(requests, 2, "opt-out skips automatic checks")
    plugin:doCheckForUpdate(true)
    assertEqual(prompts, 2, "manual check ignores opt-out and dismissal")
    local installed = false
    local sheet = {
        downloading = function() end,
        installed = function() installed = true end,
        failed = function(_, err) error(err) end,
    }
    package.loaded["ui/trapper"].wrap = function(_, fn) fn() end
    local apply = BookOrbitUpdater.apply
    BookOrbitUpdater.apply = function(selected, path)
        assert(selected == release and path == plugin.path)
        return true
    end
    plugin.path = "plugins/booksatellite.koplugin"
    plugin:applyUpdate("2.6.2", sheet)
    assert(installed and not plugin._updating, "the approved update completes")
    assertEqual(plugin:availableUpdate(), nil, "restart later does not offer a duplicate install")
    BookOrbitUpdater.apply = apply
    plugin._installed_update = nil
    Releases.latest = function() return nil, "no_release" end
    plugin:doCheckForUpdate(true)
    assertEqual(plugin:availableUpdate(), nil, "a withdrawn release clears the offer")
    Releases.latest = latest
end

do -- The installed version never controls the reader's channel.
    local settings = { auto_update_check = false, github_release = { version = "1.1.0-rc.2", size = 123 } }
    local plugin = { PLUGIN_VERSION = "1.1.0-rc.1", settings = settings }
    BookOrbitUpdater.install(plugin)
    assertEqual(plugin:releaseChannel(), "stable", "manual RC installation defaults to Stable")
    assertEqual(plugin:availableUpdate(), nil, "Stable ignores cached RCs")
    settings.github_release = { version = "1.0.0", size = 123 }
    assertEqual(plugin:availableUpdate(), nil, "Stable never downgrades a candidate")
    settings.github_release.version = "1.1.0"
    assertEqual(plugin:availableUpdate(), "1.1.0", "Stable offers the final to RC users")
    settings.update_check_last_at, settings.update_dismissed_version = os.time(), "1.1.0"
    local saved
    G_reader_settings.flush = function() saved = settings.release_channel end
    plugin:setReleaseChannel("beta")
    assert(saved == "beta" and not settings.github_release and not settings.update_dismissed_version)
    assert(settings.update_check_last_at == 0 and settings.auto_update_check == false)
    local latest = Releases.latest
    local prompts = 0
    package.loaded["booksatellite.bookorbit_update_sheet"].open = function(_, opts)
        prompts = prompts + 1
        assertEqual(opts.latest, "1.1.0-rc.2", "Beta offers newer candidates")
    end
    Releases.latest = function(channel)
        assertEqual(channel, "beta", "manual checks use the chosen channel")
        return { version = "1.1.0-rc.2", size = 123 }
    end
    plugin:doCheckForUpdate(true)
    assertEqual(prompts, 1, "the Beta offer is shown")
    plugin.PLUGIN_VERSION = "1.1.0"
    assertEqual(plugin:releaseChannel(), "beta", "installing a final preserves Beta")
    assertEqual(plugin:availableUpdate(), nil, "a final outranks an RC")
    plugin.PLUGIN_VERSION = "1.1.0-rc.1"
    Releases.latest = function()
        plugin:setReleaseChannel("stable")
        return { version = "1.1.0-rc.3", size = 123 }
    end
    plugin:doCheckForUpdate(true)
    assert(saved == "stable" and not settings.github_release and settings.update_check_last_at == 0 and prompts == 1,
        "switching back to Stable discards an outstanding Beta response")
    Releases.latest = latest
end

-- Stands in for KOReader's `ffi/archiver`: walks the declared entries and
-- materializes them at the destination paths the updater asks for.
local function fakeArchiver(entries, opts)
    opts = opts or {}
    local Reader = {}
    Reader.__index = Reader

    function Reader:new()
        return setmetatable({ err = nil }, Reader)
    end

    function Reader:open(path)
        if opts.fail_open then
            self.err = "cannot open archive"
            return nil
        end
        self.opened = path
        return true
    end

    function Reader:iterate()
        local index = 0
        return function()
            index = index + 1
            local entry = entries[index]
            if entry then return { path = entry.path, mode = entry.mode } end
        end
    end

    function Reader:extractToPath(key, dest_path)
        if opts.fail_on and key == opts.fail_on then
            self.err = "extraction failed for " .. key
            return false
        end
        for _, entry in ipairs(entries) do
            if entry.path == key then
                if entry.mode == "directory" then
                    os.execute("mkdir -p " .. shellQuote(dest_path))
                else
                    writeFile(dest_path, entry.content or "")
                end
                return true
            end
        end
        self.err = "no such path"
        return false
    end

    function Reader:close() end

    return { Reader = Reader }
end

local ROOTED_ZIP = {
    { path = "booksatellite.koplugin/", mode = "directory" },
    { path = "booksatellite.koplugin/booksatellite/", mode = "directory" },
    { path = "booksatellite.koplugin/main.lua", mode = "file", content = updated_main },
    { path = "booksatellite.koplugin/_meta.lua", mode = "file", content = "-- updated meta\n" },
}

local FLAT_ZIP = {
    { path = "main.lua", mode = "file", content = updated_main },
    { path = "_meta.lua", mode = "file", content = "-- updated meta\n" },
}

-- Builds an installed plugin directory and the Transfer stub that "downloads"
-- into it. Returns the sandbox root and the live plugin directory.
local function setup()
    local root = os.tmpname()
    os.remove(root)
    assert(root:match("^/tmp/") or root:match("^/var/folders/"), "unexpected temporary path")
    assert(runShell("mkdir -p " .. shellQuote(root)))

    local plugin_dir = root .. "/booksatellite.koplugin"
    writeFile(plugin_dir .. "/main.lua", "-- installed main\n")
    writeFile(plugin_dir .. "/_meta.lua", "-- installed meta\n")

    Transfer.sweepStale = function() return 0 end
    Transfer.run = function(spec)
        writeFile(spec.destination, "PK\003\004 fake zip payload")
        return true
    end

    return root, plugin_dir
end

local function cleanup(root)
    if root:match("^/tmp/") or root:match("^/var/folders/") then
        os.execute("rm -rf " .. shellQuote(root))
    end
end

local function useArchiver(archiver)
    package.loaded["ffi/archiver"] = archiver
end

local function withoutArchiver()
    package.loaded["ffi/archiver"] = nil
end

do -- semver comparison
    assertEqual(BookOrbitUpdater.isNewer("1.4.0", "1.3.1"), true, "a newer patch line is newer")
    assertEqual(BookOrbitUpdater.isNewer("v1.4.0", "1.4.0"), false, "an equal version is not newer")
    assertEqual(BookOrbitUpdater.isNewer("1.3.1", "1.4.0"), false, "an older version is not newer")
    assertEqual(BookOrbitUpdater.isNewer("1.10.0", "1.9.0"), true, "minor versions compare numerically")
    assertEqual(BookOrbitUpdater.isNewer(nil, "1.4.0"), false, "a missing candidate is not newer")
    assert(BookOrbitUpdater.isNewer("1.1.0-rc.10", "1.1.0-rc.2"))
    assert(BookOrbitUpdater.isNewer("v1.1.0-rc.1", "1.0.9"))
    assert(not BookOrbitUpdater.isNewer("1.1.0-rc.01", "1.0.9"))
end

do -- The selected RC must match the entire version inside the ZIP.
    local root, plugin_dir = setup()
    local rc = { version = "2.6.2-rc.1", size = 123 }
    local entries = { unpack(ROOTED_ZIP) }
    entries[3] = { path = ROOTED_ZIP[3].path, mode = "file", content = 'local PLUGIN_VERSION = "2.6.2-rc.1"\n' }
    useArchiver(fakeArchiver(entries))
    assert(not BookOrbitUpdater.apply(release, plugin_dir))
    assert(BookOrbitUpdater.apply(rc, plugin_dir))
    assertEqual(readFile(plugin_dir .. "/main.lua"), entries[3].content, "the selected RC is installed")
    cleanup(root)
end

do -- the Archiver path strips the zip's single root directory
    local root, plugin_dir = setup()
    Device.unpackArchive = nil
    useArchiver(fakeArchiver(ROOTED_ZIP))

    local ok, err = BookOrbitUpdater.apply(release, plugin_dir)

    assertEqual(ok, true, "the update applies via Archiver")
    assertEqual(err, nil, "a successful update reports no error")
    assertEqual(readFile(plugin_dir .. "/main.lua"), updated_main, "the new main.lua is installed")
    assertEqual(readFile(plugin_dir .. "/_meta.lua"), "-- updated meta\n", "the new _meta.lua is installed")
    assertEqual(pathMode(root .. "/booksatellite.koplugin.unpack"), nil, "the raw extraction dir is removed")
    assertEqual(pathMode(root .. "/booksatellite.koplugin.update"), nil, "the staging dir is removed")
    assertEqual(pathMode(root .. "/booksatellite.koplugin.bak"), nil, "the backup is removed")
    assertEqual(pathMode(root .. "/booksatellite-update.zip"), nil, "the downloaded zip is removed")
    cleanup(root)
end

do -- reject foreign and unsafe archives before installing anything
    for _, entries in ipairs({
        FLAT_ZIP,
        { { path = "bookorbit.koplugin/main.lua", mode = "file" } },
        { { path = "booksatellite.koplugin/../escape", mode = "file" } },
        { { path = "booksatellite.koplugin/link", mode = "link" } },
    }) do
        local root, plugin_dir = setup()
        useArchiver(fakeArchiver(entries))
        assertEqual(BookOrbitUpdater.apply(release, plugin_dir), nil, "unexpected archive rejected")
        assertEqual(readFile(plugin_dir .. "/main.lua"), "-- installed main\n", "live plugin unchanged")
        cleanup(root)
    end
end

do -- wrong version in a correctly named ZIP
    local root, plugin_dir = setup()
    useArchiver(fakeArchiver(ROOTED_ZIP))
    local ok = BookOrbitUpdater.apply({ version = "2.6.3", size = 123 }, plugin_dir)
    assertEqual(ok, nil, "mismatched release rejected")
    assertEqual(readFile(plugin_dir .. "/main.lua"), "-- installed main\n", "live plugin unchanged")
    cleanup(root)
end

do -- older readers without ffi/archiver still use Device:unpackArchive
    local root, plugin_dir = setup()
    withoutArchiver()
    local seen = {}
    Device.unpackArchive = function(_, archive, extract_to, with_stripped_root)
        seen = { archive = archive, extract_to = extract_to, stripped = with_stripped_root }
        writeFile(extract_to .. "/main.lua", updated_main)
        writeFile(extract_to .. "/_meta.lua", "-- updated meta")
        writeFile(extract_to .. "/booksatellite/releases.lua", "-- updated releases")
        return true
    end

    local ok = BookOrbitUpdater.apply(release, plugin_dir)

    assertEqual(ok, true, "the legacy extraction path applies the update")
    assertEqual(seen.archive, root .. "/booksatellite-update.zip", "the downloaded zip is unpacked")
    assertEqual(seen.extract_to, root .. "/booksatellite.koplugin.update", "extraction targets the staging dir")
    assertEqual(seen.stripped, true, "the legacy helper is asked to strip the archive root")
    assertEqual(readFile(plugin_dir .. "/main.lua"), updated_main, "the new main.lua is installed")
    cleanup(root)
end

do -- regression: no extraction support at all must not crash the reader
    local root, plugin_dir = setup()
    withoutArchiver()
    Device.unpackArchive = nil

    local called, ok, err = pcall(BookOrbitUpdater.apply, release, plugin_dir)

    assertEqual(called, true, "a reader without archive support does not raise")
    assertEqual(ok, nil, "the update reports failure")
    assertTruthy(err and err:find("archive extraction", 1, true), "the error names the missing support")
    assertEqual(readFile(plugin_dir .. "/main.lua"), "-- installed main\n", "the live plugin is left intact")
    cleanup(root)
end

do -- a failed extraction leaves the installed plugin untouched
    local root, plugin_dir = setup()
    Device.unpackArchive = nil
    useArchiver(fakeArchiver(ROOTED_ZIP, { fail_on = "booksatellite.koplugin/_meta.lua" }))

    local ok, err = BookOrbitUpdater.apply(release, plugin_dir)

    assertEqual(ok, nil, "a broken archive reports failure")
    assertTruthy(err, "a broken archive reports an error message")
    assertEqual(readFile(plugin_dir .. "/main.lua"), "-- installed main\n", "the live plugin is left intact")
    assertEqual(pathMode(root .. "/booksatellite.koplugin.unpack"), nil, "the raw extraction dir is cleaned up")
    assertEqual(pathMode(root .. "/booksatellite.koplugin.update"), nil, "the staging dir is cleaned up")
    cleanup(root)
end

do -- a zip missing main.lua is rejected before the swap
    local root, plugin_dir = setup()
    Device.unpackArchive = nil
    useArchiver(fakeArchiver({
        { path = "booksatellite.koplugin/", mode = "directory" },
        { path = "booksatellite.koplugin/_meta.lua", mode = "file", content = "-- only meta\n" },
    }))

    local ok, err = BookOrbitUpdater.apply(release, plugin_dir)

    assertEqual(ok, nil, "an incomplete zip reports failure")
    assertTruthy(err and err:find("expected plugin files", 1, true), "the error explains the rejection")
    assertEqual(readFile(plugin_dir .. "/main.lua"), "-- installed main\n", "the live plugin is left intact")
    cleanup(root)
end

print("bookorbit_updater_test.lua: ok")
