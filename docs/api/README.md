<!-- SPDX-License-Identifier: MIT -->

# Living Fellows add-on API

API 1.0 lets a Project Zomboid Build 42 add-on contribute voice lines, listen to events, read companion snapshots, save its own data and schedule background work. It runs in Living Fellows single-player saves.

Start with the [Event Logger](../../addons/examples/event-logger) for a complete add-on. The [Voice Pack](../../addons/examples/voice-pack) registers two additions to companion chatter and one topic of its own. The [API reference](reference.md) lists the published names, types, reasons and limits.

## Set up your mod folder

Use a Build 42 folder with a `42/mod.info` and Lua under `42/media/lua/shared`, `client` or `server`. Add `require=\LivingFellows` to the mod metadata. If you also provide a root `mod.info`, declare the dependency there too. Enable Living Fellows and the add-on for the same save.

Give each Lua file a name unique to your add-on. Prefixes `SC` and `LivingFellowsAPI` are reserved. Project Zomboid can override one mod's file with another mod's file at the same relative path, even when your Lua never calls it directly.

## Register while Lua loads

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

assert(lf.events.on("companion.recruited", function(event)
    local companion = lf.companions.get(event.companion)
    if companion then print("[Companion Log] recruited " .. companion.name) end
end))
```

Choose an add-on ID you control. It persists with the add-on's saved data independently of the Workshop title or Project Zomboid mod ID. Declare the lowest API version your add-on needs.

Call `API.addon`, `voice.extend`, `voice.define`, `tasks.every` and `save.section` at file load. Living Fellows seals registrations in `OnInitGlobalModData` after the engine loads all three Lua folders. Do work that needs a running save from an event or task. `events.on` and `events.off` can also change subscriptions at runtime.

Event callbacks run on later scheduler slices. Another companion can move, die or leave before a callback runs. Use the stable `sc-` companion ID from the event and treat a missing snapshot as normal. Reading all sixteen companions averaged roughly 4.4 ms in the controlled snapshot test. Read on demand or on a slow interval. The API exposes no settings in 1.0.

Keep tasks small and use their `remainingMs` argument before doing expensive work. Return `"pending"` to continue on another tick. Mod-scoped file writes from your callback use your add-on's file storage in Build 42.23.

## Test before distributing

From the Living Fellows checkout, run the kit against the folder that contains `42/mod.info`. It uses the installed Project Zomboid runtime and Python 3.10 or later, and runs in Windows PowerShell 5.1 or PowerShell 7.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot C:\Mods\CompanionLog
```

The kit checks the layout and Lua boundary, runs the registered events and tasks in stock Kahlua, verifies save and removal round trips, and checks authored text with the same rules as Living Fellows. A nonzero exit means the check failed. Review the printed reason and test your add-on in a cloned save for game-specific interactions.

See [Compatibility and saves](compatibility.md) and [Writing companion dialogue](style.md).
