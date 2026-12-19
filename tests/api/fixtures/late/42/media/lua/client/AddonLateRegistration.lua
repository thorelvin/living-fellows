-- SPDX-License-Identifier: MIT
Events.OnInitGlobalModData.Add(function()
    AddonLateRegistration.client = AddonLateRegistration.attempt("fixture.late-client")
end)
