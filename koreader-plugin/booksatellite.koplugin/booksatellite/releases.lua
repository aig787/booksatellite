-- Public GitHub Releases only. Never use a BookOrbit client, account headers
-- or a URL from saved settings to fetch executable code.
local Releases = {}
local REPO = "aig787/booksatellite"
local API = "https://api.github.com/repos/" .. REPO .. "/releases"
local ASSET = "booksatellite.koplugin.zip"
local MAX_ZIP_BYTES = 16 * 1024 * 1024

local function get(url, accept, sink, opts)
    local http = require("socket.http")
    local socketutil = require("socketutil")
    local ssl = require("ssl")
    opts = opts or {}
    socketutil:set_timeout(opts.block_timeout or socketutil.LARGE_BLOCK_TIMEOUT,
        opts.total_timeout or socketutil.LARGE_TOTAL_TIMEOUT)
    local ok, result, code, headers = pcall(http.request, {
        url = url,
        method = "GET",
        redirect = false,
        verify = "peer",
        cafile = ssl.get_system_ca and ssl.get_system_ca() or "data/ca-bundle.crt",
        headers = { ["User-Agent"] = "BookSatellite", Accept = accept, ["Accept-Encoding"] = "identity" },
        sink = sink,
    })
    socketutil:reset_timeout()
    if not ok then return nil, tostring(result) end
    if not result then return nil, code end
    return code, headers
end

-- Only published X.Y.Z and X.Y.Z-rc.N builds are installable. A final
-- release sorts after every candidate with the same three version numbers.
local function parse(version)
    if type(version) ~= "string" then return end
    local major, minor, patch, suffix = version:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
    if not major or major:match("^0%d") or minor:match("^0%d") or patch:match("^0%d") then return end
    local rc = suffix:match("^%-rc%.([1-9]%d*)$")
    if suffix ~= "" and not rc then return end
    return { tonumber(major), tonumber(minor), tonumber(patch), tonumber(rc) }
end

function Releases.isNewer(candidate, current)
    local a = type(candidate) == "string" and parse(candidate:gsub("^v", ""))
    local b = type(current) == "string" and parse(current:gsub("^v", ""))
    if not a or not b then return false end
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] > b[i] end
    end
    return b[4] ~= nil and (a[4] == nil or a[4] > b[4])
end

function Releases.allowed(version, channel)
    local parts = parse(version)
    return parts ~= nil and (channel == "beta" or parts[4] == nil)
end

-- Validate both the API response and the small record cached across restarts.
function Releases.valid(release)
    return type(release) == "table"
        and parse(release.version) ~= nil
        and type(release.size) == "number" and release.size > 0
        and release.size <= MAX_ZIP_BYTES and release.size == math.floor(release.size)
        and (release.digest == nil or (type(release.digest) == "string"
            and #release.digest == 71 and release.digest:match("^sha256:%x+$") ~= nil))
end

local function fetch(url)
    local parts, bytes = {}, 0
    local code, headers = get(url, "application/vnd.github+json", function(chunk)
        if chunk then
            bytes = bytes + #chunk
            if bytes > 1024 * 1024 then return nil, "response_too_large" end
            parts[#parts + 1] = chunk
        end
        return 1
    end)
    if code == 404 then return nil, "no_release" end
    if code ~= 200 then return nil, code or headers end
    local json = require("rapidjson")
    local ok, body = pcall(json.decode, table.concat(parts))
    if not ok or type(body) ~= "table" then return nil, "invalid_release" end
    return body, nil, headers and headers.link
end

local function fromRelease(body, channel)
    if type(body) ~= "table" or type(body.assets) ~= "table"
            or type(body.tag_name) ~= "string" then return nil, "invalid_release" end
    local version = body.tag_name:match("^v(.+)$")
    local parts = parse(version)
    if body.draft ~= false or not parts then return nil, "no_release" end
    local candidate = parts[4] ~= nil
    if body.prerelease ~= candidate or (candidate and channel ~= "beta") then return nil, "no_release" end
    for _, asset in ipairs(body.assets) do
        if type(asset) == "table" and asset.name == ASSET and asset.state == "uploaded" then
            local release = { version = version, size = asset.size, digest = asset.digest }
            if release.digest == require("rapidjson").null then release.digest = nil end
            if not Releases.valid(release) then return nil, "invalid_asset" end
            return release
        end
    end
    return nil, "no_package"
end

function Releases.latest(channel)
    if channel ~= "beta" then
        local body, err = fetch(API .. "/latest")
        if not body then return nil, err end
        return fromRelease(body, "stable")
    end

    -- The releases list includes finals and RCs in publication order. Compare
    -- versions across pages and never follow a URL supplied by a response.
    local best, reason, page = nil, "no_release", 1
    while true do
        local list, err, link = fetch(API .. "?per_page=30&page=" .. page)
        if not list then return nil, err end
        if next(list) and not list[1] then return nil, "invalid_release" end
        for _, item in ipairs(list) do
            local release, failure = fromRelease(item, channel)
            if release then
                if not best or Releases.isNewer(release.version, best.version) then best = release end
            elseif failure ~= "no_release" then
                reason = failure
            end
        end
        if not link or not link:find('rel="next"', 1, true) then break end
        page = page + 1
    end
    if best then return best end
    return nil, reason
end

-- Runs in the transfer worker. Only the parent can publish the verified file.
function Releases.download(release, opts)
    if not Releases.valid(release) then return nil, "invalid_release" end
    local url = "https://github.com/" .. REPO .. "/releases/download/v" .. release.version .. "/" .. ASSET
    local progress = require("booksatellite.bookorbit_transfer_progress").writer(opts.progress_path, {
        generation = opts.progress_generation, total = release.size,
    })
    for hop = 0, 1 do
        local out, err = io.open(opts.temp_path, "wb")
        if not out then return nil, err end
        local received = 0
        local hash = release.digest and require("ffi/sha2").sha256()
        local code, headers = get(url, "application/octet-stream", function(chunk)
            if not chunk then return 1 end
            received = received + #chunk
            if received > MAX_ZIP_BYTES then return nil, "response_too_large" end
            local wrote, write_err = out:write(chunk)
            if not wrote then return nil, write_err end
            if hash then hash(chunk) end
            progress(received, false)
            return 1
        end, opts)
        local closed, close_err = out:close()
        if not closed then return nil, close_err end
        if code == 200 then
            if received ~= release.size then return nil, "size_mismatch" end
            if hash and "sha256:" .. hash() ~= release.digest:lower() then return nil, "hash_mismatch" end
            progress(received, true)
            return { temp_path = opts.temp_path, bytes = received }
        end
        if code ~= 302 and code ~= 301 and code ~= 303 and code ~= 307 and code ~= 308 then
            return nil, code or headers
        end
        local location = headers and (headers.location or headers.Location)
        if hop ~= 0 or type(location) ~= "string" or location:find("[%c%s]")
                or not location:match("^https://release%-assets%.githubusercontent%.com/") then
            return nil, "unsafe_redirect"
        end
        url = location
    end
end

return Releases
