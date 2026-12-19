-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Navigation, Routes = SC.Navigation, SC.WorkRoutes
local actor = { x = 5, y = 5, z = 1 }
local tread = { x = 5, y = 5, z = 0 }
local landing = { x = 6, y = 5, z = 1 }
local intent = { workCampOnly = true }

local function expectRouteRefusal()
    local accepted, reason = Routes.validateNext(actor, {}, tread, landing, landing, intent, 0)
    assert(accepted == false and reason == "outside_admitted_area",
        "a restricted route outside the camp must fail before movement")
end

assert(Navigation._workSquareAdmitted(landing, intent) == false, "an absent camp provider must deny work admission")
expectRouteRefusal()

SC.BaseLife = { admitsWork = function(square, work)
    assert(square == landing and work == intent)
    return true
end }
SC.provideRole("camp", "BaseLife")
assert(Navigation._workSquareAdmitted(landing, intent), "the first camp provider admits work")

local fallbacks = 0
SC.BaseLife = {
    admitsWork = function() return false end,
    isInside = function()
        fallbacks = fallbacks + 1
        return true
    end,
}
assert(Navigation._workSquareAdmitted(landing, intent) == false, "work admission must see the replaced camp provider")
expectRouteRefusal()
SC.BaseLife.admitsWork = function() error("admission failed") end
assert(Navigation._workSquareAdmitted(landing, intent) == false, "an admission error must fail closed")
expectRouteRefusal()
assert(fallbacks == 0, "a refusing or failing admitsWork must not fall through to isInside")

SC.BaseLife.admitsWork = nil
assert(Navigation._workSquareAdmitted(landing, intent) and fallbacks == 1,
    "a missing admitsWork uses the current isInside method")
SC.BaseLife.isInside = function() return 1 end
assert(Navigation._workSquareAdmitted(landing, intent) == false, "inside must return true to admit work")
expectRouteRefusal()

SC.BaseLife = nil
assert(SC.role("camp") == nil and Navigation._workSquareAdmitted(landing, intent) == false,
    "removing the owner slot restores absent-provider behavior")
expectRouteRefusal()

local calls = {}
local lease = { affordance = "multi_level", workCampOnly = true, fromSquare = tread, ultimateGoal = landing }
local successor = { allowsFloorTransit = function(from, to, request)
    assert(from == tread and to == landing and request == lease)
    calls[#calls + 1] = "transit"
    return true
end }
SC.BaseLife = { isInside = function(subject)
    assert(subject == actor)
    calls[#calls + 1] = "inside"
    SC.BaseLife = successor
    return false
end }
assert(Navigation._campStairLanding(actor, lease), "camp stair transit must read the replacement provider")
assert(table.concat(calls, ",") == "inside,transit", "camp checks must keep the original order")

SC_TEST_REPORT = "CAMP_ROLE_NAVIGATION_PASS"
