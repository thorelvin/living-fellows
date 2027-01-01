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

The `id` is the game's mod ID, and you make it up yourself. Steam's Workshop ID is a different number that [you get when you publish](16-publishing.md#three-ids-three-jobs). Replace `YourName` with a prefix you control, including in the Lua filename. Keep the dependency line as shown. The `shared` folder is where this add-on registers with Living Fellows.

## Register the log and save the count

Paste this whole block into the Lua file. Replace `yourname` with your own prefix. This second ID belongs to the add-on and identifies its saved data. Keep both IDs stable after release.

Declare `api = "1.0"` for the initial release. Future minor releases will remain backward-compatible.

```lua
local API = require "LivingFellowsAPI"
-- No Living Fellows, or one without the API: stop quietly.
if not API then return end

-- Use your own ID and never change it later. Your saves belong to it.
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

-- Saved with the world. The values here are for the first time only.
local saved = assert(lf.save.data({ peak = 0 }))

-- Counts again each time instead of adding one, so it is safe to call twice.
local function recordParty()
    local size = #lf.companions.list()
    saved.peak = math.max(saved.peak, size)
    print("[Companion Log] party " .. size .. ", largest observed " .. saved.peak)
end

assert(lf.events.on("game.ready", recordParty))
assert(lf.events.on("companion.recruited", function(event)
    -- The person may already be gone when the event arrives.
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

## Inside Til Death Us Do Part

[Play Example 1](01-introduction.md#play-example-1) first if you want to meet the visitor without knowing what he wants. Then open [LFHomeStory.lua](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). Each step below takes you back to that file. Use Find to jump to the name in the text.

### From Solo setup to the bedroom

Compare [the story's mod.info](../../addons/examples/til-death-us-do-part/42/mod.info) with Companion Log's. The game loads `LFTilDeathUsDoPart`. Inside [the Lua file](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua), `API.addon` uses `example.tildeath` for the story's own save data.

Find `lf.scenarios.define`. The story named `home` needs a bedroom on the upper floor of a particular house. The `site` tells Living Fellows where to check. Kate Smith's `appearance` gives her long blonde hair, a white blouse, navy trousers and black shoes.

Your character plays her husband, Bob Smith. For his look, enter **Bob Smith** in the character creator and choose the male **Bald Spot** hairstyle. You choose the name and hairstyle yourself. The optional `outfit` sets only the clothes. **Wear story outfit** gives you a denim shirt, black trousers and black shoes. The shade of the shirt can vary. Change your shirt after the opening and reload. You should still be wearing the shirt you changed into.

Follow `game.ready` and `run = accept` in that order on a new house start. The world can be ready while the house is still being checked. Only `accept` starts the story. On reload, `lf.scenarios.current()` identifies the saved choice. The opening runs once. See [when each callback runs](../api/story-starts.md#what-your-add-on-sees).

Find `bed` next to `fracture`. The [bed point](../api/story-starts.md#rest-awake-on-a-bed) marks the foot of the mattress. Kate can talk and receive care there. The clear floor beside it gives her a place to sit if the bed is unavailable.

Kate and Bob are already married. In Kate's entry, `relationship = "family"` starts her at **Family**. The game sets trust and bond to 80 once. What you do next can strengthen or damage that relationship. [Starting relationships](../api/story-starts.md#start-as-family)

In `accept`, the game has already checked the house and moved the player upstairs. The story uses the game's `IsoRadio` controls to switch off the radio on the bedside table. It checks that the table is in the starting room. Keep changes like this in the opening callback. If you turn the radio back on, loading the save should leave it on.

### What Kate remembers

Look for `kate` in [the story](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). That's the key for your companion. The `scenario.started` listener checks her arrival outcome. After a reload, `lf.people.find("kate")` looks up the same person. If she hasn't loaded yet, give her time to return.

Find the conversation named `coffee`. Choose **We need a signal.** and agree to tap twice. The answer calls `agree`, which sets `story.signal` in the table from `lf.save.data`. Like Companion Log's peak, the agreement belongs to this world. Reload and try the conversation again. Why has that choice disappeared? Compare that with closing the conversation before agreeing.

Once you've agreed on the signal, leave Kate at home. On your way back, stand just outside the west door. Right-click the ground and choose **Tap twice for Kate**. She needs to be close enough to hear you.

### Care and getting downstairs

Find `care` in [the story](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). Compare the result of `lf.people.get` before and after using **Medical Check**. A bandage can stop bleeding while the leg remains broken. The story checks both a completed splint application and a splint still in place. For [a meal](../api/people.md#check-treatment-and-meals), it looks for hunger relief from an actual bite.

Choose **Offer to help Kate leave**. Follow the `leave_together` interaction to see when it offers an arm and when it offers a lift. You can decline either offer. A [supported walk](11-stories.md#help-a-companion-with-a-broken-leg) needs a straight stretch on one floor. For the stairs, try **Carry** with empty hands. Stop on clear, level ground and choose **Set down**.

### Two clocks for Home

Find `lf.places.trackZone` in [the story](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). Home includes both ends of the box, from x 10744 to 10753 and y 9407 to 9416. Omitting `z` includes both floors. Walking downstairs keeps you at home.

Try two trips while Kate stays home. Follow `lf.places.zoneStatus` to `checkHome`. The readings below are in game minutes. Multiply the hours you read by 60. A dash means no trip has finished yet.

| Observation | Current trip | Total time away | Last completed trip |
| --- | --- | --- | --- |
| Out for 12 minutes | 12 | 12 | — |
| Back home | 0 | 12 | 12 |
| Out again for 18 minutes | 18 | 30 | 12 |
| Stay out 12 more minutes | 30 | 42 | 12 |
| Back home again | 0 | 42 | 30 |

On the second trip, `totalOutsideHours >= 0.5` is true after 18 minutes. It takes another 12 for `outsideHours >= 0.5` to be true. The total already includes the current trip. On return `lastOutsideHours` tells the story which greeting to offer. Try returning at 18 minutes instead. Look for `returnLine` to see why Kate can mention several short trips.

Save and reopen at each step. Reuse the same name and bounds. The same character on the same side resumes the clock without time spent out of the game. If `known` is false, wait. A gap breaks the current stretch but keeps confirmed totals. A [separate watch](07-places.md#how-long-has-the-player-been-away) checks Kate's crossings by ID.

### The kitchen and the visitor

Look for `lf.places.stove` and `lf.places.door` in [the story](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). Turn the stove off early. The kitchen check reads the food and the power separately. Close the south door. You may still see through the glass even when the door blocks passage. [Check each fact](../api/places.md#check-the-kitchen-or-a-door) before reacting.

Find `visitor`. The visitor's timer starts at the opening and can expire even if you stay home. Bobby Collins still needs a clear approach to the west door. The story uses `lf.people.find("bobby")` to identify him again when you reload. Try keeping both doors shut. If you meet him and he [demands a bandage](10-groups.md#give-a-warning-and-a-way-out), try taking cover while he waits. Follow `lf.people.standoffStatus` to see how the story remembers the outcome.

In another game, leave with Kate. The player's clock can't tell you whether she made it out. Follow `checkHome` through the doorway and the end of the carry. It checks both people's positions and the ground under them before counting a rescue.

Reload after a decision. Check that you can keep playing without a second demand or a second Kate. When you adapt the story, give your own add-on new IDs and keep [its saved choices](13-saving.md) separate from the clocks.
