-- SPDX-License-Identifier: MIT
-- A save with Living Fellows asks first when the Java part isn't running.
local Warning = LivingFellows.LoadWarning
local checks = 0
local function check(value, message) checks = checks + 1 assert(value, "load warning check " .. checks .. ": " .. message) end
local function open(...) W.modal, W.opened = nil, 0 MainScreen.continueLatestSaveAux(...) return W.modal end
check(Warning.install() and not Warning.install(), "installed once")
local modal = open()
check(modal and W.opened == 0 and modal.text:find("Help for bridge_missing", 1, true) and modal.text:find("stay saved", 1, true),
    "the save stays shut until the player has read why")
modal.click(nil, { internal = "NO" })
check(W.opened == 0 and W.closed == 1, "No goes back to the menu")
modal = open(true, false)
modal.click(nil, { internal = "YES" })
check(W.opened == 1 and W.from == true and W.version == false, "Yes opens it the way the game asked")
check(open() == nil and W.opened == 1, "the same save isn't asked about twice")
W.world = "two" check(open() ~= nil, "another save is")
W.ready = true check(open() == nil and W.opened == 1, "nothing when all is well") W.ready = false
W.code = "bridge_not_ready" check(open() == nil and W.opened == 1, "a healthy install isn't ready in the menu yet")
W.notReady = "requires Project Zomboid 42.23.0; detected 42.24.0" modal = open()
check(modal and modal.text:find("detected 42.24.0", 1, true), "a newer game than this release knows is told")
W.code = "protocol_mismatch" check(open() ~= nil, "a Java part of another release is told") W.code = "bridge_missing"
W.uses = false check(open() == nil and W.opened == 1, "nothing for a save without Living Fellows") W.uses = true
W.old = true check(open() ~= nil, "an old save follows the ordinary mod list") W.old = false
W.resets = true check(open() == nil and W.opened == 1, "the game loads the save's own mods first")
check(open(true) ~= nil, "and then it asks") W.resets = false
W.broken = true check(open() == nil and W.opened == 1, "a fault here never keeps a save shut")
print("LOAD_WARNING_PASS checks=" .. checks)
