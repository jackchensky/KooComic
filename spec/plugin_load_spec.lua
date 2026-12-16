package.path = "./koocomic.koplugin/?.lua;./koocomic.koplugin/?/init.lua;" .. package.path

package.preload["docsettings"] = function() return {} end
package.preload["logger"] = function() return { info = function() end, warn = function() end } end
local function class()
    local object = {}
    function object:extend(fields)
        fields = fields or {}
        setmetatable(fields, { __index = self })
        return fields
    end
    function object:new(fields)
        fields = fields or {}
        setmetatable(fields, { __index = self })
        return fields
    end
    return object
end

local Widget = class()
local noop_widget_modules = {
    "ui/widget/checkbutton",
    "ui/widget/confirmbox",
    "ui/widget/infomessage",
    "ui/widget/menu",
    "ui/widget/multiinputdialog",
    "ui/widget/buttontable",
    "ui/widget/container/centercontainer",
    "ui/widget/container/framecontainer",
    "ui/widget/container/inputcontainer",
    "ui/widget/progresswidget",
    "ui/widget/textboxwidget",
    "ui/widget/textviewer",
    "ui/widget/scrolltextwidget",
    "ui/widget/textwidget",
    "ui/widget/widget",
    "ui/widget/iconwidget",
    "ui/widget/imagewidget",
    "ui/widget/horizontalgroup",
    "ui/widget/horizontalspan",
    "ui/widget/overlapgroup",
    "ui/widget/verticalgroup",
    "ui/widget/verticalspan",
}
for _, name in ipairs(noop_widget_modules) do
    package.preload[name] = function() return Widget end
end
package.preload["ui/widget/buttondialog"] = function()
    return Widget:extend{
        getAddedWidgetAvailableWidth = function() return 440 end,
        addWidget = function(self, widget) self.added = widget end,
    }
end
package.preload["ui/widget/container/widgetcontainer"] = function() return Widget end
package.preload["ui/gesturerange"] = function() return Widget end

package.preload["datastorage"] = function()
    return {
        getSettingsDir = function() return "/tmp" end,
        getDataDir = function() return "/tmp" end,
        getFullDataDir = function() return "/tmp/koreader" end,
    }
end
package.preload["ui/network/manager"] = function()
    return {
        runWhenOnline = function(_, callback) callback() end,
        isConnected = function() return false end,
    }
end
package.preload["ui/uimanager"] = function()
    return {
        scheduleIn = function() end,
        show = function() end,
        close = function() end,
        setDirty = function() end,
        forceRePaint = function() end,
    }
end
package.preload["apps/reader/readerui"] = function()
    return { showReader = function() end }
end
package.preload["socket"] = function()
    return { gettime = function() return os.time() end }
end
package.preload["socket.http"] = function()
    return { request = function() return nil, 500, {}, "test" end }
end
package.preload["ssl.https"] = function()
    return { request = function() return nil, 500, {}, "test" end }
end
package.preload["socketutil"] = function()
    return {
        FILE_BLOCK_TIMEOUT = 15,
        set_timeout = function() end,
        reset_timeout = function() end,
        table_sink = function(target)
            return function(chunk)
                if chunk then target[#target + 1] = chunk end
                return 1
            end
        end,
    }
end
package.preload["ltn12"] = function()
    return { source = { string = function() return function() end end } }
end
package.preload["json"] = function()
    return { decode = function() return {} end }
end
package.preload["ffi/util"] = function()
    return {
        dirname = function() return "/tmp" end,
        joinPath = function(left, right) return left .. "/" .. right end,
        purgeDir = function() return true end,
    }
end
package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function() return nil end,
        mkdir = function() return true end,
    }
end
package.preload["ffi/archiver"] = function()
    return { Reader = { new = function() return {} end } }
end
package.preload["ffi/sha2"] = function()
    return { sha256 = function() return function() return "" end end }
end
package.preload["ffi/blitbuffer"] = function()
    return { COLOR_BLACK = 0, COLOR_WHITE = 1 }
end
package.preload["device"] = function()
    return {
        screen = {
            getSize = function() return { w = 600, h = 800 } end,
            getWidth = function() return 600 end,
            getHeight = function() return 800 end,
            scaleBySize = function(_, value) return value end,
        },
    }
end
package.preload["ui/font"] = function()
    return { getFace = function() return {} end }
end
package.preload["ui/geometry"] = function()
    return { new = function(_, value) return value end }
end
package.preload["ui/size"] = function()
    return {
        padding = { small = 2, large = 8 },
        margin = { tiny = 1 },
        border = { window = 1 },
        radius = { window = 2 },
    }
end
package.preload["version"] = function()
    return { getShortVersion = function() return "test" end }
end
package.preload["luasettings"] = function()
    local handle = {
        readSetting = function() return nil end,
        saveSetting = function() end,
        flush = function() end,
    }
    return { open = function() return handle end }
end

G_reader_settings = {
    readSetting = function() return "/tmp" end,
}

local Plugin = dofile("koocomic.koplugin/main.lua")
assert(Plugin.version == "0.4.5.1")
local instance = Plugin:new{
    ui = { menu = { registerToMainMenu = function() end } },
}
instance:init()
assert(instance.settings ~= nil)
assert(instance.downloader ~= nil)
assert(instance.updater ~= nil)
local shown, closed
require("ui/uimanager").show = function(_, widget) shown = widget end
require("ui/uimanager").close = function(_, widget) closed = widget end
require("koobone.ui.settings").show{
    settings = instance.settings, updater = instance.updater, updater_ui = instance.updater_ui,
    storage = { downloadDir = function() return "/tmp" end }, version = Plugin.version,
}
local function choose(label)
    for _, row in ipairs(shown.buttons) do
        for _, button in ipairs(row) do
            if button.text:find(label, 1, true) then return button.callback() end
        end
    end
    error("Missing choice " .. label)
end
local first_settings = shown
local header = shown.added[1]
assert(header[2][1].text == "KooComic·可漫设置" and header[3][1].file:match("icons/x%.svg$"))
assert(header[2].dimen.w + header[3].dimen.w == 440)
assert(shown.added[2].text:find("下载目录：/tmp", 1, true) and shown.added[2].width == 440)
choose("更新线路：自动")
assert(not shown.added)
choose("GitHub Pages")
assert(instance.settings:update().source == "pages")
choose("更新线路：Pages")
choose("GitHub Releases")
assert(instance.settings:update().source == "releases")
choose("更新线路：Releases")
choose("自动切换")
assert(instance.settings:update().source == "auto")
assert(shown ~= first_settings)
closed = nil
assert(shown.added[1][3]:onTapCloseIcon() and closed == shown)

print("plugin load spec: OK")
