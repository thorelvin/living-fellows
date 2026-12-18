-- SPDX-License-Identifier: MIT
local matrix, f = SC_COMBAT_RETREAT_MATRIX, LivingFellows.TestFixture
local blocked = matrix.runRetreat(f, "blocked-shared-release", {
    escape = true, shared = true, blocked = "shared", otherReservation = "first",
    moves = { corner_escape = true }, answer = "corner_escape",
})
assert(blocked.shared.assignments["retreat-blocked-shared-release"] == nil
    and blocked.shared.reserved["30:23:0"] == nil and blocked.after.route == nil,
    "blocked shared square kept the retreating actor's reservation")
assert(blocked.shared.reserved["29:24:0"] == "retreat-blocked-shared-release-owner"
    and blocked.shared.assignments["retreat-blocked-shared-release-owner"] == "29:24:0",
    "blocked shared square displaced another actor's reservation")

local door = matrix.runRetreat(f, "door-shared-release", {
    escape = true, shared = true, door = true, noRequest = true, otherReservation = "first",
    moves = { corner_escape = true }, answer = "corner_escape",
})
assert(door.shared.assignments["retreat-door-shared-release"] == nil
    and door.shared.reserved["30:23:0"] == nil and door.after.route == nil,
    "door-vetoed shared square kept the retreating actor's reservation")
assert(door.shared.reserved["29:24:0"] == "retreat-door-shared-release-owner"
    and door.shared.assignments["retreat-door-shared-release-owner"] == "29:24:0",
    "door-side veto displaced another actor's reservation")

local refused = matrix.runRetreat(f, "native-shared-refusal", {
    escape = true, shared = true, moves = { corner_escape = true }, answer = "corner_escape",
})
assert(refused.shared.reserved["30:23:0"] == "retreat-native-shared-refusal"
    and refused.shared.assignments["retreat-native-shared-refusal"] == "30:23:0"
    and refused.after.route == nil,
    "temporary native refusal lost a still-eligible shared reservation")
SC_TEST_REPORT = "COMBAT_RETREAT_SHARED_VETO_PASS cases=3"
