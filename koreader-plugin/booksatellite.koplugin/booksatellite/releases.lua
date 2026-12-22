-- Public GitHub Releases only. Never use a BookOrbit client, account headers
-- or a URL from saved settings to fetch executable code.
local Releases = {}
local REPO = "aig787/booksatellite"
local LATEST = "https://api.github.com/repos/" .. REPO .. "/releases/latest"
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

-- Validate both the API response and the small record cached across restarts.
function Releases.valid(release)
    return type(release) == "table"
        and type(release.version) == "string" and release.version:match("^%d+%.%d+%.%d+$") ~= nil
        and type(release.size) == "number" and release.size > 0
        and release.size <= MAX_ZIP_BYTES and release.size == math.floor(release.size)
        and (release.digest == nil or (type(release.digest) == "string"
            and #release.digest == 71 and release.digest:match("^sha256:%x+$") ~= nil))
end

function Releases.latest()
    local parts, bytes = {}, 0
    local code, err = get(LATEST, "application/vnd.github+json", function(chunk)
        if chunk then
            bytes = bytes + #chunk
            if bytes > 1024 * 1024 then return nil, "response_too_large" end
            parts[#parts + 1] = chunk
        end
        return 1
    end)
    if code == 404 then return nil, "no_release" end
    if code ~= 200 then return nil, code or err end
    local json = require("rapidjson")
    local ok, body = pcall(json.decode, table.concat(parts))
    if not ok or type(body) ~= "table" or type(body.assets) ~= "table"
            or type(body.tag_name) ~= "string" then return nil, "invalid_release" end
    local version = body.tag_name:match("^v(%d+%.%d+%.%d+)$")
    if not version or body.draft ~= false or body.prerelease ~= false then return nil, "no_release" end
    for _, asset in ipairs(body.assets) do
        if type(asset) == "table" and asset.name == ASSET and asset.state == "uploaded" then
            local release = { version = version, size = asset.size, digest = asset.digest }
            if release.digest == json.null then release.digest = nil end
            if not Releases.valid(release) then return nil, "invalid_asset" end
            return release
        end
    end
    return nil, "no_package"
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
