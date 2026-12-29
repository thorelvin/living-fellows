<!-- SPDX-License-Identifier: MIT -->

# Strange Folk add-ons

Register an encounter with `lf.folk.define` while the add-on's Lua loads. Living Fellows qualifies the local name with the add-on ID. Lynn's `lynn` encounter becomes `example.lynn-repair:lynn`. The complete example includes a greeting, another conversation choice and event listeners. [Lynn's Repair Shop example](../../addons/examples/lynn-repair-shop)

## Place a survivor and define a trade

This portion of the example registers Lynn as a garage resident who trades a needle and thread for a box of nails. `lf` is the handle returned by `API.addon`.

```lua
assert(lf.folk.define {
    name = "lynn",
    identity = {
        forename = "Lynn", surname = "Mercer", gender = "female", personality = "practical",
    },
    appearance = { outfit = "Hobbyist" },
    where = { roomContains = { "garage" } },
    moves = "pace",
    kit = { "Base.Needle", "Base.Thread" },
    lines = {
        trade = { "Those'll hold my door another week. Needle and thread are yours." },
    },
    menu = {
        {
            name = "trade",
            label = "Swap a box of nails",
            available = function(story) return story.stage ~= "traded" end,
            run = function(story)
                if story.stage == "traded" then return end
                return {
                    say = "trade",
                    stage = "traded",
                    ask = { "Base.NailsBox" },
                    give = { "Base.Needle", "Base.Thread" },
                }
            end,
        },
    },
    canRecruit = function(story) return story.stage == "traded" end,
})
```

Choose `post` to hold a position or `pace` to move around a room. Both use either `rooms` for exact names or `roomContains` for literal fragments. The two outdoor modes use their matching selectors, `where = { landmark = true }` or `where = { roadside = true }`. Add-on encounters share the normal Strange Folk spawn pool. An optional `firstDay` sets the earliest eligible world day, subject to the game's Strange Folk start setting. [Folk definition and limits](reference.md#folkdefinition)

Place starting inventory in `kit` and appearance items in `appearance.clothes`. The author kit looks up exact stock item types and checks the outfit against the installed catalog for the declared gender. A `greet` beat supplies the first greeting when the player comes within speaking range. Each other beat can be selected by a menu choice.

## Handle choices and recruitment

`available(story, context)` can be checked while the menu appears and again when the player selects a choice. `run(story, context)` receives fresh plain data. The story starts at `stage = "unmet"` and the context uses lowercase standing values and provides `near`, `day`, `hour` and `standing`. Return a result to change the stage, speak or transfer items. Return `nil` to decline the choice. [Choice result](reference.md#folkchoiceresult)

Each entry in `ask` or `give` requires an exact item from the corresponding inventory. A repeated type requires a separate physical item. Equipped items stay with their owner, and so does a bag or kit with something in it. First aid kits found in the world are usually full, so ask for `Base.Bandage` in place of `Base.FirstAidKit`. Living Fellows verifies the whole exchange before committing the stage and speech. A failed exchange rolls back or retains the exact items for recovery. A stuck return blocks that Folk's choices and recruitment until the item is returned or an owner retires. The support report lists the Folk, item and retry attempts.

When `canRecruit(story)` returns `true`, the encounter can proceed through Living Fellows' normal recruitment checks and trial. A permanent recruit uses the template's `identity.personality` as an ordinary companion.

## Events, saves and removal

`folk.met` queues once when the group is first discovered through contact. `folk.recruited` queues after `companion.recruited` when the recruit joins permanently. Both events include the qualified ID for add-on Folk and `"builtin"` for stock Folk. The recruitment payload also includes the stable `companion` ID. [Folk events](reference.md#folkmet)

## Change the stage or end a visit

After Lynn has appeared, a timer or another encounter can call
`lf.folk.setStage("lynn", "shop_closed")` even while the player is away.
Use a nonblank stage of at most 64 UTF-8 bytes. Read the result through
`lf.folk.get("lynn").stage`. A missing or foreign name returns `folk_not_found`.
Recruitment, death and permanent departure end your control.

To end the encounter permanently, call `lf.folk.leave("lynn")`. If the answer
is `folk_busy`, let any conversation, scene, walk, trip, recruitment or trade
finish. An accepted request survives reload. Lynn can still be visible and
`active` while she leaves. A second request during departure returns `folk_busy`.
Wait for `person.left` with reason `addon_leave`, or check for `state = "left"`
on the saved record. Handle `dead` separately if she dies first.

The encounter's stage is saved with the world. After the add-on is removed, a Folk group awaiting recruitment leaves once the player can no longer see it and any recovery has settled. Permanent recruits stay with the party. Re-enable the add-on with the same ID to register its encounter and restore any separate last-saved add-on data. [Compatibility and saves](compatibility.md)

Run `scripts/Test-Addon.ps1 -AddonRoot <path-to-addon>` against the folder containing `42/mod.info`. Check the report for refused registrations, missing assets and text errors. Test the final choices and recruitment in a cloned save. [Writing companion dialogue](style.md)
