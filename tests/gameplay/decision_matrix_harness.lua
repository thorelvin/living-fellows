-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
local utility = SC.GameplayUtil
local kinds = {
    "alert", "base_alert", "base_work", "combat", "conversation",
    "departure_preparation", "downtime", "encounter", "expedition_delivery",
    "expedition_forage", "expedition_force_entry", "expedition_fuel",
    "expedition_trap_line", "faction", "field_work", "fishing",
    "fishing_preparation", "follow", "force_tool_return", "grief_response",
    "infection_crisis", "joy_response", "logistics", "medical",
    "mental_episode", "needs", "purposeful_idle", "retreat", "ritual",
    "scavenge", "social_participant", "tactical", "water_refill", "wood",
    "wood_preparation",
}
local rows = {}

local function encode(value)
    if value == nil then return "-" end
    local valueType = type(value)
    if valueType == "string" then return string.format("%q", value) end
    if valueType == "number" or valueType == "boolean" then return tostring(value) end
    assert(valueType == "table", "unexpected observation type " .. valueType)
    local fields = {}
    for key, entry in pairs(value) do
        fields[#fields + 1] = encode(key) .. "=" .. encode(entry)
    end
    table.sort(fields)
    return "{" .. table.concat(fields, ",") .. "}"
end

local function emit(prefix, ...)
    local fields = {prefix}
    for i = 1, select("#", ...) do
        fields[#fields + 1] = encode(select(i, ...))
    end
    rows[#rows + 1] = table.concat(fields, " | ")
end

local configs = {
    combatReflexIntervalMs = 63, combatDecisionIntervalMs = 127,
    followIntervalMs = 192, logisticsUpdateIntervalMs = 791,
    infectionCrisisIntervalMs = 542, downtimeIntervalMs = 1639,
    encounterIntervalMs = 1027, decisionHysteresis = 8,
}
local productionConfig = utility.config
for _, kind in ipairs(kinds) do
    for _, emergency in ipairs({false, true}) do
        for _, mode in ipairs({"none", "board_vehicle", "wound_care", "hostile", "bandit_human"}) do
            local detail = mode ~= "none" and {mode = mode} or nil
            emit("tier", kind, emergency, mode, probes.safetyTierFor(kind, emergency, detail))
        end
        utility.config = function(key) return configs[key] end
        emit("interval", kind, emergency, "configured", probes.candidateInterval({
            kind = kind, emergency = emergency,
        }))
        utility.config = function() return nil end
        emit("interval", kind, emergency, "default", probes.candidateInterval({
            kind = kind, emergency = emergency,
        }))
    end
end
emit("tier", "unknown", false, "none", probes.safetyTierFor("unknown", false, nil))
emit("interval", "unknown", false, "default", probes.candidateInterval({kind = "unknown"}))

utility.config = function(key) return configs[key] end
for _, talking in ipairs({false, true}) do
    for _, rank in ipairs({2, 3}) do
        for _, emergency in ipairs({false, true}) do
            for _, case in ipairs({
                {key = "within", now = 299, delta = 6, rank = rank},
                {key = "at-score-limit", now = 299, delta = 8, rank = rank},
                {key = "window-expired", now = 300, delta = 6, rank = rank},
                {key = "lower-rank", now = 299, delta = 6, rank = rank - 1},
            }) do
                local candidates = {
                    {kind = rank == 2 and "logistics" or "tactical", key = "best",
                        score = 106, safetyRank = rank, emergency = emergency},
                    {kind = "base_work", key = "current", score = 106 - case.delta,
                        safetyRank = case.rank},
                }
                if talking then
                    candidates[#candidates + 1] = {kind = "conversation", key = "talk",
                        score = 94, safetyRank = 1}
                end
                local result = probes.selectWithHysteresis({
                    currentKey = "current", minimumUntil = 300,
                }, candidates, case.now)
                emit("select", talking, rank, emergency, case.key, result and result.key)
            end
        end
    end
end
emit("select", "empty", probes.selectWithHysteresis({}, {}, 0))
utility.config = productionConfig

assert(SC_TEST_DECISION_DISPATCH)(emit, utility, kinds)
assert(SC_TEST_DECISION_OWNERSHIP)(emit, kinds)
assert(SC_TEST_DECISION_EVALUATE)(emit, kinds)
assert(SC_TEST_DECISION_LEAVE)(emit, kinds)
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "DECISION_MATRIX_PASS kinds=" .. #kinds .. " rows=" .. #rows
