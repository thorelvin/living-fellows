-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local oddballs, factions = SC.Oddballs, SC.Factions
local stateKey = "SC_TEST_FOLK_U2_GROUP"
local factionKey = "fixture.folk-u2:post"
local phase = SC_ADDON_KIT_PHASE
local worldKey = SC.Identity.worldSaveKey

local function verifyCheckpoint(groupId)
    local group = assert(factions.group(groupId), "the real world restore lost the add-on Folk group")
    assert(group.oddball.id == factionKey and group.oddball.stage == "traded",
        "the exact Folk story stage did not round-trip")
    assert(group.members[1].identity.forename == "June" and group.members[1].identity.outfit == "Farmer",
        "the exact Folk identity did not round-trip")
    return group
end

local function saveCheckpoint(groupId)
    local saved, why = SC.Persistence.save()
    assert(saved, tostring(why))
    local document = ModData.get(worldKey).document
    local isolated = assert(document.addedFolk, "the durable world has no addon Folk section")
    assert(isolated.groups[groupId].oddball.stage == "traded" and document.factions.groups[groupId] == nil,
        "the save owner did not isolate the exact addon Folk story")
end

-- The factory queues a spawn, but this boot harness has no native actors.
-- Supply just the engine object and use the actual registry and faction index.
local function withMember(group, check)
    local member = group.members[1]
    assert(not member.actorId and not member.snapshot, "expected an unspawned Folk")
    local data = {}
    local actor = { square = group.oddball.site.spawn }
    function actor:getModData() return data end
    function actor:isDead() return false end
    local engineInstanceOf = instanceof
    instanceof = function(value, kind)
        if value == actor then return kind == "IsoSurvivor" end
        return engineInstanceOf and engineInstanceOf(value, kind) or false
    end
    local record, why = SC.Registry.register(actor, {
        id = "sc-folk-u2-june", identity = member.identity, recruited = false,
        factionId = group.id, factionRole = member.role,
    })
    instanceof = engineInstanceOf
    assert(record, tostring(why))

    -- Use the same membership transition as a returning resident, then undo
    -- it so the saved world still contains just the original queued member.
    local history, queued = group.history, member.spawnQueued
    local departed, hibernated = member.departed, member.hibernated
    group.history, member.spawnQueued, member.actorId = {}, false, record.id
    assert(factions.restoreMemberFromRecruitment(group.id, member.key, record.id))
    local affiliation = factions.affiliation(record)
    assert(affiliation and affiliation.group == group and affiliation.member == member
        and SC.Registry.isActive(actor, record.id) and SC.OddballKit.livingActor(group) == actor,
        "the Folk and the registered actor did not match")
    check(record.id)
    assert(factions.detachMemberForRecruitment(group.id, member.key))
    assert(SC.Registry.unregister(actor) == record)
    group.history, member.spawnQueued, member.actorId = history, queued, nil
    member.away, member.departed, member.hibernated = nil, departed, hibernated
end

if phase == "removed" then
    local groupId = assert(ModData.get(stateKey))
    local group = verifyCheckpoint(groupId)
    assert(oddballs.definition(factionKey) == nil and oddballs.isMissingAddon(group))
    assert(not oddballs.canRecruit(group), "an absent add-on leaked a recruitment callback")
    withMember(group, function()
        assert(not oddballs.canRecruit(group), "an absent add-on allowed a loaded Folk to join")
    end)
    saveCheckpoint(groupId)
    SC_ADDON_HARNESS_REPORT = "API_FOLK_WORLD_REMOVAL_PASS stage=traded"
    return
end

for _, mode in ipairs({ "post", "pace", "landmark", "roadside" }) do
    local row = assert(oddballs.definition("fixture.folk-u2:" .. mode),
        "the real Bootstrap did not bind the " .. mode .. " Folk definition")
    local indoor = mode == "post" or mode == "pace"
    assert(row.kind == (indoor and "resident" or "roamer"), "wrong native site kind for " .. mode)
    assert(row.identity.forename == "June" and row.identity.outfit == "Farmer"
        and row.kit.items[1] == "Base.Hammer", "caller mutations changed the bound native template")
end

local late, reason = FolkU2Fixture.handle.folk.define({})
assert(late == false and reason == "api_sealed", "world restore ran before the API seal")

local function checkUnloaded(group)
    assert(not oddballs.canRecruit(group) and FolkU2Fixture.recruitmentChecks == 0,
        "recruitment reached the add-on before the Folk was loaded")
end

if phase == "restored" then
    local group = verifyCheckpoint(assert(ModData.get(stateKey)))
    checkUnloaded(group)
    withMember(group, function(id)
        assert(oddballs.canRecruit(group) and group.oddball.stage == "traded"
            and FolkU2Fixture.recruitmentChecks == 1 and FolkU2Fixture.person == id,
            "the real recruitment check lost restored state or leaked a mutation")
    end)
    SC_ADDON_HARNESS_REPORT = "API_FOLK_WORLD_REINSTALL_PASS recruitment=guarded"
    return
end

-- Provide one loaded tile to the real group factory. The world snapshot below
-- is generated by SCPersistence and loaded into independent Kahlua worlds.
local tile = { x = 100, y = 100, z = 0 }
function tile:getX() return self.x end
function tile:getY() return self.y end
function tile:getZ() return self.z end
function tile:getCell() return self end
function tile:getChunk() return self end
function tile:isSolid() return false end
function tile:isSolidTrans() return false end
function tile:TreatAsSolidFloor() return true end
function tile:isFree() return true end
function tile:isSafeToSpawn() return true end
local gridSquare = SC.GameplayUtil.gridSquare
SC.GameplayUtil.gridSquare = function(x, y, z)
    if x == tile.x and y == tile.y and z == tile.z then return tile end
    return gridSquare(x, y, z)
end

local point = { x = tile.x, y = tile.y, z = tile.z }
local group, reason = factions.createOddballGroup({
    kind = "resident", room = "garage", spawn = point,
    house = { id = "fixture-folk-u2-house", anchor = point, interior = { point }, openings = {},
        bounds = { x1 = 100, y1 = 100, x2 = 102, y2 = 102, z = 0 } },
}, oddballs.definition(factionKey))
assert(group, tostring(reason))
checkUnloaded(group)
withMember(group, function(id)
    assert(group.oddball.stage == "unmet" and not oddballs.canRecruit(group)
        and group.oddball.stage == "unmet" and FolkU2Fixture.recruitmentChecks == 1
        and FolkU2Fixture.person == id,
        "the real recruitment check did not receive a fresh initial story snapshot")
    group.oddball.stage = "traded"
    assert(oddballs.canRecruit(group) and group.oddball.stage == "traded"
        and FolkU2Fixture.recruitmentChecks == 2 and FolkU2Fixture.person == id,
        "the traded Folk did not allow recruitment with the exact loaded person")
end)
ModData.add(stateKey, group.id)
saveCheckpoint(group.id)
SC_ADDON_HARNESS_REPORT = "API_FOLK_WORLD_BOOT_PASS templates=4 stage=traded"
