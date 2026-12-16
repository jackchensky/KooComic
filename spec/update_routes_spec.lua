package.path = "./koocomic.koplugin/?.lua;" .. package.path
-- Run the real request, file sink, routing, validation and rollback code.
-- Network, KOReader storage, hash and archive services are deterministic doubles.
local state, calls, queue, progress, moves, fail_move, write_failure, directories
local config = require("koobone.plugin_version")
local hash = string.rep("a", 64)
local file = "koocomic.koplugin-v0.4.5.zip"
local releases = config.release_prefix .. "v0.4.5/" .. file
local pages = config.mirrors[1].prefix .. file
local manifest = { version = "0.4.5", package_url = releases, size = 6, sha256 = hash }
local archive = "/virtual/koocomic-updates/koocomic-update.zip"
local tmp = os.tmpname()
local open, remove, rename = io.open, os.remove, os.rename
local function reset(list)
    state, calls, queue, progress, moves = {}, {}, list, {}, {}
    fail_move, write_failure = false, false
    directories = { ["/virtual/plugin"] = true }
end
package.loaded.socket = {}
package.loaded.ltn12 = {}
package.loaded.version = {}
package.loaded.json = {decode = function() return manifest end}
package.loaded.datastorage = {getDataDir = function() return "/virtual" end}
package.loaded["ffi/archiver"] = {}
package.loaded["ffi/util"] = {purgeDir = function(path) directories[path] = nil; return true end}
package.loaded["ffi/sha2"] = {sha256 = function()
    local bytes = ""
    return function(chunk)
        if not chunk then return bytes == "abcdef" and hash or string.rep("b", 64) end
        bytes = bytes .. chunk
    end
end}
package.loaded["libs/libkoreader-lfs"] = {mkdir = function(path)
    directories[path] = true
    return true
end, attributes = function(path, attr)
    if attr == "mode" then return directories[path] and "directory" end
    assert(path == archive and attr == "size")
    local f = assert(open(tmp, "rb"))
    local size = f:seek("end")
    f:close()
    return size
end}
local timeout
package.loaded.socketutil = {
    set_timeout = function(_, block, total) timeout = {block,total} end,
    reset_timeout = function() timeout = nil end,
    table_sink = function(chunks)
        return function(data) chunks[#chunks + 1] = data; return 1 end
    end,
}
package.loaded["socket.http"] = {request = function(request)
    calls[#calls + 1] = request.url
    if request.headers.Cookie or request.headers["X-KB-INFO"] then error("credentials sent") end
    local action = assert(table.remove(queue, 1), "unexpected request")
    if action == "manifest" then request.sink("{}"); return 1, 200, {} end
    if type(action) == "number" then return 1, action, {} end
    if action == "partial" then request.sink("abc"); return nil, "wantread" end
    if action == "timeout" then return nil, "timeout" end
    assert(timeout[1] == 10 and timeout[2] == 30)
    request.sink(action:sub(1,3))
    request.sink(action:sub(4))
    return 1, 200, {}
end}
local Updater = require("koobone.updater")
local settings = {update=function() return state end, flush=function() end}
local api = require("koobone.api"):new(settings)
local function newUpdater()
    local updater = Updater:new{
        settings=settings, api=api, current_version="0.4.4", plugin_dir="/virtual/plugin",
        manifest_url=config.manifest_url, release_prefix=config.release_prefix,
        release_manifest_url=config.release_manifest_url, mirrors=config.mirrors,
    }
    updater._extractPackage = function() return true end
    return updater
end
io.open = function(path, mode)
    if path == archive then
        if write_failure and mode == "wb" then return nil, "disk full" end
        return open(tmp, mode)
    end
    assert(path:match("^/virtual/koocomic%-updates/stage/"))
    local handle = assert(io.tmpfile())
    handle:write('version = "0.4.5"')
    handle:seek("set", 0)
    return handle
end
os.remove = function(path) assert(path == archive); return remove(tmp) end
os.rename = function(old, new)
    moves[#moves+1] = {old,new}
    if fail_move and #moves == 2 then return nil, "rename failed" end
    directories[old], directories[new] = nil, true
    return true
end
local updater = newUpdater()
local function install()
    return updater:install(manifest, function(s) progress[#progress+1] = s end)
end

reset({"timeout","timeout","manifest"})
local release, available = updater:check()
assert(release and available and calls[1] == config.manifest_url and calls[3] == config.release_manifest_url)
assert(release.package_url == releases and timeout == nil)
reset({"partial","timeout","abcdef"})
assert(install())
assert(#calls == 3 and calls[1] == releases and calls[2] == releases and calls[3] == pages)
assert(progress[1].current == 0 and progress[1].total == 6 and progress[2].current == 3)
assert(progress[3].current == 0 and progress[3].stage:find("重试"))
assert(progress[4].current == 0 and progress[4].stage:find("切换"))
assert(progress[6].current == 6 and progress[7].current == nil)
assert(#moves == 2 and state.pending_version == "0.4.5" and state.last_source == "pages")
assert(not install() and #moves == 2)
assert(newUpdater():_routes(false)[1].id == "pages")
reset({404,"abcdef"})
state.last_source = "pages"
assert(install() and calls[1] == pages and calls[2] == releases and state.last_source == "releases")
reset({"timeout","timeout","timeout","timeout"})
assert(not install() and #calls == 4 and #moves == 0 and not state.last_source)
assert(not open(tmp, "rb"))
-- Additional trusted mirrors require configuration only, not UI or routing changes.
reset({404,404,"abcdef"})
local extra = newUpdater()
extra.mirrors = {config.mirrors[1],
    {id="invalid",label="HTTP disabled",prefix="http://invalid.test/"},
    {id="third",label="Test mirror",prefix="https://example.test/plugins/"}}
assert(extra:install(manifest) and state.last_source == "third")
assert(#calls == 3 and calls[3] == "https://example.test/plugins/" .. file)
assert(extra:_routes(false)[1].id == "third")
reset({"manifest",503,503})
state.source = "pages"
assert(updater:check() and calls[1] == config.manifest_url)
assert(not install() and #calls == 3 and calls[2] == pages and calls[3] == pages)
reset({"manifest","abcdef"})
state.source, state.last_source = "releases", "pages"
assert(updater:check() and calls[1] == config.release_manifest_url)
assert(install() and calls[2] == releases)
reset({"abc"})
local ok, err = install()
assert(not ok and err:find("大小") and #calls == 1 and #moves == 0)
reset({"abcdeX"})
ok,err = install()
assert(not ok and err:find("SHA") and #calls == 1 and #moves == 0 and not state.last_source)
reset({})
write_failure = true
assert(not install() and #calls == 0 and #moves == 0)
reset({"abcdef"})
fail_move = true
ok,err = install()
assert(not ok and err:find("已恢复") and #moves == 3 and moves[3][1] == moves[1][2])
assert(moves[3][2] == moves[1][1] and not state.pending_version and not state.last_source)
reset({})
state.source = "removed"
assert(updater:sourcePreference() == "auto")
manifest.package_url = releases .. "?invalid"
assert(not install() and #calls == 0)
reset({"manifest"})
assert(not updater:check() and #calls == 1 and not state.available)
reset({})
manifest.package_url = releases
manifest.version = "0.4.2"
manifest.package_url = config.release_prefix .. "v0.4.2/koocomic.koplugin-v0.4.2.zip"
assert(not install() and #calls == 0)
io.open, os.remove, os.rename = open, remove, rename
print("update routes spec: OK")
