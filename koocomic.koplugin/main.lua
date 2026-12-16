-- KooComic·可漫 for KOReader
-- SPDX-License-Identifier: AGPL-3.0-only
--
-- The plugin only accesses the library of the account that signs in. Network
-- logs must never contain passwords, session cookies, or signed download URLs.

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local AccountUI = require("koobone.ui.account")
local Api = require("koobone.api")
local Auth = require("koobone.auth")
local Bookshelf = require("koobone.ui.bookshelf")
local CoverCache = require("koobone.cover_cache")
local Downloader = require("koobone.downloader")
local DownloadsUI = require("koobone.ui.downloads")
local Library = require("koobone.library")
local LoginDialog = require("koobone.ui.login_dialog")
local PluginVersion = require("koobone.plugin_version")
local ReadingPreview = require("koobone.reading_preview")
local Settings = require("koobone.settings")
local SettingsUI = require("koobone.ui.settings")
local Storage = require("koobone.storage")
local Updater = require("koobone.updater")
local UpdaterUI = require("koobone.ui.updater")
local Util = require("koobone.util")

local KooComic = WidgetContainer:extend{
    name = "koocomic",
    is_doc_only = false,
    version = PluginVersion.version,
    settings_file = DataStorage:getSettingsDir() .. "/koocomic.lua",
    legacy_settings_file = DataStorage:getSettingsDir() .. "/koobone.lua",
}

function KooComic:init()
    math.randomseed(os.time())
    self.settings = Settings:new(self.settings_file, self.legacy_settings_file)
    self.api = Api:new(self.settings)
    self.auth = Auth:new(self.settings, self.api)
    self.storage = Storage:new(self.settings)
    self.reading_preview = ReadingPreview:new(self.storage)
    self.storage:setRecordRemovedCallback(function(key)
        self.reading_preview:clear(key)
    end)
    self.cover_cache = CoverCache:new(self.api)
    self.library = Library:new(self.api, self.storage, self.settings)
    self.downloader = Downloader:new{
        api = self.api,
        library = self.library,
        storage = self.storage,
        settings = self.settings,
        on_changed = function()
            if self.bookshelf and self.bookshelf.menu and #self.library.items > 0 then
                self.bookshelf:show(self.library.items)
            end
        end,
    }
    self.updater = Updater:new{
        settings = self.settings,
        api = self.api,
        current_version = self.version,
        manifest_url = PluginVersion.manifest_url,
        release_prefix = PluginVersion.release_prefix,
        release_manifest_url = PluginVersion.release_manifest_url,
        mirrors = PluginVersion.mirrors,
    }
    self.updater_ui = UpdaterUI:new{
        updater = self.updater,
        downloader = self.downloader,
    }
    self.bookshelf = Bookshelf:new{
        library = self.library,
        storage = self.storage,
        downloader = self.downloader,
        settings = self.settings,
        cover_cache = self.cover_cache,
        reading_preview = self.reading_preview,
        on_downloads = function() self:showDownloads() end,
        on_account = function() self:showAccount() end,
        on_settings = function() self:showSettings() end,
        on_closed = function() self:_ensureHostScreen() end,
    }

    -- Back in the file browser means the shelf session ended; books opened
    -- from here should keep KOReader's normal close behaviour.
    if self.ui and not self.ui.document and self.settings:ui().return_to_shelf then
        logger.info("KooComic: file browser started, clearing return_to_shelf")
        self.settings:ui().return_to_shelf = nil
        self.settings:flush()
    end

    self.ui.menu:registerToMainMenu(self)
    self:scheduleAutomaticUpdateCheck()
    -- Only reaching the end of initialization confirms a just-installed copy
    -- can load and register successfully. The rollback backup survives until
    -- this point.
    self.updater:confirmInstalledUpdate()
end


function KooComic:_queueReadingPreview(token)
    if self.reading_preview and self.ui and self.ui.document then
        local key = self.reading_preview:keyForDocument(self.ui.document.file)
        if key and self.settings:ui().last_read_key ~= key then
            self.settings:ui().last_read_key = key
            self.settings:flush()
        end
        self.reading_preview:queue(self.ui, token)
    end
end

function KooComic:onReaderReady()
    local page = self.ui and self.ui.getCurrentPage and self.ui:getCurrentPage()
    self:_queueReadingPreview(page)
    self:_syncReturnFlag()
    self:_hookReaderExit()
end

function KooComic:onPageUpdate(page)
    self:_queueReadingPreview(page)
end

function KooComic:onPosUpdate(pos, page)
    self:_queueReadingPreview(page or pos)
end

function KooComic:onCloseDocument()
    if self.reading_preview then self.reading_preview:close() end
    if self._closing_to_shelf then return end
    self:_installReturnToShelf()
end

-- ---------------------------------------------------------------------------
-- Returning to the shelf after reading
--
-- Rule: a book opened from the KooComic shelf (or a KooComic book switched to
-- inside the reader) goes back to the shelf when closed; any other book keeps
-- KOReader's / the launcher's normal behaviour.
--
-- The settings flag `return_to_shelf` holds the path of that book. It is
-- written by Downloader:open, follows in-reader book switches in
-- _syncReturnFlag and is cleared once the shelf takes over, or when the file
-- browser starts (see init).
--
-- Flash-free exits: the top-menu folder button is an IconButton that calls
-- UIManager:forceRePaint() right after its callback, and launchers such as
-- SimpleUI raise their home screen inside that callback. So the shelf must
-- already be on the window stack when the callback returns; waiting for
-- CloseDocument / nextTick is too late. We therefore take over the button,
-- the "Home" event (Home key, file browser gesture) and SimpleUI's home
-- gestures before the launcher sees them.
-- ---------------------------------------------------------------------------

function KooComic:_currentBookPath()
    local document = self.ui and self.ui.document
    return document and Util.normalizePath(document.file) or nil
end

function KooComic:_setReturnFlag(value)
    if self.settings:ui().return_to_shelf == value then return end
    self.settings:ui().return_to_shelf = value
    self.settings:flush()
end

-- True when the open book should return to the shelf on close.
function KooComic:_returnBookMatches()
    local flag = self.settings:ui().return_to_shelf
    local path = self:_currentBookPath()
    if not flag or not path then return false end
    return flag == true or flag == path
end

-- Run when a book is ready in the reader. A flag naming a different book
-- means the user switched books without leaving the reader (history, "open
-- next file", ...): keep returning to the shelf only for KooComic books.
function KooComic:_syncReturnFlag()
    local flag = self.settings:ui().return_to_shelf
    local path = self:_currentBookPath()
    if not flag or not path or flag == path then return end
    if flag == true then
        self:_setReturnFlag(path) -- legacy boolean flag
        return
    end
    local document = self.ui.document
    if self.reading_preview and self.reading_preview:keyForDocument(document.file) then
        logger.info("KooComic: switched to another KooComic book, keep returning to shelf")
        self:_setReturnFlag(path)
    else
        logger.info("KooComic: switched to a non-KooComic book, clearing return_to_shelf")
        self:_setReturnFlag(nil)
    end
end

-- Close the reader and show the shelf in the same call, so that whatever
-- repaints next (IconButton's forceRePaint, the next UI tick) draws the shelf.
-- Returns false, doing nothing, when the open book does not return to the
-- shelf; the caller then falls back to the original behaviour.
function KooComic:_closeReaderToShelf(close_menu)
    local ui = self.ui
    if self._closing_to_shelf or not (ui and ui.document) then return false end
    if not self:_returnBookMatches() then return false end
    logger.info("KooComic: closing reader straight to shelf")
    self._closing_to_shelf = true
    local file = ui.document.file
    self:_setReturnFlag(nil)
    if close_menu and ui.menu and ui.menu.onTapCloseMenu then
        pcall(ui.menu.onTapCloseMenu, ui.menu)
    end
    ui:onClose()
    if not self:_showShelfAfterReading() then
        -- Never leave an empty window stack behind (KOReader would quit).
        ui:showFileManager(file)
    end
    return true
end

-- Wrap the reader menu's file browser button. Launchers (SimpleUI) replace
-- this callback at various times, so the wrap is re-checked every time the
-- menu opens and always ends up outermost.
function KooComic:_wrapExitItems(menu)
    local plugin = self
    local function wrap(item)
        if type(item) ~= "table" or type(item.callback) ~= "function" then return end
        if item.callback == item._koocomic_exit_wrapper then return end
        local original = item.callback
        local wrapper = function(...)
            if plugin:_closeReaderToShelf(true) then return end
            return original(...)
        end
        item._koocomic_exit_wrapper = wrapper
        item.callback = wrapper
    end
    wrap(menu.menu_items and menu.menu_items.filemanager)
    for _, item in ipairs(menu.tab_item_table or {}) do
        if type(item) == "table" and item.icon == "appbar.filebrowser" then wrap(item) end
    end
end

function KooComic:_hookReaderExit()
    local menu = self.ui and self.ui.document and self.ui.menu
    if not menu or menu._koocomic_exit_hooked then return end
    menu._koocomic_exit_hooked = true
    local plugin = self
    local original_show = menu.onShowMenu
    if type(original_show) == "function" then
        menu.onShowMenu = function(m, ...)
            pcall(plugin._wrapExitItems, plugin, m)
            local result = original_show(m, ...)
            pcall(plugin._wrapExitItems, plugin, m)
            return result
        end
    end
    pcall(self._wrapExitItems, self, menu)
end

-- "Home" comes from the Home key and the "File browser" gesture/dispatcher
-- action. Plugins receive events before ReaderUI's own handler, and
-- koocomic.koplugin loads before simpleui.koplugin, so this runs first.
function KooComic:onHome()
    if self:_closeReaderToShelf(false) then return true end
end

-- SimpleUI's "go home" gestures: per the shelf rule, a KooComic book still
-- returns to the KooComic shelf; close the shelf to reach the home screen.
function KooComic:onSimpleUIGoHomescreen()
    if self:_closeReaderToShelf(false) then return true end
end

function KooComic:onSimpleUIGoLibrary()
    if self:_closeReaderToShelf(false) then return true end
end

function KooComic:onSimpleUIToggleHomeLibrary()
    if self:_closeReaderToShelf(false) then return true end
end

-- Fallback for close paths not covered above (e.g. ReaderUI:onHome called
-- directly by other code): take over the reader's "go to file browser" step
-- and show the shelf synchronously instead. Closing for other reasons
-- (switching books, reloading, quitting KOReader) never calls
-- showFileManager, so nothing pops up then and the flag is kept.
-- If some close path reaches the file browser without going through
-- showFileManager, the next-tick check below still swaps it for the shelf.
function KooComic:_installReturnToShelf()
    local ui = self.ui
    if not ui or not self:_returnBookMatches() then
        logger.info("KooComic: book closed, not returning to shelf")
        return
    end
    local handled = false
    local function finish()
        self:_setReturnFlag(nil)
    end
    ui.showFileManager = function(reader, file, ...)
        reader.showFileManager = nil
        handled = true
        finish()
        logger.info("KooComic: showFileManager intercepted, returning to shelf")
        if self:_showShelfAfterReading() then return end
        return reader:showFileManager(file, ...)
    end
    UIManager:nextTick(function()
        if handled then return end
        local ReaderUI = require("apps/reader/readerui")
        local FileManager = require("apps/filemanager/filemanager")
        if ReaderUI.instance or not FileManager.instance then return end
        logger.info("KooComic: file browser opened directly, returning to shelf")
        finish()
        UIManager:close(FileManager.instance)
        if not self:_showShelfAfterReading() then FileManager:showFiles() end
    end)
end

function KooComic:_showShelfAfterReading()
    local ok, err = pcall(function()
        local cached = self.library:loadCached()
        if cached then
            self.bookshelf:show(cached)
        else
            self:openBookshelf()
        end
    end)
    if not ok then logger.warn("KooComic: failed to show shelf after reading:", err) end
    return ok and self.bookshelf.menu ~= nil
end

-- The returning shelf is the only screen left once the reader is gone; when
-- it closes, bring up KOReader's file browser instead of an empty screen.
function KooComic:_ensureHostScreen()
    UIManager:nextTick(function()
        local ReaderUI = require("apps/reader/readerui")
        local FileManager = require("apps/filemanager/filemanager")
        if ReaderUI.instance or FileManager.instance then return end
        FileManager:showFiles()
    end)
end

function KooComic:addToMainMenu(menu_items)
    menu_items.koocomic = {
        text = "Koo可漫",
        sorting_hint = "tools",
        sub_item_table = {
            {
                text_func = function()
                    local nick = self.settings:account().nick
                    return nick and nick ~= "" and ("我的书架（" .. nick .. "）") or "我的书架"
                end,
                callback = function() self:openBookshelf() end,
            },
            {
                text = "下载管理",
                callback = function() self:showDownloads() end,
            },
            {
                text = "账号与登录",
                callback = function() self:showAccount() end,
            },
            {
                text = "版本与设置",
                callback = function() self:showSettings() end,
            },
            {
                text = "关于 KooComic·可漫",
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = "KooComic·可漫 for KOReader\nv" .. (PluginVersion.display_version or self.version) ..
                            "\n\n使用 KOOBONE 提供的 API Key 接口方案，连接用户自己的漫画书库、下载 EPUB 并在 KOReader 中阅读。" ..
                            "\n\n插件由 Jackchen 独立开发和维护，不是 KOOBONE 官方客户端；界面、功能、发布与支持由本项目负责。" ..
                            "\n\n用Koo可漫让你的KOOBONE漫画在Kindle上可以自在漫读。—— @Jackchen" ..
                            "\n\n许可证：AGPL-3.0-only",
                    })
                end,
            },
        },
    }
end

function KooComic:ensureOnline(callback)
    NetworkMgr:runWhenOnline(callback)
end

function KooComic:showLogin()
    self:ensureOnline(function()
        LoginDialog.show{
            auth = self.auth,
            settings = self.settings,
            on_success = function() self.bookshelf:refresh() end,
        }
    end)
end

function KooComic:openBookshelf()
    local cached = self.library:loadCached()
    if cached then
        self.bookshelf:show(cached)
        if not self.settings:ui().auto_refresh_library then return end
        if not NetworkMgr:isConnected() then return end
    end
    self:ensureOnline(function()
        UIManager:show(InfoMessage:new{ text = "正在验证登录状态……", timeout = 1 })
        UIManager:scheduleIn(0.15, function()
            local ok, err, needs_login = self.auth:restore()
            if ok then
                self.bookshelf:refresh()
            elseif needs_login then
                self:showLogin()
            else
                if not cached then
                    UIManager:show(InfoMessage:new{
                        text = "暂时无法验证登录状态，已保留当前会话：\n" .. tostring(err),
                    })
                end
            end
        end)
    end)
end

-- Conventional entry point used by SimpleUI/ZenUI style launchers.
function KooComic:launch()
    return self:openBookshelf()
end

function KooComic:showAccount()
    AccountUI.show{
        settings = self.settings,
        auth = self.auth,
        on_login = function() self:showLogin() end,
        on_logout = function()
            if self.bookshelf and self.bookshelf.menu then
                UIManager:close(self.bookshelf.menu)
                self.bookshelf.menu = nil
            end
        end,
        on_settings = function() self:showSettings() end,
    }
end

function KooComic:showDownloads()
    DownloadsUI.show(self.storage, self.downloader)
end

function KooComic:showSettings()
    SettingsUI.show{
        settings = self.settings,
        updater = self.updater,
        updater_ui = self.updater_ui,
        storage = self.storage,
        downloader = self.downloader,
        version = PluginVersion.display_version or self.version,
        on_ui_changed = function()
            if self.bookshelf and self.bookshelf.menu then self.bookshelf:show(self.library.items) end
        end,
    }
end

function KooComic:scheduleAutomaticUpdateCheck()
    UIManager:scheduleIn(5, function()
        if self.updater:shouldAutoCheck() and NetworkMgr:isConnected() then
            self.updater_ui:check(false)
        end
    end)
end

return KooComic
