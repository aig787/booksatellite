local lfs = require("libs/libkoreader-lfs")
local BookOrbitApi = require("booksatellite.bookorbit_api")
local State = require("booksatellite.bookorbit_state")

local Import = {}

local PENDING_KEY = "booksatellite_pending_import"
local SOURCE_STATE_BASENAME = "bookorbit_sync_state"
local DELIVERY_KEYS = { "catalog_delivery_profiles", "catalog_delivery_server_profiles", "catalog_downloaded_variants" }
local PREFERENCES = {
    annotation_sync = "boolean",
    auto_sync = "boolean",
    catalog_auto_open = "string",
    catalog_board = "table",
    catalog_book_sort = "table",
    catalog_bulk_existing_policy = "string",
    catalog_bulk_format_preset = "string",
    catalog_dashboard_tap_resumes = "boolean",
    catalog_grid_cols = "number",
    catalog_grid_rows = "number",
    catalog_list_views = "table",
    catalog_mosaic_show_titles = "boolean",
    catalog_prefer_plain_epubs = "boolean",
    catalog_recent_searches = "table",
    catalog_view_mode = "string",
    download_dir = "string",
    menu_bar_icon = "boolean",
    pages_before_update = "number",
    skip_sync_when_offline = "boolean",
    sync_backward = "number",
    sync_forward = "number",
    ui_scale = "number",
}

local staged_this_session
local attempted_this_session

function Import.hasSource()
    local settings = G_reader_settings:readSetting("bookorbit")
    return type(settings) == "table" and next(settings) ~= nil
end

-- Both the sign-in page and Account settings offer the same local import.
function Import.prompt()
    local DialogUI = require("booksatellite.bookorbit_dialog_ui")
    local _ = require("booksatellite.bookorbit_gettext")
    local missing = _("No BookOrbit settings were found on this reader.")
    if not Import.hasSource() then
        DialogUI.notice{ title = _("Import from BookOrbit"), text = missing }
        return
    end
    DialogUI.confirm{
        title = _("Import from BookOrbit?"),
        text = _("Copy preferences, any saved sign-in, and sync state for that account into BookSatellite. This replaces the corresponding BookSatellite data."),
        ok_label = _("Import and restart"),
        ok_icon = "download",
        on_ok = function()
            local staged, err = Import.stage()
            if staged then
                local UIManager = require("ui/uimanager")
                UIManager:quit(UIManager.RETURN_CODE_REBOOT or 85)
            else
                DialogUI.notice{
                    title = _("Could not start the BookOrbit import"),
                    text = err == "no_source" and missing or _("KOReader could not save the import. Try again."),
                }
            end
        end,
    }
end

function Import.stage()
    local source = G_reader_settings:readSetting("bookorbit")
    if type(source) ~= "table" or next(source) == nil then return nil, "no_source" end

    local copy = require("util").tableDeepCopy
    local preferences = {}
    for key, value_type in pairs(PREFERENCES) do
        if type(source[key]) == value_type then
            preferences[key] = copy(source[key])
        end
    end
    if preferences.catalog_bulk_format_preset == "epub_prefer_plain" then
        preferences.catalog_bulk_format_preset = "epub"
        if preferences.catalog_prefer_plain_epubs == nil then preferences.catalog_prefer_plain_epubs = true end
    end

    local record = { preferences = preferences }
    local server_url = BookOrbitApi.normalizeServerUrl(source.server_url)
    if server_url and type(source.username) == "string" and source.username ~= ""
            and type(source.userkey) == "string" and source.userkey ~= "" then
        record.login = { server_url = server_url, username = source.username, userkey = source.userkey }
        record.source_account = State.accountIdentity(source)
        record.delivery = {}
        local old_key = source.server_url .. "|" .. source.username
        local new_key = server_url .. "|" .. source.username
        for _, key in ipairs(DELIVERY_KEYS) do
            if type(source[key]) == "table" then
                local entries = {}
                for id, value in pairs(source[key]) do
                    if type(id) == "string" and (id == old_key or id:sub(1, #old_key + 1) == old_key .. "|") then
                        entries[new_key .. id:sub(#old_key + 1)] = copy(value)
                    end
                end
                record.delivery[key] = entries
            end
        end
    end

    -- Keep the current BookSatellite instance and its jobs on their existing settings.
    -- The next process reads the sync state after the official plugin closes.
    local previous = G_reader_settings:readSetting(PENDING_KEY)
    G_reader_settings:saveSetting(PENDING_KEY, record)
    local ok, saved = pcall(G_reader_settings.flush, G_reader_settings)
    if not ok or saved == false then
        G_reader_settings:saveSetting(PENDING_KEY, previous)
        return nil, "save_failed"
    end
    staged_this_session = true
    return true
end

local function isState(data)
    if type(data) ~= "table" then return false end
    if data.account_identity ~= nil and type(data.account_identity) ~= "string" then return false end
    for _, key in ipairs(State.TABLE_KEYS) do
        if data[key] ~= nil and type(data[key]) ~= "table" then return false end
    end
    return true
end

local function hasSyncState(data)
    for _, key in ipairs(State.TABLE_KEYS) do
        if data[key] and next(data[key]) ~= nil then return true end
    end
    return false
end

local function readState(path)
    local exists = false
    for _, candidate in ipairs({ path, path .. ".old" }) do
        if lfs.attributes(candidate, "mode") == "file" then
            exists = true
            local chunk = loadfile(candidate)
            if chunk then
                setfenv(chunk, {})
                local ok, data = pcall(chunk)
                if ok and isState(data) then return data end
            end
        end
    end
    return nil, exists and "unreadable_state" or nil
end

local function officialState(account)
    local root = require("datastorage"):getSettingsDir() .. "/"
    local primary, primary_error = readState(root .. SOURCE_STATE_BASENAME .. ".lua")
    if primary and primary.account_identity == account then return primary end

    local scoped, scoped_error = readState(root .. State.scopedFilename(SOURCE_STATE_BASENAME, account))
    if scoped and (not scoped.account_identity or scoped.account_identity == account) then return scoped end

    -- Before account-scoped state, the primary file had no owner.
    if not scoped and not scoped_error and primary and not primary.account_identity then return primary end
    return nil, scoped_error or primary_error or "no_state"
end

-- Called before this process opens a BookSatellite sync account. Saving the state first
-- leaves the import queued for retry if it fails or startup is interrupted.
function Import.apply(settings_key, current)
    if staged_this_session or attempted_this_session then return end
    local record = G_reader_settings:readSetting(PENDING_KEY)
    if type(record) ~= "table" or type(record.preferences) ~= "table" then return end
    attempted_this_session = true

    local settings = require("util").tableDeepCopy(current)
    for key, value in pairs(record.preferences) do settings[key] = value end

    local status = "preferences"
    if record.login then
        local account = State.accountIdentity(record.login)
        -- Gateway credentials stay with the BookSatellite server they belong to.
        if settings.custom_headers and not BookOrbitApi.sameServer(settings.custom_headers_server_url, record.login.server_url) then
            settings.custom_headers = nil
            settings.custom_headers_server_url = nil
            settings.headers_file_fingerprint = nil
        end
        if State.accountIdentity(current) ~= account then
            settings.catalog_account_identity = nil
            settings.catalog_dashboard_cache = nil
            settings.catalog_dashboard_cache_section = nil
            settings.catalog_detail_cache = nil
            settings.last_sync = nil
            settings.last_error = nil
            settings.last_highlight_sync = nil
            settings.activity_log = nil
        end
        settings.server_url = record.login.server_url
        settings.username = record.login.username
        settings.userkey = record.login.userkey
        for key, entries in pairs(record.delivery or {}) do
            settings[key] = type(settings[key]) == "table" and settings[key] or {}
            for id, value in pairs(entries) do settings[key][id] = value end
        end

        local saved_state, state_status = officialState(record.source_account)
        if saved_state and hasSyncState(saved_state) then
            if not pcall(State.replaceAccount, account, saved_state) then return nil, "save_failed" end
            status = "state"
        else
            status = state_status or "no_state"
        end
    end

    G_reader_settings:saveSetting(settings_key, settings)
    G_reader_settings:delSetting(PENDING_KEY)
    local ok, saved = pcall(G_reader_settings.flush, G_reader_settings)
    if not ok or saved == false then
        G_reader_settings:saveSetting(settings_key, current)
        G_reader_settings:saveSetting(PENDING_KEY, record)
        return nil, "save_failed"
    end
    return settings, status
end

return Import
