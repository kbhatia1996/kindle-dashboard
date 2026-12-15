-- Telegram long-polling helpers. URLs contain the bot token, so callers must never log them.

local L = require("mydashboard.logic")

local T = {}

function T.urlencode(s)
    return (tostring(s):gsub("[^%w%-_%.~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

function T.updates_url(token, offset)
    return string.format(
        "https://api.telegram.org/bot%s/getUpdates?offset=%d&timeout=0&limit=50&allowed_updates=%s",
        token, offset, T.urlencode('["message"]'))
end

function T.send_url(token, chat_id, text)
    return string.format("https://api.telegram.org/bot%s/sendMessage?chat_id=%s&text=%s",
        token, T.urlencode(chat_id), T.urlencode(text))
end

-- Applies updates to data. Only private messages from the configured user id are acted on;
-- everything else is skipped silently. Returns replies, next offset and whether data changed.
function T.process(data, cfg, today, response)
    local replies, changed = {}, false
    local offset = data.tg_offset
    if type(response) ~= "table" or not response.ok or type(response.result) ~= "table" then
        return replies, offset, changed
    end
    local updates = {}
    for _, update in ipairs(response.result) do
        if type(update) == "table" and tonumber(update.update_id) then
            updates[#updates + 1] = update
        end
    end
    table.sort(updates, function(a, b) return a.update_id < b.update_id end)

    for _, update in ipairs(updates) do
        offset = math.max(offset, update.update_id + 1)
        local msg = update.message
        local allowed = cfg.allowed_user_id ~= 0
            and type(msg) == "table"
            and type(msg.text) == "string"
            and type(msg.from) == "table" and tonumber(msg.from.id) == cfg.allowed_user_id
            and type(msg.chat) == "table" and msg.chat.type == "private"
        if allowed then
            local reply = L.handle_message(data, msg.text, today, cfg)
            changed = true
            if reply then replies[#replies + 1] = { chat_id = msg.chat.id, text = reply } end
        end
    end
    changed = changed or offset ~= data.tg_offset
    return replies, offset, changed
end

return T
