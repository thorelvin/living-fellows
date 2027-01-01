# Zombies, marks and other NPC mods

A mark is data another mod puts on a zombie. Use `lf.targets.define` to describe which marked zombies companions should skip or prefer. For example, a companion could leave a marked research subject alone until it becomes an immediate threat. Use a specific mark that belongs to the mod that supplies it. See [target rules](../api/people.md#influence-which-zombies-companions-engage).

Keep zombie navigation in the game engine. Living Fellows may let zombies detect and target companions as they would target players. If companions need to wait or withdraw, move or hold the companions through Living Fellows.

To make a noise that draws zombies, find the ones near a spot or notice when one dies, use the [recipes from the game itself](17-stock-recipes.md#lead-zombies-with-a-noise).

## Recognize another mod's people

Some mods put their people in zombie bodies. Use `lf.npcs.define` to tell Living Fellows how to recognize that kind. Agree on the mark with the other author and only match their own actors. This API covers zombie-bodied NPCs. Check `lf.npcs.status` and test with the provider enabled, absent and updated.

See [NPCs from other mods](../api/other-npcs.md) for recognition and [Zombie Pen](../../addons/examples/zombie-pen) for companion targeting.

## Leave one marked zombie alone

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.pen-watch", name = "Leave the Pen Alone", version = "1.0", api = "1.0",
}
if not lf then return print("[Pen] " .. tostring(reason)) end

-- Your own name for the mark, so no other mod uses the same.
local key = "YourName_PenWatch"
-- "ignore": companions leave zombies with this mark alone.
local ok, why = lf.targets.define { name = "pen", modDataKey = key, rule = "ignore" }
if not ok then
    print("[Pen] " .. why)
    return
end

local at = { x = 10620, y = 9800, z = 0 }
assert(lf.events.on("game.ready", function()
    -- Was the rule accepted? If not, the reason is printed.
    local definition = lf.definitions.get("targets", "pen")
    if not definition or definition.state ~= "ready" then
        print("[Pen] " .. tostring(definition and definition.reason))
        return
    end
    local cell = getCell()
    local square = cell and cell:getGridSquare(at.x, at.y, at.z)
    if not square then
        print("[Pen] The square isn't loaded.")
        return
    end

    local objects = square:getMovingObjects()
    for index = 0, math.min(objects:size(), 16) - 1 do
        local body = objects:get(index)
        if instanceof(body, "IsoZombie") and not body:isDead() then
            -- This puts the mark on. Set it to nil to take it off.
            body:getModData()[key] = true
            return
        end
    end
    print("[Pen] No living zombie on the square.")
end))
```

Set the point to a loaded square in a test pen with one zombie. The example checks up to 16 moving objects on that square once at `game.ready` and marks the first living zombie it finds. Companions skip the marked zombie when choosing a target, though they can still defend themselves against an immediate threat.
