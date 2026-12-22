-- Account-scoped, one-way mirrors. The union of a complete set of shelves
-- determines file lifetime. KOReader's own collections can also retain a file.
local Activity = require("booksatellite.bookorbit_activity")
local Capabilities = require("booksatellite.bookorbit_capabilities")
local Delivery = require("booksatellite.bookorbit_delivery")
local State = require("booksatellite.bookorbit_state_manager")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local _ = require("booksatellite.bookorbit_gettext")
local T = ffiutil.template
local Collections = {}
local sections = { "collections", "smart-scopes" }

function Collections.config(plugin)
    local settings = plugin.settings
    return (settings.synced_collections or {})[Delivery.key(settings)]
end

-- Keep live progress out of reader settings. Both plugin instances share
-- the same account config, even when a sync started in the file browser.
local running = {}
local observers = setmetatable({}, { __mode = "k" })

function Collections.observe(page, refresh)
    observers[page] = refresh
end

function Collections.progress(plugin)
    return running[Collections.config(plugin)]
end

local function notify(config, message)
    running[config] = message
    for page, refresh in pairs(observers) do
        if not page.closed and Collections.config(page.plugin) == config then pcall(refresh, page) end
    end
end

function Collections.select(plugin, key, title, stop)
    local settings = plugin.settings
    settings.synced_collections = settings.synced_collections or {}
    local config = Collections.config(plugin) or { selected = {}, stop = {} }
    config.stopping = config.stopping or {}
    config.stopping[key] = stop and config.selected[key] or nil
    config.selected[key], config.stop[key] = title, stop
    config.sync_error = nil
    config.revision = (config.revision or 0) + 1
    config.last_sync = nil
    settings.synced_collections[Delivery.key(settings)] = config
    G_reader_settings:flush()
end

-- The settings picker and the sync both need current names. IDs are scoped
-- by kind: collection 7 and SmartScope 7 are unrelated.
function Collections.list(client, selected)
    local entries = {}
    for _, section in ipairs(sections) do
        local needed = not selected
        for key in pairs(selected or {}) do
            if key:match("^([^:]+)") == section then needed = true end
        end
        if needed then
            local body, err = client:catalogSection(section)
            if not body or type(body.items) ~= "table" then return nil, err or "invalid_section" end
            for _, item in ipairs(body.items) do
                local id = tonumber(item.id)
                if id and type(item.title) == "string" and item.title ~= "" then
                    local key = section .. ":" .. id
                    if not selected or selected[key] then
                        table.insert(entries, { key = key, id = id, section = section, title = item.title, count = item.count })
                    end
                end
            end
        end
    end
    return entries
end

local function enumerate(client, config, variant, current, progress)
    local entries, err = Collections.list(client, config.selected)
    if not entries then return nil, err end
    local snapshot = { sources = {}, books = {}, pending = {} }
    local books = {}
    local manifest = #entries > 0 and Capabilities.supports(client, "catalogBulkManifest")
    local version
    for index, entry in ipairs(entries) do
        progress(T(_("Checking %1/%2 · %3"), index, #entries, entry.title), index - 1, #entries, "list")
        snapshot.sources[entry.key] = { title = entry.title, total = 0, on_device = 0 }
        local field = entry.section == "collections" and "collectionId" or "smartScopeId"
        local query = { [field] = entry.id, size = 100 }
        if manifest then query.variant = variant else query.page = 1 end
        local seen, count = {}, 0
        for page = 1, 5000 do
            if not current() then return nil, "cancelled" end
            local body, failure
            if manifest then body, failure = client:catalogManifest(query)
            else body, failure = client:catalogBooks(query) end
            if not body then return nil, failure, entry.key end
            if body.restartRequired or type(body.items) ~= "table" or type(body.hasNext) ~= "boolean"
                    or (version and version ~= body.manifestVersion) then return nil, "incomplete_collection", entry.key end
            version = body.manifestVersion
            for _, book in ipairs(body.items) do
                local id = tonumber(book.id)
                if not id or id <= 0 or id % 1 ~= 0 or seen[id] then return nil, "invalid_book", entry.key end
                seen[id], count = true, count + 1
                if not snapshot.books[id] then
                    snapshot.books[id] = { sources = {} }
                    book.id = id
                    table.insert(books, book)
                end
                snapshot.books[id].sources[entry.key] = true
            end
            if not body.hasNext then
                snapshot.sources[entry.key].total = count
                if (body.total and count ~= body.total) or (entry.count and count ~= entry.count) then
                    return nil, "incomplete_collection", entry.key
                end
                break
            end
            if page == 5000 or #body.items == 0 then return nil, "incomplete_collection", entry.key end
            if manifest then
                if type(body.nextCursor) ~= "string" or body.nextCursor == query.cursor then return nil, "invalid_cursor", entry.key end
                query.cursor = body.nextCursor
            else
                query.page = page + 1
            end
        end
    end
    for key in pairs(config.selected) do
        -- Loss of access is not an instruction to delete a shelf.
        if not snapshot.sources[key] then return nil, "missing_collection", key end
    end
    return snapshot, books
end

local function real(path)
    return path and (ffiutil.realpath(path) or path)
end

-- Use the same file choice, delivery, destination, verification and batched
-- matching as the foreground downloader, without a widget or its checkpoint.
local function download(plugin, Catalog, client, snapshot, books, variant, current, progress, counts)
    if #books == 0 then return true end
    local config = Collections.config(plugin)
    local catalog = setmetatable({
        settings = plugin.settings, client = client, save_settings = function() G_reader_settings:flush() end,
        -- Both file transfers and batched reading-data pulls report here.
        -- Never open a second, foreground bulk download sheet.
        bulkSetProgress = function(_self, ctx, status)
            progress(T(_("%1/%2 · %3"), ctx.index, #books, status), ctx.index - 1, #books, "books")
        end,
        markStackDirty = function() end,
        refreshOnDevice = function(self)
            local maps = State.onDeviceMaps()
            self.on_device, self.on_device_files = maps.byBookId, maps.byFileId
        end,
        isOnDevice = function(self, book)
            local path = self.on_device[book.id]
            return path and lfs.attributes(path, "mode") == "file"
        end,
    }, { __index = Catalog })
    catalog:refreshOnDevice()
    local ctx = catalog:bulkContext{
        variant = variant, format_preset = catalog:bulkFormatPreset(),
        existing_policy = catalog:bulkExistingPolicy().id,
    }
    catalog.bulk_ctx, ctx.recurring, ctx.is_current = ctx, true, current
    ctx.account_current = function() return Collections.config(plugin) == config and plugin.settings.userkey ~= nil end
    for i, book in ipairs(books) do
        if not current() then return nil, "cancelled" end
        ctx.index = i
        progress(T(_("%1/%2 · %3"), i, #books, book.title or _("Checking book...")), i - 1, #books, "books")
        catalog:bulkProcessBook(ctx, book)
        if not current() then
            -- A picker change can interrupt a batch before it is linked.
            if ctx.account_current() then catalog:bulkFlushLinks(ctx, true) end
            return nil, "cancelled"
        end
        catalog:bulkFlushLinks(ctx, false)
    end
    catalog:bulkFlushLinks(ctx, true)
    counts.downloaded, counts.incomplete = ctx.counts.downloaded, ctx.sync_incomplete
    if ctx.counts.failed > 0 then return nil, "download_failed" end
    for id, record in pairs(snapshot.books) do
        local completed = ctx.completed[tostring(id)]
        local path = type(completed) == "table" and completed.path or completed or catalog.on_device[id]
        if path and lfs.attributes(path, "mode") == "file" then record.path = real(path) end
    end
    return true
end

local function availableName(native, title, current)
    local name, n = title, 1
    while native.coll[name] and name ~= current do
        name = title .. (n == 1 and " (BookOrbit)" or " (BookOrbit " .. n .. ")")
        n = n + 1
    end
    return name
end

local function reconcile(native, account, config, snapshot)
    -- Tag native settings too. A user can rename a collection, or replace it
    -- with an unrelated collection of the same name between runs.
    local names, changed = {}, {}
    for name, settings in pairs(native.coll_settings) do
        local tag = settings.booksatellite
        if tag and tag.account == account then names[tag.key] = name end
    end
    for key, action in pairs(config.stop) do
        local name = names[key]
        if name then
            if action == "keep" then native.coll_settings[name].booksatellite = nil
            else native:removeCollection(name) end
            changed[name] = true
        end
    end
    local desired = {}
    for key, source in pairs(snapshot.sources) do
        local old = names[key]
        local tag = old and native.coll_settings[old].booksatellite
        local name = tag and tag.title == source.title and tag.name == old and old
            or availableName(native, source.title, old)
        if not old then native:addCollection(name)
        elseif old ~= name then native:renameCollection(old, name) end
        if not tag or name ~= old or tag.title ~= source.title then
            native.coll_settings[name].booksatellite = { account = account, key = key, title = source.title, name = name }
            changed[name] = true
        end
        source.name, desired[name] = name, {}
    end
    for _, book in pairs(snapshot.books) do
        if book.path then
            for key in pairs(book.sources) do desired[snapshot.sources[key].name][book.path] = true end
        end
    end
    for name, paths in pairs(desired) do
        for path in pairs(native.coll[name]) do
            if not paths[path] then native:removeItem(path, name, true); changed[name] = true end
        end
        for path in pairs(paths) do
            if not native.coll[name][path] then native:addItem(path, name); changed[name] = true end
        end
    end
    if next(changed) then native:write(changed) end
end

local function prune(plugin, native, old, snapshot, config, counts)
    local waiting = {}
    local outbox = plugin:getLifecycleOutbox()
    -- The reader and the file manager can have different cached scans.
    outbox:invalidateScan()
    for _, entry in ipairs(outbox:listMetadata()) do waiting[entry.digest] = true end
    local reader = package.loaded["apps/reader/readerui"]
    local ui = reader and reader.instance or plugin.ui
    local open = ui and ui.document and real(ui.document.file)
    local candidates = old.pending or {}
    for id, book in pairs(old.books) do
        local keep = false
        for key in pairs(book.sources) do if config.stop[key] == "keep" then keep = true end end
        if not keep and book.path then candidates[id] = book.path end
    end
    for id, path in pairs(candidates) do
        if not snapshot.books[id] and lfs.attributes(path, "mode") == "file"
                and not next(native:getCollectionsWithFile(path)) then
            -- Check the actual bytes against the match index. A path alone
            -- must never authorize deletion of a replacement file.
            local hashed, digest = pcall(util.partialMD5, path)
            local match = hashed and digest and State.getBook(digest)
            if not hashed or not digest then
                snapshot.pending[id] = path
            elseif match and match.bookId == id and real(match.file) == path then
                -- Only unlink the book. KOReader's delete dialog also drops
                -- its sidecar, including local annotations and progress.
                if path == open or waiting[digest] or not os.remove(path) then
                    snapshot.pending[id] = path
                else
                    counts.removed = counts.removed + 1
                end
            end
        end
    end
end

local function run(plugin, Catalog, config, progress, cancelled)
    local counts = { downloaded = 0, removed = 0, pending = 0, on_device = 0, missing = 0 }
    progress(_("Syncing collections…"))
    local client = plugin:newClient()
    local account, revision = Delivery.key(plugin.settings), config.revision
    local function current()
        return not (cancelled and cancelled()) and Collections.config(plugin) == config and config.revision == revision
            and plugin.settings.userkey ~= nil and not (plugin.catalog_browser and plugin.catalog_browser.bulk_running)
    end
    local variant, err
    if next(config.selected) then
        variant, err = Delivery.resolve(plugin.settings, client)
        if err then return nil, err end
    end
    local snapshot, books, key = enumerate(client, config, variant, current, progress)
    if not snapshot then return nil, books, key end
    if not current() then return nil, "cancelled" end
    local ok, failure = download(plugin, Catalog, client, snapshot, books, variant, current, progress, counts)
    if not ok then return nil, failure end
    if not current() then return nil, "cancelled" end
    progress(_("Updating KOReader collections…"), #books, #books)
    local old = State.session({ global = true }).global.collections or { books = {} }
    local native = require("readcollection")
    reconcile(native, account, config, snapshot)
    prune(plugin, native, old, snapshot, config, counts)
    for _ in pairs(snapshot.pending) do counts.pending = counts.pending + 1 end
    for _, book in pairs(snapshot.books) do
        if book.path then
            counts.on_device = counts.on_device + 1
            for key in pairs(book.sources) do
                local source = snapshot.sources[key]
                source.on_device = source.on_device + 1
            end
        else
            counts.missing = counts.missing + 1
        end
    end
    State.mutateScoped({ global = true }, function(state) state.global.collections = snapshot end)
    config.book_count, config.stopping = counts.on_device, nil
    config.unavailable = counts.missing
    config.stop, config.pending, config.last_sync = {}, next(snapshot.pending) ~= nil, os.time()
    config.status = {}
    for key, source in pairs(snapshot.sources) do
        config.selected[key] = source.title
        config.status[key] = { on_device = source.on_device, total = source.total }
    end
    if plugin.catalog_browser then
        plugin.catalog_browser:refreshOnDevice()
        plugin.catalog_browser:markStackDirty()
    end
    return true, counts
end

function Collections.run(plugin, Catalog, on_progress, cancelled)
    local config = Collections.config(plugin)
    if not config then return true end
    local revision = config.revision
    local last_phase, last_time
    local function progress(message, done, total, phase)
        -- File transfers report every 5%. Limit full-page e-ink repaints.
        local now = os.time()
        if phase and phase == last_phase and now == last_time then return end
        last_phase, last_time = phase, now
        notify(config, message)
        if on_progress then pcall(on_progress, message, done, total) end
    end
    local called, ok, result, key = pcall(run, plugin, Catalog, config, progress, cancelled)
    running[config] = nil
    if revision ~= config.revision or Collections.config(plugin) ~= config or not plugin.settings.userkey
            or (not ok and cancelled and cancelled()) then
        ok, result = nil, "cancelled"
    elseif not called then
        require("logger").err("BookSatellite: collection sync failed", ok)
        ok, result = nil, "collection_sync"
    end
    if ok then
        config.sync_error = nil
        if plugin.settings.last_error and plugin.settings.last_error.event == "collections" then
            plugin.settings.last_error = nil
        end
        local detail = Activity.detail("collections", result.on_device, result.downloaded, result.removed,
            result.pending, result.missing, result.incomplete)
        Activity.recordSuccess(plugin.settings, "collections", detail)
        result = Activity.detailText(detail)
    elseif result ~= "cancelled" then
        config.sync_error = { code = result or "collection_sync", key = key }
        plugin:recordSyncError("collections", result, Activity.errorLabel(result, _("Could not sync collections")))
    end
    notify(config, nil)
    if ok then G_reader_settings:flush() end
    return ok, result
end

return Collections
