-- SPDX-License-Identifier: MIT
-- Subject scenarios use the same native-shaped fixture as the essential checks.
local f = assert(LivingFellows.TestFixture)
local check, item, inventory, actor, zombie = f.check, f.item, f.inventory, f.actor, f.zombie
local bodyPart, bodyDamage, buildKit = f.bodyPart, f.bodyDamage, f.buildKit
local cell, registry, player, containerObject = f.cell, f.registry, f.player, f.containerObject
local makeSquare, squares, movementLog = f.makeSquare, f.squares, f.movementLog
SC_HUMAN_COMBAT_REGRESSIONS(f)
SC_HUMAN_CROWD_MELEE(f)
SC_BODY_EXCHANGE(f)
print("SUBJECT_PASS checks=" .. tostring(f.checks()))
