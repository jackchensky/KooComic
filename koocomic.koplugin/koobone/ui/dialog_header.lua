-- SPDX-License-Identifier: AGPL-3.0-only

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local Metrics = require("koobone.ui.metrics")

local close_icon = debug.getinfo(1, "S").source:sub(2):gsub("koobone/ui/dialog_header%.lua$", "icons/x.svg")

return function(options)
    local height = Metrics.dp(44)
    local size = Metrics.dp(22)
    -- Balance the close target on the left only for centered titles.
    local inset = options.centered and height or 0
    local title_width = math.max(1, options.width - height - inset)
    local target = Geom:new{ w = height, h = height }
    return HorizontalGroup:new{
        align = "center", allow_mirroring = false,
        HorizontalSpan:new{ width = inset },
        InputContainer:new{
            dimen = Geom:new{ w = title_width, h = height },
            align = options.centered and "center" or "left", vertical_align = "center",
            TextWidget:new{
                text = options.title, face = options.face, bold = true, max_width = title_width,
            },
        },
        InputContainer:new{
            dimen = target, align = "center", vertical_align = "center",
            ges_events = { TapCloseIcon = { GestureRange:new{ ges = "tap", range = target } } },
            onTapCloseIcon = function()
                options.on_close()
                return true
            end,
            IconWidget:new{ file = close_icon, width = size, height = size, alpha = true },
        },
    }
end
