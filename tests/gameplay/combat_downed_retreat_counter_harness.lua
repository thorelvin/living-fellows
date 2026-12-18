-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local fixture = SC.TestFixture
local counter = SC_COMBAT_RETREAT_MATRIX.retreatCounter

local function skipped(name, options)
    local observed = counter(fixture, name, options)
    assert(observed.accepted == false and observed.reason == nil and #observed.moves == 0
        and observed.claim == false and observed.lastCounterAt == observed.previousCounterAt,
        "downed counter must withdraw without a native attack, claim or cooldown: " .. name)
end

skipped("downed-armed", { weapon = "crowbar", exit = true, floor = true })
skipped("downed-unarmed", { floor = true })
local savedFacts = SC.ZombieFacts
SC.ZombieFacts = nil
skipped("downed-without-facts", { floor = true })
SC.ZombieFacts = savedFacts

local crawler = counter(fixture, "live-crawler", { floor = true, crawling = true })
assert(crawler.accepted and crawler.reason == "retreat_shove" and #crawler.moves == 1,
    "a crawler must remain eligible for the ordinary close counter")

local upright = counter(fixture, "upright-counter", { weapon = "crowbar", exit = true })
assert(upright.accepted and upright.reason == "retreat_melee" and #upright.moves == 1,
    "the fast standing counter must still work")

SC_TEST_REPORT = "COMBAT_DOWNED_RETREAT_COUNTER_PASS downed=3 crawler=1 upright=1"
