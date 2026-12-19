-- SPDX-License-Identifier: MIT
local registration = AddonLateRegistration
if SC_ADDON_HARNESS_HAS_API then
    assert(registration.shared == "api_sealed" and registration.client == "api_sealed",
        "the real seal refused both shared and client late registrations")
    if LivingFellows.CampJobs.define then
        assert(registration.jobs == true, "world init must seal the job catalog before later listeners")
    end
    if LivingFellows.DowntimeActivities.add then
        assert(registration.activities == true, "world init must seal the downtime catalog before later listeners")
    end
    SC_ADDON_HARNESS_REPORT = "ADDON_LATE_REGISTRATION_PASS phases=shared,client"
else
    assert(registration.shared == "pending_api" and registration.client == "pending_api",
        "A0 records both world-init callbacks as pending A1")
    SC_ADDON_HARNESS_REPORT = "ADDON_LATE_REGISTRATION_PENDING_A1 phases=shared,client"
end
