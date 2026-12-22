-- Pull reading data for newly published files before offering to open them.
-- All exchanges are pull-only. In particular an empty download is never an
-- authoritative list of annotations, even on servers without sidecarState.
local DocSettings = require("docsettings")
local BookList = require("ui/widget/booklist")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local Annotations = require("booksatellite.bookorbit_annotations")
local Bookmarks = require("booksatellite.bookorbit_bookmarks")
local Sidecar = require("booksatellite.bookorbit_sidecar")

local DownloadSync = {}

local function available(file)
    local reader = require("apps/reader/readerui").instance
    return not (reader and reader.document and reader.document.file == file)
        and lfs.attributes(file, "mode") == "file"
end

local function byHash(body)
    local results = {}
    for _, item in ipairs(body and body.results or {}) do
        if item.hash then results[item.hash] = item end
    end
    return results
end

-- The catalog is a fallback for servers without status in book-states.
local statuses = {
    read = "complete", skimmed = "complete", reading = "reading",
    rereading = "reading", on_hold = "abandoned", abandoned = "abandoned",
}

-- Bulk manifests omit readStatus. Book-states collapses unread and to-read
-- into "reading", so disambiguate just those books with one catalog query.
local function catalogStatuses(client, entries, results)
    local ids, known = {}, {}
    for _, entry in ipairs(entries) do
        local result = results[entry.digest]
        local status = entry.detail and entry.detail.readStatus
        if status then
            known[entry.bookId] = status
        elseif entry.bookId and result and (result.statusSet == nil or (result.statusSet and result.status == "reading")) then
            table.insert(ids, entry.bookId)
        end
    end
    if #ids > 0 then
        local body = client:catalogBooks({ ids = table.concat(ids, ","), size = #ids })
        for _, item in ipairs(body and body.items or {}) do known[item.id] = item.readStatus end
    end
    return known
end

local function summaryFor(result, detail, status)
    local summary = Sidecar.stateFromServerResult(result) or {}
    if (not result or result.statusSet == nil) and statuses[status] then
        summary.status, summary.status_known = statuses[status], true
    elseif summary.status == "reading" and (status == "unread" or status == "want_to_read") then
        -- KOReader represents New by the absence of a sidecar.
        summary.status, summary.status_known = nil, false
    end
    if not summary.rating_known and detail and type(detail.rating) == "number" then
        summary.rating = Sidecar.normalizeSummary(detail).rating
        summary.rating_known = summary.rating ~= nil
    end
    return summary
end

local function pullMarks(client, state, entries, module, exchange)
    local requests = {}
    local sidecar_state = Sidecar.resolveExchangeState(client, "new", false)
    for _, entry in ipairs(entries) do
        if not state:getBook(entry.digest).positionIncompatible then
            table.insert(requests, {
                hash = entry.digest, keys = {}, keysComplete = false,
                sidecarState = sidecar_state, changes = {},
            })
        end
    end
    if #requests == 0 then return true end
    local body, err = exchange(client, requests)
    if not body then
        if err == 404 then
            if module == Bookmarks then Bookmarks.markUnsupported(client) end
            return true
        end
        logger.warn("BookSatellite: download mark exchange failed", err)
        return false
    end
    for _, hash in ipairs(body.positionIncompatible or {}) do
        state:markPositionIncompatible(hash)
    end
    local results = byHash(body)
    local complete = true
    for _, entry in ipairs(entries) do
        local response = results[entry.digest]
        if not state:getBook(entry.digest).positionIncompatible then
            if response and available(entry.file) then
                local result, finished = module.applyPending({
                    client = client, state = state, digest = entry.digest,
                    apply_mode = "sidecar", file = entry.file,
                }, response)
                if not finished or result.had_errors or result.failed > 0 then complete = false end
            else
                complete = false
            end
        end
    end
    return complete
end

-- Called once per link batch (at most 20). The progress endpoint is per
-- digest, whereas book states and both initial mark exchanges accept batches.
function DownloadSync.pull(client, state, links, annotation_sync)
    local requests, fresh = {}, {}
    for _, entry in ipairs(links) do
        -- A replacement can have pending edits or a better local position.
        -- Leave reconciliation of an existing sidecar to ordinary sync.
        if available(entry.file) and not DocSettings:hasSidecarFile(entry.file) then
            table.insert(requests, { hash = entry.digest })
            table.insert(fresh, entry)
        end
    end
    if #fresh == 0 then return true end

    local body, err = client:uploadBookStates(requests)
    if not body then logger.warn("BookSatellite: download state pull failed", err) end
    local results = byHash(body)
    local read_status = catalogStatuses(client, fresh, results)
    local complete, initialized = true, {}
    for _, entry in ipairs(fresh) do
        local hash, file = entry.digest, entry.file
        local progress, progress_err = client:getProgress(hash)
        if not results[hash] or not progress then complete = false end
        if not progress then
            logger.warn("BookSatellite: download progress pull failed", progress_err)
            local saved = entry.detail and entry.detail.progress
            if saved and saved.fileId == entry.bookFileId and type(saved.percentage) == "number" then
                progress = { percentage = saved.percentage / 100, progress = saved.koreaderProgress }
            end
        end
        if available(file) and not DocSettings:hasSidecarFile(file) then
            local book = state:getBook(hash)
            local summary = summaryFor(results[hash], entry.detail, read_status[entry.bookId])
            if not Sidecar.initializeDownload(file, book, hash, summary, progress) then complete = false end
            table.insert(initialized, entry)
        end
    end

    if annotation_sync and #initialized > 0 then
        local ann_ok = pullMarks(client, state, initialized, Annotations, client.exchangeAnnotations)
        local bm_ok = not Bookmarks.enabled(client, true)
            or pullMarks(client, state, initialized, Bookmarks, client.exchangeBookmarks)
        complete = complete and ann_ok and bm_ok
        if ann_ok and bm_ok then
            for _, entry in ipairs(initialized) do
                if available(entry.file) and DocSettings:hasSidecarFile(entry.file)
                        and not state:getBook(entry.digest).positionIncompatible then
                    Sidecar.markFile(entry.file)
                end
            end
        end
    end
    for _, entry in ipairs(initialized) do
        BookList.resetBookInfoCache(entry.file)
    end
    return complete
end

return DownloadSync
