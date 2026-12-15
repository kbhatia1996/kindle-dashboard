-- Shared state and syncing. KOReader creates a plugin instance per file manager and per reader,
-- so everything that must stay consistent (data file, timers) lives here, once.

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local L = require("mydashboard.logic")
local LuaSettings = require("luasettings")
local Net = require("mydashboard.net")
local NetworkMgr = require("ui/network/manager")
local T = require("mydashboard.telegram")
local UIManager = require("ui/uimanager")
local W = require("mydashboard.weather")
local _ = require("gettext")
local logger = require("logger")

local S = {
    loaded = false,
    status = {},
    widget = nil,
}

local MIN_AUTO_SYNC_SECS = 60

local function settings_path(name)
    return DataStorage:getSettingsDir() .. "/" .. name
end

local function copy_file(from, to)
    local src = io.open(from, "rb")
    if not src then return false end
    local content = src:read("*a")
    src:close()
    local dst = io.open(to, "wb")
    if not dst then return false end
    dst:write(content)
    dst:close()
    return true
end

function S.config_path()
    return settings_path("mydashboard_config.lua")
end

function S.load_config()
    local path = S.config_path()
    local chunk, err = loadfile(path)
    local user
    if chunk then
        local ok, result = pcall(chunk)
        if ok then user = result else err = tostring(result) end
    end
    S.config_error = (not chunk or err) and tostring(err) or nil
    S.cfg = L.merge_config(user)
end

function S.init(plugin_path)
    if S.loaded then return end
    S.plugin_path = plugin_path
    local path = S.config_path()
    local existing = io.open(path, "r")
    if existing then
        existing:close()
    else
        copy_file(plugin_path .. "/config.example.lua", path)
    end
    S.load_config()
    S.store = LuaSettings:open(settings_path("mydashboard_data.lua"))
    S.data = L.normalize(S.store.data)
    S.store.data = S.data
    S.loaded = true
    S.schedule_poll()
end

function S.today()
    return os.date("%Y-%m-%d")
end

function S.save()
    S.store:flush()
end

function S.is_connected()
    return NetworkMgr:isConnected()
end

-- Plain-text (not pattern) replacement: tokens contain "-", which is magic in Lua patterns.
function S.redact(text)
    local token = S.cfg and S.cfg.bot_token or ""
    if token == "" then return text end
    local out, pos = {}, 1
    while true do
        local i, j = text:find(token, pos, true)
        if not i then break end
        out[#out + 1] = text:sub(pos, i - 1) .. "***"
        pos = j + 1
    end
    out[#out + 1] = text:sub(pos)
    return table.concat(out)
end

local function telegram_error(code, body)
    if code == "401" or code == "404" then return "bot token rejected" end
    if code == "409" then return "another poller or webhook is using this bot" end
    if body and body.description then return tostring(body.description):sub(1, 60) end
    return "failed (" .. tostring(code) .. ")"
end

local function sync_telegram(status)
    local cfg, data = S.cfg, S.data
    if cfg.bot_token == "" then
        status.telegram = "not set up"
        return
    end
    if cfg.allowed_user_id == 0 then
        status.telegram = "set allowed_user_id in config"
        return
    end
    local response, err, body = Net.get_json(T.updates_url(cfg.bot_token, data.tg_offset))
    if not response then
        status.telegram = telegram_error(err, body)
        return
    end
    local replies, offset, changed = T.process(data, cfg, S.today(), response)
    data.tg_offset = offset
    if changed then
        L.prune(data, S.today())
        S.save()
    end
    -- Offset and data are saved before replying, so a failed reply never replays a command.
    for _, reply in ipairs(replies) do
        Net.get_json(T.send_url(cfg.bot_token, reply.chat_id, reply.text))
    end
    status.telegram = string.format("ok, %d new", #replies)
end

local function sync_weather(status, force)
    local cfg, data = S.cfg, S.data
    local now = os.time()
    local stale = not data.weather or now - (data.weather.fetched or 0) >= cfg.weather_minutes * 60
    if not (force or stale) then
        status.weather = "fresh"
        return
    end
    local forecast, err = Net.get_json(W.forecast_url(cfg.latitude, cfg.longitude))
    if not forecast then
        status.weather = "failed (" .. tostring(err) .. ")"
        return
    end
    local aqi = Net.get_json(W.aqi_url(cfg.latitude, cfg.longitude))
    local parsed = W.parse(forecast, aqi, now)
    if not parsed then
        status.weather = "bad response"
        return
    end
    data.weather = parsed
    S.save()
    status.weather = "ok"
end

-- Blocking; call only when online. Updates the open dashboard, if any.
function S.sync(opts)
    opts = opts or {}
    local now = os.time()
    if not opts.force and S.last_sync and now - S.last_sync < MIN_AUTO_SYNC_SECS then
        return S.status
    end
    S.last_sync = now
    local status = { time = now }
    local ok, err = pcall(function()
        sync_telegram(status)
        sync_weather(status, opts.force)
    end)
    if not ok then
        logger.warn("mydashboard sync error:", S.redact(tostring(err)))
        status.error = "sync error"
    end
    S.status = status
    if S.widget then S.widget:update() end
    return status
end

function S.sync_if_connected(opts)
    if S.is_connected() then return S.sync(opts) end
end

-- Manual sync: offers to turn Wi-Fi on, then reports what happened.
function S.sync_now_with_prompt()
    NetworkMgr:runWhenOnline(function()
        local info = InfoMessage:new{ text = _("Syncing...") }
        UIManager:show(info)
        UIManager:forceRePaint()
        local status = S.sync{ force = true }
        UIManager:close(info)
        UIManager:show(InfoMessage:new{ text = S.summary(status), timeout = 4 })
    end)
end

function S.schedule_poll()
    UIManager:unschedule(S.poll_task)
    UIManager:scheduleIn(S.cfg.poll_minutes * 60, S.poll_task)
end

function S.poll_task()
    S.sync_if_connected()
    S.schedule_poll()
end

function S.summary(status)
    status = status or S.status
    local parts = {}
    if status.weather then parts[#parts + 1] = "Weather: " .. status.weather end
    if status.telegram then parts[#parts + 1] = "Telegram: " .. status.telegram end
    if status.error then parts[#parts + 1] = status.error end
    return table.concat(parts, "\n")
end

return S
