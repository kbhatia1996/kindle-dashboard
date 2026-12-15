-- Full-screen dashboard drawn as boxed cards.
-- Page "today": weather, streak, habits.  Page "lists": todos and expenses.

local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local ButtonTable = require("ui/widget/buttontable")
local CheckButton = require("ui/widget/checkbutton")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local L = require("mydashboard.logic")
local OverlapGroup = require("ui/widget/overlapgroup")
local ProgressWidget = require("ui/widget/progresswidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local W = require("mydashboard.weather")
local Widget = require("ui/widget/widget")
local _ = require("gettext")
local Screen = Device.screen

local PAGES = { "today", "lists" }
local STREAK_DAYS = 7
local MAX_TODOS_SHOWN = 8
local MAX_EXPENSES_SHOWN = 4
local CARD_GAP = 8
local AQI_FILLED_ABOVE = 100 -- badge is inverted (white on black) once air is unhealthy

local Dashboard = InputContainer:extend{
    service = nil,
    page = "today",
}

function Dashboard:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.covers_fullscreen = true
    if Device:hasKeys() then
        local Input = Device.input
        self.key_events.Close = { { Input.group.Back } }
    end
    if Device:isTouchDevice() then
        self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    end
    self:build()
end

-- Small drawing helpers

local function px(n)
    return Screen:scaleBySize(n)
end

function Dashboard:face(size)
    return Font:getFace("cfont", size)
end

-- Wrapping text with a fixed width.
function Dashboard:text(text, size, bold, width)
    return TextBoxWidget:new{ text = text, face = self:face(size), bold = bold, width = width }
end

-- Single line, used where the width has to be measured.
function Dashboard:line(text, size, bold, fgcolor)
    return TextWidget:new{ text = text, face = self:face(size), bold = bold, fgcolor = fgcolor }
end

function Dashboard:gap(h)
    return VerticalSpan:new{ width = h }
end

function Dashboard:hgap(w)
    return HorizontalSpan:new{ width = math.max(w, 1) }
end

-- A filled or hollow rounded rectangle: circles for the streak dots, tall boxes for cups.
function Dashboard:shape(w, h, filled, radius, border)
    return FrameContainer:new{
        radius = radius,
        bordersize = border,
        padding = 0,
        margin = 0,
        color = Blitbuffer.COLOR_BLACK,
        background = filled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        Widget:new{ dimen = Geom:new{ w = w, h = h } },
    }
end

-- Boxed card. Returns the card and the width available inside it.
function Dashboard:card(width, build)
    local border = Size.border.thick
    local padding = Size.padding.large
    local inner = width - 2 * (border + padding)
    local content = VerticalGroup:new{ align = "left" }
    build(content, inner)
    return FrameContainer:new{
        width = width,
        radius = Size.radius.window,
        bordersize = border,
        padding = padding,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

function Dashboard:changed()
    self.service.save()
    self:update()
end

-- Weather card

function Dashboard:weatherCard(width)
    local service = self.service
    local weather = service.data.weather
    return self:card(width, function(group, inner)
        if not weather then
            group[#group + 1] = self:text(_("Weather unavailable. Turn Wi-Fi on and tap Sync."), 20, false, inner)
            return
        end
        local temp = self:line(string.format("%d°", math.floor(weather.temp + 0.5)), 56, true)
        local right_w = inner - temp:getSize().w - px(14)
        local details = VerticalGroup:new{ align = "left" }
        details[#details + 1] = self:text(weather.desc, 22, true, right_w)
        local feels = {}
        if weather.feels then feels[#feels + 1] = string.format(_("Feels %d°"), math.floor(weather.feels + 0.5)) end
        if weather.humidity then feels[#feels + 1] = string.format(_("Humidity %d%%"), math.floor(weather.humidity + 0.5)) end
        if #feels > 0 then details[#details + 1] = self:text(table.concat(feels, "   "), 17, false, right_w) end
        if weather.tmin and weather.tmax then
            local range = string.format(_("Today %d° to %d°"), math.floor(weather.tmin + 0.5), math.floor(weather.tmax + 0.5))
            if weather.rain then range = range .. string.format(_("   Rain %d%%"), math.floor(weather.rain + 0.5)) end
            details[#details + 1] = self:text(range, 17, false, right_w)
        end
        group[#group + 1] = HorizontalGroup:new{ align = "center", temp, self:hgap(px(14)), details }

        if weather.aqi then
            group[#group + 1] = self:gap(px(6))
            local filled = weather.aqi > AQI_FILLED_ABOVE
            local badge_text = self:line(
                string.format("AQI %d  %s", math.floor(weather.aqi + 0.5), weather.aqi_label),
                17, true, filled and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK)
            local badge = FrameContainer:new{
                radius = Size.radius.button,
                bordersize = Size.border.thick,
                padding = Size.padding.small,
                padding_left = Size.padding.large,
                padding_right = Size.padding.large,
                margin = 0,
                color = Blitbuffer.COLOR_BLACK,
                background = filled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                badge_text,
            }
            local sun = {}
            if weather.uv then sun[#sun + 1] = string.format("UV %d", math.floor(weather.uv + 0.5)) end
            if weather.sunrise then sun[#sun + 1] = _("Rise ") .. weather.sunrise end
            if weather.sunset then sun[#sun + 1] = _("Set ") .. weather.sunset end
            local rest_w = inner - badge:getSize().w - px(12)
            group[#group + 1] = HorizontalGroup:new{
                align = "center", badge, self:hgap(px(12)), self:text(table.concat(sun, "   "), 16, false, rest_w),
            }
        end
    end)
end

-- Streak card: big number, last 7 days as dots, and today's progress bar

function Dashboard:streakCard(width)
    local service = self.service
    local cfg, data, today = service.cfg, service.data, service.today()
    local done, total = L.progress(data, today, cfg)
    return self:card(width, function(group, inner)
        local number = VerticalGroup:new{
            align = "left",
            self:line(tostring(L.streak(data, today)), 44, true),
            self:line(_("day streak"), 15, false),
        }

        local dot = px(28)
        local dots = HorizontalGroup:new{ align = "top" }
        for _idx, day in ipairs(L.recent_days(data, today, STREAK_DAYS)) do
            local is_today = day.date == today
            local column = VerticalGroup:new{
                align = "center",
                self:shape(dot, dot, day.done, math.floor(dot / 2),
                    is_today and Size.border.thick * 2 or Size.border.button),
                self:line(day.label, 13, is_today),
            }
            dots[#dots + 1] = column
            dots[#dots + 1] = self:hgap(px(6))
        end
        local used = number:getSize().w + dots:getSize().w
        group[#group + 1] = HorizontalGroup:new{ align = "center", number, self:hgap(inner - used), dots }

        group[#group + 1] = self:gap(px(4))
        local label = self:line(string.format(_("Today %d/%d"), done, total), 16, true)
        local bar_w = inner - label:getSize().w - px(10)
        group[#group + 1] = HorizontalGroup:new{
            align = "center",
            label,
            self:hgap(px(10)),
            ProgressWidget:new{
                width = bar_w,
                height = px(14),
                percentage = total > 0 and done / total or 0,
                fillcolor = Blitbuffer.COLOR_BLACK,
                bordercolor = Blitbuffer.COLOR_BLACK,
                bgcolor = Blitbuffer.COLOR_WHITE,
            },
        }
    end)
end

-- Habits card: water row with cups, then supplements and gym as tap boxes

function Dashboard:habitsCard(width)
    local service = self.service
    local cfg, today = service.cfg, service.today()
    local day = L.get_day(service.data, today)
    return self:card(width, function(group, inner)
        if cfg.water_goal > 0 then
            local label = self:line(string.format(_("Water %d/%d"), day.water or 0, cfg.water_goal), 22, true)
            local buttons = ButtonTable:new{
                width = px(170),
                show_parent = self,
                buttons = { {
                    { text = "-", callback = function()
                        L.add_water(service.data, today, cfg, -1)
                        self:changed()
                    end },
                    { text = "+", callback = function()
                        L.add_water(service.data, today, cfg, 1)
                        self:changed()
                    end },
                } },
            }
            group[#group + 1] = HorizontalGroup:new{
                align = "center", label, self:hgap(inner - label:getSize().w - px(170)), buttons,
            }

            local gap = px(8)
            local cup_w = math.min(px(46), math.floor((inner - (cfg.water_goal - 1) * gap) / cfg.water_goal))
            local cups = HorizontalGroup:new{ align = "top" }
            for i = 1, cfg.water_goal do
                cups[#cups + 1] = self:shape(cup_w, math.floor(cup_w * 1.25), i <= (day.water or 0), px(6), Size.border.thick)
                if i < cfg.water_goal then cups[#cups + 1] = self:hgap(gap) end
            end
            group[#group + 1] = self:gap(px(4))
            group[#group + 1] = cups
            group[#group + 1] = self:gap(px(6))
        end

        -- Supplements and gym as native KOReader checkboxes in a two-column grid.
        local gap = px(8)
        local border = Size.border.thick
        local padding = Size.padding.default
        local chip_w = math.floor((inner - gap) / 2)
        local rows, row = {}, {}
        local function add_chip(label, checked, callback)
            local button = CheckButton:new{
                text = label,
                checked = checked,
                bold = checked,
                single_line = true,
                width = chip_w - 2 * (border + padding),
                face = self:face(20),
                checkmark_face = self:face(26),
                callback = callback,
                parent = self,
                show_parent = self,
            }
            self.chips[#self.chips + 1] = { text = label, checked = checked, callback = callback }
            local framed = FrameContainer:new{
                bordersize = border,
                radius = Size.radius.button,
                padding = padding,
                margin = 0,
                color = checked and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY,
                background = Blitbuffer.COLOR_WHITE,
                button,
            }
            if #row > 0 then row[#row + 1] = self:hgap(gap) end
            row[#row + 1] = framed
            if #row == 3 then rows[#rows + 1] = row; row = {} end
        end
        for _idx, s in ipairs(L.daily_supplements(cfg)) do
            add_chip(s.name, day.supps[s.name] == true, function()
                L.toggle_supplement(service.data, today, cfg, s.name)
                self:changed()
            end)
        end
        -- Weekly ones show the day they were taken, or "(wk)" while still due.
        for _idx, s in ipairs(L.weekly_supplements(cfg)) do
            local taken = L.weekly_taken(service.data, today, s.name)
            local label = s.name .. " (" .. (taken and L.weekday_short(taken) or "wk") .. ")"
            add_chip(label, taken ~= nil, function()
                L.toggle_weekly(service.data, today, s.name)
                self:changed()
            end)
        end
        add_chip(_("Gym"), day.gym == true, function()
            L.toggle_gym(service.data, today, cfg)
            self:changed()
        end)
        if #row > 0 then rows[#rows + 1] = row end
        for index, chips in ipairs(rows) do
            if index > 1 then group[#group + 1] = self:gap(gap) end
            group[#group + 1] = HorizontalGroup:new{ align = "top", unpack(chips) }
        end
    end)
end

-- Lists page

function Dashboard:todosCard(width)
    local data = self.service.data
    local open = L.todos_open(data)
    return self:card(width, function(group, inner)
        group[#group + 1] = self:text(string.format(_("TODOS  (%d open)"), #open), 20, true, inner)
        group[#group + 1] = self:gap(px(4))
        if #open == 0 then
            group[#group + 1] = self:text(_("Nothing open. Message your bot to add one."), 17, false, inner)
            return
        end
        local lines = {}
        for i = 1, math.min(#open, MAX_TODOS_SHOWN) do
            lines[#lines + 1] = string.format("%d.  %s", open[i].id, open[i].text)
        end
        if #open > MAX_TODOS_SHOWN then
            lines[#lines + 1] = string.format(_("+ %d more"), #open - MAX_TODOS_SHOWN)
        end
        group[#group + 1] = self:text(table.concat(lines, "\n"), 18, false, inner)
    end)
end

function Dashboard:expensesCard(width)
    local service = self.service
    local cfg, data, today = service.cfg, service.data, service.today()
    return self:card(width, function(group, inner)
        group[#group + 1] = self:text(_("EXPENSES"), 20, true, inner)
        group[#group + 1] = self:gap(px(4))
        local big = self:line(L.format_money(cfg, L.expense_total(data, today)), 40, true)
        local side = VerticalGroup:new{
            align = "left",
            self:line(_("today"), 15, false),
            self:line(_("month ") .. L.format_money(cfg, L.expense_total(data, today:sub(1, 7))), 18, true),
        }
        group[#group + 1] = HorizontalGroup:new{
            align = "center", big, self:hgap(inner - big:getSize().w - side:getSize().w), side,
        }
        local recent = L.expense_recent(data, MAX_EXPENSES_SHOWN)
        if #recent > 0 then
            group[#group + 1] = self:gap(px(4))
            local lines = {}
            for _idx, e in ipairs(recent) do
                local note = e.note ~= "" and ("  " .. e.note) or ""
                lines[#lines + 1] = string.format("#%d  %s   %s%s", e.id, e.date:sub(6), L.format_money(cfg, e.amount), note)
            end
            group[#group + 1] = self:text(table.concat(lines, "\n"), 17, false, inner)
        end
    end)
end

function Dashboard:build()
    self.chips = {}
    local width = self.dimen.w
    local margin = Size.padding.large
    local card_w = width - 2 * margin

    local status = self.service.status
    local subtitle = os.date("%A, %d %B")
    if status.time then subtitle = subtitle .. "   " .. _("synced ") .. os.date("%H:%M", status.time) end
    self.title_bar = TitleBar:new{
        fullscreen = true,
        width = width,
        align = "left",
        title = _("Dashboard"),
        subtitle = subtitle,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }

    local body = VerticalGroup:new{ align = "left" }
    if self.page == "today" then
        body[#body + 1] = self:weatherCard(card_w)
        body[#body + 1] = self:gap(CARD_GAP)
        body[#body + 1] = self:streakCard(card_w)
        body[#body + 1] = self:gap(CARD_GAP)
        body[#body + 1] = self:habitsCard(card_w)
    else
        body[#body + 1] = self:todosCard(card_w)
        body[#body + 1] = self:gap(CARD_GAP)
        body[#body + 1] = self:expensesCard(card_w)
        body[#body + 1] = self:gap(CARD_GAP)
        local note
        if self.service.cfg.bot_token == "" then
            note = _("Telegram is not set up. Edit koreader/settings/mydashboard_config.lua over USB.")
        elseif status.telegram then
            note = _("Telegram: ") .. status.telegram
        else
            note = _("Telegram: not checked yet. Tap Sync.")
        end
        body[#body + 1] = self:text(note, 16, false, card_w)
    end

    local function tab(page, label)
        return {
            text = (self.page == page and "> " or "") .. label,
            callback = function() self:goTo(page) end,
        }
    end
    local footer = ButtonTable:new{
        width = width,
        show_parent = self,
        buttons = { {
            tab("today", _("Today")),
            tab("lists", _("Lists")),
            { text = _("Sync"), callback = function() self:onSyncTap() end },
        } },
    }

    local content = OverlapGroup:new{
        dimen = self.dimen:copy(),
        allow_mirroring = false,
        VerticalGroup:new{
            align = "left",
            self.title_bar,
            self:gap(CARD_GAP),
            HorizontalGroup:new{ self:hgap(margin), body },
        },
        BottomContainer:new{ dimen = self.dimen:copy(), footer },
    }
    self[1] = FrameContainer:new{
        width = self.dimen.w,
        height = self.dimen.h,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

function Dashboard:update()
    self:build()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function Dashboard:goTo(page)
    if self.page == page then return end
    self.page = page
    self:update()
end

function Dashboard:onSyncTap()
    self.service.sync_now_with_prompt()
end

function Dashboard:onSwipe(arg, ges)
    local index
    for i, name in ipairs(PAGES) do
        if name == self.page then index = i end
    end
    if ges.direction == "west" and index < #PAGES then
        self:goTo(PAGES[index + 1])
        return true
    elseif ges.direction == "east" and index > 1 then
        self:goTo(PAGES[index - 1])
        return true
    end
end

function Dashboard:onClose()
    self.service.widget = nil
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
    return true
end

return Dashboard
