# Your first add-on in ten minutes

Companion Log prints a recruit's name and saves the largest party it has seen in this world.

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

## Register the log and save the count

Paste this whole block into the Lua file. Replace `yourname` with your own prefix. This second ID belongs to the add-on and identifies its saved data. Keep both IDs stable after release.

Declare `api = "1.0"` for the initial release. Future minor releases will remain backward-compatible.

```lua
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Companion Log] " .. tostring(reason))
    return
end

local saved = assert(lf.save.data({ peak = 0 }))

local function recordParty()
    local size = #lf.companions.list()
    saved.peak = math.max(saved.peak, size)
    print("[Companion Log] party " .. size .. ", largest observed " .. saved.peak)
end

assert(lf.events.on("game.ready", recordParty))
assert(lf.events.on("companion.recruited", function(event)
    local person = lf.companions.get(event.companion)
    if not person then return end
    print("[Companion Log] recruited " .. person.name)
    recordParty()
end))
```

1. `API.addon` registers Companion Log when the file loads. If registration fails, the log prints the reason and stops.
2. `lf.save.data` gives the log a table for this world. Its `peak` starts at zero. Living Fellows restores any saved value before `game.ready`.
3. `recordParty` counts the loaded companions and keeps the larger of that count and the saved peak.
4. `lf.events.on` registers a listener, a function that runs after an event. The first listener counts the party when the world is ready. The second looks up a new recruit by ID, prints their name and counts again. If the recruit is already gone, the listener returns without reading a missing name.

## Check the log

Enable Living Fellows and Companion Log in a disposable single-player save. Start with an empty party and look for `[Companion Log] party 0, largest observed 0` in `console.txt` in the game user folder.

Recruit two companions. Check for `[Companion Log] recruited` followed by each name and a largest observed size of two. Let one go, wait for them to leave, then save and reload. The peak should still be two. The current count can be zero while the remaining companion loads. Start a fresh save with an empty party to check that the peak starts at zero.

If a line is missing, check that both mods are enabled in this save. Look for an earlier Lua error and check whether Companion Log appears on Living Fellows' Support page. Compare your folder with the [Lua starter](../../addons/templates/lua-starter), which uses the same code under a different name.

For a later example, use the same folder layout and put the full block in its own shared Lua file. Give the mod and the add-on IDs you control. Try it by itself in a disposable save, then see [When it doesn't work](19-troubleshooting.md) if you hit a refusal.
