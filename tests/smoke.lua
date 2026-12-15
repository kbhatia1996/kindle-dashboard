-- Smoke test with stand-ins for KOReader modules. Run from mydashboard-dev: luajit tests/smoke.lua
-- It checks that our code runs end to end; it cannot prove the real KOReader widgets render correctly.

package.path = "./mydashboard.koplugin/?.lua;" .. package.path
local fx = dofile("tests/fixtures/fixtures.lua")

local SETTINGS = "/tmp/mydashboard-smoke"
os.execute("rm -rf " .. SETTINGS .. " && mkdir -p " .. SETTINGS)

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else
        failed = failed + 1
        print("FAIL: " .. name .. (detail and (" -> " .. tostring(detail)) or ""))
    end
end
local function eq(name, got, want) check(name, got == want, string.format("got %s, want %s", tostring(got), tostring(want))) end

-- Minimal widget class system
local function Class()
    local C = {}
    C.__index = C
    function C:extend(o)
        o = o or {}
        o.__index = o
        return setmetatable(o, { __index = self })
    end
    function C:new(o)
        o = setmetatable(o or {}, self)
        o.key_events = o.key_events or {}
        o.ges_events = o.ges_events or {}
        if o.init then o:init() end
        return o
    end
    return C
end

local function preload(name, value) package.preload[name] = function() return value end end

preload("ffi/blitbuffer", { COLOR_WHITE = 1, COLOR_GRAY = 2, COLOR_BLACK = 3 })
preload("gettext", function(s) return s end)
preload("logger", { warn = function() end, dbg = function() end, info = function() end })
preload("ui/size", {
    padding = { large = 10, small = 2, default = 5 },
    span = { vertical_default = 2 },
    line = { medium = 1 },
    border = { thick = 2, button = 1 },
    radius = { window = 7, button = 7 },
})
preload("ui/font", { getFace = function(_, name, size) return { name = name, size = size } end })
preload("ui/geometry", { new = function(_, t) t.copy = function(self) return { w = self.w, h = self.h } end return t end })
preload("ui/gesturerange", { new = function(_, t) return t end })
preload("device", {
    screen = {
        getWidth = function() return 600 end,
        getHeight = function() return 800 end,
        scaleBySize = function(_, n) return math.floor(n) end,
    },
    hasKeys = function() return false end,
    isTouchDevice = function() return true end,
    input = { group = { Back = {} } },
})
preload("datastorage", { getSettingsDir = function() return SETTINGS end })
preload("dispatcher", { registerAction = function() end })

local built_tables = {}
local ButtonTable = Class()
function ButtonTable:init() built_tables[#built_tables + 1] = self end
function ButtonTable:getSize() return { w = self.width or 100, h = 50 } end
preload("ui/widget/buttontable", ButtonTable)

local function SizedClass()
    local C = Class()
    function C:getSize() return { w = 100, h = 30 } end
    return C
end
for _, name in ipairs{
    "ui/widget/container/bottomcontainer", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
    "ui/widget/overlapgroup", "ui/widget/titlebar", "ui/widget/verticalgroup", "ui/widget/verticalspan",
    "ui/widget/widget", "ui/widget/progresswidget", "ui/widget/checkbutton",
} do preload(name, SizedClass()) end

-- Shapes we draw (streak dots, cups) are recorded so the test can count and inspect them.
local frames = {}
local Frame = SizedClass()
function Frame:init() frames[#frames + 1] = self end
preload("ui/widget/container/framecontainer", Frame)
local function shapes(radius, filled)
    local n = 0
    for _, f in ipairs(frames) do
        if f.radius == radius and (filled == nil or (f.background == 3) == filled) then n = n + 1 end
    end
    return n
end

local texts = {}
local function TextClass()
    local C = Class()
    function C:init() texts[#texts + 1] = self.text end
    function C:getSize() return { w = #self.text * 8, h = 20 } end
    return C
end
preload("ui/widget/textboxwidget", TextClass())
preload("ui/widget/textwidget", TextClass())
local function screen_text()
    return table.concat(texts, "\n")
end
preload("ui/widget/container/inputcontainer", Class())
preload("ui/widget/container/widgetcontainer", Class())

local shown, closed, dirty, scheduled = {}, {}, 0, {}
local InfoMessage = Class()
preload("ui/widget/infomessage", InfoMessage)
preload("ui/uimanager", {
    show = function(_, w) shown[#shown + 1] = w end,
    close = function(_, w) closed[#closed + 1] = w end,
    setDirty = function() dirty = dirty + 1 end,
    forceRePaint = function() end,
    scheduleIn = function(_, secs, fn) scheduled[#scheduled + 1] = { secs = secs, fn = fn } end,
    unschedule = function(_, fn)
        for i = #scheduled, 1, -1 do if scheduled[i].fn == fn then table.remove(scheduled, i) end end
    end,
})

local connected = true
preload("ui/network/manager", {
    isConnected = function() return connected end,
    runWhenOnline = function(_, cb) cb() end,
})

preload("luasettings", { open = function(_, path)
    return { data = {}, path = path, flush = function(self)
        local f = io.open(self.path, "w")
        f:write("saved")
        f:close()
    end }
end })

-- Scripted network: records requests and answers by URL.
local requests, telegram_updates = {}, {}
package.preload["mydashboard.net"] = function()
    return { get_json = function(url)
        requests[#requests + 1] = url
        if url:find("getUpdates", 1, true) then
            return { ok = true, result = telegram_updates }
        elseif url:find("sendMessage", 1, true) then
            return { ok = true }
        elseif url:find("air-quality", 1, true) then
            return fx.aqi
        elseif url:find("open-meteo", 1, true) then
            return fx.forecast
        end
        return nil, "unexpected url"
    end }
end

-- A pattern starting with "=" must equal the button text exactly.
local function find_button(pattern)
    local exact = pattern:sub(1, 1) == "=" and pattern:sub(2)
    for i = #built_tables, 1, -1 do
        for _, row in ipairs(built_tables[i].buttons) do
            for _, button in ipairs(row) do
                if exact and button.text == exact or (not exact and button.text:find(pattern, 1, true)) then
                    return button
                end
            end
        end
    end
end
local function press(pattern)
    local button = find_button(pattern)
    check("button exists: " .. pattern, button ~= nil)
    if button then button.callback() end
end

-- Load the plugin
local Plugin = dofile("mydashboard.koplugin/main.lua")
local plugin = Plugin:new{ ui = { menu = { registerToMainMenu = function() end } }, path = "./mydashboard.koplugin" }
local service = require("mydashboard.service")
local L = require("mydashboard.logic")

local config_file = io.open(SETTINGS .. "/mydashboard_config.lua", "r")
check("config template copied on first run", config_file ~= nil)
if config_file then config_file:close() end
check("polling scheduled", #scheduled == 1)
eq("poll interval from config", scheduled[1].secs, 15 * 60)

-- Menu registration
local items = {}
plugin:addToMainMenu(items)
eq("menu has 3 entries", #items.mydashboard.sub_item_table, 3)

-- Write a real config
local cfg_file = io.open(SETTINGS .. "/mydashboard_config.lua", "w")
cfg_file:write([[return { water_goal = 2, currency = "Rs", supplements = { "D3", "Omega", { name = "Vit D", every = "week" } }, bot_token = "123:ABC-def_x", allowed_user_id = "42" }]])
cfg_file:close()
service.load_config()
eq("config loaded", service.cfg.water_goal, 2)
eq("string id coerced", service.cfg.allowed_user_id, 42)
check("no config error", service.config_error == nil)

-- Open dashboard (online): builds today page and syncs weather
plugin:onMyDashboardOpen()
check("dashboard shown", service.widget ~= nil)
eq("page defaults to today", service.widget.page, "today")
check("weather fetched on open", service.data.weather ~= nil)
eq("weather saved to data", service.data.weather.aqi, fx.aqi.current.us_aqi)
check("telegram polled on open", (function() for _, u in ipairs(requests) do if u:find("getUpdates", 1, true) then return true end end end)())

-- Supplements and gym are checkboxes recorded in widget.chips as { text, checked, callback }
local function chip(label)
    for _, c in ipairs(service.widget.chips) do
        if c.text == label then return c end
    end
end
local function tap(label)
    local c = chip(label)
    check("checkbox exists: " .. label, c ~= nil)
    if c then c.callback() end
end

-- Tap through a whole day
local today = os.date("%Y-%m-%d")
press("=+"); press("=+")
eq("water logged", service.data.days[today].water, 2)
check("checkboxes start unchecked", not chip("D3").checked and not chip("Omega").checked and not chip("Gym").checked)
tap("D3")
tap("Omega")
check("not complete before gym", not service.data.completed[today])
tap("Gym")
check("complete after gym", service.data.completed[today])

-- Weekly supplement: shows "(wk)" while due, then the weekday it was taken; never changes the streak
check("weekly checkbox shows (wk) while due", chip("Vit D (wk)") ~= nil and not chip("Vit D (wk)").checked)
tap("Vit D (wk)")
local taken_label = "Vit D (" .. os.date("%a") .. ")"
check("weekly checkbox shows the day taken", chip(taken_label) ~= nil and chip(taken_label).checked)
check("weekly tick leaves streak completion untouched", service.data.completed[today])
tap(taken_label)
check("weekly checkbox can be unticked", chip("Vit D (wk)") ~= nil and not chip("Vit D (wk)").checked)
check("still complete after toggling weekly", service.data.completed[today])
eq("streak is 1", L.streak(service.data, today), 1)
check("checked state is rendered", chip("D3").checked and chip("Omega").checked and chip("Gym").checked)
press("=-")
check("undo water drops completion", not service.data.completed[today])
press("=+")
check("complete again", service.data.completed[today])
local saved = io.open(SETTINGS .. "/mydashboard_data.lua", "r")
check("data file written", saved ~= nil)
if saved then saved:close() end

-- Page switching
press("Lists")
eq("switched to lists", service.widget.page, "lists")
check("sync button present", find_button("Sync") ~= nil)
service.widget:onSwipe(nil, { direction = "east" })
eq("swipe east goes back", service.widget.page, "today")
service.widget:onSwipe(nil, { direction = "west" })
eq("swipe west goes forward", service.widget.page, "lists")
check("swipe past the end is ignored", service.widget:onSwipe(nil, { direction = "west" }) == nil)

-- Telegram: allowed user adds todo and expense, stranger ignored
telegram_updates = {
    { update_id = 100, message = { text = "buy milk", from = { id = 42 }, chat = { id = 42, type = "private" } } },
    { update_id = 101, message = { text = "250 lunch", from = { id = 42 }, chat = { id = 42, type = "private" } } },
    { update_id = 102, message = { text = "hack", from = { id = 7 }, chat = { id = 7, type = "private" } } },
}
requests = {}
service.sync{ force = true }
eq("todo stored", #service.data.todos.items, 1)
eq("expense stored", #service.data.expenses, 1)
eq("offset advanced", service.data.tg_offset, 103)
local sends = 0
for _, u in ipairs(requests) do if u:find("sendMessage", 1, true) then sends = sends + 1 end end
eq("two replies sent, none to stranger", sends, 2)
texts = {}
service.widget:update()
check("lists page shows todo card", screen_text():find("TODOS  (1 open)", 1, true) ~= nil, screen_text())
check("lists page shows the todo", screen_text():find("1.  buy milk", 1, true) ~= nil, screen_text())
check("lists page shows today's expense", screen_text():find("Rs 250", 1, true) ~= nil, screen_text())
check("lists page shows month total", screen_text():find("month Rs 250", 1, true) ~= nil, screen_text())
check("lists page shows expense line", screen_text():find("Rs 250  lunch", 1, true) ~= nil, screen_text())
check("lists page shows telegram status", screen_text():find("Telegram: ok, 2 new", 1, true) ~= nil, screen_text())
texts, frames = {}, {}
service.widget:goTo("today")
check("today page shows big temperature", screen_text():find("13°", 1, true) ~= nil, screen_text())
check("today page shows condition", screen_text():find("Clear", 1, true) ~= nil)
check("today page shows AQI badge", screen_text():find("AQI 160  Unhealthy", 1, true) ~= nil, screen_text())
check("today page shows streak label", screen_text():find("day streak", 1, true) ~= nil)
check("today page shows progress", screen_text():find("Today 4/4", 1, true) ~= nil, screen_text())
check("today page shows water count", screen_text():find("Water 2/2", 1, true) ~= nil, screen_text())
eq("seven streak dots drawn", shapes(14), 7)
eq("only today's dot is filled", shapes(14, true), 1)
eq("one cup per goal", shapes(6), 2)
eq("cups filled to water count", shapes(6, true), 2)
press("=-")
texts, frames = {}, {}
service.widget:update()
eq("one cup empties after undo", shapes(6, true), 1)
eq("streak dot hollows after undo", shapes(14, true), 0)
press("=+")
service.widget:goTo("lists")

-- Status and offline behaviour
check("summary mentions telegram", service.summary():find("Telegram", 1, true) ~= nil)
connected = false
requests = {}
check("offline: sync_if_connected does nothing", service.sync_if_connected{ force = true } == nil)
eq("offline: no requests", #requests, 0)
connected = true

-- Telegram failure modes
package.loaded["mydashboard.net"].get_json = function(url)
    if url:find("getUpdates", 1, true) then return nil, "401" end
    return fx.forecast
end
service.sync{ force = true }
eq("401 explained", service.status.telegram, "bot token rejected")
package.loaded["mydashboard.net"].get_json = function(url)
    if url:find("getUpdates", 1, true) then return nil, "409" end
    return nil, "timeout"
end
service.sync{ force = true }
eq("409 explained", service.status.telegram, "another poller or webhook is using this bot")
check("weather failure reported", service.status.weather:find("failed", 1, true) ~= nil)
check("old weather kept after failure", service.data.weather ~= nil)

-- Redaction keeps tokens out of logs, including regex-special characters
eq("redact plain", service.redact("boom 123:ABC-def_x end"), "boom *** end")
eq("redact twice", service.redact("123:ABC-def_x 123:ABC-def_x"), "*** ***")
eq("redact nothing", service.redact("no token"), "no token")

-- Broken config falls back to defaults and reports the problem
cfg_file = io.open(SETTINGS .. "/mydashboard_config.lua", "w")
cfg_file:write("return { water_goal = ")
cfg_file:close()
service.load_config()
check("syntax error reported", service.config_error ~= nil)
eq("defaults used", service.cfg.water_goal, 8)

-- Closing
service.widget:onClose()
check("widget cleared on close", service.widget == nil)

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
