-- KOReader-only: blocking HTTPS GET returning decoded JSON. Never log the URL (it can hold the bot token).

local Net = {}

-- Returns decoded, or nil plus a short error string and the decoded error body, if any.
function Net.get_json(url)
    local http = require("socket.http")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local JSON = require("json")

    local body = {}
    socketutil:set_timeout(6, 20)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            method = "GET",
            headers = { ["User-Agent"] = socketutil.USER_AGENT },
            sink = socketutil.table_sink(body),
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, "request failed" end

    local decoded_ok, decoded = pcall(JSON.decode, table.concat(body))
    if not decoded_ok or type(decoded) ~= "table" then decoded = nil end
    if code ~= 200 then return nil, tostring(code), decoded end
    if not decoded then return nil, "bad response" end
    return decoded
end

return Net
