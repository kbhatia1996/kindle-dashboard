# Kindle Dashboard

A [KOReader](https://koreader.rocks) plugin that turns a jailbroken e-ink Kindle into a small daily dashboard,
plus an honest write-up of how we got there, including the jailbreak attempt that hung and the one that worked.

- **Weather and air quality** for your area, from [Open-Meteo](https://open-meteo.com) (no account or API key).
- **Habit streak:** water cups, daily supplements and a gym tick, all tapped on the Kindle screen.
  The last 7 days show as dots, with a streak counter and a progress bar.
- **Weekly supplements** (for example vitamin D): tick once per week, never breaks the daily streak.
- **Todos and expenses through a Telegram bot** you create yourself. The Kindle polls Telegram directly,
  so **nothing is hosted**: no server, no cloud account of ours.
- Boxed-card layout, native KOReader checkboxes, two swipeable pages (Today and Lists).

> **Status:** built and used on a Kindle Basic 10th generation (KT4), firmware 5.18.1.1.1, KOReader v2026.07.1,
> SimpleUI 3.2.0. The weather, streak and habits cards were running on a real device. The native-checkbox rework and
> the bot's edit/delete commands were verified by automated tests only at the time of writing (see
> [What we could not verify](#what-we-could-not-verify)). Layout is tuned for a 6-inch 600x800 screen.

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Configure](#configure)
- [Create the Telegram bot](#create-the-telegram-bot)
- [Bot commands](#bot-commands)
- [How it works](#how-it-works)
- [Tests](#tests)
- [Our experience](#our-experience)
- [Limitations and ideas](#limitations-and-ideas)
- [Licence, credits, disclaimer](#licence-credits-disclaimer)

## Requirements

- A Kindle that is already jailbroken and running KOReader. We used KOReader v2026.07.1; SimpleUI (optional) needs 2026.03 or newer.
  Older versions are untested.
  If you are not there yet, start with the [KindleModding guides](https://kindlemodding.org/jailbreaking/) and read
  [Our experience](#our-experience) first.
- A Telegram account, if you want the todo/expense bot (optional).
- A computer to copy files over USB. The install script targets macOS and Linux.

## Install

1. Plug the Kindle in over USB so it mounts as a drive.
2. From this repo: `scripts/install.sh` (pass the mount path if it is not `/Volumes/Kindle`).
   It copies `mydashboard.koplugin` into `koreader/plugins/`, removes macOS junk files, and verifies the copy with `diff -r`.
   Or copy the `mydashboard.koplugin` folder there by hand. The folder must sit **directly** inside `plugins/`.
3. Eject the Kindle, fully quit and reopen KOReader.
4. Open KOReader's main menu and look for **Dashboard**, then **Open dashboard**. We registered it under the *More tools* group.
   With the SimpleUI plugin the top menu is reached via its Menu button or by tapping the top edge. If you cannot find it, tell us
   which tabs you see; menu layout differs between KOReader versions and UI plugins.

The first start creates `koreader/settings/mydashboard_config.lua` from [`config.example.lua`](mydashboard.koplugin/config.example.lua).
Your config and data live in `koreader/settings/`, outside the plugin folder, so re-running the installer never touches them.

## Configure

Plug the Kindle in and edit `koreader/settings/mydashboard_config.lua` in a plain text editor, then use
**Dashboard > Reload config file** (or restart KOReader).

| Setting | Meaning |
| --- | --- |
| `water_goal` | Cups per day (0 to 30). Counts toward the daily streak. |
| `supplements` | `"B12"` is daily. `{ name = "Vitamin D", every = "week" }` is weekly. |
| `currency` | Prefix for expense totals. Plain ASCII such as `$` or `Rs` is safest for the e-ink font. |
| `location_name`, `latitude`, `longitude` | Weather location. Use your area, not your address. |
| `bot_token`, `allowed_user_id` | Telegram bot settings, see below. Leave empty to disable. |
| `poll_minutes` | How often to check Telegram while KOReader is awake with Wi-Fi on (default 15). |
| `weather_minutes` | Minimum time between weather refreshes (default 30). |

**Streak rule:** a day counts when water goal, every *daily* supplement and gym are all done. Weekly supplements are
tracked per Monday-to-Sunday week and do not gate the streak. Undoing something removes that day's credit.

## Create the Telegram bot

1. In Telegram, message **@BotFather** (check the verified tick), send `/newbot`, choose a name and a username ending in `bot`.
   It replies with a **token**. Treat it like a password.
2. Message **@userinfobot** to learn your numeric user id.
3. Open your new bot and press **Start** (a bot cannot message you first).
4. Put the token and id in the config file on the Kindle, reload, turn Wi-Fi on and tap **Sync**.

Security notes:

- Only messages from `allowed_user_id`, in a **private** chat, are ever acted on. Everything else is silently ignored.
- The token is stored in plain text in the Kindle's settings file. Use a dedicated bot. If it leaks, `/revoke` it in BotFather.
- The plugin never logs request URLs (they contain the token) and redacts the token from error logs.
- Do not paste your token into chats, issues or screenshots. This repo's `.gitignore` excludes the config and data files.

## Bot commands

Send a plain message and it is interpreted for you: text becomes a todo, and text that **starts with a number**
becomes an expense.

| You send | What happens |
| --- | --- |
| `buy milk` | Adds a todo |
| `250 lunch` | Logs an expense of 250 with note "lunch" |
| `/todo 5 apples` | Adds a todo that starts with a number |
| `/todos` | Lists open todos with their numbers |
| `/done 3` | Marks todo 3 done |
| `/reopen 3` | Reopens a done todo (done items are kept for 7 days) |
| `/edit 3 new text` | Changes todo 3 |
| `/del 3` | Deletes todo 3 |
| `/exp 99.5 chai` | Logs an expense (same as the plain form) |
| `/expenses [n]` | Today and month totals plus the last n (default 5, max 30), each with its id |
| `/editexp 7 300 lunch` | Sets expense 7 to amount 300 and note "lunch" |
| `/editexp 7 350` | Changes only the amount |
| `/editexp 7 dinner` | Changes only the note (if the first word is not a number) |
| `/delexp 7` | Deletes expense 7 |
| `/undo` | Removes the most recent expense |
| `/help` | Shows this list |

Expense ids are never reused. The Kindle only sees your messages when it syncs (see limitations), and replies are sent
at that moment.

## How it works

```
mydashboard.koplugin/
  main.lua                 plugin entry: menu items, action, resume/network events
  _meta.lua
  config.example.lua       copied to koreader/settings on first run
  mydashboard/
    logic.lua              pure Lua: day state, streaks, todos, expenses, bot command parser
    weather.lua            Open-Meteo URLs and response parsing (pure)
    telegram.lua           getUpdates/sendMessage URLs and update processing (pure)
    net.lua                blocking HTTPS GET returning JSON (KOReader sockets, short timeouts)
    service.lua            shared state, config/data files, sync, polling timer
    dashboard.lua          the two-page full-screen widget
tests/                     see below
```

Design choices worth knowing:

- **Pure logic is separate from KOReader code**, so it runs under plain LuaJIT in tests.
- **One shared service.** KOReader creates a separate plugin instance for the file manager and for the reader. If each kept its own
  copy of the data, they would overwrite each other, so state and timers live in one module.
- **Module names are namespaced** (`mydashboard.*`) because KOReader puts every plugin's folder on one global `package.path`.
- **Streak is derived from a per-day "completed" map**, not a counter, so undo and gaps are trivial and editing your config later
  cannot rewrite past days.
- **Telegram without a server:** the Kindle calls `getUpdates` itself. The offset and data are saved *before* replying, so a failed reply
  never replays a command.
- **Network calls are synchronous** and block the UI briefly, so they use short timeouts (6 s connect, 20 s total).

## Tests

```sh
scripts/test.sh        # needs LuaJIT: brew install luajit, or apt install luajit
```

- `tests/run.lua` (about 150 checks): dates and month/year boundaries, streaks, weekly supplements, every bot command,
  the Telegram security rules, and weather parsing against real Open-Meteo responses (location fields removed).
- `tests/smoke.lua` (about 80 checks): loads the real plugin against **stand-ins for KOReader's widgets** and a scripted fake network. It
  builds both pages, taps every control, runs full Telegram syncs, simulates 401/409/offline failures, and counts the drawn dots and cups.
  It proves our code runs end to end. It cannot prove the real KOReader widgets look right.

We also did a mutation check: deliberately breaking a Telegram rule and a label, then confirming the tests fail.

## Our experience

This section is the part we wish we had found before starting. It is a record of what we did, what evidence we looked at,
and what we still do not know. Facts are separated from guesses. Everything dates from December 2026 and jailbreaks go stale
quickly, so check the current guides.

### The device and the first attempt

A Kindle Basic 10th generation. The owner first used **SpiderCat**, and the "Jailbreaking by SpiderCat" screen stayed up for over an hour.
They wanted a retry only if it could actually work, and did not want to risk a brick. So before touching anything we investigated, read-only,
from a computer with the Kindle mounted over USB.

### What we checked, and what it showed

| Check | How | Result |
| --- | --- | --- |
| Is the device healthy and mounted? | `diskutil info`, free space | Yes, about 6.5 GB free, filler gone |
| Is the SpiderCat book corrupt? | `shasum -a 256` vs the official download | Identical, so not corrupt |
| What happened on the device? | `system/logbackup/*.txt.gz`, read with `gzip -cd` | `jb.sh` v2.6.0 ran through unpacking, hotfix and keystore steps and its **last line was "Running KMC System Patcher"**. No error text followed |
| Which firmware? | `system/version.txt` vs the log | **Conflict**: the log said 5.16.8 while `version.txt` said 5.18.1.1.1. Device Info later confirmed 5.18.1.1.1 |
| Does the exploit know our model? | SpiderCat's `offsets.json` | Listed 5.16.8 for PW4, PW5 and KOA3, **but no KT4 entry for that version**, so we could not confirm support for this exact model |

**What we know:** the files were intact, the installer ran for several stages and then went silent at the system patcher,
and the firmware was not what we thought (an update had happened at some point).
**What we do not know:** why it hung. A firmware update arriving mid-attempt, a model mismatch, and a slow network are all plausible.
We have evidence for none of them, and we say so in the notes we kept.

### Picking another method

We compared the alternatives by model **and** exact firmware, from each project's own documentation:

- WinterBreak does not support 5.18.1 and later. WinterBreak2 only supports firmware below 5.16.4.
- AdBreak needs an ad-supported, registered device. Ours showed no ads.
- **SpringBreak** explicitly lists "KT4/PW4 5.18.1.1.1".

That was the deciding factor: an exact match in the project's own README, not "10th generation" in general.
Lesson: match **model + full firmware string** (and the build number in Device Info), not just the generation.

### Cleaning up carefully

We backed up, then removed only the SpiderCat book and its reading-state folder. We did **not** delete the `jobman`
folder, even though it looked like leftovers. We had that wrong at first: `kmc/kpm/kpm.db` listed Jobman as an installed package
and the package's own scripts used those files. **Check what the package manager says is installed before deleting anything.**

### Running SpringBreak

- We downloaded the release and compared its SHA-256 with the digest GitHub publishes for it. They matched.
- On macOS the binary needed `chmod +x`, an ad-hoc re-sign (`codesign --force --sign -`) and removal of the quarantine attribute.
- The tool lists mounted drives (you pick the Kindle by number), then fills storage with 5,000 nested folders. That took about
  **11 minutes** over USB. This is by design, and unlike other jailbreaks it needs *free* space, not a full disk.
- Then: eject, open the Kindle Store, allow Wi-Fi when asked, wait. The owner did **not** see a success message and the Kindle restarted,
  but a **"JAILBROKEN"** document appeared. We verified from the device log (the patcher printed its work, renamed the OTA updaters,
  then "Done / Restarting Kindle") and from `documents/JAILBROKEN.txt`.
- We ran the tool a second time for its cleanup phase (about 4.5 minutes). SpringBreak's docs say skipping it can make the Kindle take
  upwards of 15 minutes to boot.

The same `jb.sh` stage that went silent the first time completed the second time. We do not know the cause. The owner's
guess is network speed; it is plausible but unproven.

### After the jailbreak

In the home screen search bar: `;kpm update`, then `;kpm install koreader`. After that we sideloaded **SimpleUI** (checksum-verified against the
release digest) and wrote this plugin. Updates were blocked by the jailbreak itself (the log shows the OTA updaters being renamed), and we
confirmed there were no `update*.bin` files left in the Kindle's root.

### Lessons from the jailbreak

1. **Verify before you retry.** Checksums, logs and file listings turned "something hung" into specific, checkable facts.
2. **Firmware drifts.** Check Device Info yourself before each attempt. Do not trust your memory of the version.
3. **Match exact model and firmware** to the project's own supported list.
4. **Preserve evidence** (do not wipe logs) and **back up before deleting** anything.
5. **Do not delete what you do not understand.** Ask the package manager first.
6. Say "we do not know" when you do not. Our hang was never explained and we think that is worth recording.

### Building the dashboard without a device emulator

We had no KOReader emulator, so we:

1. Pinned KOReader's source at the release tag and read the real APIs (widgets, network manager, settings) instead of guessing.
2. Kept the logic pure and tested it hard under LuaJIT.
3. Wrote smoke tests with widget stand-ins so UI code at least runs, then deliberately broke things to prove the tests bite.
4. Shipped small steps and let the owner look at the real e-ink screen. Their feedback ("it works but it is too simple") drove the redesign.

Gotchas that cost us time and may save you some:

- **macOS writes `._*` "AppleDouble" files onto FAT32 Kindles** and `diff` then reports spurious differences. Use `COPYFILE_DISABLE=1`
  and delete them; the install script does.
- **KOReader's `FrameContainer` sizes itself from its content and ignores `width`/`height` for layout.** To draw a fixed-size shape, put a blank
  `Widget` with a `dimen` inside it. Circles are just rounded frames.
- **Telegram allows one `getUpdates` consumer and keeps undelivered messages 24 hours.** Calling it from your computer while testing can
  swallow messages meant for the Kindle, so do not test a live bot token from a second place.
- **A bot token contains `-`, which is magic in Lua patterns.** Redact with plain `find`, never `gsub(token, ...)`.
- **Tests found real bugs**, for example a user id typed as a string being silently ignored (so the bot would look dead).
  They also caught our own mistakes, such as miscounted expense ids in a test.
- Do not run a test in the same step as the edit it depends on; the result can race and mislead.
- The streak counts **days**, so mind the device clock and time zone. The Kindle's own settings decide "today".

### What we could not verify

- Rendering of the newest layout details (native checkboxes, drawn dots and cups) on every screen size. We only tested with stand-ins and one
  owner's device.
- Whether the Dashboard can be added as a SimpleUI navigation-bar shortcut. Its README says plugin actions are supported; we did not test it.
- Behaviour with a Kindle that never has Wi-Fi on: nothing syncs, by design.

## Limitations and ideas

### Keeping the dashboard on screen (the "Sleeping" message)

After 15 minutes of inactivity KOReader suspends the Kindle and draws its sleep screen, whose default text is **"Sleeping"**.
E-ink keeps an image with no power, so the simplest fix is to stop KOReader drawing anything when it sleeps. These item names are taken
from KOReader's source (v2026.07.1); the menu they sit under can differ slightly between versions:

1. **Settings (gear tab) > Screen > Sleep screen > Wallpaper > Leave screen as-is**
2. **Settings > Screen > Sleep screen > Sleep screen message > untick "Add custom message to sleep screen"**

Result: the dashboard stays visible while the Kindle sleeps and uses almost no battery. The trade-off is that it is **frozen** while asleep.
Nothing refreshes (Wi-Fi is off), and the data updates when you wake it and it syncs.

To keep it awake instead, raise **Settings > Device > Autosuspend timeout** (allowed range 1 minute to 24 hours). Expect much shorter battery
life, so keep it on a charger. KOReader has no "never" option for this, and we did not verify the real-world battery cost.
If you use the SimpleUI plugin, its own gear icon opens *its* settings. Open KOReader's menu with SimpleUI's Menu button or by tapping the top edge.

### Other limitations
- **No background wake.** The Kindle's Wi-Fi sleeps with the screen. Sync happens when you open the dashboard, tap Sync, when Wi-Fi reconnects,
  and on a timer while KOReader is awake and online. We did not find a supported way for KOReader to wake the device on a schedule,
  though we did not search exhaustively.
- Telegram commands sent while the Kindle is offline for **more than 24 hours** are lost (Telegram's retention). A tiny relay (for example a
  serverless function) would fix that, at the cost of hosting something.
- Expense and habit history live only on the Kindle. There is no automatic backup yet; copy `koreader/settings/mydashboard_data.lua` occasionally.
- We did not touch the stock Kindle sleep screen: replacing it safely on current firmware needs system changes we judged too risky.
  The dashboard could instead become a KOReader sleep-screen image.
- Ideas: backdated expenses, categories and monthly summaries, steps from Apple Health via an iOS Shortcut and a relay, a mood or sleep tick, a
  reading-goal card from SimpleUI's stats.

## Licence, credits, disclaimer

Licensed under the **GNU AGPL-3.0** (see [LICENSE](LICENSE)). KOReader itself is AGPL-licensed, and this plugin runs inside it.

Credit where it is due: the [KindleModding](https://kindlemodding.org) community and guides; the authors of **SpringBreak** and
**SpiderCat** and of `jb.sh`/KPM/Jobman; [KOReader](https://github.com/koreader/koreader);
[SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin); and [Open-Meteo](https://open-meteo.com) for free weather data.
This project is not affiliated with any of them.

**Disclaimer:** jailbreaking and installing third-party software can void warranties, brick a device, or break after a firmware update.
We describe what happened on one device on one day, not a guarantee. Follow the current official guides, keep your own backups,
and use at your own risk. Never share your bot token.
