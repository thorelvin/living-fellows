# Save your add-on's progress

Save facts such as a choice, a stage or a named person key. Game objects and callback functions belong to the current session. Store plain data and look up the current person or record when the world is ready.

## Finish Companion Log

Replace the contents of the file from [your first add-on](02-first-addon.md). Keep the same IDs, including your own prefix. The saved table starts with a peak of zero. Each listener counts the companions loaded at that moment.

```lua
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.1.0",
    api = "1.4",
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
assert(lf.events.on("companion.recruited", recordParty))
```

Start with an empty party. Recruit two companions and wait for the log to show a peak of two. Let one go, wait for them to leave, then save and reload. The largest observed size should still be two. At `game.ready`, the current count may be zero while the remaining companion loads. The next recruitment counts everyone who has loaded by then. Start a fresh save to check that the peak starts at zero.

## Keep IDs and saved fields stable

Use `lf.save.data` for a small table the API saves for you, or `lf.save.section` for explicit capture and restore functions. Each add-on gets one section, shared by these two methods. With `save.data`, saved keys override defaults at the top level. If you add a field inside an existing nested table, fill it in when loading an older save.

Removing an add-on leaves its saved data under the add-on ID. Keep that ID when you re-enable or update it. [Compatibility and saves](../api/compatibility.md) explains what happens to unfinished work and people after removal.
