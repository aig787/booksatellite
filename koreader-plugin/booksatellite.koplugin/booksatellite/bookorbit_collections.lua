-- Account-scoped, one-way mirrors. The union of a complete set of shelves
-- determines file lifetime. KOReader's own collections can also retain a file.
local Capabilities = require("booksatellite.bookorbit_capabilities")
local Delivery = require("booksatellite.bookorbit_delivery")
local State = require("booksatellite.bookorbit_state_manager")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Collections = {}
local sections = { "collections", "smart-scopes" }

function Collections.config(plugin)
    local settings = plugin.settings
    return (settings.synced_collections or {})[Delivery.key(settings)]
end

function Collections.select(plugin, key, title, stop)
    local settings = plugin.settings
    settings.synced_collections = settings.synced_collections or {}
    local config = Collections.config(plugin) or { selected = {}, stop = {} }
    config.selected[key], config.stop[key] = title, stop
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

local function enumerate(client, config, variant, current)
    local entries, err = Collections.list(client, config.selected)
    if not entries then return nil, err end
    local snapshot = { sources = {}, books = {}, pending = {} }
    local books = {}
    local manifest = #entries > 0 and Capabilities.supports(client, "catalogBulkManifest")
    local version
    for _, entry in ipairs(entries) do
        snapshot.sources[entry.key] = { title = entry.title }
        local field = entry.section == "collections" and "collectionId" or "smartScopeId"
        local query = { [field] = entry.id, size = 100 }
        if manifest then query.variant = variant else query.page = 1 end
        local seen, count = {}, 0
        for page = 1, 5000 do
            if not current() then return nil, "cancelled" end
            local body, failure
            if manifest then body, failure = client:catalogManifest(query)
            else body, failure = client:catalogBooks(query) end
            if not body then return nil, failure end
            if body.restartRequired or type(body.items) ~= "table" or type(body.hasNext) ~= "boolean"
                    or (version and version ~= body.manifestVersion) then return nil, "incomplete_collection" end
            version = body.manifestVersion
            for _, book in ipairs(body.items) do
                local id = tonumber(book.id)
                if not id or id <= 0 or id % 1 ~= 0 or seen[id] then return nil, "invalid_book" end
                seen[id], count = true, count + 1
                if not snapshot.books[id] then
                    snapshot.books[id] = { sources = {} }
                    book.id = id
                    table.insert(books, book)
                end
                snapshot.books[id].sources[entry.key] = true
            end
            if not body.hasNext then
                if (body.total and count ~= body.total) or (entry.count and count ~= entry.count) then
                    return nil, "incomplete_collection"
                end
                break
            end
            if page == 5000 or #body.items == 0 then return nil, "incomplete_collection" end
            if manifest then
                if type(body.nextCursor) ~= "string" or body.nextCursor == query.cursor then return nil, "invalid_cursor" end
                query.cursor = body.nextCursor
            else
                query.page = page + 1
            end
        end
    end
    for key in pairs(config.selected) do
        -- Loss of access is not an instruction to delete a shelf.
        if not snapshot.sources[key] then return nil, "missing_collection" end
    end
    return snapshot, books
end

local function real(path)
    return path and (ffiutil.realpath(path) or path)
end

-- Use the same file choice, delivery, destination, verification and batched
-- matching as the foreground downloader, without a widget or its checkpoint.
local function download(plugin, Catalog, client, snapshot, books, variant, current)
    if #books == 0 then return true end
    local config = Collections.config(plugin)
    local catalog = setmetatable({
        settings = plugin.settings, client = client, save_settings = function() G_reader_settings:flush() end,
        bulkShowStatus = function() end, markStackDirty = function() end,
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
    local ctx = catalog:bulkContext{ variant = variant, format_preset = catalog:bulkFormatPreset() }
    catalog.bulk_ctx, ctx.recurring, ctx.is_current = ctx, true, current
    ctx.account_current = function() return Collections.config(plugin) == config and plugin.settings.userkey ~= nil end
    for i, book in ipairs(books) do
        if not current() then return nil, "cancelled" end
        ctx.index = i
        catalog:bulkProcessBook(ctx, book)
        if not current() then
            -- A picker change can interrupt a batch before it is linked.
            if ctx.account_current() then catalog:bulkFlushLinks(ctx, true) end
            return nil, "cancelled"
        end
        catalog:bulkFlushLinks(ctx, false)
    end
    catalog:bulkFlushLinks(ctx, true)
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

local function prune(plugin, native, old, snapshot, config)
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
                if path == open or waiting[digest] or not os.remove(path) then snapshot.pending[id] = path end
            end
        end
    end
end

function Collections.run(plugin, Catalog)
    local config = Collections.config(plugin)
    if not config then return true end
    local client = plugin:newClient()
    local account, revision = Delivery.key(plugin.settings), config.revision
    local function current()
        return Collections.config(plugin) == config and config.revision == revision
            and plugin.settings.userkey ~= nil and not (plugin.catalog_browser and plugin.catalog_browser.bulk_running)
    end
    local variant, err
    if next(config.selected) then
        variant, err = Delivery.resolve(plugin.settings, client)
        if err then return nil, err end
    end
    local snapshot, books = enumerate(client, config, variant, current)
    if not snapshot then return nil, books end
    if not current() then return nil, "cancelled" end
    local ok, failure = download(plugin, Catalog, client, snapshot, books, variant, current)
    if not ok then return nil, failure end
    if not current() then return nil, "cancelled" end
    local old = State.session({ global = true }).global.collections or { books = {} }
    local native = require("readcollection")
    reconcile(native, account, config, snapshot)
    prune(plugin, native, old, snapshot, config)
    State.mutateScoped({ global = true }, function(state) state.global.collections = snapshot end)
    for key, source in pairs(snapshot.sources) do config.selected[key] = source.title end
    local count = 0
    for _, record in pairs(snapshot.books) do if record.path then count = count + 1 end end
    config.book_count = count
    config.stop, config.pending, config.last_sync = {}, next(snapshot.pending) ~= nil, os.time()
    G_reader_settings:flush()
    if plugin.catalog_browser then
        plugin.catalog_browser:refreshOnDevice()
        plugin.catalog_browser:markStackDirty()
    end
    return true
end

return Collections
