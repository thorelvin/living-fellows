# Your first add-on in ten minutes

Start with a log so you can check that your Lua file loaded and received an event.

## Create two files

In your game user folder, look for `Zomboid/mods`. Create this structure inside `mods`. If the game uses a custom cache directory, use its `mods` folder.

```text
CompanionLog/
  42/
    mod.info
    media/lua/shared/YourNameCompanionLog.lua
```

Put this in `42/mod.info`.

```ini
name=Companion Log
id=YourNameCompanionLog
require=\LivingFellows
```

The `id` is the game's mod ID. Replace `YourName` with a prefix you control, including in the Lua filename. Keep the dependency line as shown. The `shared` folder is where this add-on registers with Living Fellows.

## Subscribe to recruitment

Paste this into the Lua file. Replace `yourname` with a prefix you control. This second ID identifies your add-on to Living Fellows and will own its saved data. Keep both IDs stable after release. The `api` field declares the lowest API version your add-on needs. Use 1.4 here so the same requirement covers the finished log in [Saving](13-saving.md).

```lua
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.0.0",
    api = "1.4",
}
if not lf then
    print("[Companion Log] " .. tostring(reason))
    return
end

assert(lf.events.on("companion.recruited", function(event)
    local person = lf.companions.get(event.companion)
    if person then
        print("[Companion Log] recruited " .. person.name)
    end
end))
```

An event tells you something happened. The function you pass to `events.on` is a listener. It runs later and receives the companion ID. The person may be gone by then, so check the result of `companions.get` before reading a name.

## See it work

Enable Living Fellows and Companion Log in a disposable single-player save. Recruit someone and look in `console.txt` in the game user folder for `[Companion Log] recruited` and their name.

If the line is missing, check that both mods are enabled in this save. Look for an earlier Lua error and check whether Companion Log appears on Living Fellows' Support page. If you need a folder to compare with yours, open the [Lua starter](../../addons/templates/lua-starter). The starter and the API 1.0 samples still declare 1.0 to check that it works.

For a later example, use the same folder layout and put the full block in its own shared Lua file. Give the mod and the add-on IDs you control. Try it by itself in a disposable save, then see [When it doesn't work](19-troubleshooting.md) if you hit a refusal.
