-- Proves the bulk download engine enumerates a manifest page at a time, links
-- from the manifest hash without a per-book detail or per-file match request,
-- resumes idempotently from its checkpoint, and falls back to paged catalog
-- enumeration when the server does not advertise the manifest.

local scheduled = {}
local prevent_calls = 0
local allow_calls = 0
local shown_widget

package.loaded["ui/bidi"] = {
    dirpath = function(value) return value end,
    filepath = function(value) return value end,
}
package.loaded["datastorage"] = {
    getSettingsDir = function() return "/tmp/bookorbit-spec" end,
    getDataDir = function() return "/tmp/bookorbit-spec" end,
}
package.loaded["dump"] = function(value) return tostring(value) end
package.loaded["ui/widget/buttondialog"] = {
    new = function(_, opts)
        opts = opts or {}
        function opts:setTitle(title)
            self.title = title
        end
        return opts
    end,
}
package.loaded["ui/widget/infomessage"] = {
    new = function(_, opts)
        return opts or {}
    end,
}
package.loaded["ui/widget/confirmbox"] = package.loaded["ui/widget/infomessage"]
package.loaded["ui/widget/inputdialog"] = package.loaded["ui/widget/infomessage"]
package.loaded["ui/widget/notification"] = package.loaded["ui/widget/infomessage"]
package.loaded["ui/uimanager"] = {
    preventStandby = function()
        prevent_calls = prevent_calls + 1
    end,
    allowStandby = function()
        allow_calls = allow_calls + 1
    end,
    scheduleIn = function(_, _, callback)
        table.insert(scheduled, callback)
    end,
    nextTick = function(_, callback)
        table.insert(scheduled, callback)
    end,
    show = function(_, widget)
        shown_widget = widget
    end,
    close = function() end,
    forceRePaint = function() end,
}

-- Fake filesystem: destination existence, sizes and partial digests are the
-- inputs restart validation depends on.
local files = {}
local hashes = {}
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, attribute)
        local entry = files[path]
        if not entry then return nil end
        if attribute == "size" then return entry.size end
        if attribute == "mode" then return "file" end
        return { mode = "file", size = entry.size }
    end,
    dir = function()
        return function() return nil end
    end,
}
package.loaded["logger"] = {
    err = function(...) print(...) end,
    dbg = function() end,
    warn = function() end,
}
package.loaded["ffi/util"] = {
    template = function(value, ...)
        local result = value
        for index = 1, select("#", ...) do
            local replacement = tostring(select(index, ...))
            result = result:gsub("%%" .. index, function()
                return replacement
            end)
        end
        return result
    end,
}
local made_paths = {}
package.loaded["util"] = {
    makePath = function(path)
        table.insert(made_paths, path)
    end,
    getSafeFilename = function(filename)
        return filename:gsub("[\\/:*?\"<>|]", "_")
    end,
    removeFile = function(path)
        files[path] = nil
    end,
    partialMD5 = function(path)
        return hashes[path]
    end,
    writeToFile = function()
        return true
    end,
}
package.loaded["gettext"] = setmetatable({
    ngettext = function(one, many, count) return count == 1 and one or many end,
}, { __call = function(_, text) return text end })
package.loaded["booksatellite.bookorbit_catalog_util"] = {
    cloneParams = function(value)
        local copy = {}
        for key, item in pairs(value or {}) do copy[key] = item end
        return copy
    end,
    formatBytes = function(value)
        return tostring(value)
    end,
    isSupportedFormat = function()
        return true
    end,
    safeFilenameBase = function()
        return "book"
    end,
    shortText = function(value)
        return value
    end,
    shortPath = function(value)
        return value
    end,
}

local link_batches = {}
local unmatched_batches = {}
local applied_library_versions = {}
package.loaded["booksatellite.bookorbit_state_manager"] = {
    linkFiles = function(entries)
        table.insert(link_batches, entries)
        return #link_batches
    end,
    linkFile = function() end,
    mutateScoped = function(scope)
        table.insert(unmatched_batches, scope.digests)
    end,
    applyLibraryVersion = function(version)
        table.insert(applied_library_versions, version)
    end,
}

local transfers = {}
local transfer_result_hash
package.loaded["booksatellite.bookorbit_download_transfer"] = {
    sweepStale = function() return 0 end,
    isInsideRoot = function(root, path) return path:sub(1, #root + 1) == root .. "/" end,
    run = function(opts)
        table.insert(transfers, opts.destination)
        files[opts.destination] = { size = opts.expected_bytes or 0 }
        local hash = transfer_result_hash and transfer_result_hash(opts) or nil
        hashes[opts.destination] = hash
        return true, nil, { hash = hash, bytes = opts.expected_bytes or 0 }
    end,
}

-- The bulk sheet, choice sheets and pills are drawn elsewhere; here they
-- record what they were given. A run's summary reads as "label: value"
-- lines, the way it is laid out on the sheet.
local plans, choices = {}, {}
local function summaryText(summary)
    local lines = { summary.title }
    for _, row in ipairs(summary.rows) do table.insert(lines, row.label .. ": " .. tostring(row.value)) end
    for _, note in ipairs(summary.notes) do table.insert(lines, note) end
    return table.concat(lines, "\n")
end
package.loaded["booksatellite.bookorbit_bulk_sheet"] = {
    openPlan = function(_, plan)
        table.insert(plans, plan)
        return plan
    end,
    openProgress = function()
        local sheet = {}
        function sheet:update() end
        function sheet:close() self.closed = true end
        function sheet:finished(summary) shown_widget = { title = summaryText(summary), summary = summary } end
        return sheet
    end,
}
package.loaded["booksatellite.bookorbit_dialog_ui"] = {
    choose = function(o) table.insert(choices, o) end,
    actions = function(o) shown_widget = { actions = o } end,
}
package.loaded["booksatellite.bookorbit_toast"] = {
    show = function(text) shown_widget = { text = text } end,
    error = function(text) shown_widget = { text = text } end,
}

package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path

local BulkDownload = require("booksatellite.bookorbit_catalog_bulk_download")
local CatalogDownload = require("booksatellite.bookorbit_catalog_download")
local Capabilities = require("booksatellite.bookorbit_capabilities")

local Catalog = {}
BulkDownload.install(Catalog)
CatalogDownload.install(Catalog)
-- The controller supplies the off-thread boundary; here it runs inline so the
-- test can drive each step deterministically.
function Catalog:runOffThread(fn)
    return fn()
end
function Catalog:fetch(_, fn)
    return fn()
end
function Catalog:persistSetting(key, value)
    self.settings[key] = value
end

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

G_reader_settings = {
    readSetting = function(_, key)
        if key == "download_dir" then return "/downloads" end
        return nil
    end,
}

assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "Series/Book.epub"), "/downloads/Series/Book.epub", "valid device path")
assertEqual(made_paths[1], "/downloads/Series", "valid device parent created")
assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "./Series//Book.epub"), "/downloads/Series/Book.epub", "dot segments normalized")
assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "Standalone/Book: One.epub"), "/downloads/Standalone/Book_ One.epub", "device filename is filesystem safe")
assertEqual(made_paths[3], "/downloads/Standalone", "sanitized device filename keeps its parent")
assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "Series: One/Book? One.epub"), "/downloads/Series_ One/Book_ One.epub", "every device path segment is filesystem safe")
assertEqual(made_paths[4], "/downloads/Series_ One", "sanitized device parent is created")
made_paths = {}
assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "../outside.epub"), "/downloads/fallback.epub", "parent traversal falls back")
assertEqual(Catalog:getLocalDownloadPath("fallback", "epub", "Series\\..\\..\\outside.epub"), "/downloads/fallback.epub", "mixed separator traversal falls back")
assertEqual(#made_paths, 0, "traversal paths do not create directories")

Catalog.settings = {}
Catalog:initBulkDownloadState()
Catalog.refreshOnDevice = function() end
Catalog.markStackDirty = function() end
Catalog.bookMode = function() return false end
Catalog.dashboardMode = function() return false end
Catalog.updateItems = function() end
Catalog.loadOnDevice = function() end
Catalog.isOnDevice = function() return false end
Catalog.onDeviceFilePath = function() return nil end
Catalog.supportedFiles = function(_, detail)
    return detail.files or {}
end

local checkpoint_store = { record = nil, saves = 0, cleared = 0 }
local fake_checkpoint = {
    load = function()
        return checkpoint_store.record
    end,
    save = function(_, record)
        checkpoint_store.saves = checkpoint_store.saves + 1
        checkpoint_store.record = record
        return record
    end,
    clear = function()
        checkpoint_store.cleared = checkpoint_store.cleared + 1
        checkpoint_store.record = nil
    end,
}
Catalog.bulkOpenCheckpoint = function()
    return fake_checkpoint
end

local calls
local function makeClient(opts)
    opts = opts or {}
    calls = { manifest = 0, books = 0, detail = 0, match = 0, version = 0 }
    return {
        server_url = "https://books.example.com/api/v1",
        username = "reader",
        getPluginVersion = function()
            calls.version = calls.version + 1
            if opts.version_error then return nil, opts.version_error end
            return { serverVersion = "1.0", capabilities = opts.capabilities or {} }
        end,
        catalogManifest = function(_, params)
            calls.manifest = calls.manifest + 1
            return opts.manifest(params)
        end,
        catalogBooks = function(_, params)
            calls.books = calls.books + 1
            return opts.books(params)
        end,
        catalogBook = function(_, id)
            calls.detail = calls.detail + 1
            return opts.detail and opts.detail(id) or nil
        end,
        matchCheck = function(_, digests)
            calls.match = calls.match + 1
            return opts.match and opts.match(digests) or { matches = {} }
        end,
    }
end

local function drain(limit)
    local runs = 0
    while #scheduled > 0 do
        runs = runs + 1
        if runs > (limit or 1000) then error("scheduler did not settle") end
        local callback = table.remove(scheduled, 1)
        callback()
    end
end

local function resetRun()
    scheduled = {}
    transfers = {}
    for path in pairs(files) do files[path] = nil end
    for path in pairs(hashes) do hashes[path] = nil end
    link_batches = {}
    unmatched_batches = {}
    applied_library_versions = {}
    checkpoint_store = { record = nil, saves = 0, cleared = 0 }
    fake_checkpoint.load = function() return checkpoint_store.record end
    fake_checkpoint.save = function(_, record)
        checkpoint_store.saves = checkpoint_store.saves + 1
        checkpoint_store.record = record
        return record
    end
    fake_checkpoint.clear = function()
        checkpoint_store.cleared = checkpoint_store.cleared + 1
        checkpoint_store.record = nil
    end
    Capabilities.reset()
    Catalog:initBulkDownloadState()
end

local function manifestBook(id, hash)
    return {
        id = id,
        title = "Book " .. id,
        formats = { "epub" },
        files = {
            {
                id = 100 + id,
                format = "epub",
                sizeBytes = 1000 + id,
                fileHash = hash,
                devicePath = "Books/Book" .. id .. ".epub",
            },
        },
    }
end

resetRun()
Catalog.current_context = { kind = "books", title = "Books", total = 2, params = {} }
Catalog.bulk_select_all = true
assertEqual(Catalog:bulkSelectedCount(), 2, "All count follows the current scope")
Catalog:bulkClearSelectedBooks(false)
assertEqual(Catalog.bulk_select_all, false, "Clear resets All selection")
Catalog.bulk_select_all = true
Catalog:bulkClearSelection(false)
assertEqual(Catalog.bulk_select_all, false, "Exit resets All selection")
Catalog.current_context = nil

assertEqual(Catalog:bulkDownloadLabel(1), "Download 1 book", "a single book uses singular copy")
assertEqual(Catalog:bulkDownloadLabel(3), "Download 3 books", "more than one uses plural copy")

-- A manifest run pages through cursors and never issues a detail or match
-- request: the manifest hash is the digest local match state keys on.
resetRun()
transfer_result_hash = function(opts)
    return "hash" .. tostring(opts.expected_bytes)
end
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        if not params.cursor then
            return {
                items = { manifestBook(1, "hash1001"), manifestBook(2, "hash1002") },
                hasNext = true,
                nextCursor = "cursor-2",
                manifestVersion = "lib-v1",
                restartRequired = false,
            }
        end
        return {
            items = { manifestBook(3, "hash1003") },
            hasNext = false,
            nextCursor = nil,
            manifestVersion = "lib-v1",
            restartRequired = false,
        }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "All", total = 3, params = { sort = "title" } }
assertEqual(prevent_calls, 1, "starting a bulk download prevents standby")
drain()
assertEqual(#transfers, 3, "every manifest book transfers once")
assertEqual(calls.manifest, 2, "enumeration follows the cursor to completion")
assertEqual(calls.detail, 0, "manifest run issues no per-book detail request")
assertEqual(calls.match, 0, "a verified manifest hash needs no match request")
assertEqual(#link_batches, 2, "links flush once per manifest page, not once per file")
assertEqual(#link_batches[1], 2, "the first page links both of its files together")
assertEqual(#link_batches[2], 1, "the second page links its file")
assertEqual(link_batches[1][1].bookFileId, 101, "links carry the manifest file id")
assertEqual(checkpoint_store.record, nil, "a completed run clears its checkpoint")
assertEqual(allow_calls > 0, true, "completion releases standby")
assertEqual(applied_library_versions[1], "lib-v1",
    "the manifest token feeds the shared library-version invalidation path")

-- The manifest filter is sent without the interactive listing's paging and
-- sort inputs, which the endpoint rejects.
resetRun()
local seen_params
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        seen_params = params
        return { items = {}, hasNext = false, manifestVersion = "lib-v1" }
    end,
}
Catalog:startBulkSource{
    kind = "filter",
    label = "Filtered",
    total = 1,
    params = { sort = "title", order = "asc", q = "dune", readStatus = "reading", page = 3 },
}
drain()
assertEqual(seen_params.q, "dune", "manifest keeps the filter")
assertEqual(seen_params.readStatus, "reading", "manifest keeps the read status filter")
assertEqual(seen_params.sort, nil, "manifest drops the listing sort")
assertEqual(seen_params.order, nil, "manifest drops the listing order")
assertEqual(seen_params.page, nil, "manifest drops the listing page")
assertEqual(seen_params.size, 100, "manifest requests a bounded page")

-- Resuming from a checkpoint validates an already-published file against the
-- manifest size and hash instead of transferring it again.
resetRun()
files["/downloads/Books/Book1.epub"] = { size = 1001 }
hashes["/downloads/Books/Book1.epub"] = "hash1001"
checkpoint_store.record = {
    source_key = "https://books.example.com/api/v1|reader|nil|filter|sort=title",
    cursor = "cursor-2",
    manifest_version = "lib-v1",
    completed = { ["1"] = "/downloads/Books/Book1.epub" },
    counts = { downloaded = 4, linked = 4 },
    linked_paths = { ["/downloads/Books/Book1.epub"] = true },
    failures = {},
    processed = 4,
}
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        assertEqual(params.cursor, "cursor-2", "a resumed run continues from the committed cursor")
        return {
            items = { manifestBook(1, "hash1001"), manifestBook(2, "hash1002") },
            hasNext = false,
            manifestVersion = "lib-v1",
        }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "All", total = 6, params = { sort = "title" } }
drain()
assertEqual(#transfers, 1, "a validated published file is not transferred again")
assertEqual(shown_widget.title:find("Linked for sync: 5", 1, true) ~= nil, true,
    "relinking a checkpoint file does not count it twice")
assertEqual(transfers[1], "/downloads/Books/Book2.epub", "only the unfinished book transfers")
assertEqual(#link_batches, 1, "the resumed run still links in one batch")
assertEqual(#link_batches[1], 2, "the validated file is linked alongside the new one")
files["/downloads/Books/Book1.epub"] = nil
files["/downloads/Books/Book2.epub"] = nil

-- An interruption in the middle of a page commits the cursor of that same
-- page, so the resumed run cannot skip the books it had not reached yet.
resetRun()
checkpoint_store.record = {
    source_key = "https://books.example.com/api/v1|reader|nil|filter|sort=title",
    cursor = "cursor-A",
    manifest_version = "lib-v1",
    completed = {},
    counts = {},
    failures = {},
}
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function()
        return {
            items = { manifestBook(1, "hash1001"), manifestBook(2, "hash1002") },
            hasNext = true,
            nextCursor = "cursor-B",
            manifestVersion = "lib-v1",
        }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "All", total = 4, params = { sort = "title" } }
-- Run only the preparation and the first book, then stop the run.
local guard = 0
while Catalog.bulk_ctx and (Catalog.bulk_ctx.index or 0) < 1 do
    guard = guard + 1
    if guard > 20 then error("first book never started") end
    table.remove(scheduled, 1)()
end
Catalog.bulk_ctx.cancel_requested = true
drain()
assertEqual(checkpoint_store.record ~= nil, true, "an interrupted run keeps a checkpoint")
assertEqual(checkpoint_store.record.cursor, "cursor-A", "the checkpoint keeps the cursor of the unfinished page")
assertEqual(checkpoint_store.record.completed["1"], "/downloads/Books/Book1.epub", "the finished destination is recorded")
assertEqual(checkpoint_store.record.completed["2"], nil, "an unreached book is not recorded as complete")

-- A stale checkpoint from another source never resumes into the wrong run.
resetRun()
checkpoint_store.record = { source_key = "https://books.example.com/api/v1|reader|nil|filter|sort=author", cursor = "other", completed = {} }
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        assertEqual(params.cursor, nil, "a mismatched checkpoint restarts enumeration")
        return { items = {}, hasNext = false, manifestVersion = "lib-v1" }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "All", total = 1, params = { sort = "title" } }
drain()
assertEqual(checkpoint_store.cleared > 0, true, "a mismatched checkpoint is discarded")

-- A changed manifest snapshot restarts enumeration rather than silently
-- skipping or duplicating entries.
resetRun()
local restart_served = false
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        if params.cursor and not restart_served then
            restart_served = true
            return { items = {}, hasNext = false, manifestVersion = "lib-v2", restartRequired = true }
        end
        if restart_served then
            return { items = { manifestBook(9, "hash1009") }, hasNext = false, manifestVersion = "lib-v2" }
        end
        return {
            items = { manifestBook(1, "hash1001") },
            hasNext = true,
            nextCursor = "cursor-2",
            manifestVersion = "lib-v1",
        }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "All", total = 2, params = { sort = "title" } }
drain()
assertEqual(restart_served, true, "the server reported the snapshot change")
assertEqual(transfers[#transfers], "/downloads/Books/Book9.epub", "enumeration continues after the restart")

-- Without the advertised capability the run keeps paged catalog enumeration
-- and bounded per-book detail calls instead of loading the whole result set.
resetRun()
Catalog.client = makeClient{
    capabilities = {},
    manifest = function()
        error("manifest must not be requested on a server without the capability")
    end,
    books = function(params)
        assertEqual(params.size, 100, "legacy enumeration stays page-at-a-time")
        if params.page == 1 then
            return { items = { { id = 5, title = "Legacy", formats = { "epub" } } }, hasNext = false }
        end
        return { items = {}, hasNext = false }
    end,
    detail = function(id)
        return {
            id = id,
            title = "Legacy",
            files = { { id = 500, format = "epub", sizeBytes = 42, devicePath = "Books/Legacy.epub" } },
        }
    end,
    match = function()
        return { matches = { { hash = "hash42", bookId = 5, bookFileId = 500 } } }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "Legacy", total = 1, params = {} }
drain()
assertEqual(calls.manifest, 0, "an unsupported server is never asked for a manifest")
assertEqual(calls.books, 1, "legacy enumeration uses the paged catalog listing")
assertEqual(calls.detail, 1, "legacy enumeration resolves file descriptors per book")
assertEqual(calls.match, 1, "a download without a manifest hash falls back to a match check")
assertEqual(#link_batches, 1, "the match result is linked in one batch")

-- A transient version-check failure must not park the plugin on the legacy
-- path for the rest of the session.
Capabilities.reset()
local transient_client = makeClient{ version_error = 503 }
assertEqual(Capabilities.supports(transient_client, "catalogBulkManifest"), nil, "a 5xx leaves support unknown")
assertEqual(Capabilities.cached(transient_client), nil, "a transient failure is not cached")
local recovered = makeClient{ capabilities = { "catalogBulkManifest" } }
assertEqual(Capabilities.supports(recovered, "catalogBulkManifest"), true, "support is re-checked after recovery")

-- Enumeration follows cursors past the old 20,000 book ceiling.
resetRun()
Catalog.isOnDevice = function() return true end
local large_pages = 210
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        local page = tonumber(params.cursor) or 1
        local items = {}
        for index = 1, 100 do
            table.insert(items, manifestBook((page - 1) * 100 + index, "hash"))
        end
        return {
            items = items,
            hasNext = page < large_pages,
            nextCursor = page < large_pages and tostring(page + 1) or nil,
            manifestVersion = "lib-v1",
        }
    end,
}
Catalog:startBulkSource{ kind = "filter", label = "Everything", total = large_pages * 100, params = { sort = "title" } }
drain(large_pages * 100 + large_pages + 100)
assertEqual(Catalog.bulk_ctx, nil, "the large run completes")
assertEqual(calls.manifest, large_pages, "every cursor page is requested")
assertEqual(shown_widget.title:find("Already on this device: 21000", 1, true) ~= nil, true, "the run processed 21000 books")
Catalog.isOnDevice = function() return false end

-- Cancelling stops before the next book starts.
resetRun()
Catalog.client = makeClient{ capabilities = { "catalogBulkManifest" }, manifest = function() return { items = {} } end }
local processed = {}
local cancel_ctx = {
    source = { kind = "ids", ids = { 1, 2 } },
    page = { { id = 1 }, { id = 2 } },
    page_position = 0,
    index = 0,
    total = 2,
    cancel_requested = false,
    cancelled = false,
    counts = { downloaded = 0, linked = 0, skipped_on_device = 0, skipped_unsupported = 0, skipped_existing = 0, path_conflicts = 0, failed = 0 },
    pending_links = {},
    pending_matches = {},
    completed = {},
    failed_books = {},
    failed_titles = {},
    checkpoint = fake_checkpoint,
}
Catalog.bulk_running = true
Catalog.bulk_ctx = cancel_ctx
local original_transfer = package.loaded["booksatellite.bookorbit_download_transfer"].run
package.loaded["booksatellite.bookorbit_download_transfer"].run = function(opts)
    cancel_ctx.cancel_requested = true
    assertEqual(opts.is_current(), true, "stop after current still publishes the current file")
    Catalog.bulk_ctx = {}
    assertEqual(opts.is_current(), false, "a replaced run cannot publish the current file")
    Catalog.bulk_ctx = cancel_ctx
    return true, nil, { hash = "current-file-hash" }
end
local kept_current = Catalog:bulkDownloadFile(cancel_ctx, { id = 1, title = "Current" },
    { id = 101, sizeBytes = 42, fileHash = "current-file-hash" }, "/downloads/current.epub", 1)
assertEqual(kept_current, true, "the completed current file is not counted as a failure")
assertEqual(#cancel_ctx.pending_links, 1, "the completed current file is queued for linking")
package.loaded["booksatellite.bookorbit_download_transfer"].run = original_transfer
cancel_ctx.cancel_requested = false
cancel_ctx.pending_links = {}
local realBulkProcessBook = Catalog.bulkProcessBook
Catalog.bulkProcessBook = function(_, _, book)
    table.insert(processed, book.id)
end
Catalog:bulkQueueStep(cancel_ctx)
assertEqual(#processed, 1, "first queue step processes one book")
assertEqual(#scheduled, 1, "next item waits for a UI event window")
cancel_ctx.cancel_requested = true
table.remove(scheduled, 1)()
assertEqual(#processed, 1, "cancel prevents the second book from starting")
assertEqual(cancel_ctx.cancelled, true, "cancel marks the run as stopped")
assertEqual(Catalog.bulk_running, false, "cancel finishes the bulk run")
assertEqual(checkpoint_store.record ~= nil, true, "a cancelled run keeps its checkpoint for resume")
Catalog.bulkProcessBook = realBulkProcessBook

resetRun()
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function()
        return { items = { manifestBook(1, "hash1001"), manifestBook(2, "hash1002") }, hasNext = false }
    end,
}
local transfer = package.loaded["booksatellite.bookorbit_download_transfer"]
local realTransferRun = transfer.run
transfer.run = function(opts)
    local active = Catalog.bulk_ctx
    active.cancel_requested = true
    assertEqual(opts.is_current(), true, "stop after current file still permits its completed transfer to publish")
    Catalog.bulk_ctx = nil
    assertEqual(opts.is_current(), false, "a discarded bulk context cannot publish a late transfer")
    Catalog.bulk_ctx = active
    return realTransferRun(opts)
end
Catalog:startBulkSource{ kind = "filter", label = "All", total = 2, params = { sort = "title" } }
drain()
transfer.run = realTransferRun
assertEqual(#transfers, 1, "stop during transfer prevents the next book from starting")
assertEqual(checkpoint_store.record.counts.downloaded, 1, "the current completed file counts as downloaded")
assertEqual(checkpoint_store.record.counts.failed, 0, "requested stopping is not a file failure")
assertEqual(checkpoint_store.record.completed["1"] ~= nil, true, "the current published file is checkpointed")
assertEqual(checkpoint_store.record.completed["2"], nil, "the unreached book remains resumable")

-- A run over the books that waited for a connection hands back which of them
-- failed, so the rest stop waiting. One that was stopped, or whose list could not
-- be read, has not tried them all, and any other run settles nothing.
local function runBooks(waiting, failing, client_opts)
    resetRun()
    local settled = {}
    Catalog.waitingDownloaded = function(_, source, failed_books, failed_before)
        table.insert(settled, { source = source, failed = failed_books, failed_before = failed_before })
    end
    transfer.run = function(opts)
        if failing == "stop" then
            Catalog.bulk_ctx.cancel_requested = true
        elseif failing == "one, then stop" then
            Catalog.bulk_ctx.cancel_requested = opts.destination:find("Book2", 1, true) ~= nil
            if not Catalog.bulk_ctx.cancel_requested then return nil, "network_error" end
        elseif failing and opts.destination:find("Book" .. failing, 1, true) then
            return nil, "network_error"
        end
        return realTransferRun(opts)
    end
    Catalog.client = makeClient(client_opts or {
        capabilities = { "catalogBulkManifest" },
        manifest = function()
            return { items = { manifestBook(1, "hash1001"), manifestBook(2, "hash1002") }, hasNext = false, manifestVersion = "lib-v1" }
        end,
    })
    local source = Catalog:bulkBooksSource({ manifestBook(1), manifestBook(2), manifestBook(1) }, "Waiting books")
    source.waiting = waiting
    Catalog:startBulkSource(source)
    drain()
    transfer.run = realTransferRun
    return settled, source
end
local settled, waiting_source = runBooks(true, 2)
assertEqual(table.concat(waiting_source.ids, ","), "1,2", "a book asked for twice is downloaded once")
assertEqual(#settled, 1, "a finished run over waiting books settles them once")
assertEqual(settled[1].source, waiting_source, "for the books it was started with")
assertEqual(#settled[1].failed .. ":" .. settled[1].failed[1].id, "1:2", "naming the one that failed")
assertEqual(#runBooks(true, "stop"), 0, "a stopped run settles nothing")
assertEqual(#runBooks(true, nil, { capabilities = { "catalogBulkManifest" }, manifest = function() return nil, 500 end }), 0,
    "nor does one whose book list could not be read")
assertEqual(#runBooks(nil), 0, "an ordinary run has no waiting books to settle")

-- One that was stopped is picked up where it was, and still knows what failed
-- before it was.
settled, waiting_source = runBooks(true, "one, then stop")
assertEqual(#settled .. "/" .. #checkpoint_store.record.failures, "0/1", "the stopped run keeps its failure")
Catalog:startBulkSource(waiting_source)
drain()
assertEqual(#settled, 1, "the run that finishes it settles the books")
assertEqual(settled[1].failed_before[1].id, 1, "apart from the one that failed before")

-- What can be done with the books picked from a list. One this device answered
-- has only books that are here already.
local function selectionRows(context)
    Catalog.bulkSelectedCount = function() return 2 end
    Catalog.current_context = context
    Catalog:showBulkSelectionActions()
    local labels = {}
    for _, row in ipairs(shown_widget.actions.rows) do
        if row then table.insert(labels, row.label) end
    end
    return table.concat(labels, "|")
end
local selected_count = Catalog.bulkSelectedCount
assertEqual(selectionRows({ kind = "books" }), "Download selected|Select this page|Clear the selection|Done selecting", "a list from the server offers to download")
assertEqual(selectionRows({ kind = "books", answered_here = true }), "Select this page|Clear the selection|Done selecting", "one from this device does not")
Catalog.bulkSelectedCount, Catalog.current_context = selected_count, nil

-- Two books whose device paths collide publish to distinct destinations.
resetRun()
Catalog.client = makeClient{ capabilities = { "catalogBulkManifest" }, manifest = function() return { items = {} } end }
transfer_result_hash = function() return nil end
local collision_ctx = {
    source = { kind = "ids", ids = { 1, 2, 3 } },
    index = 1,
    counts = { downloaded = 0, linked = 0, skipped_on_device = 0, skipped_unsupported = 0, skipped_existing = 0, path_conflicts = 0, failed = 0 },
    destination_paths = {},
    path_conflicts = {},
    existing_files = {},
    failed_books = {},
    failed_titles = {},
    pending_links = {},
    pending_matches = {},
    completed = {},
}
local function collisionBook(id, title, device_path)
    return {
        id = id,
        title = title,
        formats = { "epub" },
        files = { { id = 100 + id, format = "epub", devicePath = device_path } },
    }
end
Catalog.bulkShowStatus = function() end
Catalog.bulkDownloadFile = function(_, _, _, _, local_path)
    table.insert(transfers, local_path)
    return true
end
Catalog:bulkProcessBook(collision_ctx, collisionBook(1, "First", "Shared/Book: One.epub"))
collision_ctx.index = 2
Catalog:bulkProcessBook(collision_ctx, collisionBook(2, "Second", "Shared/Book? One.epub"))
collision_ctx.index = 3
Catalog:bulkProcessBook(collision_ctx, collisionBook(3, "Third", "Shared/Book* One.epub"))

assertEqual(transfers[1], "/downloads/Shared/Book_ One.epub", "first sanitized collision path remains unchanged")
assertEqual(transfers[2], "/downloads/Shared/Book_ One [2].epub", "second sanitized collision path gains book identity")
assertEqual(transfers[3], "/downloads/Shared/Book_ One [3].epub", "third sanitized collision path gains book identity")
assertEqual(collision_ctx.counts.downloaded, 3, "all colliding books download")
assertEqual(collision_ctx.counts.path_conflicts, 2, "collision count recorded")
assertEqual(collision_ctx.path_conflicts[1].conflicting_book_id, 1, "collision owner recorded")
assertEqual(collision_ctx.path_conflicts[1].resolved_path, "/downloads/Shared/Book_ One [2].epub", "resolved collision path recorded")
assertEqual(collision_ctx.destination_paths["/downloads/shared/book_ one.epub"].book_id, 1, "original path ownership retained")
assertEqual(collision_ctx.completed["2"], "/downloads/Shared/Book_ One [2].epub", "checkpoint records the renamed destination")

Catalog.bulkReleaseStandby = function() end
Catalog:bulkFinish(collision_ctx)
assertEqual(shown_widget.title:find("Saved under a new name: 2", 1, true) ~= nil, true, "completion summary keeps conflict count")
assertEqual(shown_widget.title:find("Books whose file names clashed were saved with their BookOrbit ID added.", 1, true) ~= nil, true, "completion summary explains renaming")
assertEqual(shown_widget.title:find(" -> ", 1, true), nil, "completion summary omits long path mappings")

local count_skips = Catalog:bulkCountKnownSkips({ manifestBook(1, "hash1001") })
assertEqual(count_skips.unsupported, 0, "bulk confirmation counts supported formats without a run context")
assertEqual(count_skips.on_device, 0, "unknown variant recognition does not promise a skip")

local oldOnDeviceFilePath = Catalog.onDeviceFilePath
Catalog.onDeviceFilePath = function() return "/downloads/existing.epub" end
assertEqual(Catalog:bulkChooseFile(manifestBook(1, "hash1001")), nil, "ordinary bulk recognizes downloaded variant")
assertEqual(Catalog:bulkChooseFile(manifestBook(1, "hash1001"), true).id, 101, "resumed bulk validates bytes even when local marker exists")
Catalog.onDeviceFilePath = oldOnDeviceFilePath

local resumed_path = "/downloads/unknown-size.epub"
files[resumed_path] = { size = 42 }
hashes[resumed_path] = "prepared-fingerprint"
local resumed_file = { id = 101, selection = "captured-selection", downloadVariant = "audioless_epub" }
local captured = { path = resumed_path, file_id = 101, selection = "captured-selection", size = 42, hash = "prepared-fingerprint" }
local resumed_ctx = { pending_links = {} }
assertEqual(Catalog:bulkValidatePublished(resumed_ctx, resumed_path, resumed_file, 1, captured), true, "unknown-size derivative resumes with captured identity")
resumed_file.selection = "changed-selection"
assertEqual(Catalog:bulkValidatePublished(resumed_ctx, resumed_path, resumed_file, 1, captured), false, "changed selection cannot reuse checkpoint bytes")
resumed_file.selection = "captured-selection"
hashes[resumed_path] = "changed-content"
assertEqual(Catalog:bulkValidatePublished(resumed_ctx, resumed_path, resumed_file, 1, captured), false, "changed local contents restart safely")
assertEqual(Catalog:bulkValidatePublished(resumed_ctx, resumed_path, resumed_file, 1), false, "unknown metadata cannot validate an old path-only checkpoint")

print("bookorbit_catalog_bulk_download_test.lua: ok")

-- A fork discards child UI schedules and object mutations; only the returned
-- body is marshalled back. Drive the real buttons across that boundary.
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
BulkDownload.install(Catalog)
CatalogDownload.install(Catalog)
resetRun()
Catalog.settings = {}
Catalog.runConnected = function(_, fn) return fn() end
local persisted = {}
Catalog.persistSetting = function(self, key, value)
    self.settings[key] = value
    persisted[key] = copy(value)
end
local in_child = false
Catalog.fetch = function(self, _, fn)
    assertEqual(in_child, false, "network boundaries are owned by the parent")
    local parent = {}
    for key, value in pairs(self) do parent[key] = value end
    local parent_scheduled, parent_widget = scheduled, shown_widget
    local parent_prevent, parent_allow = prevent_calls, allow_calls
    self.settings, self.client = copy(self.settings), copy(self.client)
    scheduled = {}
    in_child = true
    local ok, body, err = pcall(fn)
    in_child = false
    for key in pairs(self) do self[key] = nil end
    for key, value in pairs(parent) do self[key] = value end
    scheduled, shown_widget = parent_scheduled, parent_widget
    prevent_calls, allow_calls = parent_prevent, parent_allow
    if not ok then error(body) end
    return copy(body), err
end
local server_override
local server_default = "original"
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest", "readAloudDeliveryVariants", "readAloudDeliverySettings" },
    manifest = function()
        return { items = { manifestBook(1, "hash1001") }, hasNext = false, manifestVersion = "lib-v1" }
    end,
}
function Catalog.client:getDeliverySettings()
    return { readAloudDelivery = server_override or server_default, deviceOverride = server_override,
        credentialDefault = server_default, deviceConfigured = true }
end
function Catalog.client:setDeliverySettings(variant)
    server_override = variant
    return self:getDeliverySettings()
end
function Catalog.client:catalogBook(id, variant)
    return { id = id, variant = variant, files = {} }
end
transfer_result_hash = function(opts) return "hash" .. tostring(opts.expected_bytes) end
Catalog:confirmBulkSource{ kind = "filter", label = "All", total = 1, params = {} }
local plan = plans[#plans]
plan.on_download(plan.scopes[1].source)
assertEqual(Catalog.bulk_running, true, "the Download button starts the run in parent memory")
assertEqual(#scheduled > 0, true, "the Download button schedules enumeration in the parent")
assertEqual(Catalog.bulk_ctx.source.variant, "original", "the run captures the server default")
drain()
assertEqual(#transfers, 1, "the real Download button completes its transfer")
assertEqual(Catalog.bulk_running, false, "the parent observes completion")

Catalog:showDeliveryPreferenceDialog()
assertEqual(choices[#choices].options[1].selected, true, "inherited preference remains selected after the fork")
choices[#choices].on_pick(3)
local key = "https://books.example.com/api/v1|reader"
assertEqual(server_override, "original", "the preference button updates the server")
assertEqual(Catalog.client.delivery_settings.deviceOverride, "original", "the parent retains the new override")
assertEqual(persisted.catalog_delivery_server_profiles[key], "original", "the parent persists the resolved server preference")
Catalog:showDeliveryPreferenceDialog()
assertEqual(choices[#choices].options[3].selected, true, "the new override remains selected")
choices[#choices].on_pick(1)
assertEqual(server_override, nil, "the default button restores server inheritance")
assertEqual(Catalog.client.delivery_settings.deviceOverride, nil, "the parent clears the cached override")

server_default = "audioless_epub"
local fetched = Catalog:fetchDeliveryBook(1)
assertEqual(fetched.variant, "audioless_epub", "book details use the refreshed preference")
assertEqual(Catalog.client.delivery_settings.readAloudDelivery, "audioless_epub", "book detail fetch retains parent preference state")
assertEqual(persisted.catalog_delivery_server_profiles[key], "audioless_epub", "book detail preference survives restart")
Capabilities.remember(Catalog.client, { capabilities = {} })
assertEqual(require("booksatellite.bookorbit_delivery").preference(Catalog.settings, Catalog.client), "audioless_epub", "downgrade preserves the cached server preference")
print("catalog delivery fork isolation: ok")

resetRun()
Catalog.settings = {}
Catalog:showBulkFormatPresetDialog()
local format_picker = choices[#choices]
assertEqual(format_picker.options[1].label, "EPUB first", "EPUB first is the parent choice")
assertEqual(format_picker.options[2].label, "Prefer plain EPUBs", "the preference follows EPUB first")
assertEqual(format_picker.options[2].indent > 0, true, "the preference is indented")
assertEqual(format_picker.options[2].toggle, false, "the preference starts off")

local mixed = manifestBook(31, "hash1031")
mixed.files[1].sourceMediaOverlayAvailable = true
mixed.files[2] = { id = 231, format = "epub", sourceMediaOverlayAvailable = false,
    sizeBytes = 2031, fileHash = "hash2031", devicePath = "Books/Book31 [231].epub" }
assertEqual(Catalog:bulkChooseFile(mixed).id, 131, "EPUB first initially keeps the existing file order")
format_picker.on_pick(2)
assertEqual(Catalog.settings.catalog_prefer_plain_epubs, true, "the bulk toggle saves the shared device preference")
Catalog:showBulkFormatPresetDialog()
format_picker = choices[#choices]
assertEqual(format_picker.options[1].selected, true, "EPUB first stays selected with the preference enabled")
assertEqual(format_picker.options[2].toggle, true, "the toggle reopens enabled")
format_picker.on_pick(3)
assertEqual(Catalog:bulkFormatPreset().id, "pdf", "PDF first keeps its own priority")
assertEqual(Catalog.settings.catalog_prefer_plain_epubs, true, "changing the bulk format keeps the device preference")
Catalog:showBulkFormatPresetDialog()
choices[#choices].on_pick(1)
assertEqual(Catalog:bulkFormatPreset().prefer_plain_epubs, true, "EPUB first uses the saved device preference")

local narrated_only = manifestBook(32, "hash1032")
narrated_only.files[1].sourceMediaOverlayAvailable = true
local pdf_only = manifestBook(33, "hash1033")
pdf_only.formats = { "pdf" }
pdf_only.files[1].format = "pdf"
pdf_only.files[1].devicePath = "Books/Book33.pdf"
local configured_variant = "original"
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest", "readAloudDeliveryVariants", "readAloudDeliverySettings" },
    manifest = function(params)
        assertEqual(params.cursor, nil, "a checkpoint from ordinary EPUB first cannot resume this run")
        assertEqual(params.variant, configured_variant, "fallback still uses the configured read-aloud delivery")
        return { items = { mixed, narrated_only, pdf_only }, hasNext = false, manifestVersion = "lib-v1" }
    end,
}
function Catalog.client:getDeliverySettings()
    return { readAloudDelivery = configured_variant, credentialDefault = configured_variant, deviceConfigured = true }
end
local account_key = require("booksatellite.bookorbit_delivery").key(Catalog.client)
checkpoint_store.record = { source_key = account_key .. "|" .. configured_variant .. "|filter|", cursor = "old-cursor" }
local source = { kind = "filter", label = "All", total = 3, params = {} }
Catalog:startBulkSource(source)
format_picker.on_pick(2)
assertEqual(Catalog:bulkFormatPreset().id, "epub", "switching off restores EPUB first")
drain()
assertEqual(#transfers, 3, "all three books still have eligible files")
assertEqual(transfers[1], "/downloads/Books/Book31 [231].epub", "the run keeps its preference and picks the plain sibling")
assertEqual(transfers[2], "/downloads/Books/Book32.epub", "a read-aloud-only EPUB remains eligible")
assertEqual(transfers[3], "/downloads/Books/Book33.pdf", "the preset still falls back to PDF when there is no EPUB")
assertEqual(calls.detail, 0, "the preference needs no extra requests on the manifest path")

resetRun()
Catalog.settings = {}
Catalog:showBulkFormatPresetDialog()
choices[#choices].on_pick(2)
mixed.files[1].sourceMediaOverlayAvailable = nil
mixed.files[1].downloadVariant = "audioless_epub"
mixed.files[2].sourceMediaOverlayAvailable = nil
mixed.files[2].downloadVariant = "original"
Catalog.isOnDevice = function() return true end
Catalog.onDeviceFilePath = function(_, file)
    if file.id == 131 then return "/downloads/read-aloud.epub" end
end
Catalog.client = makeClient{
    books = function() return { items = { { id = mixed.id, formats = mixed.formats } }, hasNext = false } end,
    detail = function() return mixed end,
}
Catalog:startBulkSource{ kind = "filter", label = "Legacy", total = 1, params = {} }
drain()
assertEqual(calls.detail, 1, "an on-device read-aloud sibling does not skip legacy file selection")
assertEqual(transfers[1], "/downloads/Books/Book31 [231].epub", "legacy metadata identifies the plain EPUB")
Catalog.onDeviceFilePath = function(_, file)
    if file.id == 231 then return "/downloads/plain.epub" end
end
assertEqual(Catalog:bulkChooseFile(mixed), nil, "an on-device plain EPUB does not trigger a read-aloud download")
print("bulk plain EPUB preference: ok")

-- Update compares the preferred file, even when both the book and file are
-- already matched. A skip checkpoint must not hide earlier pages.
resetRun()
Catalog.settings = {}
Catalog:showBulkExistingPolicyDialog()
local policies = choices[#choices]
assertEqual(policies.options[1].selected, true, "skip existing remains the default")
assertEqual(policies.options[2].label, "Update if changed", "update is offered alongside skip and overwrite")
policies.on_pick(2)
assertEqual(persisted.catalog_bulk_existing_policy, "update", "the update choice persists")
Catalog.isOnDevice = function() return true end
local unchanged = manifestBook(1, "hash1001")
unchanged.files[2] = pdf_only.files[1]
local custom = "/downloads/renamed.epub"
local outside = "/elsewhere/Book4.epub"
local function localCopy(path, size, digest)
    files[path] = { size = size }
    hashes[path] = digest
end
localCopy("/downloads/Books/Book1.epub", 1001, "hash1001")
localCopy(custom, 1002, "old")
localCopy("/downloads/Books/Book3.epub", 12, "hash1003")
localCopy(outside, 1004, "old")
Catalog.onDeviceFilePath = function(_, file)
    if file.id == 101 then return "/downloads/Books/Book1.epub" end
    if file.id == 102 then return custom end
    if file.id == 104 then return outside end
end
checkpoint_store.record = { source_key = account_key .. "|nil|filter|", cursor = "skip-cursor" }
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        assertEqual(params.cursor, nil, "update starts at the beginning after a skip run")
        return { items = { unchanged, manifestBook(2, "hash1002"), manifestBook(3, "hash1003"), manifestBook(4, "hash1004") } }
    end,
}
local function startPolicyRun(total)
    Catalog:startBulkSource{ kind = "filter", label = "Updates", total = total or 1, params = {} }
    return Catalog.bulk_ctx
end
local update_ctx = startPolicyRun(4)
policies.on_pick(1)
drain()
assertEqual(update_ctx.counts.skipped_present, 1, "a matching EPUB skips without falling through to PDF")
assertEqual(update_ctx.counts.downloaded, 3, "the running policy stays pinned")
assertEqual(transfers[1], custom, "a same-size change updates its linked path")
assertEqual(transfers[2], "/downloads/Books/Book3.epub", "size mismatch overrides a matching partial hash")
assertEqual(transfers[3], "/downloads/Books/Book4.epub", "a missing file downloads inside the selected root")
assertEqual(hashes[outside], "old", "another download folder stays untouched")
assertEqual(#link_batches[1], 4, "matching and downloaded copies link together")
assertEqual(calls.detail + calls.match, 0, "the manifest suffices to check and link the files")

-- Legacy listings still need details for books marked on device.
resetRun()
policies.on_pick(2)
Catalog.onDeviceFilePath = function() return nil end
localCopy("/downloads/Books/Book1.epub", 1001, "hash1001")
Catalog.client = makeClient{
    books = function() return { items = { { id = 1 }, { id = 2 } } } end,
    detail = function(id) return manifestBook(id, "hash" .. (1000 + id)) end,
}
startPolicyRun(2)
drain()
assertEqual(calls.detail, 2, "legacy on-device hints do not bypass file inspection")
assertEqual(#transfers, 1, "a matching destination skips even without a link")
assertEqual(transfers[1], "/downloads/Books/Book2.epub", "the missing legacy file downloads")

-- A file that cannot be checked stays in place. The other policies retain
-- their original behavior for an unlinked destination.
resetRun()
Catalog.isOnDevice = function() return false end
localCopy("/downloads/Books/Book1.epub", 1001, nil)
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function() return { items = { manifestBook(1, "hash1001") } } end,
}
local unreadable = startPolicyRun()
drain()
assertEqual(unreadable.counts.failed, 1, "a failed local hash is reported for retry")
assertEqual(#transfers, 0, "a failed comparison cannot overwrite the destination")
policies.on_pick(1)
local skipped = startPolicyRun()
drain()
assertEqual(skipped.counts.skipped_existing, 1, "skip still protects an unlinked file")
policies.on_pick(3)
startPolicyRun()
drain()
assertEqual(#transfers, 1, "overwrite still replaces an unlinked file")
policies.on_pick(2)

-- A prepared variant can have neither size nor hash in the manifest.
resetRun()
local prepared = manifestBook(5)
local variant = prepared.files[1]
variant.sizeBytes, variant.selection, variant.downloadVariant = nil, "revision-1", "audioless_epub"
Catalog.client = makeClient{
    capabilities = { "catalogBulkManifest", "readAloudDeliveryVariants" },
    manifest = function() return { items = { prepared } } end,
}
transfer_result_hash = function(opts)
    assertEqual(opts.compare_existing, true, "hashless updates compare the staged copy")
    return variant.selection .. "-digest"
end
startPolicyRun()
drain()
local same_variant = startPolicyRun()
drain()
assertEqual(same_variant.counts.skipped_present, 1, "a matching delivery fingerprint avoids another transfer")
variant.selection = "revision-2"
startPolicyRun()
drain()
assertEqual(#transfers, 2, "a new server selection invalidates the stored fingerprint")
hashes[transfers[2]] = "local-edit"
startPolicyRun()
drain()
assertEqual(#transfers, 3, "the same selection cannot hide changed local content")
print("bulk update if changed: ok")

-- One end-to-end collection scenario, sharing the real bulk engine and its
-- filesystem/transport fixture. Only KOReader's native storage is simulated.
resetRun()
-- Use the controller's real delivery lookup without loading its widgets.
-- A file-id-only stub misses changes to the server's selection token.
do
    local source = assert(io.open("koreader-plugin/booksatellite.koplugin/booksatellite/bookorbit_catalog.lua"))
    local methods = source:read("*a")
    local lookup = assert(methods:match("function BookOrbitCatalog:presentOnDevicePath.-\nend"))
        .. "\n" .. assert(methods:match("function BookOrbitCatalog:onDeviceFilePath.-\nend"))
    source:close()
    local chunk = assert(loadstring(assert(lookup)))
    setfenv(chunk, setmetatable({
        BookOrbitCatalog = Catalog, lfs = require("libs/libkoreader-lfs"),
        BookOrbitStateManager = require("booksatellite.bookorbit_state_manager"),
    }, { __index = _G }))
    chunk()
end
local Collections = require("booksatellite.bookorbit_collections")
local state = package.loaded["booksatellite.bookorbit_state_manager"]
local native = { coll = { Trips = {}, favorites = {} }, coll_settings = { Trips = {}, favorites = {} } }
package.loaded.readcollection = native
function native:addCollection(name) assert(not self.coll[name]); self.coll[name], self.coll_settings[name] = {}, {} end
function native:removeCollection(name) self.coll[name], self.coll_settings[name] = nil, nil end
function native:renameCollection(name, new)
    assert(not self.coll[new])
    self.coll[new], self.coll_settings[new] = self.coll[name], self.coll_settings[name]
    self:removeCollection(name)
end
function native:addItem(path, name) assert(files[path]); self.coll[name][path] = true end
function native:removeItem(path, name) self.coll[name][path] = nil end
function native:getCollectionsWithFile(path)
    local names = {}
    for name, members in pairs(self.coll) do if members[path] then names[name] = true end end
    return names
end
function native:write() end
package.loaded["ffi/util"].realpath = function(path) return path end
local pending = {}
-- Replace the earlier batch counters with the real state manager, keeping
-- the same module table so the bulk engine and the mirror see the same links.
local disk = {}
package.loaded.luasettings = { open = function()
    return {
        readSetting = function(_, key, default) disk[key] = disk[key] or default; return disk[key] end,
        atomicFlush = function() return true end,
    }
end }
for key, method in pairs(dofile("koreader-plugin/booksatellite.koplugin/booksatellite/bookorbit_state_manager.lua")) do
    state[key] = method
end
transfer_result_hash = function(opts) return opts.expected_hash end
local interrupt
local trips, unread, name, broken = { 1, 2 }, { 2, 3 }, "Trips", false
local client = makeClient{
    capabilities = { "catalogBulkManifest" },
    manifest = function(params)
        if broken and params.smartScopeId then return nil, 503 end
        if interrupt then interrupt(); interrupt = nil end
        local ids = params.collectionId == 7 and trips or params.smartScopeId == 7 and unread
        local items = {}
        if #ids > 1 and not params.cursor then
            return { items = { manifestBook(ids[1], "digest" .. ids[1]) }, hasNext = true, nextCursor = "next", manifestVersion = "v1" }
        end
        for i = params.cursor and 2 or 1, #ids do table.insert(items, manifestBook(ids[i], "digest" .. ids[i])) end
        return { items = items, hasNext = false, manifestVersion = "v1" }
    end,
}
function client:catalogSection(section)
    return { items = { { id = "7", title = section == "collections" and name or "Unread" } } }
end
local plugin = {
    settings = { server_url = client.server_url, username = client.username, userkey = "key" },
    newClient = function() return client end,
    getLifecycleOutbox = function() return { invalidateScan = function() end, listMetadata = function() return pending end } end,
}
G_reader_settings.flush = function() end
function plugin:recordSyncError(event, code, message)
    self.settings.last_error = { event = event, code = code, message = message }
end
local function sync() return Collections.run(plugin, Catalog) end
package.loaded["booksatellite.bookorbit_bulk_sheet"].openProgress = function()
    error("a collection sync must not open a bulk sheet")
end
local original_remove = os.remove
os.remove = function(path) assert(files[path]); files[path] = nil; return true end
local a, b, c = "/downloads/Books/Book1.epub", "/downloads/Books/Book2.epub", "/downloads/Books/Book3.epub"
Collections.select(plugin, "collections:7", name)
Collections.select(plugin, "smart-scopes:7", "Unread")
local changes = {}
local observer = { plugin = plugin }
Collections.observe(observer, function(page)
    table.insert(changes, Collections.progress(page.plugin) or "done")
end)
local success, summary = sync()
assert(success and summary:find("3 on device · 3 downloaded · 0 removed", 1, true))
assert(changes[1] == "Syncing collections…" and changes[#changes] == "done")
assert(table.concat(changes):find("Checking 1/2 · Trips", 1, true))
assert(table.concat(changes):find("1/3 · ", 1, true))
local config = Collections.config(plugin)
assert(config.status["collections:7"].on_device == 2 and config.status["smart-scopes:7"].total == 2)
assert(plugin.settings.activity_log[1].kind == "collections")
assert(#transfers == 3 and native.coll["Trips (BookOrbit)"][b] and native.coll.Unread[b])
assert(not next(native.coll.Trips))
native.coll.favorites[a] = true
trips, unread, name, broken = {}, { 2 }, "Travel", true
assert(not sync())
assert(config.sync_error.key == "smart-scopes:7" and config.sync_error.code == 503)
assert(config.status["collections:7"].total == 2 and config.status["smart-scopes:7"].total == 2)
assert(native.coll["Trips (BookOrbit)"][a] and files[c], "partial enumeration never removes anything")
broken, pending = false, { { digest = "digest3" } }
interrupt = function() Collections.select(plugin, "collections:7", nil, "remove") end
assert(not sync() and files[c] and native.coll["Trips (BookOrbit)"][b], "a stale selection cannot publish")
Collections.select(plugin, "collections:7", name)
success, summary = sync()
assert(success and summary:find("1 pending removal", 1, true))
assert(not config.sync_error and not plugin.settings.last_error and config.status["collections:7"].total == 0)
assert(not next(native.coll.Travel) and native.coll.Unread[b] and files[a] and files[b] and files[c])
pending = {}
plugin.ui = { document = { file = c } }
assert(sync() and files[c], "the open document cannot be removed")
plugin.ui = nil
files[b] = nil
success, summary = sync()
assert(success and summary:find("1 downloaded · 1 removed", 1, true))
assert(not files[c] and files[b] and #transfers == 4, "retry removal and repair a missing book")
Collections.select(plugin, "smart-scopes:7", nil, "keep")
trips = { 4 }
assert(sync())
assert(native.coll.Unread[b] and files[b] and files["/downloads/Books/Book4.epub"])
-- A recurring sync normally keeps the linked edition. Update mode must
-- still compare its bytes and replace only a changed copy.
local fourth = "/downloads/Books/Book4.epub"
local before_update = #transfers
hashes[fourth] = "local-edit"
assert(sync() and #transfers == before_update and hashes[fourth] == "local-edit")
plugin.settings.catalog_bulk_existing_policy = "update"
assert(sync() and #transfers == before_update + 1 and hashes[fourth] == "digest4")
assert(sync() and #transfers == before_update + 1 and native.coll.Travel[fourth])
plugin.settings.catalog_bulk_existing_policy = nil

-- Stop while the transfer is in flight. Keep the previous successful
-- counts and membership until the next complete sync.
local stopped = false
trips = { 5 }
local saved_transfer = transfer.run
transfer.run = function(opts)
    assert(opts.is_current())
    stopped = true
    assert(not opts.is_current())
    return nil, "cancelled"
end
local synced, reason = Collections.run(plugin, Catalog, nil, function() return stopped end)
transfer.run = saved_transfer
assert(stopped and not synced and reason == "cancelled" and not config.sync_error)
assert(not Collections.progress(plugin) and native.coll.Travel["/downloads/Books/Book4.epub"])
Collections.select(plugin, "collections:7", nil, "remove")
assert(sync())
assert(not native.coll.Travel and not files["/downloads/Books/Book4.epub"] and files[a] and files[b])

-- A series edit can change both the destination and delivery revision
-- without changing the book, file, or edition.
Capabilities.remember(client, { capabilities = { "catalogBulkManifest", "readAloudDeliveryVariants" } })
local delivery = require("booksatellite.bookorbit_delivery")
delivery.set(plugin.settings, client, "original")
local series_book = manifestBook(6, "digest6")
local edition = series_book.files[1]
edition.selection, edition.downloadVariant, edition.sourceMediaOverlayAvailable = "v1", "original", true
edition.devicePath = "Old Series/Book6.epub"
local original = "/downloads/" .. edition.devicePath
function client:catalogManifest(params)
    assert(params.variant == edition.downloadVariant)
    return { items = { series_book }, hasNext = false, manifestVersion = edition.selection }
end
Collections.select(plugin, "collections:7", name)
assert(sync() and files[original] and native.coll.Travel[original])
native.coll.favorites[original] = true
local before_rename = #transfers
edition.devicePath, edition.selection = "New Series/Book6.epub", "v2"
local renamed = "/downloads/" .. edition.devicePath
assert(sync() and #transfers == before_rename and not files[renamed], "a series rename must not duplicate a book")
edition.fileHash, edition.selection = "revised6", "v3"
assert(sync() and #transfers == before_rename and hashes[original] == "digest6", "skip keeps even an older revision")
assert(native.coll.Travel[original] and native.coll.favorites[original])

plugin.settings.catalog_bulk_existing_policy = "overwrite"
assert(sync() and transfers[before_rename + 1] == original and hashes[original] == "revised6",
    "overwrite replaces a changed revision at the known path")
assert(sync() and #transfers == before_rename + 1 and not files[renamed])
plugin.settings.catalog_bulk_existing_policy = "update"
edition.selection = "v4"
assert(sync() and #transfers == before_rename + 1 and native.coll.Travel[original], "update verifies the previous path")

plugin.settings.catalog_bulk_existing_policy = nil
delivery.set(plugin.settings, client, "audioless_epub")
edition.downloadVariant, edition.selection, edition.fileHash = "audioless_epub", "v5", "text6"
assert(sync() and files[renamed] and native.coll.Travel[renamed], "a different delivery variant still downloads")
assert(files[original] and native.coll.favorites[original] and not native.coll.Travel[original])
files[renamed] = nil
edition.devicePath, edition.selection = "Latest Series/Book6.epub", "v6"
assert(sync() and native.coll.Travel["/downloads/" .. edition.devicePath], "a missing copy uses the current destination")
Collections.select(plugin, "collections:7", nil, "remove")
assert(sync() and not files["/downloads/" .. edition.devicePath] and files[original], "cleanup respects favorites")
os.remove = original_remove
print("synced collections: ok")
