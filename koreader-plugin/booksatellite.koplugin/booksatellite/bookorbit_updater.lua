--[[--
Self-update support for the BookSatellite KOReader plugin.

Compares semver strings and, when an update is confirmed by the user, downloads
the plugin zip from GitHub Releases and atomically replaces the current
plugin directory. KOReader must be restarted for the new files to load.
]]

local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("booksatellite.bookorbit_gettext")

local BookOrbitBookSync = require("booksatellite.bookorbit_book_sync")
local Releases = require("booksatellite.releases")
local BookOrbitSweep = require("booksatellite.bookorbit_sweep")
local Transfer = require("booksatellite.bookorbit_download_transfer")
local WifiSession = require("booksatellite.bookorbit_wifi_session")
-- Loaded on first use: specs load this module without KOReader's widgets.
local Toast = setmetatable({}, { __index = function(_t, key) return require("booksatellite.bookorbit_toast")[key] end })

local BookOrbitUpdater = {}

BookOrbitUpdater.isNewer = Releases.isNewer

-- Wraps a path in POSIX single quotes, escaping any embedded single quotes.
local function sq(path)
    return "'" .. path:gsub("'", "'\\''") .. "'"
end

-- Extracts every entry of `zip_path` below `raw_dir` with KOReader's Archiver.
-- Returns true, or nil + error string.
local function extractWithArchiver(Archiver, zip_path, raw_dir)
    local arc = Archiver.Reader:new()
    if not arc:open(zip_path) then
        local open_err = arc.err
        arc:close()
        return nil, tostring(open_err or "could not open update archive")
    end
    for entry in arc:iterate() do
        if not entry.path:match("^booksatellite%.koplugin/") or entry.path:find("\\", 1, true)
                or (entry.path .. "/"):find("/../", 1, true)
                or (entry.mode ~= "file" and entry.mode ~= "directory") then
            arc:close()
            return nil, "unexpected update archive entry"
        end
        local ok, err = arc:extractToPath(entry.path, raw_dir .. "/" .. entry.path)
        if not ok then
            local reason = arc.err or err or "archive extraction failed"
            arc:close()
            return nil, tostring(reason)
        end
    end
    local err = arc.err
    arc:close()
    if err then return nil, tostring(err) end
    return true
end

-- Extracts the update zip into `staging`, stripping the zip's root folder.
--
-- KOReader dropped `Device:unpackArchive` in koreader/koreader@751b4978 (July
-- 2026) after its own callers moved to the `ffi/archiver` module, so prefer
-- Archiver and keep the old helper for readers that predate the module. Both
-- are probed at runtime: neither is guaranteed to exist on a given build.
local function unpackUpdate(zip_path, staging, raw_dir)
    local has_archiver, Archiver = pcall(require, "ffi/archiver")
    if has_archiver and type(Archiver) == "table" and Archiver.Reader then
        os.execute("rm -rf " .. sq(raw_dir))
        if not lfs.mkdir(raw_dir) and lfs.attributes(raw_dir, "mode") ~= "directory" then
            return nil, "could not create update staging directory"
        end
        local ok, err = extractWithArchiver(Archiver, zip_path, raw_dir)
        if ok then
            ok, err = os.rename(raw_dir .. "/booksatellite.koplugin", staging)
        end
        os.execute("rm -rf " .. sq(raw_dir))
        return ok, err
    end

    if type(Device.unpackArchive) ~= "function" then
        return nil, "this KOReader build provides no archive extraction support"
    end
    if not lfs.mkdir(staging) and lfs.attributes(staging, "mode") ~= "directory" then
        return nil, "could not create update staging directory"
    end
    local ok, err = Device:unpackArchive(zip_path, staging, true)
    if not ok then
        return nil, tostring(err or "archive extraction failed")
    end
    return true
end

-- Downloads the selected GitHub release and atomically replaces `plugin_dir`.
--
-- Strategy: extract into a staging directory, backup the current plugin dir,
-- rename the new one into place, then clean up. On any failure after the backup
-- the original is restored so the user always has a working plugin.
--
-- release       Validated GitHub release selected by the user
-- `plugin_dir`  Absolute path of the running plugin directory
-- `opts`        Optional { on_progress = function(received, total) }. The
--               transfer runs in a subprocess when a Trapper coroutine is
--               driving, so progress arrives through polled snapshots.
--
-- Returns true on success, or nil + error string on failure.
function BookOrbitUpdater.apply(release, plugin_dir, opts)
    if not Releases.valid(release) then return nil, "invalid_release" end
    opts = opts or {}
    local dir = plugin_dir:gsub("/+$", "")
    local parent_dir = dir:match("^(.*)/[^/]+$")
    local plugin_name = dir:match("([^/]+)$")

    if not parent_dir or parent_dir == "" or not plugin_name then
        return nil, "cannot determine plugin parent directory"
    end

    local tmp_zip  = parent_dir .. "/booksatellite-update.zip"
    local staging  = parent_dir .. "/" .. plugin_name .. ".update"
    local raw_dir  = parent_dir .. "/" .. plugin_name .. ".unpack"
    local backup   = parent_dir .. "/" .. plugin_name .. ".bak"

    -- Remove any leftover staging dirs from a previous failed attempt.
    os.execute("rm -rf " .. sq(staging) .. " " .. sq(raw_dir))

    Transfer.sweepStale(parent_dir)
    local ok, err = Transfer.run{
        root = parent_dir,
        destination = tmp_zip,
        expected_bytes = release.size,
        generation = opts.generation or 1,
        on_progress = opts.on_progress,
        is_current = opts.is_current,
        perform = function(download_opts)
            local completed, result = Trapper:dismissableRunInSubprocess(function()
                local file, reason = Releases.download(release, download_opts)
                return { file = file, err = reason }
            end, {})
            if not completed or not result then return nil, "download interrupted" end
            return result.file, result.err
        end,
    }
    if not ok then
        return nil, err or "download failed"
    end

    -- Extract into a staging directory so a partial unpack never touches the
    -- live plugin directory. Use KOReader's archive helpers instead of the
    -- platform unzip command: unzip warning exit codes vary by platform.
    local ok_unpack, unpack_err = unpackUpdate(tmp_zip, staging, raw_dir)
    os.remove(tmp_zip)

    if not ok_unpack then
        os.execute("rm -rf " .. sq(staging))
        return nil, tostring(unpack_err or "archive extraction failed")
    end

    -- Check the staged files without executing code from the archive.
    local main = io.open(staging .. "/main.lua", "rb")
    local source = main and main:read("*a")
    if main then main:close() end
    if not source or source:match('local PLUGIN_VERSION = "([^"]+)"') ~= release.version
            or lfs.attributes(staging .. "/booksatellite", "mode") ~= "directory"
            or lfs.attributes(staging .. "/_meta.lua", "mode") ~= "file" then
        os.execute("rm -rf " .. sq(staging))
        return nil, "update zip does not contain expected plugin files: " .. plugin_name
    end

    -- Atomic-ish swap (all paths share the same filesystem):
    --   1. backup current plugin
    --   2. move new plugin into place
    --   3. clean up backup and staging
    os.execute("rm -rf " .. sq(backup))
    if not os.rename(dir, backup) then
        os.execute("rm -rf " .. sq(staging))
        return nil, "could not create plugin backup"
    end
    if not os.rename(staging, dir) then
        -- Restore backup so the plugin remains usable.
        os.rename(backup, dir)
        os.execute("rm -rf " .. sq(staging))
        return nil, "could not install updated plugin"
    end

    os.execute("rm -rf " .. sq(backup) .. " " .. sq(staging))
    return true
end

local UPDATE_CHECK_INTERVAL = 24 * 60 * 60
local UpdateCheck = {}

-- Older installs have no saved channel. Installing a ZIP never opts them in.
function UpdateCheck:releaseChannel()
    return self.settings.release_channel == "beta" and "beta" or "stable"
end

function UpdateCheck:setReleaseChannel(channel)
    if channel ~= "stable" and channel ~= "beta" then return end
    if self:releaseChannel() == channel then return end
    self.settings.release_channel = channel
    self.settings.github_release = nil
    self.settings.update_check_last_at = 0
    self.settings.update_dismissed_version = nil
    G_reader_settings:flush()
end

function UpdateCheck:availableUpdate()
    local release = self.settings.github_release
    if Releases.valid(release) and Releases.allowed(release.version, self:releaseChannel())
            and BookOrbitUpdater.isNewer(release.version, self._installed_update or self.PLUGIN_VERSION) then
        return release.version
    end
end

function UpdateCheck:checkForUpdate()
    self:requestUpdateCheck(true, "manual")
end

function UpdateCheck:maybeCheckForUpdate()
    if self.settings.auto_update_check == false or not NetworkMgr:isConnected() then return end
    if BookOrbitSweep.isRunning() or BookOrbitBookSync.isRunning() then return end
    if os.time() - (self.settings.update_check_last_at or 0) < UPDATE_CHECK_INTERVAL then return end
    self:doCheckForUpdate(false)
end

function UpdateCheck:doCheckForUpdate(interactive)
    if self._checking_update or self._updating then return end
    local channel = self:releaseChannel()
    self._checking_update = true
    local checking = interactive and Toast.loading(_("Checking for an update…"))
    -- An unmounted widget keeps automatic checks from trapping reader input.
    local release_wifi = WifiSession.hold()
    local completed, result = Trapper:dismissableRunInSubprocess(function()
        local release, err = Releases.latest(channel)
        return { release = release, err = err }
    end, checking or {})
    release_wifi()
    if checking then checking:close() end
    self._checking_update = false
    if not completed or channel ~= self:releaseChannel() then return end

    -- Throttle failed checks too. A busy reader can trigger many sync events
    -- while GitHub is unavailable or while the first release is pending.
    self.settings.update_check_last_at = os.time()
    local release, err = result and result.release, result and result.err
    if release or err == "no_release" or err == "no_package" then
        self.settings.github_release = release
    end
    G_reader_settings:flush()
    if not release then
        if not interactive then
            logger.dbg("BookSatellite: GitHub update check:", err)
        elseif err == "no_release" then
            Toast.show(_("No BookSatellite release is available on this channel yet."))
        elseif err == "no_package" then
            Toast.error(_("The latest GitHub release has no BookSatellite ZIP."))
        else
            Toast.error(T(_("Could not check for update: %1"), tostring(err or "network error")))
        end
        return
    end

    local latest = self:availableUpdate()
    if not latest then
        if interactive then Toast.show(T(_("BookSatellite is up to date, v%1"), self._installed_update or self.PLUGIN_VERSION)) end
        return
    end
    if not interactive then
        if self.catalog_browser or self.settings.auto_update_check == false
                or self.settings.update_dismissed_version == latest then return end
        self.settings.update_dismissed_version = latest
        G_reader_settings:flush()
    end
    require("booksatellite.bookorbit_update_sheet").open(self, { current = self.PLUGIN_VERSION, latest = latest })
end

-- sheet: the update sheet that asked for it; without one (Update from the
-- menu or Settings) a sheet opens to show the download.
function UpdateCheck:applyUpdate(new_version, sheet)
    if not new_version or self:availableUpdate() ~= new_version then
        Toast.error(_("This update is no longer available. Check for updates again."))
        return
    end
    if not NetworkMgr:isConnected() then
        NetworkMgr:runWhenConnected(function()
            if not sheet or not sheet.closed then self:applyUpdate(new_version, sheet) end
        end)
        return
    end
    local release = self.settings.github_release
    if self._updating then
        Toast.show(_("An update is already in progress."), { icon = "hourglass" })
        return
    end
    self._updating = true
    if sheet then
        sheet:downloading()
    else
        sheet = require("booksatellite.bookorbit_update_sheet").open(self, { current = self.PLUGIN_VERSION, latest = new_version, state = "downloading" })
    end
    -- The transfer owns a background subprocess, so the whole flow needs a
    -- Trapper coroutine; the busy flag clears inside it, not when wrap returns.
    Trapper:wrap(function()
        local ok, err = pcall(function()
            self:_doApplyUpdate(release, sheet)
        end)
        self._updating = false
        if not ok then
            logger.warn("BookSatellite: update failed:", err)
            sheet:failed(T(_("Update failed: %1"), tostring(err)))
        end
    end)
end

function UpdateCheck:_doApplyUpdate(release, sheet)
    if not self.path then
        sheet:failed(_("Cannot find where the plugin is installed."))
        return
    end

    local last_bucket = -1
    local ok, err = BookOrbitUpdater.apply(release, self.path, {
        on_progress = function(received, total)
            local bucket
            if total and total > 0 then
                bucket = math.floor(math.min(100, math.floor(received / total * 100)) / 5)
            else
                bucket = math.floor((received or 0) / (256 * 1024))
            end
            if bucket == last_bucket then return end
            last_bucket = bucket
            sheet:progressed(received, total)
            UIManager:forceRePaint()
        end,
    })

    if not ok then
        if err == 404 then
            self.settings.github_release = nil
            G_reader_settings:flush()
            sheet:failed(_("The BookSatellite ZIP is no longer available on GitHub."))
        elseif err == "hash_mismatch" or err == "size_mismatch" then
            sheet:failed(_("The download did not match the GitHub release."))
        else
            sheet:failed(T(_("Update failed: %1"), tostring(err or "unknown error")))
        end
        return
    end
    -- "Later" postpones the restart. Do not offer the same ZIP again.
    self._installed_update = release.version
    sheet:installed()
end

function BookOrbitUpdater.install(BookOrbit)
    for name, fn in pairs(UpdateCheck) do
        BookOrbit[name] = fn
    end
end

return BookOrbitUpdater
