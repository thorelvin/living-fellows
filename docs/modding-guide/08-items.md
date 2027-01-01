# Items and trades

Think about who has each item before you write the choice. A display name helps the player. A full item type such as `Base.Bandage` identifies the kind of item in code.

## Trade through the exchange

In a Folk menu, the choice's `ask` lists what the player gives and `give` lists what they receive. For a companion trade, read eligible items with `lf.inventory.list` and swap them with `lf.inventory.exchange`. Check for a committed receipt before giving credit.

For an unrecruited member of your own household, choose `storage` explicitly. Use `"resident"`, `"stash"` or `"both"`. The last takes from the resident first and pays into the stash. Both people must be home for a stash trade, with at least one able to reach the unlocked stash. See [Trade with a household](../api/encounters.md#trade-with-a-household) for a split payment and the cost of large trades.

Choose a stable receipt key for each intended exchange. A receipt records its outcome. Keep the original request with that key in your story data. Read `lf.inventory.status` when you need to recover. A committed exchange must count once, even if its listener never ran.

If a trade needs supplies, let the player bring them later. If you are adding a category for a scavenging expedition, register that separately with `lf.supplies.define`.

See [Encounters and trades](../api/encounters.md), [Search expedition add-ons](../api/search-trips.md) and the [receipt recovery example](../api/timing.md#recover-after-a-missed-event-or-reload).

## Count one trade even if its event is lost

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.bandage-trade", name = "A Bandage for a Pen", version = "1.0", api = "1.0",
}
if not lf then return print("[Trade] " .. tostring(reason)) end

-- The receipt names this one trade. Save the whole request and use the same one
-- every time. Then a second try can't move the items twice.
local saved = assert(lf.save.data({
    count = 0,
    request = { receipt = "bandage_for_pen", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Pen" } },
}))

-- The only place that counts. It asks for the receipt, not for the click.
local function countTrade()
    if saved.count > 0 or lf.inventory.status(saved.request.receipt) ~= "committed" then return end
    saved.count = saved.count + 1
    print("[Trade] Count: " .. saved.count)
end

assert(lf.events.on("game.ready", countTrade))
assert(lf.events.on("inventory.transferred", countTrade))
local ok, why = lf.interactions.define {
    name = "swap", label = "Trade a bandage for a pen",
    available = function(id)
        return saved.count == 0 and (not saved.partner or saved.partner == id)
            and lf.companions.get(id) ~= nil
    end,
    run = function(id)
        countTrade()
        if saved.count > 0 then return end
        local receipt, refusal = lf.inventory.exchange(id, saved.request)
        -- This trade now belongs to this person.
        if receipt or refusal == "pending" then saved.partner = id end
        if not receipt then
            print("[Trade] " .. refusal)
            return
        end
    end,
}
if not ok then print("[Trade] " .. why) end
```

Carry a bandage, give a nearby companion a pen and choose the trade from their menu. Keep the pen loose in their main inventory. An unarmed companion may equip it as a weapon, which makes it ineligible. After the event, another click or the next load, the console reports one committed swap.

## Leave a note

This add-on places a note in the player's inventory once. The player opens
it with Inspect. The example saves the first recorded reading hour from
`note.read` or reads it again on a later load.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.porch-letter", name = "The Porch Letter", version = "1.0", api = "1.0",
}
if not lf then return print("[Porch Letter] " .. tostring(reason)) end
local saved = assert(lf.save.data({ delivered = false }))
-- The text belongs to the add-on. The letter in the game only points to it.
local ok, why = lf.notes.define {
    name = "porch_letter",
    title = "Under the porch",
    text = "Jean,\n\nThe spare key is under the blue flowerpot.\n\nRuth",
    item = "Base.LetterHandwritten",
}
if not ok then return print("[Porch Letter] " .. tostring(why)) end

-- After a load the event is over, but readAt still knows.
local function rememberReading()
    local hour = lf.notes.readAt("porch_letter")
    if hour then saved.readHour = hour end
end

assert(lf.events.on("note.read", rememberReading))
assert(lf.events.on("game.ready", function()
    rememberReading()
    if saved.delivered then return end
    local player = getSpecificPlayer(0)
    local note = player and lf.notes.create("porch_letter")
    -- Mark it as delivered only when the letter really is in the bag.
    if note and player:getInventory():AddItem(note) then saved.delivered = true end
end))
```

To have a person carry the letter, put `{ note = "porch_letter" }` in
their kit. A Folk choice can hand it over with
`give = { { note = "porch_letter" } }`. An exchange can use the same list
in `toPlayer`. The letter stays out of the ordinary stock shown by
`lf.inventory.list`. See [Notes and letters](../api/notes.md) for the two
looks and the reading record.
