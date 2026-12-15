-- My Dashboard settings. Copied to koreader/settings/mydashboard_config.lua on first run.
-- Edit that copy over USB, then use Tools > Dashboard > Reload config file (or restart KOReader).
-- This file holds your bot token: keep it private and never share it.

return {
    -- Water cups needed per day for the streak.
    water_goal = 8,

    -- Supplements to tick off. A plain name is daily and must be ticked for the streak.
    -- Use { name = "Vitamin D", every = "week" } for a weekly one: tick it once per week
    -- (Monday to Sunday). Weekly supplements never affect the daily streak.
    -- Water and gym also count toward the daily streak.
    supplements = { "Supplement 1", { name = "Weekly supplement", every = "week" } },

    -- Shown in expense totals. Plain text is safest for the e-ink font.
    currency = "Rs",

    -- Weather and air quality (Open-Meteo, no account needed). Use your area, not your address.
    -- Find coordinates by searching your city at https://open-meteo.com or in any map app.
    location_name = "London",
    latitude = 51.5,
    longitude = -0.12,

    -- Telegram bot for todos and expenses.
    -- 1. In Telegram, message @BotFather, send /newbot, and paste the token it gives you below.
    -- 2. Message @userinfobot to find your numeric user id and paste it below.
    -- Only messages from this user id are ever acted on.
    bot_token = "",
    allowed_user_id = 0,

    -- How often to check Telegram while KOReader is running with Wi-Fi on.
    poll_minutes = 15,
    -- Minimum time between weather refreshes.
    weather_minutes = 30,
}
