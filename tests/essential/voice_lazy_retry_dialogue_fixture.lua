-- SPDX-License-Identifier: MIT
-- Load normal speakers before Dialogue is available to their registration
-- calls, then restore the real Dialogue module to test their retry paths.
function require() end
SC_TEST_LOCAL_PROBES = {
    ["SCDialogue.lua"] = {{
        "SC.Modules.dialogue = true",
        "SC.Modules.dialogue = true\nSCVoiceLateDialogue = SC.Dialogue\nSC.Dialogue = nil",
    }},
}
