<!-- SPDX-License-Identifier: MIT -->

# The Notebook

Use the Notebook for things the player should remember. Write an entry from `game.ready` or later. This example writes the entry once and saves that it did, so a note the player finished or let go never comes back. In an ongoing story, save your stage and update the entry when the story changes.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.quests", name = "Check the Shed", version = "1.0", api = "1.0",
})

local progress = assert(lf.save.data({ noted = false }))
assert(lf.events.on("game.ready", function()
    if progress.noted then return end
    progress.noted = lf.quests.set("check_shed", {
        title = "Check the shed",
        text = "There might still be a lantern behind the door.",
        steps = { { text = "Look behind the shed door" } },
        canDrop = true,
    }) == true
end))
```

An entry needs a title. It can also show text, a giver, a place, up to eight steps and a map button for `at`. `quiet` suppresses the entry's notices. `canDrop` lets the player confirm dropping the entry. The owner receives `quest.dropped` after it is saved.

Use `lf.quests.finish(name, "done")` or `"failed"` to end an entry. An ended entry stays readable, and `set` refuses it with `quest_finished`. Read it with `get` or get the list of owned names with `list`. Use `remove` to delete an entry.

Each add-on can keep ten open and twenty recent ended entries. The Notebook holds at most 300 entries overall. Removing the add-on hides its entries. Returning with the same ID shows the retained entries again.

[The Courier](../../addons/examples/the-courier) saves a map pin, ticks the Notebook steps as the story moves and records how it ended.

[Complete kit fixture](../../tests/api/fixtures/guide/quests/42/media/lua/shared/LFGuideQuests.lua) · [API reference](reference.md)
