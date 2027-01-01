-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Body = assert(SC.AddonBody)
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

BodyPartType = { LowerLeg_L = "LowerLeg_L", LowerLeg_R = "LowerLeg_R" }
SC.GameplayUtil = { call = function(_, name)
    if name == "hasFootInjury" then return false, true end
    return nil, false
end, isDead = function(actor) return actor.dead == true end }
local records = {}
SC.Registry = {
    byId = function(id) return records[id] end,
    idOf = function(actor) return actor.id end,
}

local function person(id)
    local actor = { id = id, data = { Other = "theirs" }, parts = {} }
    for name in pairs(BodyPartType) do
        actor.parts[name] = {
            cut = 0,
            getType = function() return name end,
            setCut = function(self, value, notFromZombie)
                check(value == true and notFromZombie == true, "the wound must never carry an infection")
                self.cut = 15
            end,
            getCutTime = function(self) return self.cut end,
        }
    end
    function actor:getModData() return self.data end
    function actor:getBodyDamage()
        return { getBodyPart = function(_, name) return self.parts[name] end }
    end
    function actor:setCompanionLimp(gait)
        if self.noBridge then return false end
        self.limp = gait
        return true
    end
    return actor
end

-- Asking for nothing costs nothing.
check(Body.validate({}) == false, "a plain request needs no plan")
local plain = {}
check(Body.arrive(person("plain"), plain, false) and plain.addonBody == nil, "a plain person carries nothing")

-- Everything at once, as Still Human asks for it.
local wanted = { ZD_L = false, ZD_LegL = true, ZD_Stage = 2, ZD_Parts = { arm = "left", list = { 1, 2 } } }
local plan = assert(Body.validate({ modData = wanted, legWound = { leg = "left", kind = "cut" }, limp = "left" }))
wanted.ZD_Parts.arm = "changed after the call"
local actor, input = person("nurse"), { source = "still.human" }
check(Body.arrive(actor, input, plan), "the arrival takes the body")
check(actor.data.ZD_LegL == true and actor.data.ZD_L == false and actor.data.ZD_Stage == 2
    and actor.data.ZD_Parts.arm == "left" and actor.data.Other == "theirs", "the values are on the person, and only those")
check(actor.parts.LowerLeg_L.cut > 0 and actor.parts.LowerLeg_R.cut == 0, "the wound is on the left leg")
check(actor.limp > 0, "a left limp is positive")

-- Another mod changes, adds and removes values before the save.
local record = { id = "nurse", source = "still.human", actor = actor, addonBody = input.addonBody }
records.nurse = record
actor.data.ZD_Stage = 3
actor.data.ZD_L = nil
actor.data.Unnamed = "not ours to save"
actor.parts.LowerLeg_L.cut = 0
local saved = assert(Body.savedData(record))
check(saved.values.ZD_Stage == 3 and saved.values.ZD_L == nil and saved.values.Unnamed == nil
    and saved.values.ZD_Parts.list[2] == 2, "the save holds the named keys as they are now")
check(saved.limp == "left", "the limp stays after the wound has healed")
saved.values.ZD_Parts.arm = "a changed save"
check(actor.data.ZD_Parts.arm == "left", "the save is detached from the living person")
saved.values.ZD_Parts.arm = "left"

-- A value no save can hold keeps the last good one.
actor.data.ZD_Stage = function() end
check(Body.savedData(record).values.ZD_Stage == 3, "an unsavable value keeps the last one")
actor.data.ZD_Stage = 0 / 0
check(Body.savedData(record).values.ZD_Stage == 3, "a broken number keeps the last one")
actor.data.ZD_Stage = 3
-- Nobody in the world to read from.
record.actor = nil
check(Body.savedData(record).values.ZD_Stage == 3 and Body.savedData(record).limp == "left", "someone far away keeps everything")
record.actor = actor

-- Load: a new actor, before anyone is told.
local loaded, restoredInput = person("nurse"), {}
loaded.data.ZD_L = "left over"
check(Body.restore(loaded, restoredInput, Body.validateSaved(saved)), "the load takes the body")
check(loaded.data.ZD_LegL == true and loaded.data.ZD_Stage == 3 and loaded.data.ZD_L == nil and loaded.limp > 0,
    "everything is back, and what was removed stays removed")
check(loaded.parts.LowerLeg_L.cut == 0, "a healed wound does not come back")
local again = { id = "nurse", source = "still.human", actor = loaded, addonBody = restoredInput.addonBody }
loaded.data.ZD_L = true
check(Body.savedData(again).values.ZD_L == true, "a removed key is still followed")

-- Old saves and damaged ones.
check(Body.validateSaved(nil) == nil and Body.restore(loaded, {}, nil), "a save without any of this loads as before")
for index, broken in ipairs({ true, {}, { keys = {}, values = {}, limp = "both" },
    { keys = { "SC_Order" }, values = {} }, { keys = { "ZD_L", "ZD_L" }, values = {} },
    { keys = { "ZD_L" }, values = { ZD_L = function() end } } }) do
    check(Body.validateSaved(broken) == false, "damaged save " .. index .. " accepted")
end
local lame = person("lame")
lame.noBridge = true
check(not Body.restore(lame, {}, { keys = {}, values = {}, limp = "left" }), "a limp the bridge can't show is not lost quietly")

-- Changing the limp later.
records.nurse = again
local function pace(mode, action) return SC.Locomotion.resolveMovementMode(mode, { action = action }, loaded) end
check(pace("run") == "walk" and pace("sprint") == "walk" and pace("sneak") == "sneak" and pace("walk") == "walk",
    "someone with a limp never runs")
check(pace("run", "retreat") == "walk", "not even from danger")
check(Body.setLimp("still.human", "nurse", "right") and loaded.limp < 0
    and Body.savedData(again).limp == "right", "the limp moves to the other leg")
check(Body.setLimp("still.human", "nurse", "none") and loaded.limp == 0
    and Body.savedData(again).limp == nil and Body.savedData(again).values.ZD_LegL == true, "the limp goes, the values stay")
check(pace("run") == "run" and pace("walk", "retreat") == "run", "without the limp they run again")
local function refused(expected, owner, id, side)
    local accepted, reason = Body.setLimp(owner, id, side)
    check(accepted == nil and reason == expected, "expected " .. expected .. ", got " .. tostring(reason))
end
refused("limp_invalid", "still.human", "nurse", nil)
refused("limp_invalid", "still.human", "nurse", "both")
refused("person_not_found", "someone.else", "nurse", "left")
refused("person_not_found", "still.human", "nobody", "left")
loaded.noBridge = true
refused("person_unavailable", "still.human", "nurse", "left")
loaded.dead = true
refused("person_not_found", "still.human", "nurse", "left")
-- Someone who came without any of it can get a limp later.
local stranger = { id = "stranger", source = "still.human", actor = person("stranger") }
records.stranger = stranger
check(Body.setLimp("still.human", "stranger", "left") and Body.savedData(stranger).limp == "left", "a limp can start later")
check(Body.setLimp("still.human", "stranger", "none") and stranger.addonBody == nil, "and leaves nothing behind")

-- Wrong requests name their field.
local function invalid(field, request)
    local result, at = Body.validate(request)
    check(result == nil and at == field, "expected " .. field .. ", got " .. tostring(at))
end
invalid("legWound", { legWound = "left" })
invalid("legWound.leg", { legWound = { leg = "both", kind = "cut" } })
invalid("legWound.kind", { legWound = { leg = "left" } })
invalid("legWound.side", { legWound = { leg = "left", kind = "cut", side = "left" } })
local function broken(recruited, how, key)
    return { recruited = recruited, how = how, key = key, legWound = { leg = "right", kind = "broken" } }
end
invalid("legWound.kind", broken(false, "appear", "nurse"))
invalid("how", broken(true, "walk_in", "nurse"))
invalid("key", broken(true, "appear", nil))
local fallen = assert(Body.validate(broken(true, "appear", "nurse")))
local down = person("down")
check(Body.arrive(down, {}, fallen) and down.parts.LowerLeg_R.cut == 0, "a broken leg is not also cut")
invalid("limp", { limp = true })
invalid("modData", { modData = "ZD_L" })
invalid("modData", { modData = { [1] = true } })
invalid("modData", { modData = { SC_Order = true } })
invalid("modData", { modData = { lf_thing = true } })
invalid("modData.ZD_L", { modData = { ZD_L = function() end } })
invalid("modData.ZD_L", { modData = { ZD_L = string.rep("x", 257) } })
invalid("modData.ZD_L", { modData = { ZD_L = { { { { true } } } } } })
local many = {}
for index = 1, 17 do many["Key" .. index] = true end
invalid("modData", { modData = many })
many.Key17 = nil
check(#assert(Body.validate({ modData = many })).keys == 16, "sixteen keys fit")

print("ADDON_BODY_PASS checks=" .. passed)
