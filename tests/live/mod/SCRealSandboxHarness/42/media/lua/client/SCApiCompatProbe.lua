-- SPDX-License-Identifier: MIT
-- The compatibility stage runs after the regular bench rows. The removed
-- stage checks the saved bench people and sections with no add-on enabled.
local Probe = {}
local KEY = "LF_ApiCompatProbe"
local OWNERS = {
    "lf-example.event-logger",
    "lf-example.voice-pack",
    "example.perimeter",
    "example.lynn-repair",
    "example.repair-search",
    "example.hired-hand",
    "example.zombie-pen",
    "example.field-serum",
    "example.doorway",
    "yourname.companion-starter",
    "lf-test.bench",
    "lf-test.bench-two",
}
local SAVED = {
    "lf-example.event-logger", "example.perimeter", "example.hired-hand", "example.zombie-pen",
    "example.field-serum", "yourname.companion-starter", "lf-test.bench", "lf-test.bench-two",
}

function Probe.checkInstalled(SC, check)
    local rows, shown, verified = {}, {}, true
    for _, row in ipairs(SC.ApiHealth.addons()) do rows[row.id] = row end
    SC.UIAddonList.build({
        addSection = function(_, _, y) return y end,
        addInformationLine = function(_, _, y, _, line) shown[#shown + 1] = line; return y + 1 end,
    }, {}, 0)
    local active = {}
    for _, record in ipairs(SC.ApiHost.ordered()) do active[record.id] = SC.ApiHost.isActive(record) end
    local working = table.concat(shown, "\n")
    for _, id in ipairs(OWNERS) do
        local row = rows[id]
        local found = row and row.api == "1.0" and row.state == "working" and active[id]
            and not SC.ApiHost.refusedAddons[id]
            and working:find(SC.UI.text("UI_SC_Addons_Working", row.name .. " " .. row.version, row.api), 1, true)
        check("api_compat_working " .. id, found ~= nil and found ~= false, row and row.state or "missing")
        if not found then verified = false end
    end
    return verified
end

local function walkOff(player, SC)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    -- Use the nearest out-of-sight point first so a following recruit does
    -- not have to cross an entire loaded neighbourhood after the observer.
    for _, distance in ipairs({ 16, 22, 28 }) do
        for _, direction in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local square = getCell():getGridSquare(x + direction[1] * distance, y + direction[2] * distance, z)
            if square and square:isFree(false) and square:TreatAsSolidFloor()
                and not SC.GameplayUtil.canSee(player, square) then
                player:teleportTo(square:getX() + 0.5, square:getY() + 0.5, square:getZ())
                return true
            end
        end
    end
    return false
end

local function stagePerson(player, lf, recruited)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    local reason
    for _, offset in ipairs({ { 2, 0 }, { -2, 0 }, { 0, 2 }, { 0, -2 }, { 3, 1 }, { -3, -1 } }) do
        local handle
        handle, reason = lf.people.spawn {
            how = "appear", recruited = recruited,
            key = recruited and "compat_recruit" or "compat_stranger",
            at = { x = x + offset[1], y = y + offset[2], z = z },
            identity = { gender = "female" },
        }
        if handle then return handle end
    end
    return nil, reason
end

local function same(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    for key, value in pairs(left) do if not same(value, right[key]) then return false end end
    for key in pairs(right) do if left[key] == nil then return false end end
    return true
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    local age = current - H.phaseStartedAt
    H.apiCompat = H.apiCompat or {}
    local s = H.apiCompat
    local function finish(ok, label, message)
        result(ok and "PASS" or "FAIL", "api_compat_" .. label, tostring(message))
        setPhase("finish", current)
    end

    if H.phase == "api_compat_stage" then
        local B = LFApiTestBench
        for index = 1, 2 do
            if not s[index] then
                local handle, reason = stagePerson(H.player, B.lf, index == 1)
                if not handle then
                    if age > 60000 then finish(false, "arrival", reason) end
                    return
                end
                s[index] = handle
            end
        end
        local recruit, stranger = B.lf.people.find("compat_recruit"), B.lf.people.find("compat_stranger")
        -- find names an accepted arrival at once. Only "spawned" is a person who can be saved.
        local arrived = recruit and stranger and SC.Registry.byId(recruit) and SC.Registry.byId(stranger)
            and B.lf.people.spawnStatus(s[1]) == "spawned" and B.lf.people.spawnStatus(s[2]) == "spawned"
        if not arrived then
            if age > 60000 then finish(false, "arrival", "both people must arrive before saving") end
            return
        end
        local saved = SC.Runtime.save()
        local store = ModData.get("LF_AddonsV1")
        if not saved or not store or not store.addons then return finish(false, "sections", "save unavailable") end
        local proof = { recruit = recruit, stranger = stranger, sections = {} }
        for _, id in ipairs(SAVED) do
            local entry = store.addons[id]
            if not entry then return finish(false, "sections", "missing " .. id) end
            proof.sections[id] = assert(SC.ApiHost.copyData(entry, { entries = 8192, depth = 10, stringBytes = 4096 }))
        end
        ModData.add(KEY, proof)
        return finish(SC.Runtime.save() == true, "stage_saved", "people and add-on sections recorded")
    end

    if age < 3000 then return end
    local proof = ModData.get(KEY)
    if not proof then return finish(false, "removed_seed", "the saved compatibility stage is missing") end
    local active = SC.API.addons()
    if #active > 0 then return finish(false, "removed_active", "a Living Fellows add-on still registered") end
    -- Saved people load in over the first seconds. Both must have been in the
    -- save, or an empty world would pass for a stranger who left.
    local recruit, stranger = SC.Registry.byId(proof.recruit), SC.Registry.byId(proof.stranger)
    s.strangerSaved = s.strangerSaved or stranger ~= nil or SC.Persistence.isPending(proof.stranger)
    if recruit and stranger and not s.walked then s.walked = walkOff(H.player, SC) end
    local settled = recruit and recruit.actor and s.strangerSaved and not stranger
        and not SC.Persistence.isPending(proof.stranger)
    if not settled and age < 180000 then return end
    check("api_compat_removed_recruit", recruit and recruit.recruited == true, tostring(proof.recruit))
    check("api_compat_removed_stranger", s.strangerSaved == true and settled,
        tostring(proof.stranger) .. " saved=" .. tostring(s.strangerSaved) .. " here=" .. tostring(stranger ~= nil)
            .. " walked=" .. tostring(s.walked) .. " after=" .. tostring(age) .. "ms")
    local saved = SC.Runtime.save()
    local store = ModData.get("LF_AddonsV1")
    for _, id in ipairs(SAVED) do
        check("api_compat_removed_section " .. id,
            store and store.addons and store.addons[id] and same(store.addons[id], proof.sections[id]),
            "section restored through removal")
    end
    finish(saved == true, "removed_saved", "game loaded and saved with only Living Fellows")
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCApiCompatProbe = Probe
