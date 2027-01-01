-- SPDX-License-Identifier: MIT

if (LivingFellows == nil or LivingFellows.Identity == nil)
    and type(require) == "function" then
    require "SCNamespace"
end
LivingFellows = LivingFellows or {}

local SC = LivingFellows
SC.Config = SC.Config or {}

local function readonly(source, label)
    local proxy = {}
    setmetatable(proxy, {
        __index = source,
        __newindex = function()
            error("attempt to modify immutable configuration " .. label, 2)
        end,
        __metatable = "immutable",
    })
    return proxy
end

-- The only canonical value table. Section/key calls are translated through
-- aliases below, so a setting is never copied into several defaults tables.
local valueData = {
    frameBudgetMs = 3,
    performanceSampleWindow = 120,
    performancePerceptionUnitsPerFrame = 72,
    performanceNavigationNodesPerFrame = 64,
    performanceScavengeSquaresPerFrame = 28,
    performanceScavengeContainersPerFrame = 2,
    -- Shared by all companions, rather than multiplied by camp storage count.
    performanceCampSupplyItemsPerFrame = 128,
    performanceCampSupplyContainersPerFrame = 4,
    performanceFactionSamplesPerFrame = 12,
    performanceUrgentUnitFloor = 96,
    -- Broad perception scans share square contents between nearby companions.
    -- 75 ms expired before staggered actors normally reached the same square;
    -- 250 ms remains shorter than an ordinary perception beat, while the
    -- separate 100 ms close-range reflex scan preserves combat responsiveness.
    performanceCacheTtlMs = 250,
    performanceCacheNamespaceLimit = 512,
    performanceCacheTotalLimit = 1024,
    performanceCacheSweepPerFrame = 24,
    -- Disabled in production: the single branch in U.call remains cheap, while
    -- opt-in playtests can attribute every Lua -> Java boundary to a scope.
    performanceNativeCallTracing = false,
    performanceLoadEvaluationFrames = 60,
    performanceLoadChangeCooldownFrames = 120,
    performanceLoadRaiseRatio = 0.22,
    performanceLoadLowerRatio = 0.05,
    circuitBreakerErrors = 3,
    circuitBreakerResetMs = 30000,
    diagnosticCooldownMs = 10000,
    disabledNoticeCooldownMs = 30000,
    maxIntentLength = 48,

    -- Peek moves the camera only inside the player-streamed area. The Java
    -- boundary independently enforces the same sixteen-tile hard ceiling.
    viewPeekMaximumDistance = 16,
    viewPeekEaseMs = 180,
    steeringUpdateIntervalMs = 80,
    steeringArrivalDistance = 0.25,
    steeringTargetTtlMs = 250,

    -- Public reliability telemetry is deliberately bounded. The action
    -- supervisor keeps control state in memory only; saves reconstruct work
    -- from authoritative game state instead of serializing a partial commit.
    actionHistoryLimit = 20,
    actionRetryBaseMs = 1500,
    actionRetrySecondMs = 5000,
    actionRetryThirdMs = 15000,
    actionRetryMaximumMs = 60000,
    actionRetryMaxAttempts = 4,
    actionRollbackRetryMs = 250,
    actionRollbackMaxAttempts = 4,
    -- Grace window after the last rollback attempt is exhausted before the
    -- supervisor force-releases a quarantined owner.  Kept well above the
    -- retry cadence so a slow-but-recovering verifier still wins the race,
    -- and short enough that a permanently failing verifier cannot strand the
    -- companion for a whole session.
    actionRollbackQuarantineMs = 5000,
    actionSelectedTimeoutMs = 2500,
    actionReservedTimeoutMs = 5000,
    actionApproachTimeoutMs = 15000,
    actionSettleTimeoutMs = 2500,
    actionAnimationTimeoutMs = 12000,
    actionCommitTimeoutMs = 1000,
    actionVerifyTimeoutMs = 1000,
    actionWaitingTimeoutMs = 15000,
    actionRecoveryTimeoutMs = 15000,
    -- Urgent requests expire while waiting to claim their owner.
    actionUrgentQueueMs = 5000,
    actionPoseMaximumDisplacement = 0.25,
    steeringCancelRetryMs = 100,
    -- A completed native work action normally gets claimed by BaseWork on its
    -- next decision beat. Under extreme scheduler pressure, release stale pose
    -- ownership after this grace so it can never freeze locomotion indefinitely.
    workResultClaimMs = 5000,
    runtimeHealthGraceMs = 1500,
    -- Recoverable-retirement lifecycle limits (R2-02): how many create -> native
    -- health-failure -> retire cycles a single companion may go through before its
    -- recovery is quarantined (stops the auto-respawn loop), and how long it must
    -- stay healthy after a spawn before that failure history is cleared.
    recoveryMaxRetirements = 5,
    recoverySustainedHealthMs = 30000,

    movementIntervalMs = 100,
    -- Multi-actor decision scheduling. One decision callback services several
    -- actors instead of one, so reaction time no longer scales with party size.
    -- The critical lane (grabbed, adjacent/immediate threat, downed, needing
    -- rescue) is serviced first every callback at a tighter interval, capped so a
    -- permanently-threatened actor cannot starve the ordinary round-robin.
    decisionOrdinaryPerTick = 3,
    -- Guaranteed ordinary services per callback even when the critical lane has
    -- already consumed the frame budget, so ordinary actors cannot be starved
    -- indefinitely under sustained emergencies (R2-05).
    decisionOrdinaryReservedPerTick = 1,
    decisionCriticalPerTick = 6,
    decisionCriticalIntervalMs = 50,
    -- Native cell-object schedule repair runs as a bounded integrity pulse instead
    -- of a per-frame roster scan; a roster-size change forces it immediately.
    scheduleRepairIntervalMs = 250,
    -- Close combat needs the same short feedback loop as player input. Expensive
    -- readiness work is cached separately, so reflex pulses do not multiply the
    -- inventory/body/footing scan cost.
    combatDecisionIntervalMs = 100,
    combatReflexIntervalMs = 50,
    combatTacticalIntervalMs = 250,
    -- Let the native player graph finish its immediate post-impact transition,
    -- but do not leave a non-local companion visibly looping on a corpse for
    -- several seconds when Build 42 retains an attack/shove animation latch.
    combatDeadTargetAttackLeaseMs = 600,
    -- CB-10: how long an owned native attack may hold a LIVING target without
    -- landing any damage before the lease is released. A slow fight resets
    -- this every time the target loses health, so only a genuinely stalled
    -- episode expires.
    combatStalledAttackLeaseMs = 8000,
    combatSpacingReversalGuardMs = 225,
    combatForwardRetreatFacingMs = 650,
    combatSteeringProbeDistance = 0.45,
    combatTargetActionCandidates = 3,
    combatTargetActionHardCap = 8,
    combatTargetPairMargin = 8,
    followIntervalMs = 167,
    perceptionIntervalMs = 500,
    perceptionReflexIntervalMs = 100,
    -- Used after a complete scan finds no zombie in perception range.
    perceptionReflexQuietIntervalMs = 400,
    perceptionReflexRadius = 2.25,
    slowIntervalMs = 1000,
    persistenceIntervalMs = 30000,
    persistencePulseIntervalMs = 50,
    persistenceSliceBudgetMs = 0.75,
    -- A scheduled capture receives at most one 0.75 ms slice per 50 ms pulse
    -- (about 15 ms of work per second). In a long session with several
    -- companions, five seconds aborted staging repeatedly. Each tracked actor
    -- adds its own allowance, and a pulse delayed past the grace (pause,
    -- loading, busy frames deferring the background lane) moves the deadline
    -- by the delay. Seven companions kept deferring pulses by a few hundred
    -- milliseconds that a one-second grace never credited, so every scheduled
    -- save expired. The hard cap measured from the request still bounds a job.
    -- Capture advances in 0.75 ms background slices. Five loaded companions
    -- could not finish within the old 35-second wall allowance in normal play.
    persistenceCaptureDeadlineMs = 60000,
    persistenceCapturePerActorMs = 8000,
    persistenceCaptureHardDeadlineMs = 180000,
    persistencePulseGapGraceMs = 100,
    persistenceActorRetryLimit = 2,
    persistenceSnapshotRestartLimit = 4,
    persistenceRetryDelayMs = 5000,
    tradeRecoveryIntervalMs = 500,
    tradeRecoveryPerPulse = 8,
    -- Failed native inventory mutations are reconciled asynchronously, but a
    -- corrupt owner/container must never create an unbounded global retry loop.
    tradeRecoveryMaxEntries = 256,
    tradeRecoveryMaxAttempts = 8,
    tradeRecoveryMaxAgeMs = 30000,
    tradeRecoveryRetryBaseMs = 500,
    tradeRecoveryRetryMaximumMs = 5000,
    tradeRecoveryQuarantineRetentionMs = 600000,
    tradeRecoveryMaxQuarantinedEntries = 64,
    walkDistance = 0.045,
    runDistance = 0.075,
    sneakDistance = 0.032,
    movementSoundDelta = 1.0,
    -- Manual player-track movement waits for the stock turn-in-place animation
    -- only on sharp heading changes. This is a dot product: 0.8 is about 37°.
    -- A step shorter than this takes no turn-before-move. Closer than a
    -- quarter tile the direction vector is mostly noise, so waiting for a turn
    -- means turning for ever and never arriving.
    movementTurnSkipDistance = 0.25,
    -- Reaching into a container: how far away the survivor may stand, and how
    -- squarely they must be looking at it. One tile plus a little tolerance for
    -- standing off-centre; the dot product is generous enough that a diagonal
    -- glance counts, strict enough that a turned back does not.
    -- Developer switch: report why an owned garment was or was not put on.
    logisticsClothingTrace = false,
    -- Developer switch: report why a companion holding a firearm did not fire,
    -- including the engine's own weapon-readiness state.
    combatRangedTrace = false,
    -- Read-only CharacterStat probe for live 42.x verification. Reports one
    -- bounded vector per companion and never writes native or relationship state.
    vitalsStatTrace = false,
    vitalsStatTraceIntervalMs = 10000,
    vitalsStatTraceActorLimit = 32,
    scavengeReachTiles = 1.6,
    scavengeFacingDot = 0.55,
    movementTurnBeforeMoveDot = 0.8,
    -- Bound a native turn that never advances, so collision recovery can run.
    movementTurnMaxWaitMs = 1600,
    -- A validated open-ground follow vector may bend while the actor is already
    -- moving. Keep translation through ordinary 45/90-degree corrections and
    -- reserve the stop-and-turn state for changes sharper than about 104°.
    movementContinuousTurnBeforeMoveDot = -0.25,

    perceptionRadius = 24,
    -- Cursor-bounded native candidates make off-axis 20-tile contacts practical;
    -- the larger radius does not expand hearing or bypass same-floor wall LOS.
    perceptionNativeCandidatesPerSlice = 64,
    perceptionNativeLosPerSlice = 12,
    perceptionNativeSliceMs = 0.75,
    -- The cell zombie-list cursor is shared across companions. A short partial
    -- cadence keeps acquisition responsive; a completed roster pauses the
    -- producer long enough for observers to drain their local queue. Its
    -- negative evidence remains valid until native population size changes or
    -- a replacement roster is published.
    perceptionNativeSharedPulseMs = 50,
    perceptionNativeCompletedHoldMs = 1000,
    nativeZombieSnapshotIntervalMs = 250,
    nativeZombieSnapshotMaximum = 8192,
    perceptionNativeRosterQueryPerSlice = 128,
    perceptionNativeCandidateQueueHardCap = 64,
    perceptionVisualChecksPerSlice = 16,
    perceptionImmediateVisualHardCap = 12,
    perceptionVisualSliceMs = 1.0,
    perceptionVisualRetentionMs = 250,
    perceptionSafetyFreshMs = 1500,
    -- A clear-room bark is a claim about the actor's present room, not about a
    -- cached scan from before the final approach or a producer cycle rollover.
    roomCheckCoverageMaxAgeMs = 750,
    perceptionVisualRetentionLimit = 16,
    perceptionVisualQueueHardCap = 64,
    perceptionReflexCandidateHardCap = 48,
    perceptionReflexNearbyHardCap = 32,
    perceptionReflexMovingObjectHardCap = 128,
    perceptionReflexObjectsPerSquare = 48,
    perceptionSquareBudget = 240,
    -- Restart an unfinished broad scan once its origin is no longer local to the
    -- moving companion. This prevents stale square work from delaying contacts
    -- around the actor's new position.
    perceptionScanRebaseDistance = 2.0,
    perceptionThreatLimit = 32,
    perceptionExitLimit = 16,
    perceptionAllyLimit = 16,
    immediateThreatRadius = 2.25,
    perceptionAttackCommitRadius = 1.5,
    lastKnownThreatMs = 5000,
    heardThreatMemoryMs = 5000,
    zombieHearingIdleRadius = 2.25,
    zombieHearingMovingRadius = 6,
    zombieHearingAttackingRadius = 9,
    soundMemoryMs = 8000,
    soundLimit = 16,
    escapeScanRadius = 5,
    escapeScanNodeBudget = 64,
    escapeTopologyCacheMs = 250,
    escapeTopologyEdgesPerSlice = 24,
    escapeTopologySliceMs = 0.75,
    escapeValidatedCandidateLimit = 1,

    navigationArrivalDistance = 0.6,
    navigationMicroDistance = 1.45,
    navigationNodeBudget = 220,
    navigationSliceBudgetMs = 3,
    -- Quiet camp work may think a little longer; danger keeps the normal slice.
    navigationQuietBaseSliceBudgetMs = 5,
    uiRefreshSliceBudgetMs = 0.5,
    uiRefreshMaximumLagMs = 500,
    uiRefreshCadenceMs = 500,
    navigationMovingRouteMaxNodes = 256,
    navigationAlternativeRoutes = 3,
    navigationAlternativeNodeBudget = 80,
    navigationAlternativeMinLength = 6,
    navigationRouteDiversityPenalty = 3.5,
    navigationStealthVisibleRadius = 10,
    navigationStealthObstructedRadius = 6,
    navigationStealthCloseRadius = 4,
    navigationStealthThreatPenalty = 36,
    navigationStealthClosePenalty = 90,
    navigationStealthNodeBudget = 320,
    navigationStealthRepathMs = 1800,
    -- Cadence for pruning dead/departed threats from a stealth search's danger
    -- overlay while a long multi-frame search is running.
    navigationStealthOverlayRefreshMs = 250,
    navigationBushPenalty = 5.5,
    navigationTreePenalty = 12,
    -- How far a companion has to actually get from where recovery started
    -- before the attempt ladder counts the problem as solved. Collision jitter
    -- inside a thicket is movement; it is not progress.
    navigationRecoveryProgressDistance = 1.5,
    -- A route's expansion ceiling scales with the area the search may have to
    -- sweep, because dense woodland makes a short hop cost far more than its
    -- tile count. A budget that merely ran out is retried once with room to
    -- finish and with vegetation weighted down.
    navigationNodeBudgetPerTileSquared = 6,
    navigationNodeBudgetMaximum = 1200,
    navigationBudgetRetryNodeBudget = 2400,
    -- After this many searches for the same goal have run out of thinking, the
    -- next one is given room to find a way round a building rather than settling
    -- against the nearest wall. One tier, bounded, and reset by any real
    -- progress.
    -- How long a companion keeps working the container it has open before
    -- looking around again. Long enough to empty an ordinary cupboard, short
    -- enough that a container which stops being worth it is let go.
    scavengeOpenContainerMs = 60000,
    -- Flashlights. Darkness runs 0 (noon) to 1 (night); the two thresholds are
    -- apart so a companion does not flick its torch through the whole of dusk.
    lightingIntervalMs = 3000,
    lightingLightDarkness = 0.62,
    lightingDouseDarkness = 0.45,
    lightingIndoorDarkness = 0.35,
    lightingAmbientLitLevel = 0.55,
    -- Indoors only: a measured light level below this is taken as real
    -- darkness and floors the estimate above the turn-on threshold, so a
    -- windowless room is dark at noon.
    lightingIndoorDarkLevel = 0.35,
    lightingIndoorDarkFloor = 0.7,
    lightingDuskHour = 19,
    lightingDawnHour = 6,
    lightingInventoryBudget = 120,
    scavengeBlindBaseScore = 20,
    navigationDetourFailureThreshold = 2,
    navigationDetourNodeBudget = 6000,
    -- A search that finds no route hands back the closest ground it reached,
    -- provided that closes at least this many tiles of the gap. Below it the
    -- route is not worth walking and the failure is reported as before.
    -- How far ahead a closing zombie still counts as something to plan around.
    -- Past it, a contact is awareness rather than a reason to break off a swing
    -- already underway. A starting value, to be tuned against native movement.
    combatIncomingHorizonMs = 5000,
    -- Bounds on the perception motion sample that feeds the incoming forecast.
    -- Too short a gap measures noise; too long a one measures a different walk.
    perceptionMotionSampleMinimumMs = 120,
    perceptionMotionSampleMaximumMs = 1500,
    perceptionMotionJumpDistance = 4,
    -- How many engine path failures from one unchanged position before the
    -- recovery ladder takes over from replanning. Low, because each failure
    -- already costs a full engine path request.
    navigationNativeFailureStuckAttempts = 3,
    -- How far apart, in degrees around a zombie, two companions attacking it
    -- should stand before either bothers moving. Below this they are close
    -- enough to shoulder each other out of their own swings.
    combatFlankSeparationDegrees = 75,
    navigationPartialRoutes = true,
    navigationPartialRouteMinimumGain = 2,
    -- Heading toward the goal while the route is still being planned, rather
    -- than standing still until it is finished. The advance never leaves
    -- ground it has proved open and stops after this many attempts, so a
    -- wrong bearing costs a few tiles. Set false to go back to waiting.
    navigationProvisionalStepping = true,
    navigationProvisionalAdvanceLimit = 3,
    navigationProvisionalReach = 3,
    navigationTreeClearancePenalty = 4,
    navigationVehicleClearancePenalty = 2,
    navigationBrokenGlassPenalty = 8,
    navigationFireEmergencyPenalty = 80,
    navigationExplosiveTrapEmergencyPenalty = 60,
    navigationClearanceCacheMs = 500,
    navigationEmergencyVegetationScale = 0.2,
    navigationRepathMs = 900,
    -- Body clearance in tiles when checking the next movement segment.
    navigationBodyClearance = 0.5,
    navigationStuckMs = 2200,
    navigationObstacleStuckMs = 900,
    navigationBlockedEdgeMs = 4500,
    navigationDynamicBlockedEdgeMs = 750,
    navigationUnknownBlockedEdgeMs = 500,
    -- A traversal the engine refuses is scored from the actor rather than the
    -- edge, so repeating it along a fence line never succeeds. After this many
    -- exits-without-arrival inside the window, hold the edge long enough that
    -- the route search abandons the line instead of retrying it all day.
    navigationTraversalRetryLimit = 3,
    navigationTraversalRetryWindowMs = 30000,
    navigationExhaustedTraversalEdgeMs = 120000,
    navigationNativeLeaseMs = 6500,
    -- Lua route planning and native PathFindBehavior2 startup are both allowed
    -- to span multiple frames without being mistaken for an idle/stuck actor.
    -- The search lease is a no-progress lease: useful frontier/evaluation work
    -- refreshes it. A separate hard bound prevents a pathological continuation
    -- from living forever while a moving Follow goal keeps changing.
    navigationPathSearchLeaseMs = 6500,
    navigationPathSearchHardMs = 30000,
    -- Formation goals keep moving and usually have a player breadcrumb. Do not
    -- leave a follower stationary for the generic 30-second planning bound if
    -- that shortcut is unavailable; re-sample and replan promptly.
    navigationFollowPathSearchLeaseMs = 2500,
    navigationFollowPathSearchHardMs = 5000,
    -- A follow goal farther than this is reached with the engine pathfinder
    -- directly instead of a long, stationary Lua search.
    navigationFollowEngineDistance = 24,
    -- An ally that moved within this window, walking the same way at least
    -- this far ahead, is part of the file and does not trigger a yield.
    navigationFlowMotionMs = 700,
    navigationFlowMinimumGap = 0.75,
    -- Engine routes ignore door collision, so Lua opens a closed door ahead
    -- (or refuses a locked one). Look-ahead and opening distance grow with
    -- the distance covered since the last check, so a jogging stranger that
    -- is updated once a second cannot pass a garage door between checks.
    navigationNativeDoorScanSteps = 6,
    navigationNativeDoorMaxScanSteps = 12,
    navigationNativeDoorOpenDistance = 1.6,
    -- Scavengers skip a room reached only through a locked door for this
    -- long, unless the door is opened, unlocked, or a key turns up.
    navigationLockedRoomMemoryMs = 600000,
    navigationLockedRoomLimit = 32,
    navigationNativePendingMs = 6500,
    -- Whole-building routes to another floor stay owned by PathFindBehavior2.
    -- Unlike a one-tile native affordance, reaching the staircase may itself take
    -- several seconds; this is a no-progress timeout and is refreshed per tile.
    navigationMultiLevelLeaseMs = 30000,
    navigationMovingLeaseMs = 2500,
    navigationNativeStartGraceMs = 650,
    navigationNativeTurnGraceMs = 900,
    navigationNativeStallMs = 1400,
    -- Build 42 can report an idle/failed PathFindBehavior2 at an already-open
    -- doorway. After native steering has had its normal chance, allow one short
    -- collision-validated direct crossing instead of blacklisting the exit.
    navigationOpenDoorDirectFallbackMs = 2000,
    navigationOpenDoorDirectAttempts = 2,
    formationCatchUpStealthMaximumMs = 5000,
    formationCatchUpRetryDelayMs = 2500,
    navigationMultiLevelStallMs = 3000,
    navigationProgressDistance = 0.08,
    navigationGoalProgressDistance = 0.05,
    navigationNativeRetryMs = 500,
    navigationActorStateGraceMs = 900,
    navigationActorStateTimeoutMs = 12000,
    navigationRecoveryWaypointMs = 5000,
    navigationRouteMemorySuccessMs = 30000,
    navigationRouteMemoryFailureMs = 8000,
    navigationRouteMemorySuccessBonus = 0.25,
    navigationRouteMemoryFailurePenalty = 4.5,
    navigationCrowdPenalty = 9,
    navigationRecoveryAttempts = 3,
    navigationTerminalRetryMs = 8000,
    navigationGoalResetDistance = 3.0,
    navigationMovingGoalResetDistance = 1.5,
    navigationMovingRouteRepairDistance = 4,
    navigationRouteSuffixLookahead = 8,
    navigationRouteCrossTrackDistance = 0.75,
    navigationRouteInstabilityMs = 350,
    navigationReservationMs = 8000,
    navigationBreadcrumbLimit = 64,
    navigationEgressNodeBudget = 160,
    navigationEgressRadius = 18,
    navigationEgressRefreshMs = 2500,
    navigationCornerObserveMs = 350,
    navigationRoomEntryObserveMs = 450,
    navigationWeaponReadyHoldMs = 1200,
    navigationStairObserveMs = 450,
    navigationStairSpacing = 1.75,
    navigationStairLegStallMs = 20000,
    navigationChokeReservationMs = 1400,
    navigationChokeCorridorNodes = 3,
    navigationPassageApproachRadius = 2.5,
    navigationPassageHeadLeaseMs = 1100,
    navigationPassageStallMs = 900,
    navigationPassageYieldMs = 500,
    navigationStepReservationMs = 450,
    navigationYieldMs = 900,
    -- Open ground uses silent lateral avoidance first. A spoken/order-style
    -- request is reserved for a sustained obstruction (doorways remain faster).
    navigationCrowdRequestMs = 1400,
    navigationChokeCrowdRequestMs = 350,
    navigationCrowdMoveMs = 6000,
    companionStackDistance = 0.45,
    companionStackHoldMs = 1500,
    companionUnstackCooldownMs = 10000,
    navigationTrafficDeadlockMs = 2200,
    navigationTrafficWaiterMs = 5000,
    movementRecorderWindowMs = 30000,
    movementRecorderMaxEvents = 180,
    movementRecorderEnabled = false,
    doorCloseDelayMs = 700,
    doorClearanceDistance = 0.38,
    -- Centre the collision capsule before handing a one-tile door crossing to
    -- PathFindBehavior2.  A small tolerance avoids needless shuffling while
    -- keeping the crossing angle clear of both sides of the frame.
    navigationDoorApproachLateralTolerance = 0.18,
    -- Window traversal mirrors the player action: stand centred on the source
    -- side, stop short of the frame, finish turning, then hand off to the native
    -- ClimbThroughWindow state.
    navigationWindowApproachLateralTolerance = 0.10,
    navigationWindowApproachNormalTolerance = 0.12,
    navigationWindowApproachSetback = 0.38,
    navigationFenceApproachNormalTolerance = 0.12,
    navigationTraversalExitClearance = 0.38,
    navigationTraversalExitTolerance = 0.08,
    navigationTraversalExitTimeoutMs = 2000,
    nativeTraversalStartTimeoutMs = 1500,
    nativeTraversalEffectStartTimeoutMs = 3500,
    nativeTraversalTimeoutMs = 15000,
    nativeTraversalRopeTimeoutMs = 30000,
    -- High-wall reactions are outcome-driven but intentionally occasional.
    -- Actor and party gates prevent a fence line from becoming a chorus when
    -- several companions traverse it in succession.
    wallClimbReactionChancePercent = 35,
    wallClimbReactionActorCooldownMs = 10000,
    wallClimbReactionGroupCooldownMs = 3000,
    navigationFastFollowMaxSteps = 24,
    -- Fixed work/needs targets may prove the same exact-cost open line used by
    -- Follow before allocating an A-star frontier. Successful non-open work
    -- paths are retained as a small coordinate-only, session-local candidate
    -- cache and remain subject to live edge policy on every step.
    navigationStationaryFastRouteMaximumSteps = 24,
    navigationWorkRouteEnabled = true,
    navigationWorkRouteMaximum = 32,
    navigationWorkRouteVariants = 3,
    navigationWorkRouteMaximumSquares = 192,
    navigationWorkRouteJoinMaximumSteps = 12,
    navigationWorkRouteJoinCandidates = 2,
    navigationWorkRouteValidationEdges = 4,
    navigationWorkRouteMaximumAgeMs = 1800000,
    navigationWorkRouteRetryMs = 1500,
    navigationContinuousFollowLookahead = 6,
    formationTrackMaxSquares = 48,
    formationTrackJoinCandidates = 12,
    -- A visible leader in open ground is intercepted at the current formation
    -- slot instead of replaying every bend in the leader's breadcrumb trail.
    formationOpenInterceptDistance = 14,
    formationPortalHoldMs = 1200,
    -- Keep the role-ordered column intact until the final nearby follower has
    -- cleared a door/stair, then allow a short settled pause before fanning out.
    formationReflowDelayMs = 650,
    formationRoleStableMs = 2000,
    formationVacancyGraceMs = 1000,
    curtainCooldownMs = 45000,
    curtainDecisionIntervalMs = 12000,
    curtainTaskTimeoutMs = 30000,
    curtainSearchRadius = 5,
    bedEntryTimeoutMs = 12000,
    -- Native furniture path actions are unbounded. Degrade to the same floor
    -- sit fallback as the vanilla Rest context menu before the outer watchdog.
    furniturePathTimeoutMs = 8000,
    curtainSearchSquareBudget = 121,
    curtainSearchObjectBudget = 128,
    windowOpenMs = 1300,
    windowSmashMs = 900,
    windowGlassRemovalMs = 1400,
    windowClimbMs = 1300,

    vehicleBoardRangeSquared = 2.56,
    vehicleBoardMaxSpeedKph = 0.5,
    vehicleApproachRadius = 4,
    -- A manifest is allocated before followers approach the doors.  This keeps
    -- large teams from crowding one entrance or repeatedly requesting seats
    -- which do not exist.  Unseated followers wait for the player to stop and
    -- leave the vehicle; they are never teleported after a moving car.
    vehicleManifestLimit = 32,
    -- How long the runtime keeps retrying placement of a just-exited vehicle's
    -- stranded virtual passengers before giving up (they stay stored and saved).
    vehicleRestoreRetryWindowMs = 30000,
    vehicleRangedSupportMaxSpeedKph = 15,
    vehicleWeaponsFreeMaxSpeedKph = 30,
    vehicleFireSpacingMs = 240,

    combatFirearmMinDistance = 2.2,
    combatRangedSpacingScale = 0.7,
    combatRangedRepositionMaxMs = 2200,
    combatShoveDistance = 1.35,
    combatShoveFollowupDelayMs = 300,
    combatShoveFollowupWindowMs = 3500,
    -- Native chooses the actual stomp clip only when its prone-target distance is
    -- below roughly 0.6. Keep our centre-distance gate tight so a companion does
    -- not start a harmless long-range foot swing.
    combatStompDistance = 0.72,
    combatStompPursuitDistance = 3.25,
    combatStompMaxImmediate = 1,
    combatFloorWeaponFailureLimit = 2,
    combatFloorWeaponFailureResetMs = 8000,
    combatLiveLosChecksPerPulse = 6,
    combatMeleeDistance = 1.7,
    -- A small deadband around native weapon MinRange/MaxRange prevents a moving
    -- target crossing both thresholds between combat decisions.
    combatMeleeInnerTolerance = 0.15,
    combatMeleeOuterTolerance = 0.08,
    friendlyFire = false,
    friendlyFireCorridor = 0.8,
    friendlyFireMeleeCorridor = 0.9,
    -- Melee swings are vetoed by the engine's own hit test: a friend inside
    -- the weapon's cone and reach. The slack covers bones and facing error.
    friendlyFireMeleeEngineCone = true,
    friendlyFireMeleeAngleSlack = 10,
    friendlyFireMeleeReachSlack = 0.3,
    friendlyFireMeleeBodyRadius = 0.25,
    -- A shove is bare-handed whatever is held: the engine's BareHands arc
    -- and reach. A friend moving faster than 0.3 m/s is also checked where
    -- it will be 0.4 s on, when the blow lands, at most 0.8 m ahead. A shove
    -- lands sooner; that lead is only used to judge one at a body walking off.
    friendlyFireShoveMinAngle = 0.5,
    friendlyFireShoveRange = 1.1,
    friendlyFireShoveLeadMs = 200,
    friendlyFireMeleeLeadMs = 400,
    friendlyFireMeleeLeadMax = 0.8,
    friendlyFireMeleeLeadMinSpeed = 0.3,
    -- An overrun retreat to an exit this near, on open ground with no zombie
    -- within the clearance of the line, walks straight there without a route.
    combatDirectRetreatDistance = 3.5,
    combatDirectRetreatClearance = 0.8,
    -- A fighter whose swing would catch a friend walks round the zombie to a
    -- clear spot: spots every 30 degrees on a ring inside its reach, at most
    -- a quarter turn per step, keeping the chosen side for 1.5 s. Approaching
    -- a zombie within 3 m that is on a friend aims the same way.
    -- Zombies busy with a friend only need a 1 m berth from the spot.
    -- A swing held for a friend first switches to another zombie in reach
    -- that can be struck cleanly from where the fighter stands, checking at
    -- most three; only then does it walk round to a clear spot.
    combatClearRetarget = true,
    -- A fellow held off a zombie for a friend, with no clear spot and two or
    -- more others within 1.5 m of it, steps back to 1.8 m and holds there for
    -- 2 s, unless the zombie is after it.
    -- A swing at the zombie on a fellow, blocked by a friend, becomes a shove
    -- when the shorter-reaching bare-handed shove is clear of friends.
    combatBlockedSwingShove = true,
    combatMakeRoom = true,
    combatMakeRoomCrowdRadius = 1.5,
    combatMakeRoomMinOthers = 2,
    combatMakeRoomDistance = 1.8,
    combatMakeRoomHoldMs = 2000,
    -- Build 42 aims a swing or shove along the body's animated look, which
    -- turns towards the target over several frames. With a friend anywhere
    -- the turning body could swing, hold the swing, aimed, until the body is
    -- within this of the target, for at most this long.
    combatSwingFacingToleranceDegrees = 30,
    combatSwingFacingMaxWaitMs = 1200,
    combatClearRetargetChecks = 3,
    combatSwingSpotStepDegrees = 30,
    combatSwingSpotMaxTurnDegrees = 90,
    combatSwingSpotHoldMs = 1500,
    combatSwingSpotApproach = true,
    combatSwingSpotApproachDistance = 3.0,
    combatSwingSpotEngagedClearance = 1.0,
    combatAllySupportRadius = 6,
    combatAllySupportMax = 12,
    -- Squad capacity (horde plan phase 3): a fit fighter holds this many
    -- zombies at once, a worn one holds one; doctrine shifts it by one.
    combatSquadZombiesPerFighter = 2,
    combatSquadFitHealth = 70,
    combatSquadFitEndurance = 0.5,
    -- Arrivals count fully up to the first figure and fade to nothing at the
    -- second; more than this many zombies beyond capacity and the squad
    -- disengages (for a fit squad, the 0.26.42 line of 2 x fighters + 2).
    combatSquadArrivalFullMs = 3000,
    combatSquadArrivalZeroMs = 8000,
    combatSquadDisengageMargin = 2,
    -- A squad mode holds this long before an ordinary change; escalation to
    -- disengage is immediate.
    combatSquadModeDwellMs = 1500,
    -- Withdrawing together: the rear guard keeps covering the others for at
    -- most this long, and only while that stays safe for it.
    combatSquadRearGuardCoverMs = 3000,
    -- Automatic safe ground: a doorway or stair top this close to the player
    -- while the group gives ground. It is kept while the player stays within
    -- the second distance, and searched for at most once per interval.
    combatSafeGroundRadius = 4,
    combatSafeGroundKeepRadius = 5,
    combatSafeGroundSearchMs = 1000,
    -- Squad call-outs: one line per group at most this often, and the same
    -- line topic again only after the second gap.
    combatSquadCallOutGapMs = 6000,
    combatSquadCallOutRepeatMs = 20000,
    -- Stair standoff: after this many no-effect collisions on a zombie at the
    -- stairs, the defender steps back off the landing for this long.
    combatStairStandoffCollisions = 2,
    combatStairStepBackMs = 1500,
    combatCloseThreatRadius = 4.5,
    -- Quiet travel still defends the squad before a zombie reaches grab range.
    -- At 1.5 tiles the first accepted contact often arrives inside the native
    -- weapon's minimum swing range, leaving only a shove available.
    combatStealthEmergencyRadius = 2.5,
    combatCloseDefenseRadius = 5,
    combatWeaponsFreeRadius = 14,
    -- A zombie climbing through a window or over a fence, or lying where it
    -- fell in, is fought within this radius under any doctrine that fights
    -- (stealth only close by), ranks first, and is rushed at a run.
    combatBreachRadius = 12,
    combatBreachStealthRadius = 4,
    combatBreachPriority = 40,
    combatBreachLandingMs = 6000,
    combatBreachRunDistance = 2.5,
    -- Zombies within reach of a pinned ally are everyone's first target
    -- inside the rescue radius.
    combatRescueRadius = 15,
    combatRescueReach = 2.0,
    combatRescuePriority = 35,
    combatGroundedPriority = 24,
    -- Give a nearby companion room to finish a grounded target.
    combatGroundedLaneYieldMs = 1800,
    -- A fit fellow (health 70+) with no zombie after it within 3 m and no free
    -- zombie within 2.25 m strikes a zombie biting a friend within 6 m, from
    -- the edge of its reach, where the friend is beyond the swing (reach +
    -- 0.15 m; the swing can hit three targets in its cone).
    -- At most two helpers per zombie; a claim lasts 1.5 s without renewal.
    combatRescueMinHealth = 70,
    combatRescueSelfClearance = 3.0,
    combatRescueFreeClearance = 2.25,
    -- A loose zombie within this distance that would rather have the helper
    -- than its own target (none, or 0.75 m farther than the helper) also
    -- keeps the helper home, and the strike point this far from it.
    combatRescueLooseClearance = 3.5,
    combatRescueHelpRadius = 6,
    combatRescueVictimClearance = 0.15,
    combatRescueSwitchMargin = 0.25,
    combatRescueHelpersPerZombie = 2,
    combatRescueClaimMs = 1500,
    -- Contacts this close get a live line-of-sight check even when the last
    -- perception pass marked them unseen.
    combatLiveSightRadius = 2.5,
    combatEngagementLeaseMs = 2000,
    combatTargetClaimPenalty = 42,
    -- Cost of becoming the second attacker on a zombie an ally already holds.
    -- High enough to send a companion to an uncovered zombie when one exists,
    -- low enough that a lone zombie still gets both of them.
    combatTargetPrimaryClaimPenalty = 24,
    -- How long one companion holds a casualty before another may take over.
    -- Renewed while the treatment is actually progressing, so this only expires
    -- when the helper stopped working on them.
    medicalTreatmentClaimMs = 12000,
    -- How far a weapon or ammunition search reads before it stops. Bounded, but
    -- far enough that an ordinary full pack is searched rather than its first
    -- ninety entries being mistaken for the whole of it.
    combatInventoryScanLimit = 240,
    -- A noise is worth a word for this long after it happens, and a companion
    -- says at most one such thing this often. Deliberately long: a street full
    -- of alarms should not become a street full of commentary.
    noiseRemarkMemoryMs = 4000,
    noiseRemarkCooldownMs = 45000,
    -- Defaults for a reported world noise when the caller gives no figures.
    worldNoiseRadius = 30,
    worldNoiseVolume = 40,
    combatTargetPrimaryChallengeDistance = 0.75,
    combatTargetScoreMargin = 18,
    -- Player target instructions influence ordinary target ranking; they never
    -- bypass doctrine, line of sight, action viability, or overrun refusal.
    -- The instruction is deliberately short-lived and holds no save reference
    -- to a live zombie object.
    combatDesignationScoreBonus = 80,
    combatDesignationAvoidPenalty = 80,
    combatDesignationDurationMs = 12000,
    combatDesignationCommitMs = 2500,
    -- Repeating Focus on the same target is a relationship-gated push. Social
    -- confidence may stretch, but never bypass, the ordinary overrun ceiling.
    combatRelationshipOverrunModifierCap = 4,
    combatPushOverrunModifierCap = 4,
    combatPushWindowMs = 4000,
    combatPushMoraleCost = 4,
    combatPushStressCost = 8,
    combatPushOutcomeWindowMs = 30000,
    combatPushInjuryHealthLoss = 5,
    combatMeleeCommitMs = 1000,
    combatRangedCommitMs = 1000,
    combatMotionHistoryMs = 1500,
    combatMotionSampleMinimumMs = 80,
    combatMotionSampleMaximumMs = 750,
    combatMotionJumpDistance = 4,
    combatTimeToImpactWindowMs = 6000,
    combatTimeToImpactScore = 18,
    combatMeleeAnchorMs = 900,
    combatStompAnchorMs = 850,
    combatNoEffectReapproachCount = 2,
    combatSharedRetreatMs = 1200,
    combatSharedRetreatAlignment = 0.35,
    -- A follower may break contact locally, but repeated five-tile retreats must
    -- not chain into a sixty-tile flight that abandons the group and wakes every
    -- zombie along the way. Destination and corridor pressure are separate: a
    -- clear endpoint is still unsafe when the route to it brushes another pack.
    combatFollowRetreatSoftLeash = 10,
    combatFollowRetreatHardLeash = 14,
    combatRetreatCohesionWeight = 8,
    combatRetreatCohesionPenalty = 12,
    combatRetreatDestinationThreatRadius = 5,
    combatRetreatCorridorThreatRadius = 4.5,
    combatRetreatCorridorDangerPenalty = 18,
    combatRearThreatPriority = 30,
    combatFlankThreatPriority = 18,
    combatOverrunRisk = 62,
    combatOverrunRecoveryRisk = 38,
    combatOverrunHoldMs = 2600,
    -- Competent survivors preserve enough stamina to break contact. Heavy
    -- weapons, poor fitness, crowding and weak exits raise this reserve.
    combatMinimumEnduranceReserve = 0.18,
    combatMaximumEnduranceReserve = 0.62,
    combatHeavyWeaponWeight = 2.5,
    -- Build 42 rewards a settled sight picture. Skilled, calm shooters need
    -- less time; panic and relationship stress make the pause longer.
    combatAimBaseMs = 650,
    combatAimMinimumMs = 220,
    combatAimMaximumMs = 1800,
    combatAimSkillReductionMs = 55,
    combatAimPanicPenaltyMs = 170,
    combatAimStressPenaltyMs = 4,
    combatTacticalRetreatMinDistance = 1.45,
    combatTacticalRetreatMaxDistance = 6.5,
    combatTacticalRetreatMaxImmediate = 1,
    combatRetreatCounterCooldownMs = 1100,
    -- A fit fighter swings at the zombie in front before stepping back, while
    -- no other zombie is within the clear radius beside or behind it and at
    -- most two are at arm's length. Weapons up to axe weight with a normal
    -- swing qualify; a sledgehammer swing is too slow to step out of.
    combatFastWeaponMaxWeight = 3.0,
    combatFastWeaponMinSpeed = 0.9,
    combatFastStrikeClearRadius = 2.25,
    combatFastStrikeMaxImmediate = 2,
    combatRetreatCoverFireMinDistance = 3.0,
    combatRetreatCoverFireMaxRisk = 76,
    combatRetreatMaxDistance = 14,
    -- Combat barks are event-driven. The actor and group gates keep a squad
    -- from becoming a constant wall of speech, while the per-event cooldowns
    -- preserve rare high-value calls such as retreat and confirmed kills.
    combatBarkActorGapMs = 7500,
    combatBarkGroupGapMs = 2500,
    combatBarkCriticalActorGapMs = 2000,
    combatBarkCriticalGroupGapMs = 1200,
    combatBarkEngageCooldownMs = 30000,
    combatBarkRetreatCooldownMs = 20000,
    combatBarkStruggleCooldownMs = 30000,
    combatBarkKillCooldownMs = 14000,
    combatBarkRecentLimit = 7,
    combatBarkStruggleDelayMs = 6500,
    combatBarkStruggleActionCount = 4,
    combatBarkKillCreditMs = 5000,
    combatBarkSoundRadius = 8,

    downedHealth = 18,
    -- Interaction routing includes diagonal neighbour squares (sqrt(2) tiles).
    -- Keep treatment range above that boundary so an actor which Navigation has
    -- truthfully marked arrived can enter the treatment animation next tick.
    medicalRange = 1.5,
    medicalCriticalHealth = 35,
    -- A bleeding companion able to dress its own wound takes it over from a
    -- friend still walking to it.
    medicalSelfCareTakesOver = true,
    -- A companion still in its own fight (not safe to dress a wound) is not
    -- walked to by a friend unless it is downed.
    medicalRescueSkipsFightingFriend = true,
    -- An emergency rip yields the vanilla number of rags (one per covered body
    -- part, less holes and patches); the spares dress the next wounds.
    medicalEmergencyRipVanillaYield = true,
    -- Dress the fastest bleed first (neck before hand), by the engine's
    -- bleeding time, instead of wound severity order.
    medicalWorstBleedFirst = true,
    medicalAssessCacheMs = 500,
    medicalApproachTimeoutMs = 8000,
    -- A resident may self-treat if the assigned camp medic cannot start.
    medicalCampVisitWaitMs = 20000,
    -- Native alcohol remains active over time; do not repeatedly dose a wound.
    medicalDisinfectMinimumHours = 2,
    -- Bounded recursive bandage search: how deep into carried bags/first-aid
    -- containers to look, and the total item budget across all containers.
    medicalBandageSearchDepth = 3,
    medicalBandageSearchLimit = 400,
    -- How close the player must be to hand-bandage a companion.
    medicalPlayerBandageRange = 2.0,

    encounterIntervalMs = 1000,
    encounterDespawnRadius = 150,
    -- Unrecruited survivors scavenge independently around their own position.
    -- Unarmed survivors revisit the search more aggressively until they find a
    -- usable melee weapon; armed survivors still forage before recruitment.
    neutralWeaponSearchRetryMs = 4000,
    neutralScavengeRetryMs = 10000,
    scavengeRadius = 14,
    -- Follow-order scavenging is a short opportunistic excursion, not a new
    -- formation order. Search locally and abandon the excursion as soon as the
    -- leader resumes travel or leaves this leash.
    scavengeFormationSearchRadius = 6,
    scavengeFormationLeash = 7,
    scavengeSquareBudget = 100,
    scavengeItemBudget = 40,
    scavengeReservationMs = 12000,
    scavengeFailureCooldownMs = 15000,
    -- Unreachable containers and targets that keep pulling a follower past its
    -- leash cool down with a doubling backoff up to this cap.
    scavengeFailureMaxCooldownMs = 600000,
    scavengeOutsideFormationCooldownMs = 30000,
    -- An approach that has not reached its container within this long fails
    -- like an unreachable one.
    scavengeApproachMaxMs = 45000,
    scavengeSettleMs = 250,
    scavengeNoUsefulCooldownMs = 30000,
    scavengeSuccessCooldownMs = 4000,
    scavengeStatusHoldMs = 8000,
    scavengeMemoryLimit = 96,
    -- Loot reactions happen only after a verified transfer. They are sparse
    -- enough to stay surprising, while corpse grime and poor-condition finds
    -- can shift an otherwise useful pickup toward disgust or disappointment.
    scavengeLootReactionChancePercent = 38,
    scavengeLootReactionCooldownMs = 10000,
    scavengeLootReactionCorpseGrossChancePercent = 45,
    -- Character quirks are deliberately rare beside ordinary tactical speech.
    -- Recognition uses simulation time so sleeping/fast-forward cannot turn it
    -- into a burst of repeated real-time warnings.
    recognitionChancePercent = 8,
    recognitionStressBonusPercent = 4,
    recognitionGriefBonusPercent = 4,
    recognitionCooldownGameHours = 6,
    recognitionThoughtGameHours = 4,
    recognitionResolutionChancePercent = 25,
    recognitionResolutionExpiryGameHours = 4,
    -- Rituals run only in the safe autonomy lane. Duck recovery is allowed to
    -- retry more often because the exact relic may be sitting in the world.
    ritualCooldownGameHours = 24,
    ritualScanRadius = 4,
    ritualSquareBudget = 25,
    ritualObjectBudget = 40,
    ritualScanIntervalMs = 10000,
    ritualEmoteHoldMs = 1800,
    duckRitualPickupScore = 140,
    duckRitualApproachRange = 1.25,
    duckRelicSearchBudget = 64,
    -- Completed visual actions remain claimable until their gameplay owner has
    -- committed the corresponding inventory or medical transaction.
    visualEffectClaimMs = 2000,
    actionPacingShortMinMs = 350,
    actionPacingShortMaxMs = 850,
    actionPacingMinMs = 650,
    actionPacingMaxMs = 1500,
    actionPacingLongMinMs = 1000,
    actionPacingLongMaxMs = 2400,
    actionPacingLookChancePercent = 42,
    actionPacingLookDelayPercent = 45,
    actionPacingFollowSlack = 2.5,
    actionPacingRepeatBoostMs = 350,
    actionPacingRepeatWindowMs = 10000,
    actionVisualMinTicks = 45,
    actionVisualMaxTicks = 420,
    corpseLootRadius = 10,
    corpseLootSquareBudget = 80,
    corpseLootGraceMs = 6000,

    -- Companions treat effective capacity as a safety limit, not a target.
    -- Quartermasters may use more of it because hauling is their job; every
    -- other role preserves enough headroom to run and fight without a heavy
    -- load penalty.
    logisticsSoftLoadRatio = 0.72,
    logisticsHardLoadRatio = 0.90,
    logisticsQuartermasterSoftLoadRatio = 0.82,
    logisticsQuartermasterHardLoadRatio = 0.95,
    -- Explicitly allowing overload remains bounded: the NPC will knowingly
    -- accept movement penalties, but still sheds weight before the engine's
    -- hard encumbrance state becomes effectively unmanageable.
    logisticsOverloadSoftLoadRatio = 1.00,
    logisticsOverloadHardLoadRatio = 1.20,
    logisticsInventoryItemBudget = 256,
    logisticsStorageRange = 32,
    -- A camp deposit waits this long for its shelf route survey, then walks to
    -- the nearest shelf on the game's own pathfinder.
    logisticsDepositSurveyWaitMs = 3000,
    logisticsUpdateIntervalMs = 750,
    logisticsBagUpgradeMinimum = 2.0,
    logisticsClothingUpgradeMinimum = 8.0,

    downtimeWashRadius = 4,
    downtimeWashMinimumWater = 4,
    -- A water source a companion could not walk up to is skipped this long.
    downtimeWashFailureCooldownMs = 60000,

    -- A companion the player is bandaging holds still this long after each
    -- refresh from the player's timed action.
    medicalReceivingCareHoldMs = 6000,
    -- A bleeding companion without a bandage asks for one at most this often.
    medicalHelpRequestCooldownMs = 45000,

    -- Party banter: distraction shouts, greetings, camp conversations, idle
    -- jokes and first-visit place remarks. All flavor lines share one party
    -- gap; a two-person exchange owns only its short reply window.
    banterEnabled = true,
    banterPulseIntervalMs = 1000,
    banterSpeakerQuietMs = 15000,
    flavorPartySpeechGapMs = 20000,
    routineBanterIntervalMs = 90000,
    crowdYieldSpeechCooldownMs = 8000,
    followBanterSettledMs = 30000,
    followBanterIntervalMs = 120000,
    workVoiceEnabled = true,
    workVoiceAudibleDistance = 40,
    workVoiceNearHomeTiles = 40,
    workVoicePartyGapMs = 6000,
    workVoiceQuietMs = 12000,
    workBanterChancePercent = 60,
    workBanterDistance = 10,
    workBanterFieldSeenMs = 10000,
    workBanterFirstDelayMs = 45000,
    workBanterIntervalMs = 150000,
    workBanterReplyMs = 3000,
    workBanterRetryMs = 15000,
    workBanterSettleMs = 20000,
    workCampBanterChancePercent = 50,
    workCampBanterIntervalMs = 210000,
    -- Intrusive thoughts replace an eligible ambient beat. They never add a
    -- new speech timer or interrupt an owned action.
    intrusiveThoughtsEnabled = true,
    nicknamesEnabled = true,
    famousNamesakes = false,
    nicknameIntroChance = 0.12,
    nicknamePlaceChance = 0.05,
    nicknameAddressChance = 0.4,
    nicknameFamiliarity = 25,
    nicknameFriendlyOpinion = 15,
    nicknameRivalTension = 50,
    nicknameFamiliarForm = 60,
    nicknameCoinCooldownHours = 168,
    nicknameMaxLength = 16,
    intrusiveChancePercent = 3,
    intrusivePartyCooldownMs = 2700000,
    intrusiveActorCooldownGameHours = 24,
    intrusiveEventWindowMs = 120000,
    intrusiveAfterKillChancePercent = 12,
    intrusiveDarkPercent = 35,
    intrusiveDarkBasePercent = 10,
    intrusiveReplyChancePercent = 35,
    intrusiveReplyDistance = 6,
    intrusiveRecentLimit = 60,
    profanityEnabled = true,
    folkVoiceBlendPercent = 50,
    -- Autonomous combat refusals only speak when overrun begins, then face a
    -- much longer actor cooldown than ordinary banter. The decision is always
    -- deterministic; chance governs speech only.
    combatRefusalChancePercent = 35,
    combatRefusalQuietMs = 5000,
    combatRefusalActorCooldownMs = 120000,
    combatRefusalPartyCooldownMs = 30000,
    -- An explicit Focus command deserves an answer. Keep only short anti-spam
    -- gates for that reliable response; autonomous refusals retain the long
    -- cadence above.
    combatRequestedRefusalQuietMs = 1000,
    combatRequestedRefusalActorCooldownMs = 5000,
    combatRequestedRefusalPartyCooldownMs = 1200,
    -- Interior-state dialogue reads engine stress/panic/nicotine values but is
    -- flavor only. These signals never enter the relationship stress meter.
    interiorStressRiseThreshold = 0.08,
    interiorPlayerStressRiseTolerance = 0.03,
    interiorPanicThreshold = 2,
    interiorNicotineThreshold = 0.12,
    interiorNicotineResetThreshold = 0.04,
    interiorActorCooldownMs = 180000,
    interiorPartyCooldownMs = 45000,
    interiorRefusalPriorityMs = 5000,
    interiorDreadChancePercent = 60,
    interiorPanicChancePercent = 100,
    interiorNicotineChancePercent = 65,
    interiorSpeechDistance = 10,
    companionConversationReplyMs = 2800,
    companionConversationTimeoutMs = 9000,
    meetingGreetingDistance = 6,
    meetingGreetingPlayerDistance = 14,
    meetingGreetingMemoryLimit = 128,
    campConversationDistance = 8,
    campConversationPartyCooldownMs = 60000,
    campConversationActorCooldownMs = 180000,
    campConversationPairCooldownMs = 600000,
    tableConversationGestureChancePercent = 40,
    distractionMinHealth = 40,
    distractionChancePercent = 35,
    distractionAllyChancePercent = 25,
    distractionVerdictChancePercent = 50,
    distractionVerdictDelayMs = 3500,
    distractionCheckMs = 4000,
    distractionQuietMs = 3000,
    distractionAllyRadius = 8,
    distractionActorCooldownMs = 60000,
    distractionPartyCooldownMs = 20000,
    idleJokeFirstMs = 180000,
    idleJokeSecondMs = 600000,
    idleJokeRearmMs = 300000,
    placeCommentRadius = 8,
    placeCommentPartyCooldownMs = 60000,
    placeCommentMemoryLimit = 256,
    -- Tall tales (SCTales): a fight worth retelling, and how it grows.
    talesEnabled = true,
    taleMinKills = 4,
    taleEpisodeGapMs = 30000,
    taleHurtDrop = 25,
    taleWitnessRadius = 12,
    taleMaxPerCompanion = 6,
    taleRetellCooldownHours = 48,
    taleTellPartyCooldownMs = 1800000,
    taleIdleMs = 60000,
    taleBeatMs = 5000,
    taleWitnessCorrectChancePercent = 70,
    taleCorrectionRadius = 8,
    taleFadeDays = 60,
    placesSeenLimit = 48,
    -- Body language (SCGestures): short Ext animations and visual-only workouts.
    gesturesEnabled = true,
    idleMovementMinMs = 15000,
    idleMovementMaxMs = 60000,
    gesturesPulseIntervalMs = 1000,
    gestureActorCooldownMs = 90000,
    gesturePartyGapMs = 15000,
    gestureRollWindowMs = 60000,
    gestureLineChancePercent = 35,
    yawnChancePercent = 25,
    yawnCatchChancePercent = 60,
    yawnCatchRadius = 6,
    yawnChainMax = 3,
    yawnPartyCooldownMs = 600000,
    yawnEveningHour = 21,
    yawnMorningHour = 6,
    yawnFatigue = 0.5,
    stretchAfterSitChancePercent = 40,
    stretchDelayMs = 1500,
    sneezeDustyChancePercent = 5,
    sneezeColdChancePercent = 5,
    sneezeColdTemperature = 5,
    sneezeColdWindowMs = 300000,
    workoutSafeMs = 10000,
    workoutMorningStartHour = 6,
    workoutMorningEndHour = 10,
    workoutJoinChancePercent = 30,
    workoutJoinRadius = 10,
    workoutJoinWindowMs = 30000,
    workoutIdleRequestMs = 60000,
    workoutChatterMs = 12000,

    followDistance = 3,
    -- After the leader stops, followers keep formation this long before idle
    -- downtime, opportunistic scavenging or voluntary idle moods may start.
    -- Each companion adds a stable share of the stagger so a group does not
    -- break formation in one beat.
    followSettleMs = 2500,
    followSettleStaggerMs = 1500,
    followFarDistance = 18,
    followRecoveryDistance = 42,
    guardRadius = 5,
    guardChokeHoldRadius = 0.7,
    guardChokeDisengageMs = 2500,
    -- A calm shorter than this between withdrawal signals does not restart
    -- the count above.
    guardChokeCalmMs = 1000,
    -- Long enough for a guard to finish a natural idle/read/repair cycle
    -- between short patrol legs instead of pacing continuously.
    guardPatrolIntervalMs = 30000,
    -- A visible pack is one continuous threat episode, not a fresh discovery
    -- every decision pulse. The actor cooldown also covers brief LOS flicker,
    -- while the group cooldown prevents a full party from reporting one pack.
    threatWarningCooldownMs = 30000,
    threatWarningClearMs = 7000,
    heardThreatWarningCooldownMs = 15000,
    threatWarningGroupCooldownMs = 10000,
    threatWarningSoundRadius = 10,
    sharedAlertMemoryMs = 5000,
    -- SCNativeCompanion deliberately skips IsoPlayer's local visibility pass.
    -- A bounded companion-side scan feeds visible actors into the zombie's own
    -- spotted() logic instead, preserving vanilla target-distance preference.
    zombieTargetScanIntervalMs = 350,
    zombieTargetRadius = 18,
    zombieTargetCloseNoticeRadius = 2.5,
    zombieTargetSwitchAdvantage = 0.75,
    -- A zombie on somebody else is still counted as this companion's threat
    -- unless it is at least this much farther than the switch advantage allows.
    combatEngagedElsewhereMargin = 0.25,
    zombieTargetMaxChecks = 128,
    zombieAttackHoldRadius = 3.0,
    zombieAttackReswingMinMs = 300,
    -- A detached non-local IsoPlayer is absent from the stock local-player
    -- vision loop. Native attack visibility support starts after the ordinary
    -- half-second warning pose. Navigation remains with the game's zombie AI.
    zombieAttackEngageAssistDelayMs = 500,
    zombieAttackNativeStartRadius = 0.72,
    zombieAttackTargetMemoryMs = 1200,
    zombieAttackMaxChecks = 64,
    zombieBiteChance = 0.25,
    zombieBiteDamage = 12,
    zombieScratchDamage = 6,
    -- Three committed attackers pull a companion down, as a crowd drags a
    -- player down; one or two only bite. A pinned companion struggles once a
    -- second, is put back down at most once a second, and cannot be pulled
    -- down again for a few seconds after it gets free.
    -- CB-01: the per-frame attack-continuation service. It walks only pairs a
    -- resolve pass already validated, never the world, so the bound is on how
    -- many companions can be under attack at once. An entry that stops being
    -- refreshed ages out rather than being maintained for ever.
    -- CB-04: how long a successful swing may go without either a victim
    -- processing verdict or a finished bite clip before the mod stops waiting
    -- and reports the processing as unobserved rather than guessing.
    zombieAttackProcessingGraceMs = 900,
    zombieAttackSustainMaxPairs = 24,
    zombieAttackSustainExpiryMs = 1500,
    -- Disableable combat phase tracing. Off in public builds; turn it on for a
    -- playtest to see attack-continuation hiccups in the console.
    combatTraceEnabled = false,
    combatTraceIntervalMs = 2000,
    combatTraceReentryPerSecond = 3,
    zombieGrabThreshold = 3,
    zombieGrabReach = 1.6,
    zombieGrabChance = 0.5,
    zombieGrabTargetGraceMs = 1200,
    zombieGrabAttemptCooldownMs = 500,
    zombieGrabEscapeChance = 0.45,
    zombieGrabEscapeIntervalMs = 1000,
    zombieGrabMinDurationMs = 1500,
    zombieGrabGraceMs = 6000,
    zombieGrabPinRefreshMs = 1000,
    -- CB-07: how long a pinned companion may be held on the strength of an
    -- incomplete observation before an unconfirmed absence is allowed to free
    -- them anyway. Uncertainty must never sustain a pin indefinitely.
    zombieGrabEvidenceGraceMs = 2500,
    zombieGrabRecoverMs = 4000,
    zombieGrabDragIntervalMs = 900,
    zombieGrabBiteChance = 0.5,
    sharedAlertCloseRadius = 8,
    formationSeparation = 1.25,
    formationArrivalDistance = 0.9,
    formationReleaseDistance = 1.55,
    formationPredictionMs = 250,
    formationPredictionMaxDistance = 1.25,
    formationTargetHysteresisDistance = 1.1,
    rearScanIntervalMs = 30000,
    rearScanTravelTiles = 6,
    rearScanHoldMs = 350,
    rearGuardRefreshMs = 2200,
    positioningReservationMs = 650,
    conversationPreferredDistance = 1.65,
    conversationMinimumDistance = 1.2,
    conversationMaximumDistance = 2.8,
    conversationCompanionSpacing = 1.15,
    conversationHoldMs = 5000,
    downtimeIntervalMs = 1500,
    downtimeSafeMs = 5000,
    -- How long a resident tries to reach the bedroom light switch before bed.
    downtimeLightSwitchMs = 12000,
    downtimeReservationMs = 30000,
    downtimeActivityMs = 6000,
    downtimeFloorRestMs = 12000,
    -- Followers stay attentive during short indoor stops. Camp leisure and
    -- passenger reading keep their own timing.
    followSitDelayMs = 15000,
    followSitDurationMs = 15000,
    followSitCooldownMs = 180000,
    followSitRecoveryMaximumMs = 60000,
    -- Vanilla seat/bed actions wait for turning without a deadline. Companion
    -- facing can legitimately remain in a deferred turn state, so begin the
    -- final furniture animation after this bounded alignment attempt.
    furnitureTurnTimeoutMs = 1500,
    downtimeFurnitureFailureCooldownMs = 60000,
    downtimeFurnitureRadius = 8,
    downtimeFurnitureSquareBudget = 200,
    ambientRepeatCooldownMs = 60000,
    -- Idle residents may borrow one real, non-reserved literature item from a
    -- nearby marked camp storage. The exact item is returned on every terminal
    -- path; all scans are bounded.
    campReadingStorageRadius = 8,
    campReadingStorageBudget = 8,
    campReadingItemBudget = 120,
    -- Studying a zombie corpse: rare, only after a long quiet spell, once per
    -- body, bounded per companion and for the whole party.
    downtimeStudyRadius = 6,
    downtimeStudyChancePercent = 18,
    downtimeStudyRollWindowMs = 90000,
    downtimeStudySafeMs = 20000,
    downtimeStudyActorCooldownMs = 900000,
    downtimeStudyPartyCooldownMs = 240000,
    downtimeStudyMs = 7000,
    downtimeStudyLineGapMs = 2600,
    downtimeStudyCloserPercent = 75,
    -- Paying respects: a quiet moment at a body, by temperament.
    respectChancePercent = 10,
    respectStressLimit = 72,
    respectAfterFightMs = 120000,
    respectPartyCooldownMs = 1200000,
    respectActorCooldownMs = 2700000,
    respectReactionPercent = 30,
    respectReactionRadius = 8,
    downtimeRespectMs = 6000,
    downtimeStudyFreshHours = 12,
    downtimeStudyOldHours = 96,
    ambientDialoguePulseMs = 5000,
    ambientDialogueActorCooldownMs = 90000,
    ambientDialogueGroupCooldownMs = 30000,
    ambientDialogueDistance = 10,
    companionNameLabels = true,
    companionNameLabelDistance = 20,
    companionNameLabelHeadClearance = 120,
    -- Fixed UI-pixel gap above the native bottom edge of the overhead name.
    companionNameLabelOffsetY = 2,
    -- Vanilla overhead chat fades too quickly for full companion sentences.
    -- Use real-time, length-aware display targets; the native companion keeps
    -- the actor-owned line alive without routing speech through the player.
    dialogueDisplayMinMs = 8000,
    dialogueDisplayBaseMs = 5000,
    dialogueDisplayPerCharacterMs = 70,
    dialogueDisplayMaxMs = 15000,
    lastWordsHealthThreshold = 15,
    lastWordsRecoveryThreshold = 35,
    lastWordsTurningThreshold = 97,
    lastWordsZombieMemoryMs = 12000,
    lastWordsPinnedCooldownMs = 30000,
    lastWordsFinalRepeatGuardMs = 6000,
    lastWordsDeathDelayMs = 3000,
    workReservationMs = 45000,
    workApproachTimeoutMs = 90000,
    interactionOrderTimeoutMs = 60000,
    decisionHysteresis = 8,
    decisionMinStateMs = 900,
    -- A tactical safety hold that combat cannot resolve (a zombie visible behind
    -- a tall fence) releases a follower to its leader once no threat is
    -- immediate, the hold has lasted this long, and the leader is farther than
    -- followDistance plus this leash distance in tiles.
    decisionSafetyHoldLeashMs = 4000,
    decisionSafetyHoldLeashDistance = 4,
    -- After combat finds nothing it may engage, a follower facing only
    -- distant threats ranks Follow above combat for this long.
    combatNoTargetFollowMs = 1500,
    -- How long a "nothing I may engage" combat verdict lets stationary work
    -- and downtime carry on with that threat still in view.
    combatNoTargetToleranceMs = 10000,
    -- A failed or cancelled logistics move (pack, wear, deposit, drop) is not
    -- proposed again before this backoff, doubling per failure up to the cap.
    logisticsFailureCooldownMs = 30000,
    logisticsFailureMaxCooldownMs = 600000,
    relationshipObservationIntervalMs = 1000,
    -- Player hits fade after this many game hours without another one, so
    -- occasional accidents cannot add up to hostility over weeks of play.
    playerStrikeMemoryGameHours = 6,
    -- Living-survivor simulation uses world age for emotional time and the
    -- existing scheduler for CPU cadence. Major incidents are deliberately
    -- rare, causal and interruptible by every survival-critical decision.
    communityPulseIntervalMs = 1000,
    mindSampleGameMinutes = 10,
    mindThoughtLimit = 12,
    mindHistoryLimit = 96,
    mindPairLimit = 64,
    mindPairMemoryLimit = 8,
    mindMinorStress = 55,
    mindMajorStress = 82,
    mindCriticalGameMinutes = 30,
    mindMinorCooldownGameHours = 6,
    mindMajorCooldownGameHours = 96,
    mindGroupCooldownGameHours = 60,
    mindJoyMorale = 82,
    mindJoyMaximumStress = 25,
    mindJoySustainGameHours = 2,
    mindJoyCooldownGameHours = 36,
    mindJoyDurationGameHours = 6,
    mindBoredGameMinutes = 45,
    mindPurposeCooldownGameHours = 2,
    mindSupplyRunAgeGameHours = 48,
    mindSupplyRequestCooldownGameHours = 24,
    mindSupplyPromiseGameHours = 24,
    mindDetailedRadius = 40,
    mindSocialRadius = 10,
    mindRestlessRoutePoints = 4,
    mindRestlessRouteRadius = 6,
    mindEpisodeActionTimeoutMs = 12000,
    mindShutdownGameHours = 4,
    mindShutdownSupportGameMinutes = 15,
    griefMemoryLimit = 8,
    griefDeathHistoryLimit = 32,
    griefAcuteMinHours = 18,
    griefAcuteMaxHours = 72,
    griefRecoveryMinDays = 5,
    griefRecoveryMaxDays = 18,
    griefReactionDelayGameMinutes = 12,
    griefPauseGameMinutes = 25,
    objectiveAuditIntervalMs = 5000,
    objectiveCooldownMs = 21600000,
    maxObjectiveHistory = 8,
    maxJournalMemories = 12,
    personalityDecisionModifierCap = 8,
    personalityOverrunModifierCap = 4,
    personalityDowntimeModifierCap = 6,
    objectiveDecisionModifierCap = 4,
    objectiveActivityModifierCap = 6,
    objectiveItemModifierCap = 12,

    -- Companions advance their native hunger/thirst stats at one third of the
    -- player's rate; the native non-local update skips both increases.
    needsRateMultiplier = 0.3333333333333333,
    needsRateSampleMs = 1000,
    needsNaturalDeltaLimit = 1.0,
    needsHungerThreshold = 0.70,
    needsHungerSerious = 0.80,
    needsFollowPauseMs = 15000,
    needsFollowSourceRadius = 6,
    needsHungerEmergency = 0.82,
    needsThirstThreshold = 0.48,
    needsThirstSerious = 0.62,
    needsThirstEmergency = 0.75,
    needsFatigueThreshold = 0.50,
    sleepFatigueThreshold = 0.30,
    needsFatigueSerious = 0.68,
    needsFatigueEmergency = 0.82,
    needsSpeechActorCooldownMs = 120000,
    needsSpeechQuietMs = 15000,
    needsWaterSourceRadius = 12,
    needsWaterSquareBudget = 180,

    -- Camp storage is marked base storage inside the base and, away from it,
    -- containers the local player has opened; unseen world loot never is.
    campStorageRadius = 24,
    campStorageSquareBudget = 220,
    campStorageItemBudget = 80,
    campStorageReservationMs = 20000,

    -- Bounded Base Life state keeps per-pulse work and long-world saves predictable.
    baseDefaultAreaRadius = 12,
    baseLayoutLegendX = 90,
    baseLayoutLegendY = 160,
    baseMaxZones = 24,
    baseMaxStorages = 32,
    baseMaxMaintenanceTargets = 64,
    baseMaxJobs = 64,
    baseHistoryLimit = 96,
    baseJobLeaseMs = 45000,
    baseJobRetryMs = 10000,
    baseJobRetryStepMs = 60000,
    -- Initial failures back off to the cap. Safe blocked camp work then gets
    -- one attempt every few minutes, retaining its saved failure count and
    -- deadline. The player's Retry is still immediate.
    baseJobRetryMaxMs = 600000,
    baseAuditIntervalMs = 2000,
    baseGuardPatrolIntervalMs = 30000,
    baseGuardShiftMs = 180000,
    -- Camp alarm (SCBaseAlert): how near the camp a zombie must be, how many
    -- make a stand-to or a fall-back, how far a call carries, and how long
    -- each part of a response may last.
    baseAlertEnabled = true,
    baseAlertContactMargin = 8,
    baseAlertStandToCount = 3,
    baseAlertFallBackCount = 8,
    baseAlertCallRadius = 10,
    baseAlertShoutRadius = 20,
    baseAlertSleepHearing = 0.5,
    baseAlertRelayHops = 1,
    baseAlertContactBackups = 1,
    baseAlertRotationResponders = 2,
    baseAlertQuietSoundRadius = 5,
    baseAlertShoutSoundRadius = 20,
    baseAlertSlotDistance = 2.5,
    baseAlertArrivalRadius = 3.5,
    baseAlertRespondDeadlineMs = 60000,
    baseAlertHoldMs = 60000,
    baseAlertWatchMs = 45000,
    baseAlertStandToMs = 120000,
    baseAlertClearContactMs = 30000,
    baseAlertClearMs = 60000,
    baseAlertMaxMs = 600000,
    baseAlertTimeoutCooldownMs = 300000,
    baseAlertWakeCooldownMs = 600000,
    baseAlertGrogMinMs = 3000,
    baseAlertGrogSpreadMs = 3000,
    -- A lone watcher at a contact wakes the nearest sleeper by hand.
    baseAlertShakeRadius = 30,
    baseAlertShakeDelayMs = 4000,
    baseAlertShakeDeadlineMs = 30000,
    baseOperationsAuditIntervalMs = 10000,
    baseOperationsStorageItemBudget = 160,

    -- Continuous farming uses the same bounded outside-work band as lumber.
    -- Audits inspect only a small slice; native timed actions own all effects.
    farmMaximumTiles = 256,
    farmScanSquaresPerSlice = 16,
    farmReceiptLimit = 128,
    farmRecoveryPerPulse = 4,
    farmActionMaxMs = 120000,
    farmCarrierLostMs = 120000,
    farmSpeechGroupCooldownMs = 12000,
    farmDayStartHour = 6,
    farmDayEndHour = 21,
    farmFarmerDurationMultiplier = 0.60,
    farmSeedSpareReserve = 2,
    farmWaterBuffer = 20,

    -- Chickens share the farm lane; unaccepted irreversible operations stay off.
    animalWorkEnabled = 1,
    animalFeedLowPercent = 25,
    animalFeedHighPercent = 90,
    animalHutchReservePercent = 10,
    animalSecondRoosterHens = 12,
    animalFeedHorizonDays = 3,
    animalDuskGraceMinutes = 60,
    animalBreedingEnabled = 0,
    animalCullEnabled = 0,
    animalCloseEnabled = 1,
    animalCleanEnabled = 1,
    animalCullPerZonePerDay = 1,
    animalMaxZones = 8,
    animalAuditAnimalBudget = 32,
    -- Native cattle care and exact milk delivery are verified on 42.22.2.
    animalCattleEnabled = 1,
    animalCattleZoneMaxTiles = 1024,
    animalWaterTripsPerJob = 2,
    animalMilkEnabled = 1,
    animalMilkStartPercent = 50,
    animalMilkCalfStartPercent = 70,
    animalMilkCalfReservePercent = 40,
    animalMilkUrgentPercent = 80,
    animalMilkMaxStressPercent = 40,
    -- Native 42.22.2 sheep/milk/wool acceptance: 2026-11-11.
    animalSheepEnabled = 1,
    animalSheepMilkEnabled = 1,
    animalShearEnabled = 1,
    animalShearStartPercent = 80,
    animalShearMaxStressPercent = 40,
    animalSheepZoneMaxTiles = 1024,

    -- WP01 gathering stays finite, camp-local, and shares the existing scheduler.
    workMaximumOrders = 8,
    workOrderRecordLimit = 32,
    workMaximumWorkersPerOrder = 2,
    workGatherMaximumTiles = 256,
    workGatherSquaresPerSlice = 16,
    workGatherObjectsPerSlice = 32,
    workGatherCandidateCooldownMs = 15000,
    workGatherCandidateMaxAttempts = 3,
    workRecoveryPerPulse = 2,
    workRecoveryMaxEntries = 32,
    workRecoveryMaxAttempts = 8,
    workRecoveryRetryBaseMs = 500,
    workRecoveryRetryMaximumMs = 5000,
    -- Transactional ownership scans are distinct from routine AI inventory
    -- browsing and must cover realistic bulk storage containers.
    workRecoveryInventoryScanLimit = 4096,
    workInteractionSettleMs = 250,

    -- Base production (fell trees, saw planks, dig graves, bury the dead)
    -- shares base jobs and runs only verified vanilla timed actions. Scans,
    -- attempts, action time, rest and speech are all bounded.
    productionMaximumOrders = 6,
    productionOrderRecordLimit = 16,
    productionLumberMaximumTiles = 256,
    -- Lumber areas may lie up to this many tiles beyond the camp boundary.
    -- Lumber work may path across that band; outside the camp, new felling
    -- pauses between the night hours below.
    productionLumberReach = 30,
    productionLumberNightStartHour = 21,
    productionLumberNightEndHour = 6,
    productionBurialMaximumTiles = 128,
    -- Pyre (burn site) safety and body handling. Burning starts a real fire,
    -- so a pyre is small, outdoors and clear of anything that can carry it.
    -- Grass is allowed by default; set productionPyreRejectGrass to demand a
    -- bare or paved pyre after in-game fire spread proves grass unsafe.
    productionPyreMaximumTiles = 9,
    productionPyreClearance = 2,
    productionPyreStructureDistance = 4,
    productionPyreRejectGrass = false,
    productionBurnWatchMaxMs = 240000,
    productionBurnIgniteVerifyMs = 6000,
    productionBurnFireSpreadMargin = 1,
    productionCorpseDragStartMs = 4000,
    -- A drag gives up when it reaches no new tile for the stall time. The
    -- timeout is only the outer bound for a slow, steady multi-door haul.
    productionCorpseDragStallMs = 20000,
    productionCorpseDragTimeoutMs = 300000,
    -- Which side of a body the hauler grabs it from: a bounded route survey
    -- from the body to its destination, run in slices.
    productionCorpseDepartureNodeBudget = 900,
    productionCorpseDepartureNodeQuota = 64,
    -- A stalled drag may put the body out of one nearby open or broken
    -- window, then pick it up outside. The search looks at a slice of
    -- tiles per update. Upstairs, where a drag cannot take the stairs, the
    -- window must open over a clear drop to the grave or pyre floor; a body
    -- that falls takes longer to settle.
    productionCorpseWindowRadius = 6,
    productionCorpseWindowScanSquares = 32,
    productionCorpseWindowDragMs = 30000,
    productionCorpseWindowThrows = 1,
    productionCorpseThrowVerifyMs = 4000,
    productionCorpseFallVerifyMs = 10000,
    -- How far ahead of a hauler's feet the body it drags rests (measured
    -- live), and how far inside a tile it must be to count as over it.
    productionCorpseDragLead = 0.33,
    -- How close a hauler steps to a body before taking hold, and for how
    -- long it tries.
    productionCorpseGrabReach = 0.85,
    productionCorpseGrabStepMs = 3000,
    productionCorpseTileMargin = 0.15,
    -- A throw that left the body indoors may be tried this many times more.
    productionCorpseThrowRetries = 1,
    productionCorpseOutdoorDropMs = 30000,
    productionCorpseHaulRefusedMs = 600000,
    productionCorpseDropVerifyMs = 4000,
    productionCorpsePlacementAttempts = 2,
    productionCorpseScanSquaresPerSlice = 48,
    productionBurnCreditMs = 20000,
    productionPyreWatchDistance = 3,
    productionPyreBystanderDistance = 2,
    productionScanSquaresPerSlice = 16,
    productionCandidateCooldownMs = 20000,
    productionCandidateMaxAttempts = 3,
    productionMinimumTreeSize = 2,
    productionChopStallMs = 6000,
    productionChopFallbackHitMs = 1500,
    productionChopMaxMs = 180000,
    productionActionMaxMs = 120000,
    productionRetryBaseMs = 750,
    productionRestMaxMs = 60000,
    productionLoudThreatRadius = 20,
    productionBurialBodyRadius = 2,
    -- Bounded recursive look inside a corpse before an irreversible disposal.
    productionDisposalScanBudget = 256,
    productionSpeechGroupCooldownMs = 12000,
    burialAmenChancePercent = 50,
    burialAmenDistance = 8,
    burialGallowsBias = 0,

    -- Private diaries. A persisted minority of recruited companions write short
    -- first-person entries about verified experiences during safe downtime:
    -- at most one per in-game day, normally every 16-60 game hours, sooner
    -- (but not before 6 hours) for a major event. All state is bounded.
    diaryEnabled = true,
    diaryWriterChancePercent = 35,
    diaryPulseIntervalMs = 2000,
    diaryWriteCheckIntervalMs = 30000,
    diaryWriteDurationMs = 6000,
    diaryMaxWriters = 64,
    diaryMaxCandidates = 8,
    diaryMaxAnchors = 6,
    diaryReceiptLimit = 48,
    diaryMaxEntries = 60,
    diaryMinGapHours = 16,
    diaryMaxGapHours = 60,
    diaryMajorGapHours = 6,
    diaryMajorImportance = 85,
    diaryCandidateMaxAgeHours = 120,
    diaryBookCreateMaxAttempts = 3,
    diaryTrustSustainHours = 24,
    diaryScratchMemoryHours = 96,
    -- A quiet-day page is only considered after this long without an entry,
    -- and then only on about half of the days.
    diaryQuietAfterHours = 40,
    diaryQuietChancePercent = 50,
    -- Apparent (felt) Knox fever tiers. Hidden infection is never read.
    diarySymptomsEarlyLevel = 20,
    diarySymptomsMidLevel = 45,
    diarySymptomsLateLevel = 75,

    -- Bites start a social incident. Evidence and deliberation advance slowly,
    -- with an additional delay before any irreversible outcome is eligible.
    infectionCrisisIntervalMs = 500,
    infectionCrisisSafeDelayMs = 10000,
    infectionCrisisDeliberationMs = 12000,
    -- How long a resolved quarantine/exile may spend walking to its
    -- destination before the outcome counts as carried out anyway. An
    -- unreachable quarantine tile must never hold a companion in crisis
    -- behaviour for the rest of the session.
    crisisOutcomeTimeoutMs = 120000,
    infectionCrisisHistoryLimit = 96,
    infectionCrisisEvidenceLimit = 32,
    infectionCrisisMaxRecords = 32,
    -- Every crisis limit feeds the export budget the module derives from them,
    -- so a document the mod can write is always one it can save and load back.
    -- Observations are additionally bounded by age, because a row is written
    -- for every actor assessed and nothing else would ever remove them.
    infectionCrisisParticipantLimit = 24,
    infectionCrisisObservationLimit = 64,
    infectionCrisisObservationTtlMs = 1800000,
    -- Crisis conversations: bystanders walk over and take turns; a bitten
    -- companion may first confide in the one it trusts most.
    crisisGatherRadius = 20,
    crisisTalkDistance = 2.2,
    crisisGatherTimeoutMs = 20000,
    crisisTurnGapMs = 3500,
    crisisReplyDelayMs = 2500,
    crisisConfideTrust = 40,
    crisisConfideRadius = 25,
    crisisConfideTimeoutMs = 45000,
    crisisConfideReplyMs = 3000,
    crisisConfessPauseMs = 4000,
    -- The bitten companion's fear as the infection takes hold.
    crisisFearFirstDelayMs = 20000,
    crisisFearIntervalMs = 150000,
    crisisFearLateIntervalMs = 90000,
    crisisFearMidLevel = 40,
    crisisFearLateLevel = 75,
    crisisFearVisibleLevel = 55,

    dangerSignalMaxDistance = 10,
    dangerSignalImmediateRadius = 4,
    dangerSignalMaxThreatDistance = 12,
    -- Let a visible warning gesture read clearly before ordinary follow/path
    -- input resumes. Immediate danger, vehicles, and new orders still interrupt.
    dangerSignalHoldMs = 900,

    debugSpawnEnabled = false,
    debugSpawnIntervalMs = 60000,
    -- Private playtest encounters are deliberately close and may use a visible
    -- square when open terrain offers no unseen candidate. Production spawn
    -- distance and visibility rules remain independent below.
    debugSpawnMinDistance = 8,
    debugSpawnMaxDistance = 15,
    debugDiscoveryDistance = 6,
    productionEncounterEnabled = true,
    productionSpawnCheckIntervalMs = 5000,
    productionSpawnInitialDelayMs = 60000,
    productionSpawnCooldownMs = 300000,
    maxNeutralEncounters = 1,
    spawnMinDistance = 50,
    spawnMaxDistance = 110,
    spawnSampleCount = 48,
    spawnLocalSafetyRadius = 3,
    firstMeetingEnabled = true,
    spawnMaxNearbyZombies = 2,
    -- Runtime loops remain bounded, but a player may field ten companions and
    -- still retain headroom for neutral encounters and base residents.
    maxCompanions = 16,

    -- Persistent survivor factions. Production checks are cheap and bounded;
    -- the seven-day gate is measured in world age, not real-time scheduler
    -- ticks. Debug tools call the same validated house/spawn pipeline manually.
    factionEnabled = true,
    factionPulseIntervalMs = 1000,
    factionProductionCheckIntervalMs = 30000,
    factionFirstEligibleDay = 7,
    -- Faction locations name the nearest map street within this many tiles.
    factionStreetMaxDistance = 300,
    -- The expedition picker includes map-derived nearby buildings by default.
    -- A sandbox option can restrict it to interiors actually seen by the player.
    expeditionDestinationScope = "all_nearby",
    expeditionDestinationRadius = 200,
    expeditionFishingRadius = 1000,
    expeditionRoadRoutingEnabled = true,
    factionSpawnCooldownDays = 7,
    factionDailySpawnChancePercent = 8,
    factionMaxHouseholds = 3,
    factionMinHouseDistance = 300,
    factionHouseSpacing = 120,
    banditHouseSpacing = 100,
    -- Debug spawns only stay clear of an existing faction's house and its
    -- immediate neighbours; their search reaches just 55 tiles.
    debugFactionMinHouseDistance = 16,
    factionSpawnMinDistance = 35,
    factionSpawnMaxDistance = 90,
    factionHouseSampleBudget = 96,
    factionMemberMin = 1,
    factionMemberMax = 3,
    -- Authored strangers share the faction actor budget, but have their own
    -- encounter cadence and never consume the ordinary household cap.
    oddballsEnabled = true,
    oddballEncounterDays = 3,
    -- Zero-based world days: 24 elapsed world hours; the second day.
    oddballFirstEligibleDay = 1,
    oddballMaxActive = 2,
    oddballScanIntervalMs = 30000,
    oddballScanSampleBudget = 96,
    oddballGoreCloakHours = 18,
    -- Rain accelerates the loss of Red's gore disguise.
    oddballGoreRainMultiplier = 4,
    oddballPoseRevealDistance = 2,
    oddballPoseStepCooldownMs = 4000,
    oddballPoseWatchAngle = 60,
    oddballLorettaRescueHours = 72,
    oddballLorettaDarrenRadius = 20,
    oddballLorettaThirst = 0.8,
    oddballLorettaHunger = 0.6,
    oddballBackseatRemarkMs = 90000,
    oddballBackseatSpeedKmh = 80,
    oddballBackseatBrakeKmh = 30,
    oddballMilliGuardReleaseTiles = 12,
    oddballMilliStartleTiles = 3,
    oddballMilliPetTalkMs = 20000,
    oddballMilliTeaCooldownHours = 24,
    oddballMilliReimbursement = 5,
    oddballMilliToysMin = 5,
    oddballMilliToysMax = 8,
    -- Hostile camps use a separate production roll so peaceful households do
    -- not starve them (or vice versa). Their patrol and contact memories remain
    -- local, bounded and driven by confirmed sight or registered sound.
    banditFactionEnabled = true,
    banditFactionFirstEligibleDay = 4,
    banditFactionSpawnCooldownDays = 10,
    banditFactionDailySpawnChancePercent = 10,
    banditFactionMaxCamps = 3,
    banditFactionSpawnMinDistance = 55,
    banditFactionSpawnMaxDistance = 90,
    banditFactionAwarenessRadius = 24,
    banditFactionLastSeenMs = 6000,
    banditFactionHeardMemoryMs = 8000,
    banditFactionChallengeMs = 3000,
    banditFactionPursuitLeash = 24,
    banditFactionFirearmMaxRange = 8,
    banditFactionPatrolIntervalHours = 2,
    banditFactionPatrolMinRadius = 8,
    banditFactionPatrolMaxRadius = 24,
    factionWarningOuterRadius = 18,
    factionWarningInnerRadius = 10,
    factionPursuitLeash = 15,
    factionBarkCooldownMs = 20000,
    factionHibernationDistance = 120,
    factionWakeDistance = 100,
    factionBarricadeFirstPassPlanks = 2,
    factionBarricadeFinalPlanks = 4,
    factionTrespassForgivenessDays = 3,
    factionOffenseForgivenessDays = 7,
    factionTradeDistance = 6,
    -- Large modded player inventories remain bounded but must not hide contract
    -- goods merely because they occur after the ordinary companion scan cap.
    factionTradeInventoryScanLimit = 4096,
    -- 0.17 faction life remains group-bounded: one inventory audit per world
    -- hour, one deterministic crisis roll per six hours, and one actor-facing
    -- life update every few seconds regardless of frame rate.
    factionLifePulseIntervalMs = 2500,
    factionResourceAuditHours = 1,
    factionRepresentativeApproachRadius = 26,
    factionCrisisCheckHours = 6,
    factionCrisisCooldownHours = 72,
    factionCrisisChancePercent = 4,
    factionRumourMinDistance = 45,
    factionRumourMaxDistance = 120,
    -- 0.18 Social Contracts stays deliberately household-bounded: one live
    -- promise, short guest invitations, and infrequent social-state updates.
    factionContractPulseIntervalMs = 2500,
    factionContractDeadlineHours = 48,
    factionContractCooldownHours = 24,
    factionContractThreatRadius = 18,
    factionContractThreatMinLoadedSquares = 64,
    factionContractTargetDistance = 24,
    factionQuestTargetMinDistance = 28,
    factionQuestTargetMaxDistance = 85,
    factionQuestHouseSampleBudget = 112,
    factionQuestHordeActivationRadius = 32,
    factionQuestHordeMinSize = 8,
    factionQuestHordeMaxSize = 14,
    factionQuestInventoryScanLimit = 4096,
    factionContractMemoryLimit = 64,
    factionContractHistoryLimit = 32,
    factionContractPromiseLimit = 24,
    factionNotificationLimit = 24,
    factionNotificationFlagLimit = 96,
    factionGuestAccessHours = 12,
    factionPrivateContactRadius = 14,
    -- A household may lend one named resident for a real field trial after
    -- sustained trust. The actor is never cloned; the same persistent record
    -- changes affiliation transactionally and can return home.
    factionRecruitmentEnabled = true,
    factionRecruitmentContractsRequired = 2,
    factionRecruitmentTrialMinHours = 6,
    factionRecruitmentTrialMaxHours = 24,
    factionRecruitmentExtensionHours = 12,
    factionRecruitmentCooldownHours = 72,
    -- The faction-world layer is deliberately slow and bounded. It creates
    -- social consequences and news, never off-screen actor deaths or damage.
    factionWorldEventIntervalHours = 24,
    factionWorldRelationLimit = 8128,
    factionWorldNewsLimit = 48,

    restoreIntervalMs = 5000,
    restorePerPulse = 2,
    restoreMaximumBackoffMs = 300000,
    restoreMaximumAttempts = 6,
    persistenceMaxDocumentEntries = 2000000,
    maxInventoryItems = 256,
    -- Persistence has a separate, larger budget than ordinary AI inventory
    -- scans.  Reaching either bound aborts the save transaction instead of
    -- silently dropping possessions.
    persistenceMaxInventoryItems = 2048,
    persistenceMaxInventoryDepth = 12,
    persistenceMaxItemModDataEntries = 256,
    maxMemories = 64,
    storyMemoryEntryLimit = 8192,
    addonScenePulseMs = 250,
    addonSceneStartPersonRange = 12,
    addonSceneEndPersonRange = 16,
    addonSceneStartPlayerRange = 20,
    addonSceneEndPlayerRange = 30,
    addonScenePaceBaseMs = 1500,
    addonScenePaceByteMs = 60,
    addonScenePaceMinMs = 2500,
    addonScenePaceMaxMs = 7000,
    -- Longer than any line stays up (dialogueDisplayMaxMs).
    addonSceneSettleMs = 4000,
    addonSceneBeatWaitMs = 20000,
    addonSceneEmoteWaitMs = 3000,
    maxDowntimeFacts = 32,
    maxVehicleLookup = 128,

    defaultOrder = "follow",
    defaultFollowDistance = 3,
    defaultScavenge = true,
    defaultCombatStance = "defensive",
    defaultCombatDoctrine = "close_defense",
    defaultWeaponPriority = "best",
    defaultRideWithPlayer = true,

    uiPanelOpacity = 0.66,

    -- Private-test escape hatch only. Staging rejects a true value.
    experimentalNpcPlayerActor = false,
}

local aliases = {
    runtime = {
        frameBudgetMs = "frameBudgetMs",
        circuitBreakerErrors = "circuitBreakerErrors",
        -- Temporary read alias for older add-ons; one canonical value remains.
        circuitBreakerFailures = "circuitBreakerErrors",
        circuitBreakerResetMs = "circuitBreakerResetMs",
        diagnosticCooldownMs = "diagnosticCooldownMs",
        disabledNoticeCooldownMs = "disabledNoticeCooldownMs",
        maxIntentLength = "maxIntentLength",
        actionHistoryLimit = "actionHistoryLimit",
        actionRetryBaseMs = "actionRetryBaseMs",
        actionRetrySecondMs = "actionRetrySecondMs",
        actionRetryThirdMs = "actionRetryThirdMs",
        actionRetryMaximumMs = "actionRetryMaximumMs",
        actionRetryMaxAttempts = "actionRetryMaxAttempts",
    },
    rates = {
        movementMs = "movementIntervalMs",
        combatMs = "combatDecisionIntervalMs",
        navigationMs = "followIntervalMs",
        perceptionMs = "perceptionIntervalMs",
        slowMs = "slowIntervalMs",
        persistenceMs = "persistenceIntervalMs",
    },
    movement = {
        walkDistance = "walkDistance",
        runDistance = "runDistance",
        sneakDistance = "sneakDistance",
        soundDelta = "movementSoundDelta",
        turnBeforeMoveDot = "movementTurnBeforeMoveDot",
    },
    vehicle = {
        boardRangeSquared = "vehicleBoardRangeSquared",
        boardMaxSpeedKph = "vehicleBoardMaxSpeedKph",
        approachRadius = "vehicleApproachRadius",
    },
    spawn = {
        debugEnabled = "debugSpawnEnabled",
        debugIntervalMs = "debugSpawnIntervalMs",
        debugMinDistance = "debugSpawnMinDistance",
        debugMaxDistance = "debugSpawnMaxDistance",
        debugDiscoveryDistance = "debugDiscoveryDistance",
        productionEnabled = "productionEncounterEnabled",
        productionCheckMs = "productionSpawnCheckIntervalMs",
        productionInitialDelayMs = "productionSpawnInitialDelayMs",
        productionCooldownMs = "productionSpawnCooldownMs",
        maxNeutralEncounters = "maxNeutralEncounters",
        minDistance = "spawnMinDistance",
        maxDistance = "spawnMaxDistance",
        sampleCount = "spawnSampleCount",
        localSafetyRadius = "spawnLocalSafetyRadius",
        maxNearbyZombies = "spawnMaxNearbyZombies",
        maxCompanions = "maxCompanions",
    },
    factions = {
        enabled = "factionEnabled",
        pulseMs = "factionPulseIntervalMs",
        productionCheckMs = "factionProductionCheckIntervalMs",
        firstEligibleDay = "factionFirstEligibleDay",
        cooldownDays = "factionSpawnCooldownDays",
        dailyChancePercent = "factionDailySpawnChancePercent",
        maxHouseholds = "factionMaxHouseholds",
        minHouseDistance = "factionMinHouseDistance",
        spawnMinDistance = "factionSpawnMinDistance",
        spawnMaxDistance = "factionSpawnMaxDistance",
        sampleBudget = "factionHouseSampleBudget",
        memberMin = "factionMemberMin",
        memberMax = "factionMemberMax",
        banditsEnabled = "banditFactionEnabled",
        banditFirstEligibleDay = "banditFactionFirstEligibleDay",
        banditCooldownDays = "banditFactionSpawnCooldownDays",
        banditDailyChancePercent = "banditFactionDailySpawnChancePercent",
        maxBanditCamps = "banditFactionMaxCamps",
        banditSpawnMinDistance = "banditFactionSpawnMinDistance",
        banditSpawnMaxDistance = "banditFactionSpawnMaxDistance",
        banditAwarenessRadius = "banditFactionAwarenessRadius",
        banditLastSeenMs = "banditFactionLastSeenMs",
        banditHeardMemoryMs = "banditFactionHeardMemoryMs",
        banditChallengeMs = "banditFactionChallengeMs",
        banditPursuitLeash = "banditFactionPursuitLeash",
        banditFirearmMaxRange = "banditFactionFirearmMaxRange",
        banditPatrolIntervalHours = "banditFactionPatrolIntervalHours",
        banditPatrolMinRadius = "banditFactionPatrolMinRadius",
        banditPatrolMaxRadius = "banditFactionPatrolMaxRadius",
        warningOuterRadius = "factionWarningOuterRadius",
        warningInnerRadius = "factionWarningInnerRadius",
        pursuitLeash = "factionPursuitLeash",
        barkCooldownMs = "factionBarkCooldownMs",
        hibernationDistance = "factionHibernationDistance",
        wakeDistance = "factionWakeDistance",
        firstPassPlanks = "factionBarricadeFirstPassPlanks",
        finalPlanks = "factionBarricadeFinalPlanks",
        trespassForgivenessDays = "factionTrespassForgivenessDays",
        offenseForgivenessDays = "factionOffenseForgivenessDays",
        tradeDistance = "factionTradeDistance",
        tradeInventoryScanLimit = "factionTradeInventoryScanLimit",
        lifePulseMs = "factionLifePulseIntervalMs",
        resourceAuditHours = "factionResourceAuditHours",
        representativeRadius = "factionRepresentativeApproachRadius",
        crisisCheckHours = "factionCrisisCheckHours",
        crisisCooldownHours = "factionCrisisCooldownHours",
        crisisChancePercent = "factionCrisisChancePercent",
        rumourMinDistance = "factionRumourMinDistance",
        rumourMaxDistance = "factionRumourMaxDistance",
        contractPulseMs = "factionContractPulseIntervalMs",
        contractDeadlineHours = "factionContractDeadlineHours",
        contractCooldownHours = "factionContractCooldownHours",
        contractThreatRadius = "factionContractThreatRadius",
        contractThreatMinLoadedSquares = "factionContractThreatMinLoadedSquares",
        contractTargetDistance = "factionContractTargetDistance",
        contractMemoryLimit = "factionContractMemoryLimit",
        contractHistoryLimit = "factionContractHistoryLimit",
        contractPromiseLimit = "factionContractPromiseLimit",
        notificationLimit = "factionNotificationLimit",
        notificationFlagLimit = "factionNotificationFlagLimit",
        guestAccessHours = "factionGuestAccessHours",
        privateContactRadius = "factionPrivateContactRadius",
        recruitmentEnabled = "factionRecruitmentEnabled",
        recruitmentContractsRequired = "factionRecruitmentContractsRequired",
        recruitmentTrialMinHours = "factionRecruitmentTrialMinHours",
        recruitmentTrialMaxHours = "factionRecruitmentTrialMaxHours",
        recruitmentExtensionHours = "factionRecruitmentExtensionHours",
        recruitmentCooldownHours = "factionRecruitmentCooldownHours",
        worldEventIntervalHours = "factionWorldEventIntervalHours",
        worldRelationLimit = "factionWorldRelationLimit",
        worldNewsLimit = "factionWorldNewsLimit",
    },
    persistence = {
        restoreIntervalMs = "restoreIntervalMs",
        restorePerPulse = "restorePerPulse",
        restoreMaximumBackoffMs = "restoreMaximumBackoffMs",
        restoreMaximumAttempts = "restoreMaximumAttempts",
        maxDocumentEntries = "persistenceMaxDocumentEntries",
        maxInventoryItems = "maxInventoryItems",
        maxSavedInventoryItems = "persistenceMaxInventoryItems",
        maxSavedInventoryDepth = "persistenceMaxInventoryDepth",
        maxItemModDataEntries = "persistenceMaxItemModDataEntries",
        maxMemories = "maxMemories",
        maxDowntimeFacts = "maxDowntimeFacts",
        maxVehicleLookup = "maxVehicleLookup",
    },
    orders = {
        defaultOrder = "defaultOrder",
        defaultFollowDistance = "defaultFollowDistance",
        defaultScavenge = "defaultScavenge",
        defaultCombatStance = "defaultCombatStance",
        defaultWeaponPriority = "defaultWeaponPriority",
    },
    safety = {
        friendlyFire = "friendlyFire",
    },
    experimental = {
        npcPlayerActor = "experimentalNpcPlayerActor",
    },
}

-- Canonical backing tables live on the module object so hot reloads cannot
-- leave public proxy objects closing over stale module-local values.
SC.Config._values = valueData
SC.Config._aliases = aliases
SC.Config._overrides = {}
local runtimeOverrides = SC.Config._overrides
SC.Config._testOverrides = nil

local function clamp(value, minimum, maximum)
    value = tonumber(value)
    if value == nil then return nil end
    return math.max(minimum, math.min(maximum, value))
end

local function sandboxRoot(source)
    source = source ~= nil and source
        or (type(_G) == "table" and rawget(_G, "SandboxVars") or nil)
    return type(source) == "table" and type(source.LivingFellows) == "table"
        and source.LivingFellows or nil
end

function SC.Config.refreshSandbox(source)
    local sandbox = sandboxRoot(source)
    for key in pairs(runtimeOverrides) do runtimeOverrides[key] = nil end
    if sandbox == nil then return false, "sandbox options unavailable" end

    if type(sandbox.EncountersEnabled) == "boolean" then
        runtimeOverrides.productionEncounterEnabled = sandbox.EncountersEnabled
    end
    if type(sandbox.FirstMeetingEnabled)=="boolean" then
        runtimeOverrides.firstMeetingEnabled=sandbox.FirstMeetingEnabled
    end
    local encounterCadence = {
        [1] = 900000, -- very rare
        [2] = 600000, -- rare
        [3] = 300000, -- normal
        [4] = 120000, -- frequent
    }
    local cadence = encounterCadence[math.floor(tonumber(sandbox.EncounterFrequency) or -1)]
    if cadence then runtimeOverrides.productionSpawnCooldownMs = cadence end

    local companions = clamp(sandbox.MaxCompanions, 1, 16)
    if companions then runtimeOverrides.maxCompanions = math.floor(companions) end
    local needsRate = clamp(sandbox.CompanionNeedsRate, 0, 2)
    if needsRate then runtimeOverrides.needsRateMultiplier = needsRate end

    if type(sandbox.HouseholdSpawnsEnabled) == "boolean" then
        runtimeOverrides.factionEnabled = sandbox.HouseholdSpawnsEnabled
    end
    local householdChance = clamp(sandbox.HouseholdDailyChance, 0, 100)
    if householdChance then
        runtimeOverrides.factionDailySpawnChancePercent = math.floor(householdChance)
    end
    local households = clamp(sandbox.MaxHouseholds, 0, 12)
    if households then runtimeOverrides.factionMaxHouseholds = math.floor(households) end
    if type(sandbox.OddballsEnabled) == "boolean" then
        runtimeOverrides.oddballsEnabled = sandbox.OddballsEnabled
    end
    local oddballDays = clamp(sandbox.OddballEncounterDays, 1, 14)
    if oddballDays then
        runtimeOverrides.oddballEncounterDays = math.floor(oddballDays)
    end
    if type(sandbox.BanditCampsEnabled) == "boolean" then
        runtimeOverrides.banditFactionEnabled = sandbox.BanditCampsEnabled
    end
    local banditChance = clamp(sandbox.BanditCampDailyChance, 0, 100)
    if banditChance then
        runtimeOverrides.banditFactionDailySpawnChancePercent = math.floor(banditChance)
    end
    local banditCamps = clamp(sandbox.MaxBanditCamps, 0, 3)
    if banditCamps then runtimeOverrides.banditFactionMaxCamps = math.floor(banditCamps) end
    local opacity = clamp(sandbox.UIOpacity, 0.25, 0.85)
    if opacity then runtimeOverrides.uiPanelOpacity = opacity end
    if type(sandbox.ShowCompanionNames) == "boolean" then
        runtimeOverrides.companionNameLabels = sandbox.ShowCompanionNames
    end
    if type(sandbox.IntrusiveThoughtsEnabled) == "boolean" then
        runtimeOverrides.intrusiveThoughtsEnabled = sandbox.IntrusiveThoughtsEnabled
    end
    if type(sandbox.NicknamesEnabled) == "boolean" then
        runtimeOverrides.nicknamesEnabled = sandbox.NicknamesEnabled
    end
    if type(sandbox.FamousNamesakes) == "boolean" then
        runtimeOverrides.famousNamesakes = sandbox.FamousNamesakes
    end
    if type(sandbox.ProfanityEnabled) == "boolean" then
        runtimeOverrides.profanityEnabled = sandbox.ProfanityEnabled
    end
    if type(sandbox.DiariesEnabled) == "boolean" then
        runtimeOverrides.diaryEnabled = sandbox.DiariesEnabled
    end
    local diaristChance = clamp(sandbox.DiaristChance, 0, 100)
    if diaristChance then runtimeOverrides.diaryWriterChancePercent = math.floor(diaristChance) end
    local destinationScope = tonumber(sandbox.ExpeditionDestinationScope)
    if destinationScope == 1 then
        runtimeOverrides.expeditionDestinationScope = "all_nearby"
    elseif destinationScope == 2 then
        runtimeOverrides.expeditionDestinationScope = "known_only"
    end
    return true
end

function SC.Config.sandboxSnapshot()
    local result = {}
    for key, value in pairs(runtimeOverrides) do result[key] = value end
    return result
end

function SC.Config.setTraceEnabled(key, enabled)
    if type(enabled) ~= "boolean"
        or (key ~= "combatTraceEnabled" and key ~= "combatRangedTrace"
            and key ~= "logisticsClothingTrace" and key ~= "vitalsStatTrace") then
        return false
    end
    valueData[key] = enabled
    return true
end

-- Tests can shadow sandbox and catalog values without changing either.
-- A nil value releases one override. The return value restores a nested edit.
function SC.Config._setForTests(key, value)
    assert(type(key) == "string" and valueData[key] ~= nil, "unknown test configuration key " .. tostring(key))
    local overrides = SC.Config._testOverrides
    if overrides == nil then
        if value == nil then return nil end
        overrides = {}
        SC.Config._testOverrides = overrides
    end
    local previous = overrides[key]
    overrides[key] = value
    return previous
end

function SC.Config._resetForTests()
    SC.Config._testOverrides = nil
end

local banditCampRate = "world"

function SC.Config.setBanditCampRate(rate)
    if rate ~= "none" and rate ~= "fewer" and rate ~= "more" then rate = "world" end
    banditCampRate = rate
end

-- Story restrictions never write to sandbox settings. The order also fixes
-- the disclosure order on the story selection screen.
local storyNames = {
    "strangeFolk", "survivors", "firstMeeting", "households", "bandits", "emma",
    "lockedComputers", "rareComputers", "diaries", "nicknames", "famousNames", "intrusiveThoughts",
}
local storyFields = {}
for _, name in ipairs(storyNames) do storyFields[name] = true end
SC.Config.storyFields = readonly(storyFields, "SC.Config.storyFields")

function SC.Config.storyList(values)
    local list = {}
    if values then
        for _, name in ipairs(storyNames) do
            if values[name] == false then list[#list + 1] = name end
        end
    end
    return list
end

-- These settings have no separate authored spawn path. Population settings
-- stay readable as chosen by the player, even when a story pauses LF arrivals.
local storyOptions = {
    diaryEnabled = "diaries", nicknamesEnabled = "nicknames",
    famousNamesakes = "famousNames", intrusiveThoughtsEnabled = "intrusiveThoughts",
}
local storyBlocks
function SC.Config.bindStoryFilter(blocks)
    storyBlocks = blocks
end

-- Keep first meetings independent of ordinary survivor encounters.
-- Both paths use the same filter, including a search already in progress.
function SC.Config.blocksArrival(first)
    return storyBlocks and storyBlocks(first and "firstMeeting" or "survivors") or false
end

local function effectiveValue(key)
    local choice = storyBlocks and storyOptions[key]
    if choice and storyBlocks(choice) then return false end
    key = key == "circuitBreakerFailures" and "circuitBreakerErrors" or key
    local overrides = SC.Config._testOverrides
    if overrides ~= nil and overrides[key] ~= nil then return overrides[key] end
    local value = runtimeOverrides[key]
    if value == nil then value = SC.Config._values[key] end
    if banditCampRate == "none" and key == "banditFactionEnabled" then return false end
    if banditCampRate == "fewer" then
        if key == "banditFactionDailySpawnChancePercent" and value > 0 then
            return math.max(1, math.floor(value / 2))
        end
        if key == "banditFactionSpawnCooldownDays" then return value * 2 end
    elseif banditCampRate == "more" then
        if key == "banditFactionDailySpawnChancePercent" then return math.min(100, value * 2) end
        if key == "banditFactionSpawnCooldownDays" then return math.max(1, value / 2) end
    end
    return value
end

local sectionViews = {}
for section, mapping in pairs(aliases) do
    local data = setmetatable({}, {
        __index = function(_, key)
            local currentMapping = SC.Config._aliases[section]
            local flatKey = currentMapping and currentMapping[key] or nil
            if flatKey == nil then return nil end
            return SC.Config.get(flatKey)
        end,
    })
    sectionViews[section] = readonly(data, "SC.Config.sections." .. section)
end

SC.Config.defaults = readonly(setmetatable({}, {
    __index = function(_, key)
        key = key == "circuitBreakerFailures" and "circuitBreakerErrors" or key
        return SC.Config._values[key]
    end,
}), "SC.Config.defaults")
SC.Config.sections = readonly(sectionViews, "SC.Config.sections")

-- The legacy GameplayUtil.Defaults proxy still reads the catalog after reload.
function SC.Config._gameplayDefault(key)
    local defaults = SC.Config.defaults
    if type(defaults) == "table" then return defaults[key] end
    return nil
end

function SC.Config.get(section, key)
    if key == nil then
        section = section == "circuitBreakerFailures" and "circuitBreakerErrors" or section
        if SC.Config._values[section] ~= nil then
            return effectiveValue(section)
        end
        local view = SC.Config.sections[section]
        if view ~= nil then return view end
        if type(section) == "string" and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            local reported = SC.Config._unknownReported or {}
            SC.Config._unknownReported = reported
            if not reported[section] then
                reported[section] = true
                SC.Diagnostics.report("config", nil, "unknown_config_key", section)
            end
        end
        return nil
    end
    local mapping = SC.Config._aliases[section]
    local flatKey = mapping and mapping[key] or nil
    if flatKey == nil then return nil end
    return effectiveValue(flatKey)
end

SC.Config.refreshSandbox()

return SC.Config
