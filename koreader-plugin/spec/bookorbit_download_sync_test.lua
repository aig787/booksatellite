-- Exercise the real link transaction, batched pulls, sidecar writes and offline
-- first open with an in-memory KOReader settings store and a fake server.
package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path
local files, cached, disk, flushes = {}, {}, {}, 0
local function identity(value) return value end
local function noop() end
package.loaded["datastorage"] = { getSettingsDir = function() return "/tmp" end }
package.loaded["luasettings"] = {
    open = function()
        return {
            readSetting = function(_, key, default)
                disk[key] = disk[key] or default
                return disk[key]
            end,
            atomicFlush = function() flushes = flushes + 1; return true end,
        }
    end,
}
package.loaded["dump"] = noop
package.loaded["docsettings"] = {
    hasSidecarFile = function(_, file) return files[file] ~= nil end,
    open = function(_, file)
        local data = files[file] or {}
        return {
            readSetting = function(_, key) return data[key] end,
            saveSetting = function(_, key, value) data[key] = value end,
            delSetting = function(_, key) data[key] = nil end,
            makeTrue = function(_, key) data[key] = true end,
            flush = function()
                if file == "full" then return nil end
                files[file] = data
                return "/sdr"
            end,
        }
    end,
}
package.loaded["libs/libkoreader-lfs"] = { attributes = function(path) if path ~= "missing" then return "file" end end }
package.loaded["ui/widget/booklist"] = { resetBookInfoCache = function(file) cached[file] = true end }
package.loaded["apps/reader/readerui"] = { instance = { document = { file = "open" } } }
package.loaded["ui/event"] = { new = function(_, name, value) return { name, value } end }
package.loaded["device"] = {}
package.loaded["ui/uimanager"] = {}
package.loaded["ui/network/manager"] = {}
package.loaded["ui/time"] = { s = identity }
package.loaded["optmath"] = {}
package.loaded["logger"] = { dbg = noop, warn = noop }
package.loaded["util"] = { partialMD5 = identity, trim = identity }
package.loaded["ffi/sha2"] = { md5 = identity }
package.loaded["ffi/util"] = { template = identity }
package.loaded["gettext"] = identity
package.loaded["booksatellite.bookorbit_catalog_util"] = {}
package.loaded["booksatellite.bookorbit_download_root"] = {}
package.loaded["booksatellite.bookorbit_delivery"] = {}
package.loaded["booksatellite.bookorbit_download_transfer"] = {}

local Manager = require("booksatellite.bookorbit_state_manager")
local Sidecar = require("booksatellite.bookorbit_sidecar")
local Catalog = { settings = { auto_sync = false }, client = {} }
require("booksatellite.bookorbit_catalog_download").install(Catalog)
local client = Catalog.client
function client:getPluginVersion() return { capabilities = { "bookmarkSync", "sidecarState" } } end
local state_calls, mark_calls, acks = 0, 0, 0
function client:uploadBookStates(books)
    state_calls = state_calls + 1
    local results = {}
    for _, item in ipairs(books) do
        assert(next(item) == "hash" and next(item, "hash") == nil, "download is a hash-only pull")
        local hash = item.hash
        assert(hash ~= "existing" and hash ~= "missing" and hash ~= "open")
        table.insert(results, 1, {
            hash = hash, statusSet = hash ~= "blank", status = hash == "finished" and "complete" or "reading",
            statusUpdatedAt = "2026-10-02T01:00:00Z",
            ratingSet = hash == "finished", rating = 4, reviewNoteSet = hash == "finished", reviewNote = "Excellent",
        })
    end
    return { results = results }
end
function client:catalogBooks(query)
    assert(query.ids == "2,3,9" and query.size == 3, "one lookup for ambiguous manifest statuses")
    return { items = { { id = 9, readStatus = "want_to_read" }, { id = 2, readStatus = "reading" } } }
end
function client:getProgress(hash)
    if hash == "finished" then return { document = hash, percentage = 0.75, progress = "/body/p" } end
    if hash == "paged" then return { percentage = 0.2, progress = "40" } end
    if hash == "other" then return { percentage = 0.6, progress = "/wrong" } end
    return {}
end
local function exchange(books, dogears)
    mark_calls = mark_calls + 1
    local results = {}
    for _, book in ipairs(books) do
        assert(not book.keysComplete and #book.changes == 0 and #book.keys == 0, "never upload or infer deletions")
        assert(book.hash ~= "other", "incompatible editions cannot share marks")
        local add = {}
        if book.hash == "finished" then
            if dogears then
                add[1] = { serverId = 5, pos = "/body/b", title = "Return here" }
            else
                add[1] = { serverId = 4, version = 1, posFormat = "xpointer", pos0 = "/body/p", pos1 = "/body/q",
                    text = "Passage", drawer = "lighten", datetime = "2026-10-02 01:00:00", note = "Remember" }
            end
        end
        table.insert(results, 1, { hash = book.hash, toApply = { add = add } })
    end
    return { results = results }
end
function client:exchangeAnnotations(books)
    assert(books[1].sidecarState == "new")
    return exchange(books, false)
end
function client:exchangeBookmarks(books) return exchange(books, true) end
function client:exchangeAck(books)
    assert(books[1].applied[1].verified == false and files.finished.annotations[1].text == "Passage")
    acks = acks + 1
    return {}
end
function client:exchangeBookmarksAck(books)
    assert(books[1].applied[1].pos == "/body/b" and #files.finished.annotations == 2)
    acks = acks + 1
    return {}
end
local links = {}
for id, file in ipairs({ "finished", "paged", "other", "blank", "existing", "missing", "open", "unread", "later" }) do
    links[id] = { digest = file, file = file, bookId = id, bookFileId = id + 100,
        detail = file == "unread" and { readStatus = "unread" } or nil }
end
links[3].positionCompatible = false
files.existing = { last_page = 16, summary = { note = "Local" } }
local linked, complete = Catalog:linkDownloads(links)
assert(linked and complete and flushes == 1, "one durable link and pull transaction")
assert(state_calls == 1 and mark_calls == 2 and acks == 2, "one initial request per batch and exchange type")
assert(not files.blank and not files.later and not files.unread and not files.open and not files.missing, "no empty or unsafe sidecars")
assert(files.existing.summary.note == "Local" and files.existing.last_page == 16)
local data = files.finished
assert(data.summary.status == "complete" and data.summary.rating == 4 and data.summary.note == "Excellent")
assert(data.summary.modified == "2026-10-02" and data.percent_finished == 0.75 and cached.finished)
assert(data.annotations_externally_modified and data.annotations[1].bookorbit_pending_verification)
assert(data.annotations[1].note == "Remember" and data.annotations[2].note == "Return here")
assert(data[Sidecar.EXCHANGE_MARKER])
local book = Manager.getBook("finished")
assert(book.progressPushedPct == 0.75 and book.annApplied)
assert(not Sidecar.buildStatePayload("finished", book, Sidecar.normalizeSummary(data.summary), false),
    "a download does not echo the summary to BookOrbit")

local Progress = require("booksatellite.bookorbit_progress_sync")
local function open(file, paged, expected, value)
    local count = 0
    local plugin = { ui = {
        doc_settings = package.loaded["docsettings"]:open(file),
        document = { file = file, info = { has_pages = paged }, isXPointerInDocument = function(_, xp) return xp == "/body/p" end },
        handleEvent = function(_, event)
            count = count + 1
            assert(event[1] == expected and event[2] == value)
        end,
    } }
    Progress.install(plugin)
    plugin:restoreDownloadProgress()
    plugin:restoreDownloadProgress()
    assert(count == 1, "the downloaded place is applied exactly once without a network request")
end
open("finished", false, "GotoXPointer", "/body/p")
open("paged", true, "GotoPage", 40)
open("other", false, "GotoPercent", 60)

-- A failed state pull leaves the file linked. The detail supplies the status,
-- and the existing two-way marks preference is honored even on a single download.
Catalog.settings.annotation_sync = false
function client:matchCheck() return { matches = { { hash = "single", bookId = 1, bookFileId = 11 } } } end
function client:uploadBookStates() return nil, 503 end
Manager.mutate(function(state)
    state:setMatched("single", 11, 1, "single")
    local prior = state:getBook("single")
    prior.ratingSyncedKnown, prior.ratingSynced = true, 5
    prior.reviewSyncedKnown, prior.reviewSyncedNote = true, "Previous copy"
end)
linked, complete = Catalog:linkDownloadedFile("single", { id = 11 }, { id = 1, readStatus = "skimmed" })
assert(linked and complete == false and Manager.getBook("single").file == "single")
assert(files.single.summary.status == "complete" and mark_calls == 2)
assert(not files.single[Sidecar.EXCHANGE_MARKER])
assert(not Sidecar.buildStatePayload("single", Manager.getBook("single"),
    Sidecar.normalizeSummary(files.single.summary), false), "a failed pull cannot clear a previous copy's rating or review")
-- An unsuccessful sidecar write must leave both exchanges unacknowledged.
Catalog.settings.annotation_sync = true
function client:uploadBookStates() return { results = { { hash = "full", statusSet = false } } } end
local write_attempts = 0
function client:exchangeAnnotations()
    write_attempts = write_attempts + 1
    return { results = { { hash = "full", toApply = { add = {
        { serverId = 6, posFormat = "xpointer", pos0 = "/body/p", pos1 = "/body/q",
          text = "Not saved", drawer = "lighten", datetime = "2026-10-02 01:00:00" },
    } } } } }
end
function client:exchangeBookmarks()
    write_attempts = write_attempts + 1
    return { results = { { hash = "full", toApply = { add = { { serverId = 7, pos = "/body/p" } } } } } }
end
function client:exchangeAck() acks = acks + 1 end
function client:exchangeBookmarksAck() acks = acks + 1 end
linked, complete = Catalog:linkDownloads({ { file = "full", digest = "full", bookId = 4, bookFileId = 5 } })
assert(linked and not complete and write_attempts == 2 and acks == 2 and not files.full)

-- BookOrbit can defer position conversion and return an empty first page.
-- The download must follow "more" before claiming all marks are on disk.
local pages, received = 0, 0
function client:uploadBookStates() return { results = { { hash = "deferred", statusSet = false } } } end
function client:exchangeAnnotations(books)
    pages = pages + 1
    assert(books[1].hash == "deferred" and not books[1].keysComplete and #books[1].changes == 0)
    if pages == 1 then return { results = { { hash = "deferred", toApply = {}, more = true } } } end
    return { results = { { hash = "deferred", toApply = { add = {
        { serverId = 8, version = 1, posFormat = "xpointer", pos0 = "/body/p", pos1 = "/body/q",
          text = "Second page", drawer = "lighten", datetime = "2026-10-02 01:00:00" },
    } } } } }
end
function client:exchangeAck()
    assert(files.deferred.annotations[1].text == "Second page")
    received = received + 1
    return {}
end
function client:exchangeBookmarks() return { results = { { hash = "deferred", toApply = {} } } } end
linked, complete = Catalog:linkDownloads({ { file = "deferred", digest = "deferred", bookId = 5, bookFileId = 6 } })
assert(linked and complete and pages == 2 and received == 1 and files.deferred[Sidecar.EXCHANGE_MARKER])
print("bookorbit_download_sync_test.lua: ok")
