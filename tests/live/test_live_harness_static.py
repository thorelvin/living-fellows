# SPDX-License-Identifier: MIT

from pathlib import Path
import json
import re


ROOT = Path(__file__).resolve().parents[2]
LUA = ROOT / "tests/live/mod/SCRealSandboxHarness/42/media/lua/client/SCRealSandboxHarness.lua"
RUNNER = ROOT / "scripts/Invoke-LiveSandboxTests.ps1"
DRIVING = ROOT / "tests/live/mod/SCRealSandboxHarness/42/media/lua/client/SCDrivingProbe.lua"
ROOT_INFO = ROOT / "tests/live/mod/SCRealSandboxHarness/mod.info"
VERSION_INFO = ROOT / "tests/live/mod/SCRealSandboxHarness/42/mod.info"

lua = LUA.read_text(encoding="utf-8")
runner = RUNNER.read_text(encoding="utf-8")
driving = DRIVING.read_text(encoding="utf-8")
root_info = ROOT_INFO.read_text(encoding="utf-8")
version_info = VERSION_INFO.read_text(encoding="utf-8")
runtime = json.loads((ROOT / "tests/core/pz-runtime.json").read_text(encoding="utf-8"))
verified_builds = [build["gameVersion"] for build in runtime["builds"] if build["verified"]]

checks = 0


def require(condition: bool, message: str) -> None:
    global checks
    checks += 1
    if not condition:
        raise AssertionError(message)


require(re.search(r"tonumber\s*\(\s*select\s*\(", lua) is None,
        "harness must isolate a selected Java number before passing it to Kahlua tonumber")
require("('bandits_enabled=' + ($BanditsAdapterProbe.IsPresent -or $BanditsEnabled.IsPresent).ToString().ToLowerInvariant())" in runner,
        "non-combat Bandits scenarios must receive the same enabled flag as their run manifest")

for info in (root_info, version_info):
    require("id=SCRealSandboxHarness" in info, "harness mod id must be isolated")
    require("require=LivingFellows" in info, "harness must load after the production mod")
    require(f"versionMin={verified_builds[0]}" in info and f"versionMax={verified_builds[-1]}" in info,
            "harness must use the same supported game version bounds")

require("-cachedir=" in runner, "runner must redirect the complete user cache")
require("$gameBuild.modFileStorage" in runner and "worldVersion = $gameBuild.worldVersion" in runner,
        "runner must choose file I/O and record world format from the verified runtime catalog")
debug_launch = re.search(
    r"^if \(([^{}]+)\) \{\s*\$argumentLine \+= ' -debug'\s*\}",
    runner, re.MULTILINE)
require(debug_launch is not None and "$HomeTripProbe" in debug_launch.group(1),
        "home observer fixture must use the genuine scoped debug launch for native invisibility capability")
require(len(re.findall(r"\$argumentLine \+= ' -debug'", runner)) == 1,
        "debug launch must remain in the existing probe condition rather than become a global setting")
require("build\\live-sandbox-runs" in runner, "runs must stay under the project build tree")
require("Copy-Item -LiteralPath $SeedSave -Destination $TargetSave -Recurse" in runner,
        "runner must clone, never open, the source save")
require("sourceSaveIsReadOnlyInput = $true" in runner, "run manifest must state source-save ownership")
require("[switch]$LivingFellowsOnly" in runner
        and "livingFellowsOnly = $LivingFellowsOnly.IsPresent" in runner,
        "runner must expose and record a Living-Fellows-only release-isolation mode")
require("-not $LivingFellowsOnly" in runner
        and '"VERSION = 1,`r`n`r`nmods' in runner,
        "isolation mode must omit local mod junctions and rebuild a minimal mod list")
require("autoCleanup = $false" in runner, "audit runs must not recursively clean junction-bearing trees")
require("Test-ProjectZomboidRunning" in runner, "runner must refuse a second game process")
require("installedBridgeHash" in runner and "sourceBridgeHash" in runner
        and "Get-FileHash" in runner,
        "runner must prove the installed bridge matches the source candidate")
require("Stop-OwnedSandboxProcess" in runner
        and "Stop-Process -Id $OwnedProcess.Id -Force" in runner
        and "runner_failure" in runner and "post_summary_deadline" in runner,
        "runner must terminate only its owned client on timeout, failure, or failed self-exit")
require("livingfellows/bridge/SCLauncher" in runner, "runner must require the native launcher")
require("SCRealSandboxHarness" in runner and "Add-ModEntry" in runner,
        "runner must add the harness to default and cloned-save mod lists")
require("@('LivingFellows', 'SurvivorCompanion', 'SCRealSandboxHarness')" in runner
        and "Remove-ModEntry $modText 'SurvivorCompanion'" in runner,
        "runner must neither link nor enable a pre-0.27.102 SurvivorCompanion copy beside its own")
require("New-PrivatePlaytestPayload.ps1" in runner,
        "live faction tests must stage the debug-only manual-spawn payload")
require("reset-mods-42_00.txt" in runner and "Copy-Item -LiteralPath $resetMarker" in runner,
        "new cachedirs must preserve Build 42's mod-reset marker before boot")
require("('run_id=' + $runId)" in runner and "('world=' + $runId)" in runner,
        "dynamic config values must remain one key=value line in Windows PowerShell")
require("Start-Process" in runner
        and ("-PassThru" in runner or "PassThru = $true" in runner),
        "runner must retain ownership of the launched client process")
require("LIVE_SANDBOX_PASS" in runner and "LIVE_SANDBOX_FAIL" in runner,
        "runner must expose machine-readable terminal markers")
require("Invoke-LoadingScreenClick" in runner,
        "runner must handle Build 42's mouse-only click-to-start gate")
require("mouse_event" in runner and "GetCursorPos" in runner and
        "SetCursorPos(original.X, original.Y)" in runner,
        "the GLFW loading click must restore the user's desktop cursor")
require("game loading took" in runner,
        "runner must wait for the real world load before clicking")
require("-not (Test-Path -LiteralPath $eventsPath" in runner,
        "loading clicks must stop when the live assertions begin")
require("[switch]$ExternalUiControl" in runner
        and "if ($ExternalUiControl) { return $false }" in runner
        and "if (-not $ExternalUiControl -and -not $autoGateAgent -and $loadingReadyObserved" in runner
        and "if (-not $ExternalUiControl -and" in runner,
        "external UI mode must leave the isolated runner active without native clicks, keys, or capture")
require("$autoGateAgent = -not $SteamLaunch -and -not $ExternalUiControl" in runner
        and "jre64\\bin\\javaw.exe" in runner
        and "-javaagent:" in runner
        and "loading-gate-agent.jar" in runner
        and "agent_failed:" in runner
        and "livingfellows.harness.SCLoadingGateAgent" in runner,
        "direct isolated runs must attach the test-only unattended loading gate")
require("[switch]$DrivingWithAi" in runner and "[switch]$DrivingBlocked" in runner
        and "[switch]$DrivingSaveStage" in runner and "[switch]$DrivingSaveResume" in runner,
        "all four WP5 driving modes need explicit runner flags")
require("[switch]$DrivingGateNegativeControl" in runner
        and "-DrivingGateNegativeControl requires -DrivingProbe -DrivingRoute -DrivingWithAi" in runner
        and "drivingGateNegativeControl = $DrivingGateNegativeControl.IsPresent" in runner
        and "Join-Path $SandboxMods" in runner
        and "'LivingFellows\\42\\media\\lua\\client\\SCDecision.lua'" in runner
        and "and false and SC.Driving.isDriving(actor) then" in runner
        and "$matchCount -ne 1" in runner,
        "driving gate negative control must mutate exactly one disposable cached Decision module")
require("$drivingExclusiveModes.Count -gt 1" in runner
        and "-DrivingSaveResume requires -SeedSave" in runner,
        "driving modes must be exclusive and resume must use a retained clone")
require("driving_expected_actor_id=" in runner and "SC-driving-stage-proof.txt" in runner
        and "$postSummaryForcedStop" in runner,
        "stage proof must be bound to a naturally saved, exited clone")
actor_id_guard = re.search(r"\$drivingExpected\.actor_id -notmatch '([^']+)'", runner)
require(actor_id_guard is not None
        and re.fullmatch(actor_id_guard.group(1), "sc-1.791718786365E9-1-249566") is not None,
        "resume proof must accept real scientific-notation companion IDs")
require(actor_id_guard is not None
        and all(re.fullmatch(actor_id_guard.group(1), unsafe) is None
                for unsafe in ("../other-save", "sc-1\\other", "sc-1/other", "sc-1$env:HOME")),
        "resume proof must reject path and shell metacharacters in actor IDs")
require("LIVE_SANDBOX_SKIP" in runner
        and 'SKIP|drive_blocked_no_loaded_alternate|' in runner,
        "no loaded blocked-road alternate must never be reported as PASS")
require('H.config.driving_with_ai ~= "true"' in driving
        and 'SC.Scheduler.unregister("decision")' in driving
        and 'drive_ai_stays_seated_at_outbound_stop' in driving
        and 'drive_ai_stays_seated_during_turn' in driving
        and 'drive_ai_stays_seated_after_arrival' in driving,
        "normal-AI route must keep Decision scheduled and verify each stop")
require('SC.ExpeditionRoute.planAvoidingAll' in driving
        and 'loadedAlternate' in driving
        and 'SC.Driving.begin(test.actor, test.goal)' in driving
        and 'drive_job_owner_acquired' in driving
        and 'SC.Driving.drive(actor, test.goal' in driving
        and 'drive_blocked_replanned_arrival' in driving,
        "blocked probe must own the seat during preflight, then run the production job")
require('drive_save_stage_persisted_seat_zero' in driving
        and 'drive_observer_near_stage_car' in driving
        and 'observerGap <= 12' in driving
        and 'ArrayList.new(vehicles)' in driving
        and 'return nil, count, "set_copy_failed"' in driving
        and 'local function liveKeyCount(actor, keyId)' in driving
        and 'liveCount == 0' in driving
        and 'actorKeyCount == 1' in driving
        and 'local savedKey = snapshotHasKey(entry and entry.inventory, keyId)' in driving
        and 'ignitionKeyId == keyId' in driving
        and 'keyLocation ~= "missing"' in driving
        and 'ignitionKey or recoveredKey' in driving
        and 'actorHasKey and actorKeyCount == 1' in driving
        and 'and ignitionItem == nil' in driving
        and 'or H.phase == "drive_save_resume_key_wait"' in driving
        and 'key_location=' in driving
        and 'driving_expected_key_location=' in runner
        and 'drive_save_resume_on_foot_at_driver_door' in driving
        and 'drive_save_resume_no_automatic_drive' in driving,
        "save stages must verify the persisted seat/key and native reload outcome")
require("[string]$FactionMapScreenshot" in runner
        and "[switch]$FactionMapOnly" in runner
        and "Invoke-WindowKey $process 0x4D" in runner
        and "Save-ClientScreenshot" in runner,
        "runner must open the real player map with M and capture its client area")
require("faction-map-ready.txt" in runner and "faction-map-visible.txt" in runner
        and "faction-map-captured.txt" in runner,
        "runner must handshake with the in-game faction-map assertion")
require("[string]$BaseLayoutScreenshot" in runner
        and "[switch]$BaseLayoutOnly" in runner
        and "Invoke-WindowKey $process 0x2D" in runner,
        "runner must toggle the base layout overlay with the real Insert key and capture it")
require("base-layout-ready.txt" in runner and "base-layout-visible.txt" in runner
        and "base-layout-captured.txt" in runner
        and "('base_layout_only=' +" in runner,
        "runner must handshake with the in-game base-layout assertion")
for token in ("base-layout-ready.txt", "base-layout-visible.txt", "base-layout-captured.txt",
              "base_layout_overlay", 'Harness.config.base_layout_only == "true"'):
    require(token in lua, f"live base-layout capture contract missing: {token}")

for token in (
    "Events.OnMainMenuEnter",
    "MainScreen.continueLatestSave",
    "SC_REAL_SANDBOX|AUTOLOAD_CONFIRM",
    "Events.OnGameStart",
    "Events.OnRenderTick",
    "getFileWriter",
    "SC_REAL_SANDBOX_SUMMARY_V1",
    "getCore():quitToDesktop()",
):
    require(token in lua, f"live harness lifecycle contract missing: {token}")

for test_name in (
    "single_player_client",
    "native_bridge_ready",
    "local_player_slot_zero",
    "gameplay_clock_running",
    "deferred_native_spawn",
    "native_actor_validation",
    "registry_ownership",
    "production_scheduler_active",
    "real_route_evaluation",
    "alternative_follow_routes",
    "real_follow_progress",
    "real_room_entry_sweep",
    "native_rear_awareness",
    "formation_facing_restore",
    "local_player_unchanged",
    "native_zombie_targets_companion",
    "direct_native_melee_attack",
    "debug_faction_tools_enabled",
    "manual_faction_household_spawn",
    "persistent_faction_registration",
    "faction_member_command_isolation",
    "faction_fortification_plan",
    "persistent_faction_life_profile",
    "persistent_social_contract_profile",
    "real_representative_conversation",
    "social_contract_single_active_and_reward_scope",
    "all_social_contract_kinds",
    "all_social_contract_complications",
    "social_contract_broken_promise",
    "social_contract_guest_access",
    "faction_debug_personality_controls",
    "faction_debug_routine_control",
    "faction_debug_resource_audit",
    "faction_debug_crisis_controls",
    "real_world_map_rumour",
    "faction_representative_policy",
    "native_faction_barricade_work",
    "territorial_warning_state",
    "faction_save_document",
    "native_human_targeting",
    "faction_world_map_overlay",
):
    require(f'"{test_name}"' in lua, f"live assertion missing: {test_name}")

require("internal_timeout_ms" in lua and "harness_timeout" in lua,
        "in-game harness needs its own fail-safe timeout")
require('Harness.phase == "faction_map_capture"' in lua
        and "ISWorldMap_instance:isVisible()" in lua
        and "lastFactionDrawCount" in lua
        and 'Harness.config.faction_map_only == "true"' in lua
        and 'factionId == "faction_cap_reached"' in lua,
        "live map capture must prove the real world-map hook drew a faction house")
require("MainScreen.instance.checkSavefileModal" in lua and "modal:onClick(modal.yes)" in lua
        and "autoloadConfirmations" in lua and "modal ~= Harness.autoloadModal" in lua
        and "autoloadPromptSignatures" in lua and '"autoload_prompt_loop"' in lua,
        "isolated cloned saves must auto-confirm sequential load/conversion prompts")
require("pcall(tick)" in lua and "unhandled_harness_error" in lua,
        "event errors must become durable failed results")
for probe in set(re.findall(r'externalProbe\("(\w+)"', lua)):
    body = (LUA.parent / (probe + ".lua")).read_text(encoding="utf-8")
    require(re.search(r"\.step\(|\bstep\s*=", body), probe + " must define the step function externalProbe calls")
quest_probe = (LUA.parent / "SCQuestLogProbe.lua").read_text(encoding="utf-8")
require('SCRealSandboxHarnessProbes.SCQuestLogProbe = Probe' in quest_probe
        and 'externalProbe("SCQuestLogProbe"' in lua and 'Harness.config.quest_log_mode' in lua
        and '[string]$QuestLogProbe' in runner and "'quest_log_mode=' + $QuestLogProbe" in runner,
        "QuestLogProbe must be selectable, routed and registered")
require("pcall(MainScreen.continueLatestSave" in lua and "pcall(Harness.startNewWorld" in lua,
        "main-menu autoload failures must become durable failed results")
require("Actor.beginSpawn" in lua and "Actor.pollSpawn" in lua,
        "spawn test must exercise the deferred production API")
require("Harness.factionProgressAt" in lua
        and "stalledFor > 35000" in lua and "elapsed > 60000" in lua
        and '"queued=" .. tostring(member.spawnQueued == true)' in lua
        and 'if task.name == "factions"' in lua,
        "faction registration must tolerate healthy deferred spawning and diagnose a real stall")
require('SC.Config._setForTests("zombieGrabGraceMs", 60000)' in lua
        and 'SC.Config._setForTests("zombieScratchDamage", 1)' in lua
        and 'SC.Config._setForTests("zombieGrabChance", 0)' in lua
        and 'SC.Config._setForTests("zombieGrabChance", 10)' in lua,
        "incoming-attack probe must not randomly kill the actor needed by later phases")
require('"setAttackOutcome", "success"' in lua
        and "current - Harness.zObserveStart > 8000" in lua,
        "incoming-attack probe must bound Build 42 zombie idle-state flakiness")
require('group.lifecycle == "alert"' in lua
        and "group.lastThreatAt = nil" in lua,
        "fortification probe must clear only its own expired synthetic threat cooldown")
require('"live_hostility_probe"' in lua
        and "current - Harness.phaseStartedAt < 12000" in lua,
        "hostility probe must release prior work and allow a bounded scheduler decision window")
require("assessment.needsBandage == true" in lua
        and 'SC.Medical.cancel, wounded, "live_medical_probe", true' in lua,
        "medical probe must select an untreated wound and clear only stale prior care state")
require("medicalStart or current) >= 15000" in lua,
        "medical probe must allow both emergency-rip and bandage animations to finish")
require("beginHarnessControl" in lua
        and "supervisorToken = Harness.roomSupervisorToken" in lua
        and "supervisorToken = Harness.combatSupervisorToken" in lua
        and "record.runtime.inactive = true" not in lua,
        "deterministic probes must use action ownership without deactivating the actor")
require('inventory:AddItem("Base.Katana")' in lua
        and 'action = "attack_melee"' in lua and '"isAttackStarted"' in lua
        and '"isPerformingAttackAnimation"' in lua
        and '"getSecondaryHandItem"' in lua and '"getUseHandWeapon"' in lua
        and 'Harness.phase == "combat_animation"' in lua,
        "live harness must prove that a two-handed native sword attack animates and completes")
for diagnostic in (
    '"getCompanionActionGroupName"', '"getCompanionActionStateName"',
    '"isInitiateAttack"',
    '"getVariableString", "Weapon"', '"getVariableBoolean", "rangedWeapon"',
    '"getVariableBoolean", "bDoShove"', '"isAnimationUpdatingThisFrame"',
    '"getCurrentState"', '"isDoShove"', '"isAimAtFloor"',
    '"isCollidedWithVehicle"', '"isCollidedWithDoor"', '"getCollidedObject"',
    '"target_health="', '"target_dead="',
):
    require(diagnostic in lua,
            f"native combat failure diagnostics missing: {diagnostic}")
require('utility.call(actor, "getActionContext")' not in lua,
        "live diagnostics must not index Build 42's unexposed ActionContext from Kahlua")
require('SC.GameplayUtil.call(Harness.actor, "checkActionGroup")' in lua
        and '"group_control="' in lua,
        "native combat probe must isolate stale player action-group state")
require("SC.Navigation.evaluateRoutes" in lua,
        "route test must exercise real loaded grid squares")
require("checking_room_entry_left" in lua and "checking_room_entry_right" in lua,
        "room test must observe both production sweep phases")
door_probe = lua.split("function Harness.doorCrossingCandidate", 1)[1].split(
    "local function playerStillIsolated", 1)[0]
require('"real_door_crossing_round_trip"' in door_probe
        and 'SC.Navigation.request' in door_probe
        and 'probe.crossed' in door_probe and 'probe.stage == "back"' in door_probe
        and 'crossingLateral' in door_probe and 'math.abs(progress - previous) < 1' in door_probe,
        "live doorway test must prove a bounded physical round trip across the door plane")
require(':setX(' not in door_probe and ':setY(' not in door_probe
        and 'teleport' not in door_probe.lower(),
        "live door crossing must not manufacture passage by repositioning the actor")
require('"single_swing_collision_ownership"' in lua
        and 'serial - previous == 1' in lua
        and 'reason == "native_melee_recovery"' in lua,
        "live combat must verify one impact per swing and the native recovery gate")
require(re.search(r'result\(\s*[\"\x27]INFO[\"\x27]', lua) is None,
        "diagnostic messages must not enter the PASS/FAIL/SKIP assertion counter")
require('"native_grounded_attack_stance_and_clip"' in lua
        and 'Harness.finishFloorSelected == true and Harness.finishStompClip == true' in lua,
        "grounded damage must also prove the real native stomp stance and clip")
require('Harness.isStompClip(names)' in lua
        and 'clip == "bob_attackfloorstamp"' in lua
        and 'clip == "bob_attackfloorstomp"' in lua,
        "stomp clip validation must recognize native FloorStamp without accepting unrelated transitions")
require('"local_observer_initially_alive"' in lua
        and 'Harness.restoreObserverBoundary("before_faction")' in lua
        and 'U.call(body, "RestoreToFullHealth")' in lua
        and 'U.call(body, "getOverallBodyHealth")' in lua
        and '"faction_observer_visible"' in lua,
        "ordinary SP fixture must restore only a living observer and verify faction visibility")
require('setGodMod' not in lua and 'setInvulnerable' not in lua,
        "live harness must not assume debug-only cheats protect an ordinary SP observer")
require('Harness.meleeFixtureDistance(weapon, Harness.actor)' in lua
        and 'findClearManualDirection(Harness.actor, distance)' in lua
        and 'minimum + 0.3, maximum - 0.2' in lua,
        "melee damage fixture requires a precise clear interior native weapon range")
require('MELEE_RETRY_REJECT' in lua and 'MELEE_IMPACT' in lua
        and 'OnWeaponHitCharacter.Add(Harness.onMeleeWeaponHit)' in lua,
        "native hit and every rejected retry must remain observable without forced damage")
require('Harness.findCombatArena(Harness.player)' in lua and 'arena.observerDistance >= 10' in lua
        and '{ 16, 20, 24, 12 }' in lua and 'actor:setMovingSquare(actor:getCurrentSquare())' in lua
        and 'actor:setSquare(actor:getCurrentSquare())' in lua
        and 'Harness.restoreCombatArena()' in lua,
        "ordinary SP hostile fixtures require physical isolation and preserved world membership")
require('OnPlayerGetDamage.Add(Harness.onObserverDamage)' in lua
        and 'OnPlayerDeath.Add(Harness.onObserverDeath)' in lua
        and 'stillDead == false and cleanBody' in lua,
        "observer sanitation must verify infection and wounds and retain actual death diagnostics")
require('Harness.actor:setGodMod' not in lua and 'Harness.actor:setInvulnerable' not in lua,
        "observer protection must never disable companion damage")
require(re.search(r"expanded\s*<=\s*380", lua) is not None,
        "route test must enforce the bounded search budget")

release_files = [
    ROOT / "LivingFellows/mod.info",
    ROOT / "LivingFellows/42/mod.info",
    ROOT / "scripts/Build-Workshop.ps1",
]
for path in release_files:
    require("SCRealSandboxHarness" not in path.read_text(encoding="utf-8"),
            f"private harness leaked into release surface: {path.name}")

compat_probe = (LUA.parent / "SCApiCompatProbe.lua").read_text(encoding="utf-8")
require("[string[]]$WithAddons" in runner
        and "$addonDir.StartsWith($projectPrefix" in runner
        and "Join-Path $addonDir '42/mod.info'" in runner
        and "Copy-Item -LiteralPath $addonMods[$addonId]" in runner
        and "$modText = Add-ModEntry $modText $addonId" in runner,
        "the runner must validate, copy and enable project add-on folders")
require("[switch]$ApiCompatProbe" in runner and "[switch]$ApiCompatRemoved" in runner
        and "if ($ApiCompatRemoved) { $LivingFellowsOnly = [switch]$true }" in runner
        and "api_compat_probe=" in runner and "api_compat_removed=" in runner
        and "SCRealSandboxHarnessProbes.SCApiCompatProbe = Probe" in compat_probe
        and 'externalProbe("SCApiCompatProbe"' in lua and 'setPhase("api_compat_removed"' in lua,
        "API compatibility must exercise installed and removed stages")
require("SC.UIAddonList.build" in compat_probe and "SC.ApiHost.isActive" in compat_probe
        and "SC.ApiHost.refusedAddons" in compat_probe
        and 'ModData.get("LF_AddonsV1")' in compat_probe
        and "Living Fellows errors after add-on removal" in runner,
        "API compatibility must cover Support, activation, saved sections and removal errors")


print(f"LIVE_HARNESS_STATIC_PASS assertions={checks}")
