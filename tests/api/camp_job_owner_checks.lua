-- SPDX-License-Identifier: MIT
-- Full stock Lua gameplay load provides the actual owner modules.
local SC, fields = LivingFellows, { "abandonMethod", "cancelMethod", "claimMethod",
    "retireWorkerMethod", "roleLossCheck" }
local jobs = SC.CampJobs
local routes = {
    workOrder = { "Commands", "cancelBaseJob" }, farm = { "FarmWork", "cancelJob" },
    chef = { "ChefWork", "cancelJob" }, preserve = { "Preserve", "cancelJob" },
    leasedBuild = { "BaseWork", "cancelJob" }, stockTransfer = { "BaseWork", "cancelJob" },
    baseWork = { "BaseWork", "cancelJob" }, gatherOrder = { "BaseLife", "cancelGatherOrder" },
    productionOrder = { "BaseLife", "cancelProductionOrder" },
}
local retires = { command = routes.workOrder, cancel = { "BaseLife", "cancelJob" } }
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
            if field == "abandonMethod" and entry[field] == "remove" then
                assert(entry.orderFamily, "only a settled parent order may request direct queue removal")
            elseif entry[field] then
                resolve(kind, field, entry.owner, entry[field])
            end
        end
        if entry.retryHook then resolve(kind, "retryHook", entry.retryHookOwner, entry.retryHook) end
        if entry.leaveDutyCheck then resolve(kind, "leaveDutyCheck", entry.owner, entry.leaveDutyCheck.method) end
        for reason, hook in pairs(entry.settleAbandon or {}) do
            resolve(kind, "settleAbandon." .. reason, entry.owner, hook)
        end
        local update = jobs.UPDATE_KINDS[entry.update]
        if entry.update then assert(update, "checked update missing for " .. kind) end
        if update and update.handler == "owner" then resolve(kind, "update", entry.owner, "update") end
        if entry.cancelRoute then
            local route = assert(routes[entry.cancelRoute], "unchecked cancel route for " .. kind)
            resolve(kind, "cancelRoute", route[1], route[2])
        end
        if entry.retireRoute then
            local route = assert(retires[entry.retireRoute], "unchecked retire route for " .. kind)
            resolve(kind, "retireRoute", route[1], route[2])
        end
    end
end
assert(kinds == 29, "invalid definition was dropped from the 29 shipped types")
assert(checked == 61, "expected all real dispatch, owner and route lookups")
local added, reason = jobs.define("test.too-late", {})
assert(added == false and reason == "sealed" and jobs.types["test.too-late"] == nil,
    "real Bootstrap must close registration before the world is restored")
SC_ADDON_HARNESS_REPORT = "CAMP_JOB_REAL_OWNER_PASS kinds=" .. kinds .. " methods=" .. checked
