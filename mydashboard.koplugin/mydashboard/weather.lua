-- Open-Meteo weather and air quality (no account or API key). Parsing is pure Lua.

local W = {}

local CODES = {
    [0] = "Clear", [1] = "Mostly clear", [2] = "Partly cloudy", [3] = "Overcast",
    [45] = "Fog", [48] = "Fog",
    [51] = "Light drizzle", [53] = "Drizzle", [55] = "Heavy drizzle",
    [56] = "Freezing drizzle", [57] = "Freezing drizzle",
    [61] = "Light rain", [63] = "Rain", [65] = "Heavy rain",
    [66] = "Freezing rain", [67] = "Freezing rain",
    [71] = "Light snow", [73] = "Snow", [75] = "Heavy snow", [77] = "Snow grains",
    [80] = "Rain showers", [81] = "Rain showers", [82] = "Violent showers",
    [85] = "Snow showers", [86] = "Snow showers",
    [95] = "Thunderstorm", [96] = "Thunderstorm, hail", [99] = "Thunderstorm, hail",
}

function W.describe(code)
    return CODES[code] or "Unknown"
end

function W.aqi_label(aqi)
    if not aqi then return nil end
    if aqi <= 50 then return "Good" end
    if aqi <= 100 then return "Moderate" end
    if aqi <= 150 then return "Unhealthy for sensitive" end
    if aqi <= 200 then return "Unhealthy" end
    if aqi <= 300 then return "Very unhealthy" end
    return "Hazardous"
end

function W.forecast_url(lat, lon)
    return string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
        .. "&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code"
        .. "&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max"
        .. "&timezone=auto&forecast_days=1", lat, lon)
end

function W.aqi_url(lat, lon)
    return string.format(
        "https://air-quality-api.open-meteo.com/v1/air-quality?latitude=%.4f&longitude=%.4f"
        .. "&current=us_aqi,pm2_5&timezone=auto", lat, lon)
end

local function hhmm(iso)
    return type(iso) == "string" and iso:match("T(%d%d:%d%d)") or nil
end

local function first(t)
    return type(t) == "table" and t[1] or nil
end

-- forecast is required; aqi may be nil when its request failed.
function W.parse(forecast, aqi, now)
    local cur = forecast and forecast.current
    if type(cur) ~= "table" or cur.temperature_2m == nil then return nil end
    local daily = forecast.daily or {}
    local result = {
        temp = cur.temperature_2m,
        feels = cur.apparent_temperature,
        humidity = cur.relative_humidity_2m,
        code = cur.weather_code,
        desc = W.describe(cur.weather_code),
        tmax = first(daily.temperature_2m_max),
        tmin = first(daily.temperature_2m_min),
        rain = first(daily.precipitation_probability_max),
        uv = first(daily.uv_index_max),
        sunrise = hhmm(first(daily.sunrise)),
        sunset = hhmm(first(daily.sunset)),
        fetched = now,
    }
    local acur = aqi and aqi.current
    if type(acur) == "table" and acur.us_aqi ~= nil then
        result.aqi = acur.us_aqi
        result.aqi_label = W.aqi_label(acur.us_aqi)
        result.pm25 = acur.pm2_5
    end
    return result
end

local function round(n)
    return n and math.floor(n + 0.5) or nil
end

-- Lines for the dashboard.
function W.format(w, location_name)
    if not w then return { "Weather unavailable" } end
    local lines = {}
    local head = string.format("%s  %d C", location_name, round(w.temp))
    if w.feels then head = head .. string.format(" (feels %d)", round(w.feels)) end
    lines[#lines + 1] = head .. "  " .. w.desc
    local today = {}
    if w.tmin and w.tmax then today[#today + 1] = string.format("Today %d-%d C", round(w.tmin), round(w.tmax)) end
    if w.rain then today[#today + 1] = string.format("Rain %d%%", round(w.rain)) end
    if w.humidity then today[#today + 1] = string.format("Humidity %d%%", round(w.humidity)) end
    if #today > 0 then lines[#lines + 1] = table.concat(today, "  ") end
    local extra = {}
    if w.aqi then extra[#extra + 1] = string.format("AQI %d %s", round(w.aqi), w.aqi_label) end
    if w.uv then extra[#extra + 1] = string.format("UV %d", round(w.uv)) end
    if #extra > 0 then lines[#lines + 1] = table.concat(extra, "  ") end
    if w.sunrise and w.sunset then
        lines[#lines + 1] = string.format("Sunrise %s  Sunset %s", w.sunrise, w.sunset)
    end
    return lines
end

return W
