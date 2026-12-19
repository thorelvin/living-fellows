-- SPDX-License-Identifier: MIT
Events.OnInitGlobalModData.Add(function()
    AddonLateRegistration.client = AddonLateRegistration.attempt("fixture.late-client")
end)

-- Client load follows Bootstrap, then this handler follows its world-init
-- callback. Job registration must already be closed on this same event.
if LivingFellows.CampJobs.define then
    Events.OnInitGlobalModData.Add(function()
        local added, reason = LivingFellows.CampJobs.define("test.late", {})
        assert(added == false and reason == "sealed" and not LivingFellows.CampJobs.types["test.late"])
        AddonLateRegistration.jobs = true
        if LivingFellows.DowntimeActivities.add then
            added, reason = LivingFellows.DowntimeActivities.add { id = "test.late" }
            assert(added == false and reason == "activities_sealed")
            assert(LivingFellows.DowntimeActivities.forRequest("test.late") == nil)
            AddonLateRegistration.activities = true
        end
    end)
end