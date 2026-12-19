-- SPDX-License-Identifier: MIT
-- Full stock Lua gameplay load provides the actual owner modules.
local SC, fields = LivingFellows, { "abandonMethod", "cancelMethod", "claimMethod",
    "retireWorkerMethod", "roleLossCheck" }
local jobs = SC.CampJobs
local checked, kinds = 0, 0
local function resolve(kind, field, owner, method)
    assert(jobs.resolveMethod(owner, method),
        kind .. "." .. field .. " has no real owner method " .. tostring(owner) .. "." .. tostring(method))
    checked = checked + 1
end
for kind in pairs(jobs.types) do
    kinds = kinds + 1
    if jobs.canonicalType(kind) == kind then
        local entry = jobs.definition(kind)
        assert(type(SC[entry.owner]) == "table", "real owner missing for " .. kind)
        for _, field in ipairs(fields) do
            if entry[field] then resolve(kind, field, entry.owner, entry[field]) end
        end
        if entry.removeOnAbandon then
            assert(entry.orderFamily, "only a settled parent order may request direct queue removal")
        end
        if entry.retryHook then resolve(kind, "retryHook", entry.retryHookOwner, entry.retryHook) end
        if entry.leaveDutyCheck then resolve(kind, "leaveDutyCheck", entry.owner, entry.leaveDutyCheck.method) end
        for reason, hook in pairs(entry.settleAbandon or {}) do
            resolve(kind, "settleAbandon." .. reason, entry.owner, hook)
        end
        local update = assert(entry.update, "checked update missing for " .. kind)
        resolve(kind, "update", update.owner or entry.owner, update.method)
        if entry.cancel then resolve(kind, "cancel", entry.cancel.owner or entry.owner, entry.cancel.method) end
        if entry.retire then resolve(kind, "retire", entry.retire.owner or entry.owner, entry.retire.method) end
        local restore, validate, zone = entry.restore, entry.validate, entry.zoneRule
        if restore and restore.target then resolve(kind, "restore.target", restore.owner or entry.owner, restore.target) end
        if validate then resolve(kind, "validate.method", validate.owner or entry.owner, validate.method) end
        if zone then
            for _, field in ipairs({ "inUse", "beforeRemove", "afterRemove", "invalidate" }) do
                if zone[field] then resolve(kind, "zoneRule." .. field, entry.owner, zone[field]) end
            end
        end
    end
end
assert(kinds == 29, "invalid definition was dropped from the 29 shipped types")
local defaultRetirement = jobs.retireHook({})
resolve("default", "retire", defaultRetirement.owner, defaultRetirement.method)
assert(checked == 78, "expected all real dispatch, owner and route lookups")
local added, reason = jobs.define("test.too-late", {})
assert(added == false and reason == "sealed" and jobs.types["test.too-late"] == nil,
    "real Bootstrap must close registration before the world is restored")
SC_ADDON_HARNESS_REPORT = "CAMP_JOB_REAL_OWNER_PASS kinds=" .. kinds .. " methods=" .. checked
