-- Pure Lua (no KOReader dependencies): state, streak and Telegram command handling.

local L = {}

L.DEFAULT_CONFIG = {
    water_goal = 8,
    supplements = { "Supplement 1", "Supplement 2" },
    currency = "$",
    latitude = 51.5,
    longitude = -0.12,
    location_name = "London",
    bot_token = "",
    allowed_user_id = 0,
    poll_minutes = 15,
    weather_minutes = 30,
}

local MAX_TODOS = 200
local MAX_TEXT = 200
local DAYS_KEPT = 90
local COMPLETED_KEPT = 800
local DONE_TODO_KEPT_DAYS = 7
local WEEKS_KEPT = 12

function L.merge_config(user)
    local cfg = {}
    for k, v in pairs(L.DEFAULT_CONFIG) do cfg[k] = v end
    if type(user) == "table" then
        for k, v in pairs(user) do
            if k == "allowed_user_id" and type(v) == "string" then v = tonumber(v) or 0 end
            if L.DEFAULT_CONFIG[k] ~= nil and type(v) == type(L.DEFAULT_CONFIG[k]) then
                cfg[k] = v
            end
        end
    end
    cfg.allowed_user_id = tonumber(cfg.allowed_user_id) or 0
    cfg.water_goal = math.max(0, math.min(30, math.floor(cfg.water_goal)))
    cfg.supplements = L.normalize_supplements(cfg.supplements)
    return cfg
end

-- Config entries are "Name" (daily) or { name = "Name", every = "week" } (weekly).
-- Returns a list of { name = ..., weekly = bool } with blanks and duplicates dropped.
function L.normalize_supplements(list)
    local out, seen = {}, {}
    for _, item in ipairs(type(list) == "table" and list or {}) do
        local name, weekly
        if type(item) == "string" then
            name = item
        elseif type(item) == "table" then
            name = item.name or item[1]
            weekly = item.every == "week" or item.weekly == true
        end
        if type(name) == "string" then
            name = name:gsub("^%s+", ""):gsub("%s+$", "")
            if name ~= "" and not seen[name] then
                seen[name] = true
                out[#out + 1] = { name = name, weekly = weekly or false }
            end
        end
    end
    return out
end

function L.daily_supplements(cfg)
    local out = {}
    for _, s in ipairs(cfg.supplements) do
        if not s.weekly then out[#out + 1] = s end
    end
    return out
end

function L.weekly_supplements(cfg)
    local out = {}
    for _, s in ipairs(cfg.supplements) do
        if s.weekly then out[#out + 1] = s end
    end
    return out
end

function L.new_data()
    return {
        days = {},
        completed = {},
        todos = { next_id = 1, items = {} },
        expenses = {},
        expense_next_id = 1,
        tg_offset = 0,
    }
end

function L.normalize(data)
    data = type(data) == "table" and data or {}
    data.days = type(data.days) == "table" and data.days or {}
    data.completed = type(data.completed) == "table" and data.completed or {}
    data.todos = type(data.todos) == "table" and data.todos or {}
    data.todos.items = type(data.todos.items) == "table" and data.todos.items or {}
    data.todos.next_id = tonumber(data.todos.next_id) or 1
    data.expenses = type(data.expenses) == "table" and data.expenses or {}
    data.expense_next_id = tonumber(data.expense_next_id) or 1
    for _, e in ipairs(data.expenses) do
        if not e.id then
            e.id = data.expense_next_id
            data.expense_next_id = data.expense_next_id + 1
        end
    end
    data.weekly = type(data.weekly) == "table" and data.weekly or {}
    data.tg_offset = tonumber(data.tg_offset) or 0
    return data
end

-- Dates are "YYYY-MM-DD" strings so they sort and compare as text.
function L.add_days(date, n)
    local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
    local t = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d) + n, hour = 12 }
    return os.date("%Y-%m-%d", t)
end

function L.get_day(data, date)
    local day = data.days[date]
    if not day then
        day = { water = 0, supps = {}, gym = false }
        data.days[date] = day
    end
    day.supps = day.supps or {}
    return day
end

function L.is_complete(data, date, cfg)
    local day = data.days[date]
    if not day then return false end
    if (day.water or 0) < cfg.water_goal then return false end
    for _, s in ipairs(L.daily_supplements(cfg)) do
        if not day.supps[s.name] then return false end
    end
    return day.gym == true
end

-- Completion is recorded per day when it changes, so editing the config later
-- does not rewrite past streaks.
function L.update_completion(data, date, cfg)
    data.completed[date] = L.is_complete(data, date, cfg) or nil
end

function L.add_water(data, date, cfg, delta)
    local day = L.get_day(data, date)
    day.water = math.max(0, math.min(99, (day.water or 0) + delta))
    L.update_completion(data, date, cfg)
end

function L.toggle_supplement(data, date, cfg, name)
    local day = L.get_day(data, date)
    day.supps[name] = (not day.supps[name]) or nil
    L.update_completion(data, date, cfg)
end

function L.toggle_gym(data, date, cfg)
    local day = L.get_day(data, date)
    day.gym = not day.gym
    L.update_completion(data, date, cfg)
end

-- Weekly supplements are ticked once per Monday-to-Sunday week and never affect the daily streak.

function L.week_start(date)
    local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
    local weekday = tonumber(os.date("%w", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }))
    return L.add_days(date, -((weekday + 6) % 7)) -- %w is 0 for Sunday
end

-- Returns the date it was taken this week, or nil.
function L.weekly_taken(data, date, name)
    local week = data.weekly[L.week_start(date)]
    return week and week[name] or nil
end

function L.toggle_weekly(data, date, name)
    local start = L.week_start(date)
    local week = data.weekly[start]
    if not week then
        week = {}
        data.weekly[start] = week
    end
    week[name] = (not week[name]) and date or nil
end

function L.weekday_short(date)
    local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
    return os.date("%a", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

-- Consecutive completed days ending today, or ending yesterday while today is still open.
function L.streak(data, today)
    local day = data.completed[today] and today or L.add_days(today, -1)
    local n = 0
    while data.completed[day] do
        n = n + 1
        day = L.add_days(day, -1)
    end
    return n
end

-- The last n days, oldest first, for the streak dots. label is a one-letter weekday.
function L.recent_days(data, today, n)
    local days = {}
    for offset = n - 1, 0, -1 do
        local date = L.add_days(today, -offset)
        local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
        local weekday = os.date("%a", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
        days[#days + 1] = { date = date, done = data.completed[date] == true, label = weekday:sub(1, 1) }
    end
    return days
end

function L.progress(data, date, cfg)
    local day = data.days[date] or {}
    local done, total = 0, 0
    if cfg.water_goal > 0 then
        total = total + 1
        if (day.water or 0) >= cfg.water_goal then done = done + 1 end
    end
    for _, s in ipairs(L.daily_supplements(cfg)) do
        total = total + 1
        if day.supps and day.supps[s.name] then done = done + 1 end
    end
    total = total + 1
    if day.gym then done = done + 1 end
    return done, total
end

function L.prune(data, today)
    local day_cutoff = L.add_days(today, -DAYS_KEPT)
    for date in pairs(data.days) do
        if date < day_cutoff then data.days[date] = nil end
    end
    local completed_cutoff = L.add_days(today, -COMPLETED_KEPT)
    for date in pairs(data.completed) do
        if date < completed_cutoff then data.completed[date] = nil end
    end
    local todo_cutoff = L.add_days(today, -DONE_TODO_KEPT_DAYS)
    local week_cutoff = L.week_start(L.add_days(today, -WEEKS_KEPT * 7))
    for start in pairs(data.weekly) do
        if start < week_cutoff then data.weekly[start] = nil end
    end
    local kept = {}
    for _, item in ipairs(data.todos.items) do
        if not (item.done and item.done_date and item.done_date < todo_cutoff) then
            kept[#kept + 1] = item
        end
    end
    data.todos.items = kept
end

-- Todos

function L.todo_add(data, text)
    if #data.todos.items >= MAX_TODOS then return nil, "list is full" end
    local item = { id = data.todos.next_id, text = text:sub(1, MAX_TEXT), done = false }
    data.todos.next_id = data.todos.next_id + 1
    table.insert(data.todos.items, item)
    return item
end

function L.todo_find(data, id)
    for index, item in ipairs(data.todos.items) do
        if item.id == id then return item, index end
    end
end

function L.todo_done(data, id, today)
    local item = L.todo_find(data, id)
    if not item or item.done then return nil end
    item.done = true
    item.done_date = today
    return item
end

function L.todo_delete(data, id)
    local item, index = L.todo_find(data, id)
    if not item then return nil end
    table.remove(data.todos.items, index)
    return item
end

function L.todo_edit(data, id, text)
    local item = L.todo_find(data, id)
    if not item then return nil end
    item.text = text:sub(1, MAX_TEXT)
    return item
end

function L.todo_reopen(data, id)
    local item = L.todo_find(data, id)
    if not item or not item.done then return nil end
    item.done = false
    item.done_date = nil
    return item
end

function L.todos_open(data)
    local open = {}
    for _, item in ipairs(data.todos.items) do
        if not item.done then open[#open + 1] = item end
    end
    return open
end

-- Expenses

function L.parse_amount(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub(",", "")
    if not s:match("^%d+%.?%d*$") then return nil end
    local n = tonumber(s)
    if not n or n <= 0 or n >= 1e9 then return nil end
    return n
end

function L.expense_add(data, amount, note, date)
    local entry = { id = data.expense_next_id, date = date, amount = amount, note = (note or ""):sub(1, MAX_TEXT) }
    data.expense_next_id = data.expense_next_id + 1
    table.insert(data.expenses, entry)
    return entry
end

function L.expense_find(data, id)
    for index, e in ipairs(data.expenses) do
        if e.id == id then return e, index end
    end
end

function L.expense_delete(data, id)
    local e, index = L.expense_find(data, id)
    if not e then return nil end
    table.remove(data.expenses, index)
    return e
end

-- Either field may be nil to keep its current value.
function L.expense_edit(data, id, amount, note)
    local e = L.expense_find(data, id)
    if not e then return nil end
    if amount then e.amount = amount end
    if note then e.note = note:sub(1, MAX_TEXT) end
    return e
end

function L.expense_total(data, date_prefix)
    local total = 0
    for _, e in ipairs(data.expenses) do
        if e.date:sub(1, #date_prefix) == date_prefix then total = total + e.amount end
    end
    return total
end

function L.expense_recent(data, n)
    local out = {}
    for i = #data.expenses, math.max(1, #data.expenses - n + 1), -1 do
        out[#out + 1] = data.expenses[i]
    end
    return out
end

function L.expense_undo(data)
    return table.remove(data.expenses)
end

function L.format_money(cfg, amount)
    if amount == math.floor(amount) then
        return string.format("%s %d", cfg.currency, amount)
    end
    return string.format("%s %.2f", cfg.currency, amount)
end

-- Telegram command handling. Returns the reply text, or nil to stay silent.

local HELP = table.concat({
    "Todo and expense bot",
    "",
    "Todos:",
    "  buy milk          add a todo",
    "  /todos            list open todos",
    "  /done 3           mark #3 done",
    "  /reopen 3         reopen a done todo",
    "  /edit 3 new text  change #3",
    "  /del 3            delete #3",
    "",
    "Expenses:",
    "  250 lunch         log an expense",
    "  /expenses [n]     today, month, last n (default 5)",
    "  /editexp 7 300 lunch   change #7 (amount, note)",
    "  /editexp 7 dinner      change only the note",
    "  /delexp 7         delete #7",
    "  /undo             remove the last expense",
    "",
    "Start a todo with /todo if it begins with a number.",
}, "\n")

local DEFAULT_EXPENSES_SHOWN = 5
local MAX_EXPENSES_SHOWN = 30

local function format_todos(data)
    local open = L.todos_open(data)
    if #open == 0 then return "No open todos." end
    local lines = {}
    for _, item in ipairs(open) do
        lines[#lines + 1] = string.format("%d. %s", item.id, item.text)
    end
    return table.concat(lines, "\n")
end

local function format_expense(cfg, e)
    local note = e.note ~= "" and (" " .. e.note) or ""
    return string.format("#%d  %s  %s%s", e.id, e.date:sub(6), L.format_money(cfg, e.amount), note)
end

local function format_expenses(data, cfg, today, count)
    local lines = {
        "Today: " .. L.format_money(cfg, L.expense_total(data, today)),
        "This month: " .. L.format_money(cfg, L.expense_total(data, today:sub(1, 7))),
    }
    local recent = L.expense_recent(data, count)
    if #recent > 0 then
        lines[#lines + 1] = ""
        for _, e in ipairs(recent) do
            lines[#lines + 1] = format_expense(cfg, e)
        end
    end
    return table.concat(lines, "\n")
end

local function add_todo(data, text)
    if text == "" then return "Usage: /todo <text>" end
    local item, err = L.todo_add(data, text)
    if not item then return "Could not add: " .. err end
    return string.format("Added #%d: %s", item.id, item.text)
end

local function add_expense(data, cfg, today, amount_text, note)
    local amount = L.parse_amount(amount_text)
    if not amount then return "Usage: /exp <amount> <note>" end
    local e = L.expense_add(data, amount, note, today)
    local suffix = note ~= "" and (" " .. note) or ""
    return string.format("Logged #%d %s%s\nToday: %s", e.id, L.format_money(cfg, amount), suffix,
        L.format_money(cfg, L.expense_total(data, today)))
end

-- Splits "#3 some text" into 3 and "some text". Returns nil when there is no id.
local function split_id(rest)
    local id, remainder = rest:match("^#?(%d+)%s*(.*)$")
    return tonumber(id), remainder
end

local function edit_expense(data, cfg, rest)
    local id, args = split_id(rest)
    if not id or args == "" then return "Usage: /editexp <id> <amount> [note], or /editexp <id> <note>" end
    local amount_text, note = args:match("^(%S+)%s*(.*)$")
    local amount = L.parse_amount(amount_text)
    local new_amount, new_note
    if amount then
        new_amount = amount
        new_note = note ~= "" and note or nil
    else
        new_note = args
    end
    local e = L.expense_edit(data, id, new_amount, new_note)
    if not e then return "No expense #" .. id end
    return "Updated " .. format_expense(cfg, e)
end

function L.handle_message(data, text, today, cfg)
    text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end

    local cmd, rest = text:match("^/(%a+)%S*%s*(.*)$")
    if cmd then
        cmd = cmd:lower()
        if cmd == "start" or cmd == "help" then return HELP end
        if cmd == "todo" or cmd == "t" or cmd == "add" then return add_todo(data, rest) end
        if cmd == "todos" or cmd == "list" or cmd == "ls" then return format_todos(data) end
        if cmd == "done" or cmd == "d" then
            local id = split_id(rest)
            if not id then return "Give a todo number, e.g. /done 3" end
            local item = L.todo_done(data, id, today)
            return item and ("Done: " .. item.text) or ("No open todo #" .. id)
        end
        if cmd == "reopen" then
            local id = split_id(rest)
            if not id then return "Give a todo number, e.g. /reopen 3" end
            local item = L.todo_reopen(data, id)
            return item and ("Reopened #" .. id .. ": " .. item.text) or ("No done todo #" .. id)
        end
        if cmd == "edit" then
            local id, new_text = split_id(rest)
            if not id or new_text == "" then return "Usage: /edit <id> <new text>" end
            local item = L.todo_edit(data, id, new_text)
            return item and string.format("Updated #%d: %s", id, item.text) or ("No todo #" .. id)
        end
        if cmd == "del" or cmd == "rm" then
            local id = split_id(rest)
            if not id then return "Give a todo number, e.g. /del 3" end
            local item = L.todo_delete(data, id)
            return item and ("Deleted: " .. item.text) or ("No todo #" .. id)
        end
        if cmd == "exp" or cmd == "e" or cmd == "spend" then
            local amount_text, note = rest:match("^(%S+)%s*(.*)$")
            return add_expense(data, cfg, today, amount_text or "", note or "")
        end
        if cmd == "expenses" or cmd == "spent" then
            local count = tonumber(rest:match("^(%d+)")) or DEFAULT_EXPENSES_SHOWN
            return format_expenses(data, cfg, today, math.max(1, math.min(MAX_EXPENSES_SHOWN, count)))
        end
        if cmd == "editexp" then return edit_expense(data, cfg, rest) end
        if cmd == "delexp" then
            local id = split_id(rest)
            if not id then return "Give an expense number, e.g. /delexp 7" end
            local e = L.expense_delete(data, id)
            if not e then return "No expense #" .. id end
            return string.format("Deleted #%d %s %s\nToday: %s", id, L.format_money(cfg, e.amount), e.note,
                L.format_money(cfg, L.expense_total(data, today)))
        end
        if cmd == "undo" then
            local e = L.expense_undo(data)
            if not e then return "No expenses to undo." end
            return string.format("Removed #%d %s %s", e.id, L.format_money(cfg, e.amount), e.note)
        end
        return "Unknown command. Send /help."
    end

    local amount_text, note = text:match("^([%d,%.]+)$"), ""
    if not amount_text then amount_text, note = text:match("^([%d,%.]+)%s+(.+)$") end
    if amount_text and L.parse_amount(amount_text) then
        return add_expense(data, cfg, today, amount_text, note)
    end
    return add_todo(data, text)
end

return L
