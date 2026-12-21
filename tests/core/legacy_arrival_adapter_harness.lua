-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local square = { x = 11, y = 12, z = 0 }
function square:getX() return self.x end
function square:getY() return self.y end
function square:getZ() return self.z end

local actor = { __class = "IsoPlayer", data = {} }
function actor:getCurrentSquare() return square end
function actor:getModData() return self.data end
function actor:getBodyDamage() return {} end
function actor:getMoodles() return {} end
function actor:getXp() return {} end
function actor:getEmitter() return {} end
function actor:getVisual() return {} end
function actor:isDead() return false end

local delivered, initializations, requests = false, 0, 0
local provider = { testOnly = true, kind = "iso-companion", directNative = true }
function provider:isActor(candidate) return candidate == actor end
function provider:requestSpawn(target, identity, bare)
    assert(target == square and identity == self.identity and bare == true, "legacy restored profile stayed undressed")
    requests = requests + 1
    return 41
end
function provider:pollSpawn(handle)
    assert(handle == 41, "legacy controller polled the same native ticket")
    if not delivered then return nil, "spawn_pending" end
    return actor
end
function provider:cancelSpawn() return true end
function provider:remove() return true end

assert(SC.Actor._setProviderForTests(provider))
assert(#SC.Registry.living() + SC.Vehicle.storedCount() < SC.Config.get("maxCompanions"),
    "plain legacy population check remains supported")
local identity = assert(SC.Spawn.generateIdentity({ allowFamous = false }))
assert(type(identity.forename) == "string" and type(identity.surname) == "string", "stock identity returned")
provider.identity = identity
local ticket, reason = SC.Actor.beginSpawn(square, {
    id = "sc-legacy-arrival",
    recruited = true,
    restored = true,
    identity = identity,
    initialize = function(candidate, input)
        assert(candidate == actor and input.restored and input.recruited and input.source == nil,
            "legacy initializer received its native actor and original profile")
        initializations = initializations + 1
        candidate.data.FixtureOwned = true
        return true
    end,
})
assert(ticket and reason == "spawn_pending" and requests == 1)
local pending, status = SC.Actor.pollSpawn(ticket)
assert(pending == nil and status == "spawn_pending" and initializations == 0)
delivered = true
local created = assert(SC.Actor.pollSpawn(ticket))
local row = assert(SC.Registry.byId("sc-legacy-arrival"))
assert(created == actor and row.actor == actor and row.recruited and row.source == nil
    and actor.data.FixtureOwned == true and initializations == 1 and #SC.Registry.living() == 1)
assert(SC.Actor.pollSpawn(ticket) == nil and initializations == 1 and requests == 1)
SC_TEST_REPORT = "LEGACY_ARRIVAL_ADAPTER_PASS exact_actor=true init_once=true stock_population=true"
