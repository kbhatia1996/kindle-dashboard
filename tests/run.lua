-- Run from the mydashboard-dev directory: luajit tests/run.lua
package.path = "./mydashboard.koplugin/?.lua;" .. package.path

local L = require("mydashboard.logic")
local W = require("mydashboard.weather")
local T = require("mydashboard.telegram")
local fx = dofile("tests/fixtures/fixtures.lua")

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name .. (detail and (" -> " .. tostring(detail)) or ""))
    end
end
local function eq(name, got, want)
    check(name, got == want, string.format("got %s, want %s", tostring(got), tostring(want)))
end

local cfg = L.merge_config{ water_goal = 3, supplements = { "D3", "Omega" }, allowed_user_id = 42, currency = "Rs" }

local function fresh() return L.normalize(L.new_data()) end

-- dates
eq("add_days month boundary", L.add_days("2026-12-31", 1), "2027-01-01")
eq("add_days back over leap day", L.add_days("2028-03-01", -1), "2028-02-29")
eq("add_days zero", L.add_days("2026-12-15", 0), "2026-12-15")

-- config merging ignores wrong types and keeps defaults
local bad = L.merge_config{ water_goal = "lots", supplements = "x", allowed_user_id = "77", bogus = 1 }
eq("bad water_goal falls back", bad.water_goal, 8)
eq("string user id coerced", bad.allowed_user_id, 77)
check("unknown key dropped", bad.bogus == nil)
eq("water goal clamped", L.merge_config{ water_goal = 500 }.water_goal, 30)

-- completion needs water, every supplement and gym
do
    local d = fresh()
    local day = "2026-12-15"
    L.add_water(d, day, cfg, 3)
    L.toggle_supplement(d, day, cfg, "D3")
    L.toggle_gym(d, day, cfg)
    check("incomplete without all supplements", not d.completed[day])
    L.toggle_supplement(d, day, cfg, "Omega")
    check("complete when everything done", d.completed[day])
    L.add_water(d, day, cfg, -1)
    check("undoing a cup removes completion", not d.completed[day])
    L.add_water(d, day, cfg, -50)
    eq("water never below zero", d.days[day].water, 0)
    local done, total = L.progress(d, day, cfg)
    eq("progress total = water + supps + gym", total, 4)
    eq("progress done after reset", done, 3)
end

-- streak: consecutive complete days, open today does not break it, a gap does
do
    local d = fresh()
    for _, day in ipairs{ "2026-12-12", "2026-12-13", "2026-12-14" } do d.completed[day] = true end
    eq("streak counts through yesterday while today open", L.streak(d, "2026-12-15"), 3)
    d.completed["2026-12-15"] = true
    eq("streak includes today once complete", L.streak(d, "2026-12-15"), 4)
    eq("gap resets streak", L.streak(d, "2026-12-17"), 0)
    d.completed["2026-12-10"] = true
    eq("older day behind a gap is ignored", L.streak(d, "2026-12-15"), 4)
    eq("empty data has zero streak", L.streak(fresh(), "2026-12-15"), 0)
end

-- weekly supplements: Monday-to-Sunday weeks, never gate the daily streak
do
    eq("week starts Monday (from Tuesday)", L.week_start("2026-12-15"), "2026-12-14")
    eq("Monday is its own week start", L.week_start("2026-12-14"), "2026-12-14")
    eq("Sunday belongs to the week before", L.week_start("2026-12-20"), "2026-12-14")
    eq("next Monday starts a new week", L.week_start("2026-12-21"), "2026-12-21")
    eq("week start crosses year boundary", L.week_start("2027-01-02"), "2026-12-28")

    local wcfg = L.merge_config{
        water_goal = 1,
        supplements = { "B12", { name = "Vitamin D", every = "week" }, "B12", "  ", { "Zinc", weekly = true } },
    }
    eq("blank and duplicate entries dropped", #wcfg.supplements, 3)
    check("string entry is daily", wcfg.supplements[1].name == "B12" and not wcfg.supplements[1].weekly)
    check("every=week is weekly", wcfg.supplements[2].weekly == true)
    check("weekly=true positional name works", wcfg.supplements[3].name == "Zinc" and wcfg.supplements[3].weekly)
    eq("one daily supplement", #L.daily_supplements(wcfg), 1)
    eq("two weekly supplements", #L.weekly_supplements(wcfg), 2)
    eq("garbage supplements fall back to empty list", #L.merge_config{ supplements = { 5, true } }.supplements, 0)

    local d = fresh()
    local mon, wed, next_mon = "2026-12-14", "2026-12-16", "2026-12-21"
    check("not taken at first", L.weekly_taken(d, wed, "Vitamin D") == nil)
    L.toggle_weekly(d, mon, "Vitamin D")
    eq("taken date visible later in the same week", L.weekly_taken(d, wed, "Vitamin D"), mon)
    check("next week starts clean", L.weekly_taken(d, next_mon, "Vitamin D") == nil)
    L.toggle_weekly(d, wed, "Vitamin D")
    check("tapping again unticks it", L.weekly_taken(d, mon, "Vitamin D") == nil)
    eq("weekday label", L.weekday_short("2026-12-16"), "Wed")

    -- the daily streak ignores weekly supplements entirely
    L.add_water(d, wed, wcfg, 1)
    L.toggle_supplement(d, wed, wcfg, "B12")
    L.toggle_gym(d, wed, wcfg)
    check("day completes without the weekly supplement", d.completed[wed])
    local done, total = L.progress(d, wed, wcfg)
    eq("progress counts water + daily supplement + gym only", total, 3)
    eq("all done", done, 3)

    -- old weeks are pruned
    L.toggle_weekly(d, "2026-01-05", "Vitamin D")
    L.prune(d, "2026-12-16")
    check("old week pruned", d.weekly["2026-01-05"] == nil)
    L.toggle_weekly(d, wed, "Vitamin D")
    L.prune(d, "2026-12-16")
    check("current week kept", d.weekly["2026-12-14"] ~= nil)
    check("normalize adds weekly table to old data", L.normalize({ days = {} }).weekly ~= nil)
end

-- streak across a month/year boundary
do
    local d = fresh()
    d.completed["2026-12-31"] = true
    d.completed["2027-01-01"] = true
    eq("streak across year boundary", L.streak(d, "2027-01-01"), 2)
end

-- last-7-days dots
do
    local d = fresh()
    d.completed["2026-12-13"] = true
    d.completed["2026-12-15"] = true
    local days = L.recent_days(d, "2026-12-15", 7)
    eq("seven days returned", #days, 7)
    eq("oldest first", days[1].date, "2026-12-09")
    eq("ends today", days[7].date, "2026-12-15")
    check("completed day marked", days[5].done and days[7].done)
    check("other days not done", not days[6].done and not days[1].done)
    eq("weekday labels", table.concat((function() local t = {} for i, x in ipairs(days) do t[i] = x.label end return t end)()), "WTFSSMT")
    eq("crosses month boundary", L.recent_days(fresh(), "2027-01-02", 4)[1].date, "2026-12-30")
end

-- prune
do
    local d = fresh()
    d.days["2026-01-01"] = { water = 1, supps = {} }
    d.days["2026-12-14"] = { water = 1, supps = {} }
    d.completed["2020-01-01"] = true
    local item = L.todo_add(d, "old")
    L.todo_done(d, item.id, "2026-11-01")
    L.todo_add(d, "open")
    L.prune(d, "2026-12-15")
    check("old day pruned", d.days["2026-01-01"] == nil)
    check("recent day kept", d.days["2026-12-14"] ~= nil)
    check("very old completion pruned", d.completed["2020-01-01"] == nil)
    eq("old done todo pruned, open kept", #d.todos.items, 1)
end

-- commands
local function say(d, text, today)
    return L.handle_message(d, text, today or "2026-12-15", cfg)
end
do
    local d = fresh()
    eq("plain text adds todo", say(d, "buy milk"), "Added #1: buy milk")
    eq("todo with explicit command", say(d, "/todo 5 apples"), "Added #2: 5 apples")
    eq("time-like text stays a todo", say(d, "3pm call dentist"), "Added #3: 3pm call dentist")
    eq("list shows open todos", say(d, "/todos"), "1. buy milk\n2. 5 apples\n3. 3pm call dentist")
    eq("done marks item", say(d, "/done 2"), "Done: 5 apples")
    eq("done twice is rejected", say(d, "/done 2"), "No open todo #2")
    eq("done accepts #id", say(d, "/done #1"), "Done: buy milk")
    eq("delete removes item", say(d, "/del 3"), "Deleted: 3pm call dentist")
    eq("empty list message", say(d, "/todos"), "No open todos.")
    eq("missing id explained", say(d, "/done"), "Give a todo number, e.g. /done 3")
    eq("ids keep increasing after deletes", say(d, "new thing"), "Added #4: new thing")
    eq("command with bot suffix", say(d, "/todos@my_bot"), "4. new thing")
    eq("uppercase command", say(d, "/TODOS"), "4. new thing")
    eq("unknown command", say(d, "/nope"), "Unknown command. Send /help.")
    check("help mentions expenses", say(d, "/help"):find("/expenses", 1, true) ~= nil)
    eq("blank message ignored", say(d, "   "), nil)
end
do
    local d = fresh()
    eq("number + note is an expense", say(d, "250 lunch"), "Logged #1 Rs 250 lunch\nToday: Rs 250")
    eq("bare number is an expense", say(d, "40"), "Logged #2 Rs 40\nToday: Rs 290")
    eq("thousands separator", say(d, "1,200 rent"), "Logged #3 Rs 1200 rent\nToday: Rs 1490")
    eq("decimal amount", say(d, "/exp 99.5 chai"), "Logged #4 Rs 99.50 chai\nToday: Rs 1589.50")
    eq("bad amount shows usage", say(d, "/exp abc"), "Usage: /exp <amount> <note>")
    eq("zero rejected", say(d, "/exp 0 x"), "Usage: /exp <amount> <note>")
    local summary = say(d, "/expenses")
    check("summary has month total", summary:find("This month: Rs 1589.50", 1, true) ~= nil, summary)
    check("summary lists ids", summary:find("#4  12-15  Rs 99.50 chai", 1, true) ~= nil, summary)
    say(d, "10 snack", "2026-12-16")
    check("month total spans days", say(d, "/expenses", "2026-12-16"):find("This month: Rs 1599.50", 1, true) ~= nil)
    check("today total is per day", say(d, "/expenses", "2026-12-16"):find("Today: Rs 10", 1, true) ~= nil)
    eq("undo removes last", say(d, "/undo"), "Removed #5 Rs 10 snack")
    eq("expenses stay out of todos", #d.todos.items, 0)
    eq("undo on empty", say(fresh(), "/undo"), "No expenses to undo.")
end

-- editing and deleting from the bot
do
    local d = fresh()
    say(d, "buy milk")
    say(d, "call bank")
    eq("edit a todo", say(d, "/edit 2 call the bank today"), "Updated #2: call the bank today")
    eq("edit shows in list", say(d, "/todos"), "1. buy milk\n2. call the bank today")
    eq("edit needs text", say(d, "/edit 2"), "Usage: /edit <id> <new text>")
    eq("edit needs an id", say(d, "/edit"), "Usage: /edit <id> <new text>")
    eq("edit unknown id", say(d, "/edit 9 x"), "No todo #9")
    eq("edit keeps id", d.todos.items[2].id, 2)
    say(d, "/done 1")
    eq("reopen a done todo", say(d, "/reopen 1"), "Reopened #1: buy milk")
    eq("reopened todo is listed again", say(d, "/todos"), "1. buy milk\n2. call the bank today")
    eq("reopen an open todo is rejected", say(d, "/reopen 1"), "No done todo #1")
    eq("reopen needs an id", say(d, "/reopen"), "Give a todo number, e.g. /reopen 3")

    say(d, "250 lunch")
    say(d, "40 chai")
    say(d, "1200 rent")
    eq("edit amount and note", say(d, "/editexp 1 300 lunch with team"), "Updated #1  12-15  Rs 300 lunch with team")
    eq("edit amount keeps note", say(d, "/editexp 1 350"), "Updated #1  12-15  Rs 350 lunch with team")
    eq("edit note only", say(d, "/editexp 2 tea at office"), "Updated #2  12-15  Rs 40 tea at office")
    eq("note-only edit keeps the amount", d.expenses[2].amount, 40)
    eq("expense edit usage", say(d, "/editexp 3"), "Usage: /editexp <id> <amount> [note], or /editexp <id> <note>")
    eq("expense edit unknown id", say(d, "/editexp 99 10"), "No expense #99")
    eq("zero is treated as a note, never an amount", say(d, "/editexp 2 0"), "Updated #2  12-15  Rs 40 0")
    eq("delete expense", say(d, "/delexp 1"), "Deleted #1 Rs 350 lunch with team\nToday: Rs 1240")
    eq("deleted expense is gone", say(d, "/delexp 1"), "No expense #1")
    eq("delexp needs an id", say(d, "/delexp"), "Give an expense number, e.g. /delexp 7")
    eq("ids are never reused", say(d, "10 snack"), "Logged #4 Rs 10 snack\nToday: Rs 1250")
    local listing = say(d, "/expenses 2")
    check("expenses accepts a count", listing:find("#4", 1, true) and listing:find("#3", 1, true)
        and not listing:find("#2", 1, true), listing)
    eq("count is capped", #(say(d, "/expenses 99999")), #(say(d, "/expenses 30")))
    check("help lists the new commands", say(d, "/help"):find("/delexp", 1, true) and say(d, "/help"):find("/edit 3", 1, true))
end

-- expenses saved before ids existed get ids on load
do
    local old = { days = {}, completed = {}, todos = { next_id = 1, items = {} }, tg_offset = 0, expenses = {
        { date = "2026-12-01", amount = 10, note = "a" },
        { date = "2026-12-02", amount = 20, note = "b" },
    } }
    local migrated = L.normalize(old)
    eq("first old expense gets id 1", migrated.expenses[1].id, 1)
    eq("second old expense gets id 2", migrated.expenses[2].id, 2)
    eq("next id continues", L.expense_add(migrated, 5, "c", "2026-12-03").id, 3)
    L.normalize(migrated)
    eq("normalizing twice keeps ids", migrated.expenses[1].id, 1)
end

-- telegram
do
    local d = fresh()
    local function upd(id, from, chat_type, text)
        return { update_id = id, message = { text = text, from = { id = from }, chat = { id = from, type = chat_type } } }
    end
    local resp = { ok = true, result = {
        upd(12, 42, "private", "second"),
        upd(11, 42, "private", "first"),
        upd(13, 999, "private", "stranger"),
        upd(14, 42, "group", "from a group"),
        { update_id = 15, edited_message = {} },
        { update_id = 16, message = { from = { id = 42 }, chat = { id = 42, type = "private" } } },
    } }
    local replies, offset, changed = T.process(d, cfg, "2026-12-15", resp)
    eq("replies only to allowed private text", #replies, 2)
    eq("processed in update_id order", replies[1].text, "Added #1: first")
    eq("second reply", replies[2].text, "Added #2: second")
    eq("offset moves past every update", offset, 17)
    check("changed flagged", changed)
    check("stranger did not touch data", #d.todos.items == 2)

    local d2 = fresh()
    local r2, off2 = T.process(d2, L.merge_config{ allowed_user_id = 0 }, "2026-12-15", resp)
    eq("no allowed id means nothing processed", #r2, 0)
    eq("but offset still advances so updates are not replayed", off2, 17)
    check("no todos created", #d2.todos.items == 0)

    local r3, off3, ch3 = T.process(fresh(), cfg, "2026-12-15", { ok = false })
    eq("error response is harmless", #r3, 0)
    eq("offset unchanged on error", off3, 0)
    check("not changed on error", not ch3)
    local _, off4, ch4 = T.process(fresh(), cfg, "2026-12-15", { ok = true, result = {} })
    eq("empty batch keeps offset", off4, 0)
    check("empty batch not changed", not ch4)
end

-- telegram urls
do
    eq("urlencode keeps safe chars", T.urlencode("a-b_c.d~e"), "a-b_c.d~e")
    eq("urlencode spaces and newline", T.urlencode("a b\n"), "a%20b%0A")
    eq("urlencode utf8", T.urlencode("₹"), "%E2%82%B9")
    local url = T.updates_url("TOKEN", 7)
    check("updates url offset", url:find("offset=7", 1, true) ~= nil)
    check("updates url is https", url:sub(1, 8) == "https://")
    check("updates url allowed_updates encoded", url:find("%5B%22message%22%5D", 1, true) ~= nil, url)
    check("send url encodes text", T.send_url("TOKEN", 42, "hi there"):find("text=hi%20there", 1, true) ~= nil)
end

-- weather against real API responses
do
    local w = W.parse(fx.forecast, fx.aqi, 1000)
    check("parses real forecast", w ~= nil)
    eq("temperature", w.temp, fx.forecast.current.temperature_2m)
    eq("description for code 0", w.desc, "Clear")
    eq("aqi", w.aqi, fx.aqi.current.us_aqi)
    eq("aqi label for 160", w.aqi_label, "Unhealthy")
    check("sunrise formatted hh:mm", w.sunrise:match("^%d%d:%d%d$") ~= nil, w.sunrise)
    check("uv present", w.uv ~= nil)
    local lines = W.format(w, "Example City")
    check("headline mentions place", lines[1]:find("Example City", 1, true) ~= nil, lines[1])
    check("lines mention AQI", table.concat(lines, "\n"):find("AQI 160 Unhealthy", 1, true) ~= nil)
    local no_aqi = W.parse(fx.forecast, nil, 1)
    check("works without aqi", no_aqi ~= nil and no_aqi.aqi == nil)
    check("format works without aqi", #W.format(no_aqi, "X") >= 2)
    check("bad forecast returns nil", W.parse({}, nil, 1) == nil)
    check("nil forecast returns nil", W.parse(nil, nil, 1) == nil)
    eq("unknown weather code", W.describe(12345), "Unknown")
    eq("aqi 50 good", W.aqi_label(50), "Good")
    eq("aqi 301 hazardous", W.aqi_label(301), "Hazardous")
    eq("missing weather gives placeholder", W.format(nil, "X")[1], "Weather unavailable")
    check("forecast url has coordinates", W.forecast_url(12.34, 56.78):find("latitude=12.3400", 1, true) ~= nil)
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
