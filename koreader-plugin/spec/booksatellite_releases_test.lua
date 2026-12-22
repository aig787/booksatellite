package.path = "koreader-plugin/booksatellite.koplugin/?.lua;" .. package.path
local Releases = require("booksatellite.releases")
local responses, requests = {}, {}
local decoded
package.loaded["rapidjson"] = { null = {}, decode = function(raw)
    assert(raw == "metadata")
    return decoded
end }
package.loaded["ssl"] = { get_system_ca = function() return "ca-bundle" end }
local timeout = false
package.loaded["socketutil"] = {
    set_timeout = function() timeout = true end,
    reset_timeout = function() timeout = false end,
}
package.loaded["socket.http"] = { request = function(req)
    requests[#requests + 1] = req
    local response = assert(table.remove(responses, 1))
    if response.error then error(response.error) end
    for _, chunk in ipairs(response.chunks or {}) do
        local ok, err = req.sink(chunk)
        if not ok then return nil, err end
    end
    req.sink(nil)
    return 1, response.code, { location = response.location }
end }

local digest = string.rep("a", 64)
local asset = { name = "booksatellite.koplugin.zip", state = "uploaded", size = 6, digest = "sha256:" .. digest }
local body = { tag_name = "v2.7.0", prerelease = false, draft = false, assets = {
    { name = "source.zip" }, asset,
} }
local function latest(data, code)
    decoded = data
    responses = { { code = code or 200, chunks = { "meta", "data" } } }
    return Releases.latest()
end
local release = assert(latest(body))
assert(requests[1].url == "https://api.github.com/repos/aig787/booksatellite/releases/latest")
assert(release.version == "2.7.0" and release.size == 6 and release.digest == asset.digest)
assert(select(2, latest(nil, 404)) == "no_release")
assert(select(2, latest(nil, 403)) == 403)
assert(select(2, latest(nil)) == "invalid_release")
for _, key in ipairs({ "draft", "prerelease" }) do
    body[key] = true
    assert(not latest(body))
    body[key] = false
end
for _, tag in ipairs({ "main", "v2.8.1-rc1", "v2.8.1/extra", "2.8.1" }) do
    body.tag_name = tag
    assert(not latest(body))
end
body.tag_name = "v2.7.0"
asset.state = "starter"
assert(select(2, latest(body)) == "no_package")
asset.state = "uploaded"
asset.digest = "sha256:malformed"
assert(select(2, latest(body)) == "invalid_asset")
asset.digest = package.loaded["rapidjson"].null
assert(latest(body).digest == nil)
asset.size = 0
assert(not latest(body))
assert(not Releases.valid({ version = "../other", size = 123 }))

local hashed
package.loaded["ffi/sha2"] = { sha256 = function()
    hashed = ""
    return function(chunk)
        if not chunk then return hashed == "PKdata" and digest or string.rep("b", 64) end
        hashed = hashed .. chunk
    end
end }
local opts = { temp_path = os.tmpname(), progress_path = os.tmpname(), progress_generation = 42 }
local cdn = "https://release-assets.githubusercontent.com/github-production-release-asset/123?signature=abc"
responses = {
    { code = 302, location = cdn, chunks = { "redirect body" } },
    { code = 200, chunks = { "PK", "data" } },
}
local file = assert(Releases.download(release, opts))
assert(requests[#requests - 1].url == "https://github.com/aig787/booksatellite/releases/download/v2.7.0/booksatellite.koplugin.zip")
assert(requests[#requests].url == cdn)
assert(file.temp_path == opts.temp_path and file.bytes == 6 and hashed == "PKdata")
local f = assert(io.open(file.temp_path, "rb"))
assert(f:read("*a") == "PKdata")
f:close()
local progress = require("booksatellite.bookorbit_transfer_progress").read(opts.progress_path, { generation = 42 })
assert(progress.done and progress.received == 6 and progress.total == 6)
for _, location in ipairs({ "https://example.com/file", "http://release-assets.githubusercontent.com/file",
        "https://release-assets.githubusercontent.com.evil.example/file", "https://release-assets.githubusercontent.com@example.com/file" }) do
    responses = { { code = 302, location = location } }
    assert(select(2, Releases.download(release, opts)) == "unsafe_redirect")
end
responses = { { code = 200, chunks = { "PKoops" } } }
assert(select(2, Releases.download(release, opts)) == "hash_mismatch")
responses = { { code = 200, chunks = { "PK" } } }
assert(select(2, Releases.download(release, opts)) == "size_mismatch")
responses = { { error = "simulated disconnect" } }
assert(not Releases.download(release, opts))
assert(not timeout)
for _, req in ipairs(requests) do
    assert(req.redirect == false and req.verify == "peer" and req.cafile == "ca-bundle")
    assert(req.headers["User-Agent"] == "BookSatellite")
    for key in pairs(req.headers) do
        assert(key == "User-Agent" or key == "Accept" or key == "Accept-Encoding", "unexpected credential or device header")
    end
end
os.remove(opts.temp_path)
os.remove(opts.progress_path)
print("booksatellite_releases_test.lua: ok")
