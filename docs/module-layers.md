# Lua module layers

This inventory pins the 0.27.369 source at `27e68baa` before migrating any production references. The [layer table](../tests/source/module_layers.tsv) is authoritative. Every production Lua file defaults to feature unless the table declares it as core or composition. Core may name other core modules, composition APIs and declared roles. The native action controllers stay in core. Package L pinned their remaining feature references. The native migration emptied the [ceiling](../tests/source/module_layer_ceiling.tsv). Composition roots can wire any layer.

The source scan covers direct slots, literal bracket and rawget reads, and literal requires including protected calls. Its measurements identify 69 engine sites, 35 native sites and six allowed core-to-composition sites. A site is one enclosing function and target file pair. Counts include each lexical reference and count nested callbacks separately. The older approximate worksheet counted 64 engine sites and 30 native sites. This inventory uses the lexical counts as the release target.

`SCForceEntryState` is core by the approved promotion rule. It validates and copies portable saved order data and depends only on the namespace. The speech color service remains a feature because it reads player options. Its five core sites are accounted for in L4, including two module loads. `SCWorkRoutes` belongs to navigation, while `SCBackground`, `SCBedGeometry` and `SCCombatThreatModel` are core leaves. The listed composition roots own wiring and save coordination.

The historical dependency graph has 273 files in its largest strongly connected component and 328 mutual pairs. That graph counts the module topology using the historical metric. The lexical ceiling is the gate for the direction of dependencies.

## Migration and baseline counts

| Release | Sites moved | Engine sites remaining |
| --- | --- | --- |
| L0 | 0 | 69 |
| L1 | 18 | 51 |
| L2 | 19 | 32 |
| L3 | 8 | 24 |
| L4 | 24 | 0 |
| L5 | 0 | 0 |

| Core file | Engine sites | References |
| --- | --- | --- |
| `client/SCActor.lua` | 1 | 3 |
| `client/SCControlUtil.lua` | 1 | 2 |
| `client/SCDriving.lua` | 4 | 9 |
| `client/SCGameplayUtil.lua` | 6 | 11 |
| `client/SCInventoryIndex.lua` | 1 | 3 |
| `client/SCLadderNavigation.lua` | 4 | 13 |
| `client/SCLocomotion.lua` | 2 | 6 |
| `client/SCNames.lua` | 2 | 6 |
| `client/SCNavRequest.lua` | 3 | 10 |
| `client/SCNavTraversal.lua` | 3 | 9 |
| `client/SCNavigation.lua` | 15 | 44 |
| `client/SCSenses.lua` | 5 | 17 |
| `client/SCSpawn.lua` | 5 | 17 |
| `client/SCSteering.lua` | 2 | 8 |
| `client/SCTopology.lua` | 1 | 3 |
| `client/SCVehicle.lua` | 7 | 22 |
| `client/SCWorkRoutes.lua` | 2 | 8 |
| `shared/SCRegistry.lua` | 5 | 7 |

## Engine sites

| Core file and lines | Function | Target | Members | Role | Release |
| --- | --- | --- | --- | --- | --- |
| `client/SCActor.lua:1280,1281` | `finalizeSpawn` | `SCCommands` | `restore` | `orders` | L2 |
| `client/SCControlUtil.lua:59` | `U.nativePower` | `SCTerminalWorld` | `powered` | `terminalPower` | L4 |
| `client/SCDriving.lua:59` | `Driving.isImpaired` | `SCHabits` | `isImpairedDriver` | `drivingFitness` | L3 |
| `client/SCDriving.lua:185,188` | `Driving.planRoute` | `SCExpeditionRoute` | `plan` | `roads` | L2 |
| `client/SCDriving.lua:730,741,756` | `planJob` | `SCExpeditionRoute` | `planAvoidingAll` | `roads` | L2 |
| `client/SCDriving.lua:651` | `sourceFitsMappedRoad` | `SCExpeditionCar` | `footprint` | `roadParkingFit` | L3 |
| `client/SCGameplayUtil.lua:7` | `<file>` | `SCSpeechColors` | Module load | `speechIdentity` | L4 |
| `client/SCGameplayUtil.lua:572,573` | `U.isALifeHostileToParty` | `SCALifeAdapter` | `relationship` | `externalNpcRecognition` | L4 |
| `client/SCGameplayUtil.lua:557` | `U.isALifeNpc` | `SCALifeAdapter` | `owns` | `externalNpcRecognition` | L4 |
| `client/SCGameplayUtil.lua:619` | `U.isBanditsNpc` | `SCBanditsAdapter` | `owns` | `hostileNpcOwnership` | L4 |
| `client/SCGameplayUtil.lua:623` | `U.isStayWithMeNpc` | `SCStayWithMeAdapter` | `owns` | `externalFollowerOwnership` | L4 |
| `client/SCGameplayUtil.lua:2376` | `U.say` | `SCSpeechColors` | `forRecord` | `speechIdentity` | L4 |
| `client/SCInventoryIndex.lua:52,53,54` | `isWeaponCandidate` | `SCPersonalItems` | `personalRecord` | `personalOwnership` | L4 |
| `client/SCLadderNavigation.lua:385` | `Ladder.request` | `SCBaseLife` | `allowsFloorTransit` | `camp` | L1 |
| `client/SCLadderNavigation.lua:56` | `acceptedLink` | `SCBaseLife` | `allowsFloorTransit`, `isInside`, `isOutdoorSquare` | `camp` | L1 |
| `client/SCLadderNavigation.lua:304,305,336,337,344,345` | `approach` | `SCDialogue` | `sayNearPlayer` | `nearbySpeech` | L2 |
| `client/SCLadderNavigation.lua:194` | `clearExit` | `SCBaseLife` | `isInside` | `camp` | L1 |
| `client/SCLocomotion.lua:470,471` | `Locomotion.snapshot` | `SCCombat` | `peek` | `combatIntent` | L2 |
| `client/SCLocomotion.lua:468,469` | `Locomotion.snapshot` | `SCPositioning` | `debug` | `spacingDiagnostics` | L2 |
| `client/SCNames.lua:317,318` | `Names.callName` | `SCCommunity` | `relation` | `campRelations` | L4 |
| `client/SCNames.lua:420,421,422` | `Names.ensureIntro` | `SCFactions` | `group` | `survivorGroups` | L4 |
| `client/SCNavRequest.lua:985` | `Request.advanceRoute` | `SCExpeditionRoute` | `escapeRouteAllowed` | `roads` | L2 |
| `client/SCNavRequest.lua:742,743,778,779` | `traverseEdge` | `SCBanter` | `crowdYield`, `crowdYieldClear` | `crowdYield` | L2 |
| `client/SCNavRequest.lua:868,869` | `traverseEdge` | `SCBaseLife` | `watchMovementPermitted` | `camp` | L1 |
| `client/SCNavTraversal.lua:266,267` | `completeDoorInteraction` | `SCBaseLife` | `noteWorkAccessChanged` | `camp` | L1 |
| `client/SCNavTraversal.lua:356,357` | `completeWindowAction` | `SCBaseLife` | `noteWorkAccessChanged` | `camp` | L1 |
| `client/SCNavTraversal.lua:39` | `windowJourney` | `SCCommands` | `peek` | `orders` | L2 |
| `client/SCNavigation.lua:7092` | `Navigation._adoptStalledReturnRoute` | `SCExpedition` | `stalledReturnReceiptFor` | `expeditionReturn` | L2 |
| `client/SCNavigation.lua:7117` | `Navigation._adoptStalledReturnRoute` | `SCExpeditionRoute` | `escapeRouteAllowed`, `returnEntryObserved`, `stalledReturnPathKey` | `roads` | L2 |
| `client/SCNavigation.lua:5201,5202,5203,5204` | `Navigation._campStairLanding` | `SCBaseLife` | `allowsFloorTransit`, `isInside` | `camp` | L1 |
| `client/SCNavigation.lua:4351` | `Navigation._homeApproachSearchForRequest` | `SCHomeTrip` | `campUnchanged`, `current`, `finalApproachFor` | `homeApproach` | L2 |
| `client/SCNavigation.lua:7415,7416,7419,7420` | `Navigation._ladderRequest` | `SCBaseLife` | `restriction`, `watchMovementPermitted` | `camp` | L1 |
| `client/SCNavigation.lua:7500,7501,7506,7513,7514` | `Navigation._requestOrdinary` | `SCBaseLife` | `isOutdoorSquare`, `restriction`, `watchMovementPermitted` | `camp` | L1 |
| `client/SCNavigation.lua:5847,5848,5849,5850` | `Navigation._retainStairCrossingForRequest` | `SCBaseLife` | `admitsStairTransit`, `isInside` | `camp` | L1 |
| `client/SCNavigation.lua:2949` | `Navigation._routeSearchSliceBudget` | `SCBaseAlert` | `peek` | `campThreats` | L2 |
| `client/SCNavigation.lua:2949` | `Navigation._routeSearchSliceBudget` | `SCBaseLife` | `active`, `isInside`, `job` | `camp` | L1 |
| `client/SCNavigation.lua:1105` | `Navigation._workSquareAdmitted` | `SCBaseLife` | `admitsWork`, `isInside` | `camp` | L1 |
| `client/SCNavigation.lua:8903,8904` | `Navigation.interact` | `SCBaseLife` | `noteWorkAccessChanged` | `camp` | L1 |
| `client/SCNavigation.lua:1207,1208` | `insideSecureBase` | `SCBaseLife` | `isInside` | `camp` | L1 |
| `client/SCNavigation.lua:5498,5499` | `maintainNativeLease` | `SCBaseLife` | `admitsStairTransit` | `camp` | L1 |
| `client/SCNavigation.lua:6780,6781,6782` | `requestMultiLevelPath` | `SCBaseLife` | `allowsFloorTransit` | `camp` | L1 |
| `client/SCNavigation.lua:1508,1509` | `stealthAvoidanceRequested` | `SCCommands` | `peek` | `orders` | L2 |
| `client/SCSenses.lua:14` | `<file>` | `SCStairCombat` | Module load | `stairThreats` | L4 |
| `client/SCSenses.lua:1724` | `Senses.refreshImmediate` | `SCStairCombat` | `incoming` | `stairThreats` | L4 |
| `client/SCSenses.lua:1447` | `Senses.snapshot` | `SCStairCombat` | `incoming` | `stairThreats` | L4 |
| `client/SCSenses.lua:649,650` | `collectEscapeSquares` | `SCCommands` | `peek` | `orders` | L2 |
| `client/SCSenses.lua:527,537,541,570,571` | `collectRelationships` | `SCFactions` | `preparePartyAllyCheck`, `relationshipBetween` | `survivorGroups` | L4 |
| `client/SCSpawn.lua:557,558` | `livingNameUsage` | `SCFactions` | `list` | `survivorGroups` | L4 |
| `client/SCSpawn.lua:897,924` | `spawn.attempt` | `SCFirstMeeting` | `spawned`, `wants` | `recruitArrival` | L4 |
| `client/SCSpawn.lua:792,793` | `spawn.chooseSquare` | `SCEncounter` | `chooseSpawnSquare` | `spawnPlacement` | L4 |
| `client/SCSpawn.lua:954,970` | `spawn.pollPending` | `SCFirstMeeting` | `spawned` | `recruitArrival` | L4 |
| `client/SCSpawn.lua:1043,1045,1070` | `spawn.productionPulse` | `SCFirstMeeting` | `attempted`, `ready`, `wants` | `recruitArrival` | L4 |
| `client/SCSteering.lua:53,54,59` | `configuredKey` | `SCUI` | `DEFAULT_STEER_HOTKEY`, `steerHotkey` | `companionControls` | L2 |
| `client/SCSteering.lua:42,43` | `selectedActor` | `SCUI` | `selectedActor` | `companionControls` | L2 |
| `client/SCTopology.lua:512,513` | `Topology.windowImmediateDanger` | `SCZombieAttack` | `underAttack` | `attackState` | L2 |
| `client/SCVehicle.lua:470,471` | `commandState` | `SCCommands` | `peek` | `orders` | L2 |
| `client/SCVehicle.lua:2235,2236` | `completeNativeExit` | `SCPositioning` | `reset` | `spacingReset` | L3 |
| `client/SCVehicle.lua:426,427,428` | `frontSeatOnly` | `SCOddballs` | `groupForActor` | `seatingRestrictions` | L3 |
| `client/SCVehicle.lua:925,926,927` | `vehicleService.canPassengerFire` | `SCTaxiService` | `canDefend` | `rideDefense` | L3 |
| `client/SCVehicle.lua:1461,1462,1463` | `vehicleService.preflightBoard` | `SCPickupService` | `isBookedPassenger`, `isDriver` | `bookedRides` | L3 |
| `client/SCVehicle.lua:1465,1466,1467,1468,1469` | `vehicleService.preflightBoard` | `SCTaxiService` | `isBookedPassenger`, `isDriver` | `bookedRides` | L3 |
| `client/SCVehicle.lua:1459` | `vehicleService.preflightBoard` | `SCTraderVisits` | `mayDrive` | `vehicleReservations` | L3 |
| `client/SCWorkRoutes.lua:403,404,405,407,408` | `Routes.validateNext` | `SCBaseLife` | `admitsWork`, `isInside` | `camp` | L1 |
| `client/SCWorkRoutes.lua:76,77` | `activeBaseRouteScope` | `SCBaseLife` | `active` | `camp` | L1 |
| `shared/SCRegistry.lua:7` | `<file>` | `SCSpeechColors` | Module load | `speechIdentity` | L4 |
| `shared/SCRegistry.lua:354` | `defaultState` | `SCBanditCaptivity` | `savedFacts` | `detentionState` | L4 |
| `shared/SCRegistry.lua:349` | `defaultState` | `SCFolkIdentity` | `savedFacts`, `savedId` | `survivorIdentity` | L4 |
| `shared/SCRegistry.lua:485,568` | `registry.register` | `SCSpeechColors` | `assign`, `normalize` | `speechIdentity` | L4 |
| `shared/SCRegistry.lua:692` | `registry.reset` | `SCSpeechColors` | `reset` | `speechIdentity` | L4 |

The camp contract also includes `job`, which navigation reads during its route-budget decision. Booked rides retain Pickup before Taxi and the two existing admission expressions. The steering default is a declared readable value on its role. Callable members retain the existing late slot and member lookup behavior.

## Test load order and stubs

L0 preserved all 461 existing group IDs and file order relative to one another. The resolved groups receive one earlier namespace load in 28 cases across Lifecycle, Behaviour and Interface. Some groups share a terminal file list. An owning module registers its role once at module load. A fixture with no owner module registers only the role it replaces. An absent provider leaves the consumer's existing fallback in place.

<details>
<summary>Groups with L0 namespace loads</summary>

- `Behaviour/behaviour.ladder-follow`
- `Behaviour/names`
- `Behaviour/nickname-life`
- `Interface/interface-building-services`
- `Interface/interface-emma-care-fallback`
- `Interface/interface-emma-corpus`
- `Interface/interface-emma-drawer-access`
- `Interface/interface-emma-sandbox-access`
- `Interface/interface-emma-talk-polish`
- `Interface/interface-expedition-preparation`
- `Interface/interface-persona-conversations`
- `Interface/interface-radio-lifecycle`
- `Interface/interface-terminal-access-and-keys`
- `Interface/interface-terminal-locks`
- `Interface/nickname-display`
- `Interface/scbuilding-scan`
- `Interface/scbuilding-scan-screen`
- `Interface/sccontrol-inventory`
- `Interface/scgrid-control-ui`
- `Interface/scterminal-camp-probe`
- `Interface/scterminal-emma-simulation`
- `Interface/scterminal-map`
- `Interface/scterminal-radio`
- `Interface/scterminal-scan`
- `Interface/scterminal-story-simulation`
- `Lifecycle/camp-pickup-radio`
- `Lifecycle/external-human-fastpath`
- `Lifecycle/handover-shelter-radio`

</details>

The L1 camp paths are verified fixture consumers. The other rows record baseline stub candidates with role members present in the harness. The migration verifies which branches actually require registration and records its changes here.

| Group | Existing stub assignment | Candidate roles |
| --- | --- | --- |
| `Behaviour/allegiance-call-counts` | `tests/gameplay/allegiance_matrix_fixture.lua:54` | `externalNpcRecognition` (L4) |
| `Behaviour/allegiance-call-counts` | `tests/gameplay/allegiance_matrix_fixture.lua:50` | `hostileNpcOwnership` (L4) |
| `Behaviour/allegiance-call-counts` | `tests/gameplay/allegiance_matrix_fixture.lua:49` | `externalFollowerOwnership` (L4) |
| `Behaviour/allegiance-matrix` | `tests/gameplay/allegiance_matrix_fixture.lua:54` | `externalNpcRecognition` (L4) |
| `Behaviour/allegiance-matrix` | `tests/gameplay/allegiance_matrix_fixture.lua:50` | `hostileNpcOwnership` (L4) |
| `Behaviour/allegiance-matrix` | `tests/gameplay/allegiance_matrix_fixture.lua:49` | `externalFollowerOwnership` (L4) |
| `Behaviour/behaviour.ladder-route` | `tests/core/ladder_route_harness.lua:75` | `camp` (L1) |
| `Behaviour/behaviour.stay-with-me-protection` | `tests/gameplay/stay_with_me_combat_harness.lua:25` | `externalNpcRecognition` (L4) |
| `Behaviour/human-combat` | `tests/gameplay/human_combat_regressions.lua:78,362` | `externalNpcRecognition` (L4) |
| `Behaviour/names` | `tests/core/names_harness.lua:28` | `campRelations` (L4) |
| `Behaviour/nickname-diary` | `tests/gameplay/diary_harness.lua:276` | `campRelations` (L4) |
| `Behaviour/nickname-life` | `tests/core/nickname_life_harness.lua:57` | `campRelations` (L4) |
| `Behaviour/perception-ally-mix` | `tests/gameplay/allegiance_matrix_fixture.lua:54` | `externalNpcRecognition` (L4) |
| `Behaviour/perception-ally-mix` | `tests/gameplay/allegiance_matrix_fixture.lua:50` | `hostileNpcOwnership` (L4) |
| `Behaviour/perception-ally-mix` | `tests/gameplay/allegiance_matrix_fixture.lua:30` | `orders` (L2) |
| `Behaviour/perception-ally-mix` | `tests/gameplay/allegiance_matrix_fixture.lua:49` | `externalFollowerOwnership` (L4) |
| `Behaviour/steering` | `tests/core/steering_harness.lua:55` | `companionControls` (L2) |
| `Cargo/driving-ownership-and-obstacle-replanning` | `tests/core/driving_harness.lua:58` | `drivingFitness` (L3) |
| `Cargo/navigation-traversal-regression` | `tests/core/navigation_traversal_regression_harness.lua:1227` | `campThreats` (L2) |
| `Cargo/oddball-loretta-vehicle` | `tests/core/oddball_loretta_fixture.lua:369` | `orders` (L2) |
| `Cargo/oddball-loretta-vehicle` | `tests/core/oddball_loretta_fixture.lua:383` | `seatingRestrictions` (L3) |
| `Cargo/storage-route-yield-and-shelter-handoff` | `tests/gameplay/storage_route_yield_regression_harness.lua:90,471` | `camp` (L1) |
| `Cargo/storage-route-yield-and-shelter-handoff` | `tests/gameplay/storage_route_yield_regression_harness.lua:787` | `orders` (L2) |
| `Cargo/storage-route-yield-and-shelter-handoff` | `tests/gameplay/storage_route_yield_regression_harness.lua:166,219` | `expeditionReturn` (L2) |
| `Interface/nickname-display` | `tests/ui/nickname_display_harness.lua:33` | `campRelations` (L4) |
| `Lifecycle/camp-resident-absence` | `tests/essential/resident_absence_harness.lua:67` | `orders` (L2) |
| `Lifecycle/first-meeting-and-safe-arrival` | `tests/core/first_meeting_harness.lua:57` | `spawnPlacement` (L4) |
| `Lifecycle/persistence-transaction` | `tests/core/persistence_transaction_harness.lua:436,477,488,1148` | `survivorGroups` (L4) |
| `Lifecycle/production-spawn` | `tests/core/production_spawn_harness.lua:69` | `spawnPlacement` (L4) |
| `Lifecycle/trade-persistence-recovery` | `tests/core/trade_persistence_recovery_harness.lua:432` | `survivorGroups` (L4) |

`Cargo/navigation-stability-regression` loads a camp consumer without a provider or stub. This group retains absent-camp behavior. The storage-route harness registers once even when its BaseLife slot is replaced later.

## Frozen native and composition dependencies

| Native owner | Feature target | Sites | References |
| --- | --- | --- | --- |
| `SCNativeActions` | `SCALifeAdapter` | 1 | 3 |
| `SCNativeActions` | `SCBandageWash` | 1 | 2 |
| `SCNativeActions` | `SCBanditsAdapter` | 1 | 3 |
| `SCNativeActions` | `SCBaseLife` | 1 | 3 |
| `SCNativeActions` | `SCBaseWork` | 3 | 5 |
| `SCNativeActions` | `SCCampCraft` | 2 | 5 |
| `SCNativeActions` | `SCCleaningSupplies` | 2 | 5 |
| `SCNativeActions` | `SCCombat` | 2 | 4 |
| `SCNativeActions` | `SCCommands` | 2 | 9 |
| `SCNativeActions` | `SCDowntime` | 1 | 3 |
| `SCNativeActions` | `SCGeneratorRefuel` | 2 | 6 |
| `SCNativeActions` | `SCGeneratorServices` | 1 | 1 |
| `SCNativeActions` | `SCNativeCareActions` | 2 | 2 |
| `SCNativeActions` | `SCNativeProcedures` | 1 | 1 |
| `SCNativeActions` | `SCNativeWorkout` | 3 | 7 |
| `SCNativeActions` | `SCPersonalItems` | 1 | 5 |
| `SCNativeActions` | `SCStayWithMeAdapter` | 1 | 2 |
| `SCNativeActions` | `SCVehicleRefuel` | 1 | 3 |
| `SCNativeActions` | `SCVehicleUpkeep` | 4 | 8 |
| `SCNativeActions` | `SCWorkTransport` | 1 | 3 |
| `SCNativeTraversalActions` | `SCCommands` | 1 | 1 |
| `SCNativeTraversalActions` | `SCDialogue` | 1 | 1 |

| Core caller | Composition target | Sites | References |
| --- | --- | --- | --- |
| `SCActor` | `SCPersistence` | 1 | 6 |
| `SCSenses` | `SCRuntime` | 1 | 3 |
| `SCVehicle` | `SCPersistence` | 2 | 6 |
| `SCZombieFacts` | `SCRuntime` | 1 | 1 |
| `SCLifecycle` | `SCPersistence` | 1 | 1 |

<details>
<summary>SCBootstrap outgoing dependencies by target</summary>

| Target | Layer | Sites | References |
| --- | --- | --- | --- |
| `SCALifeAdapter` | feature | 1 | 1 |
| `SCActionSupervisor` | core | 1 | 1 |
| `SCActor` | core | 1 | 1 |
| `SCAllegiance` | feature | 1 | 1 |
| `SCAnimalShearing` | feature | 1 | 1 |
| `SCAnimalWork` | feature | 1 | 1 |
| `SCAutonomy` | feature | 1 | 1 |
| `SCBackground` | core | 1 | 1 |
| `SCBandageWash` | feature | 1 | 1 |
| `SCBandageWashing` | feature | 1 | 1 |
| `SCBanditCaptivity` | feature | 1 | 1 |
| `SCBanditEncounter` | feature | 1 | 1 |
| `SCBanditMenu` | feature | 1 | 1 |
| `SCBanditRaidLoot` | feature | 1 | 1 |
| `SCBanditRaidParty` | feature | 1 | 1 |
| `SCBanditRaids` | feature | 1 | 1 |
| `SCBanditToll` | feature | 1 | 1 |
| `SCBanditsAdapter` | feature | 1 | 1 |
| `SCBanter` | feature | 1 | 1 |
| `SCBaseFuel` | feature | 1 | 1 |
| `SCBaseLife` | feature | 1 | 1 |
| `SCBaseObjectRef` | feature | 1 | 1 |
| `SCBaseVisuals` | feature | 2 | 2 |
| `SCBaseWatch` | feature | 1 | 1 |
| `SCBaseWork` | feature | 1 | 1 |
| `SCBugReportUI` | feature | 2 | 3 |
| `SCBuildingCircuits` | feature | 1 | 1 |
| `SCBuildingControls` | feature | 1 | 1 |
| `SCBuildingScan` | feature | 1 | 1 |
| `SCBuildingSecurity` | feature | 1 | 1 |
| `SCCampCraft` | feature | 1 | 1 |
| `SCCampFireResponse` | feature | 3 | 5 |
| `SCChefWork` | feature | 1 | 1 |
| `SCCombat` | feature | 1 | 1 |
| `SCCombatActionTypes` | feature | 1 | 1 |
| `SCCombatSquad` | feature | 1 | 1 |
| `SCCombatThreatModel` | core | 1 | 1 |
| `SCCombatTrace` | feature | 1 | 1 |
| `SCCommands` | feature | 1 | 1 |
| `SCCommunity` | feature | 1 | 1 |
| `SCCompanionGifts` | feature | 1 | 1 |
| `SCCompanionMap` | feature | 2 | 2 |
| `SCComputerUse` | feature | 1 | 1 |
| `SCControlUtil` | core | 1 | 1 |
| `SCDecision` | feature | 1 | 1 |
| `SCDeepBackground` | feature | 1 | 1 |
| `SCDialogue` | feature | 1 | 1 |
| `SCDiary` | feature | 1 | 1 |
| `SCDiaryCatalog` | feature | 1 | 1 |
| `SCDiaryItem` | feature | 1 | 1 |
| `SCDiaryText` | feature | 1 | 1 |
| `SCDiaryUI` | feature | 2 | 2 |
| `SCDowntime` | feature | 1 | 1 |
| `SCDowntimeActivities` | feature | 1 | 1 |
| `SCDowntimeRespect` | feature | 1 | 1 |
| `SCDowntimeStudy` | feature | 1 | 1 |
| `SCEncounter` | feature | 2 | 4 |
| `SCExpeditionForests` | feature | 1 | 1 |
| `SCExpeditionFuel` | feature | 1 | 1 |
| `SCExpeditionKinds` | feature | 1 | 1 |
| `SCExpeditionPhases` | feature | 1 | 1 |
| `SCExpeditionTrapLine` | feature | 1 | 1 |
| `SCExpeditionWood` | feature | 1 | 1 |
| `SCFactionBehavior` | feature | 1 | 1 |
| `SCFactionCollection` | feature | 1 | 1 |
| `SCFactionContracts` | feature | 2 | 2 |
| `SCFactionExtortion` | feature | 1 | 1 |
| `SCFactionLife` | feature | 1 | 1 |
| `SCFactionRecruitment` | feature | 1 | 1 |
| `SCFactionRumours` | feature | 1 | 1 |
| `SCFactionWorld` | feature | 1 | 1 |
| `SCFactions` | feature | 2 | 2 |
| `SCFarmWork` | feature | 1 | 1 |
| `SCFieldWork` | feature | 1 | 1 |
| `SCFirstMeeting` | feature | 1 | 1 |
| `SCFishing` | feature | 1 | 1 |
| `SCFishingNets` | feature | 1 | 1 |
| `SCFolkFarewells` | feature | 1 | 1 |
| `SCFolkIdentity` | feature | 1 | 1 |
| `SCFolkSceneLines` | feature | 1 | 1 |
| `SCFolkVoice` | feature | 1 | 1 |
| `SCFolkVoiceLines` | feature | 1 | 1 |
| `SCFolkVoiceLinesEarly` | feature | 1 | 1 |
| `SCFolkVoiceLinesGroups` | feature | 1 | 1 |
| `SCFolkVoiceLinesLate` | feature | 1 | 1 |
| `SCForage` | feature | 1 | 1 |
| `SCForageExpedition` | feature | 1 | 1 |
| `SCForagerWork` | feature | 1 | 1 |
| `SCFuelStations` | feature | 1 | 1 |
| `SCGameplayUtil` | core | 1 | 1 |
| `SCGatherWork` | feature | 1 | 1 |
| `SCGeneratorRefuel` | feature | 1 | 1 |
| `SCGeneratorServices` | feature | 1 | 1 |
| `SCGestures` | feature | 1 | 1 |
| `SCGridControl` | feature | 4 | 7 |
| `SCGridRadio` | feature | 4 | 6 |
| `SCGuidance` | feature | 1 | 1 |
| `SCHabits` | feature | 1 | 1 |
| `SCHandover` | feature | 3 | 10 |
| `SCHandoverRescue` | feature | 2 | 5 |
| `SCHandoverUI` | feature | 3 | 11 |
| `SCHomeTrip` | feature | 1 | 1 |
| `SCHouseholdRefugee` | feature | 1 | 1 |
| `SCHouseholdStash` | feature | 1 | 1 |
| `SCHygieneEffects` | feature | 1 | 1 |
| `SCInfectionCrisis` | feature | 1 | 1 |
| `SCIntrusiveLines` | feature | 1 | 1 |
| `SCJournal` | feature | 1 | 1 |
| `SCKeySpotter` | feature | 1 | 1 |
| `SCLadderNavigation` | core | 1 | 1 |
| `SCLifeEvents` | feature | 1 | 1 |
| `SCLighting` | feature | 1 | 1 |
| `SCLocomotion` | core | 1 | 1 |
| `SCLogYard` | feature | 1 | 1 |
| `SCLoggingWork` | feature | 1 | 1 |
| `SCLogistics` | feature | 1 | 1 |
| `SCMedical` | feature | 1 | 2 |
| `SCMedicalMaintenance` | feature | 1 | 1 |
| `SCMedicalMedicines` | feature | 1 | 1 |
| `SCMedicalProcedures` | feature | 1 | 1 |
| `SCMedicalSupplies` | feature | 1 | 1 |
| `SCMedicalVisits` | feature | 1 | 1 |
| `SCNames` | core | 1 | 1 |
| `SCNativeActions` | core | 1 | 1 |
| `SCNativeCombatActions` | core | 1 | 1 |
| `SCNativeMovementActions` | core | 1 | 1 |
| `SCNativeTraversalActions` | core | 1 | 1 |
| `SCNativeVisualActions` | core | 1 | 1 |
| `SCNativeWorkActions` | core | 1 | 1 |
| `SCNativeWorkout` | feature | 1 | 1 |
| `SCNavRequest` | core | 1 | 1 |
| `SCNavTraffic` | core | 1 | 1 |
| `SCNavTraversal` | core | 1 | 1 |
| `SCNavigation` | core | 1 | 1 |
| `SCNeeds` | feature | 1 | 1 |
| `SCNicknameLife` | feature | 1 | 1 |
| `SCObjectives` | feature | 1 | 1 |
| `SCOddballAmos` | feature | 1 | 1 |
| `SCOddballAnimals` | feature | 1 | 1 |
| `SCOddballAshby` | feature | 1 | 1 |
| `SCOddballAuxiliary` | feature | 1 | 1 |
| `SCOddballBedridden` | feature | 1 | 1 |
| `SCOddballBigChris` | feature | 1 | 1 |
| `SCOddballBledsoe` | feature | 1 | 1 |
| `SCOddballButch` | feature | 1 | 1 |
| `SCOddballCaleb` | feature | 1 | 1 |
| `SCOddballCampStoryteller` | feature | 1 | 1 |
| `SCOddballCecil` | feature | 1 | 1 |
| `SCOddballClem` | feature | 1 | 1 |
| `SCOddballCorey` | feature | 1 | 1 |
| `SCOddballCrabtree` | feature | 1 | 1 |
| `SCOddballDefenseLeague` | feature | 1 | 1 |
| `SCOddballDehydrated` | feature | 1 | 1 |
| `SCOddballDeputy` | feature | 1 | 1 |
| `SCOddballDistressRadio` | feature | 2 | 2 |
| `SCOddballDwight` | feature | 1 | 1 |
| `SCOddballEbb` | feature | 1 | 1 |
| `SCOddballElmer` | feature | 1 | 1 |
| `SCOddballEvacuation` | feature | 1 | 1 |
| `SCOddballEvacuationShelter` | feature | 4 | 7 |
| `SCOddballEvacuationVehicle` | feature | 1 | 1 |
| `SCOddballExchange` | feature | 1 | 1 |
| `SCOddballFenceSite` | feature | 1 | 1 |
| `SCOddballFenceThreats` | feature | 1 | 1 |
| `SCOddballFenced` | feature | 1 | 1 |
| `SCOddballFurryPack` | feature | 1 | 1 |
| `SCOddballGale` | feature | 1 | 1 |
| `SCOddballGarageRescue` | feature | 1 | 1 |
| `SCOddballGideon` | feature | 1 | 1 |
| `SCOddballGoatman` | feature | 1 | 1 |
| `SCOddballGordon` | feature | 1 | 1 |
| `SCOddballGrinder` | feature | 1 | 1 |
| `SCOddballHollis` | feature | 1 | 1 |
| `SCOddballJedediah` | feature | 1 | 1 |
| `SCOddballJune` | feature | 1 | 1 |
| `SCOddballKris` | feature | 1 | 1 |
| `SCOddballLester` | feature | 1 | 1 |
| `SCOddballLonnie` | feature | 1 | 1 |
| `SCOddballLoretta` | feature | 1 | 1 |
| `SCOddballLusk` | feature | 1 | 1 |
| `SCOddballMerle` | feature | 1 | 1 |
| `SCOddballMien` | feature | 1 | 1 |
| `SCOddballMilli` | feature | 1 | 1 |
| `SCOddballMorton` | feature | 1 | 1 |
| `SCOddballMose` | feature | 1 | 1 |
| `SCOddballPrentice` | feature | 1 | 1 |
| `SCOddballPurdy` | feature | 1 | 1 |
| `SCOddballPyromaniac` | feature | 1 | 1 |
| `SCOddballRed` | feature | 1 | 1 |
| `SCOddballRenfro` | feature | 1 | 1 |
| `SCOddballRivals` | feature | 1 | 1 |
| `SCOddballRoadside` | feature | 1 | 1 |
| `SCOddballRoadsideAftermath` | feature | 1 | 1 |
| `SCOddballRoom12` | feature | 1 | 1 |
| `SCOddballRoomGuard` | feature | 2 | 2 |
| `SCOddballRoyce` | feature | 1 | 1 |
| `SCOddballRusty` | feature | 1 | 1 |
| `SCOddballSilas` | feature | 1 | 1 |
| `SCOddballSins` | feature | 1 | 1 |
| `SCOddballSkeeter` | feature | 1 | 1 |
| `SCOddballSleeper` | feature | 1 | 1 |
| `SCOddballSmoker` | feature | 1 | 1 |
| `SCOddballSpiffo` | feature | 1 | 1 |
| `SCOddballSurvivalist` | feature | 1 | 1 |
| `SCOddballTolliver` | feature | 1 | 1 |
| `SCOddballTommy` | feature | 1 | 1 |
| `SCOddballTupelo` | feature | 1 | 1 |
| `SCOddballVelma` | feature | 1 | 1 |
| `SCOddballVirgil` | feature | 1 | 1 |
| `SCOddballVisitors` | feature | 1 | 1 |
| `SCOddballVoiceActor` | feature | 1 | 1 |
| `SCOddballWade` | feature | 1 | 1 |
| `SCOddballWadeBank` | feature | 1 | 1 |
| `SCOddballWendell` | feature | 1 | 1 |
| `SCOddballWerewolf` | feature | 1 | 1 |
| `SCOddballs` | feature | 1 | 1 |
| `SCPZOptimizerAdapter` | feature | 1 | 1 |
| `SCPathSearch` | core | 1 | 1 |
| `SCPerceptionScan` | core | 1 | 1 |
| `SCPersistence` | composition | 2 | 2 |
| `SCPersonalItems` | feature | 1 | 1 |
| `SCPersonality` | feature | 1 | 1 |
| `SCPickupDispatch` | feature | 1 | 1 |
| `SCPickupJournal` | feature | 1 | 1 |
| `SCPickupJourney` | feature | 1 | 1 |
| `SCPickupRadio` | feature | 1 | 1 |
| `SCPickupService` | feature | 1 | 1 |
| `SCPickupUI` | feature | 1 | 1 |
| `SCPositioning` | feature | 1 | 1 |
| `SCPowerNight` | feature | 5 | 8 |
| `SCPowerNightCatalog` | feature | 1 | 1 |
| `SCPowerNightUI` | feature | 1 | 1 |
| `SCProduction` | feature | 1 | 1 |
| `SCQuirks` | feature | 1 | 1 |
| `SCRadioEndpoints` | feature | 1 | 1 |
| `SCRadioListening` | feature | 1 | 1 |
| `SCRadioWork` | feature | 1 | 1 |
| `SCRecall` | feature | 1 | 1 |
| `SCRecallLines` | feature | 1 | 1 |
| `SCRelationship` | feature | 1 | 1 |
| `SCRuntime` | composition | 5 | 5 |
| `SCSceneLines` | feature | 1 | 1 |
| `SCScenes` | feature | 1 | 1 |
| `SCScheduler` | core | 1 | 1 |
| `SCSenses` | core | 2 | 2 |
| `SCSharedHistory` | feature | 1 | 1 |
| `SCSpawn` | core | 1 | 1 |
| `SCSpawnSafety` | core | 1 | 1 |
| `SCSteering` | core | 1 | 1 |
| `SCSupport` | feature | 1 | 1 |
| `SCTVWatching` | feature | 1 | 1 |
| `SCTailoring` | feature | 1 | 1 |
| `SCTales` | feature | 1 | 1 |
| `SCTaxiBooking` | feature | 1 | 1 |
| `SCTaxiCab` | feature | 1 | 1 |
| `SCTaxiFares` | feature | 1 | 1 |
| `SCTaxiService` | feature | 1 | 1 |
| `SCTerminal` | feature | 1 | 1 |
| `SCTerminalActions` | feature | 1 | 1 |
| `SCTerminalArtBounds` | feature | 1 | 1 |
| `SCTerminalBrain` | feature | 1 | 1 |
| `SCTerminalBrands` | feature | 1 | 1 |
| `SCTerminalBusinessData` | feature | 1 | 1 |
| `SCTerminalConversation` | feature | 1 | 1 |
| `SCTerminalDrawers` | feature | 1 | 1 |
| `SCTerminalFiles` | feature | 1 | 1 |
| `SCTerminalGridUI` | feature | 1 | 1 |
| `SCTerminalHardware` | feature | 3 | 5 |
| `SCTerminalKnowledge` | feature | 1 | 1 |
| `SCTerminalLamp` | feature | 2 | 2 |
| `SCTerminalLines` | feature | 1 | 1 |
| `SCTerminalLockArt` | feature | 1 | 1 |
| `SCTerminalLockCard` | feature | 1 | 1 |
| `SCTerminalLockCardData` | feature | 1 | 1 |
| `SCTerminalLockCardUI` | feature | 1 | 1 |
| `SCTerminalLockCase` | feature | 1 | 1 |
| `SCTerminalLockCrack` | feature | 1 | 1 |
| `SCTerminalLockCrew` | feature | 1 | 1 |
| `SCTerminalLockEmma` | feature | 1 | 1 |
| `SCTerminalLockEmmaData` | feature | 1 | 1 |
| `SCTerminalLockPhone` | feature | 4 | 6 |
| `SCTerminalLockPhysical` | feature | 1 | 1 |
| `SCTerminalLockRadio` | feature | 4 | 6 |
| `SCTerminalLockRival` | feature | 1 | 1 |
| `SCTerminalLockSearch` | feature | 1 | 1 |
| `SCTerminalLockStashes` | feature | 1 | 1 |
| `SCTerminalLockState` | feature | 1 | 1 |
| `SCTerminalLockStory` | feature | 1 | 1 |
| `SCTerminalLockStoryData` | feature | 1 | 1 |
| `SCTerminalLockUI` | feature | 1 | 1 |
| `SCTerminalLockWheel` | feature | 1 | 1 |
| `SCTerminalLockWheelData` | feature | 1 | 1 |
| `SCTerminalLockWheelUI` | feature | 1 | 1 |
| `SCTerminalLockWords` | feature | 1 | 1 |
| `SCTerminalLocks` | feature | 3 | 5 |
| `SCTerminalLore` | feature | 1 | 1 |
| `SCTerminalPayoff` | feature | 1 | 1 |
| `SCTerminalPersona` | feature | 1 | 1 |
| `SCTerminalPersonaDiscovery` | feature | 1 | 1 |
| `SCTerminalPersonaDuty` | feature | 1 | 1 |
| `SCTerminalPersonaEllis` | feature | 1 | 1 |
| `SCTerminalPersonaSpiffy` | feature | 1 | 1 |
| `SCTerminalPersonaUI` | feature | 1 | 1 |
| `SCTerminalPresentation` | feature | 1 | 1 |
| `SCTerminalRadio` | feature | 1 | 1 |
| `SCTerminalRadioUI` | feature | 1 | 1 |
| `SCTerminalRadioWorkUI` | feature | 1 | 1 |
| `SCTerminalScanUI` | feature | 1 | 1 |
| `SCTerminalServices` | feature | 1 | 1 |
| `SCTerminalSystem` | feature | 1 | 1 |
| `SCTerminalWorld` | feature | 1 | 1 |
| `SCThreatSet` | core | 1 | 1 |
| `SCTopology` | core | 1 | 1 |
| `SCTrade` | feature | 1 | 1 |
| `SCTraderCatalog` | feature | 1 | 1 |
| `SCTraderSocial` | feature | 1 | 1 |
| `SCTraderTradeUI` | feature | 1 | 1 |
| `SCTraderVehicleGuard` | feature | 1 | 1 |
| `SCTraderVisits` | feature | 1 | 1 |
| `SCTrapCraftWork` | feature | 1 | 1 |
| `SCTrapLineWork` | feature | 2 | 4 |
| `SCTrapperWork` | feature | 1 | 1 |
| `SCTrappingXP` | feature | 3 | 3 |
| `SCUI` | feature | 1 | 1 |
| `SCUIContext` | feature | 1 | 1 |
| `SCUIHomeTrip` | feature | 1 | 1 |
| `SCUserOptions` | feature | 2 | 2 |
| `SCVehicle` | core | 1 | 1 |
| `SCVehicleRefuel` | feature | 1 | 1 |
| `SCVehicleUnload` | feature | 1 | 1 |
| `SCVehicleUpkeep` | feature | 1 | 1 |
| `SCViewControl` | feature | 1 | 1 |
| `SCVitalsTrace` | feature | 1 | 1 |
| `SCVoiceLayers` | feature | 1 | 1 |
| `SCVoiceMemory` | feature | 1 | 1 |
| `SCWorkRoutes` | core | 1 | 1 |
| `SCWorkTransport` | feature | 1 | 1 |
| `SCWorkVoice` | feature | 1 | 1 |
| `SCWorkVoiceLines` | feature | 1 | 1 |
| `SCZombieAttack` | feature | 1 | 1 |
| `SCZombieTargeting` | feature | 1 | 1 |
| `SCCall` | core | 1 | 1 |
| `SCConfig` | core | 2 | 4 |
| `SCCustody` | feature | 1 | 1 |
| `SCCustodyWorkChecks` | feature | 1 | 1 |
| `SCDiagnostics` | core | 8 | 19 |
| `SCLifecycle` | core | 1 | 1 |
| `SCNamespace` | core | 1 | 1 |
| `SCNativeList` | core | 1 | 1 |
| `SCNet` | core | 1 | 1 |
| `SCRegistry` | core | 1 | 1 |
| `SCSaveSections` | core | 1 | 1 |
| `SCStableValue` | core | 1 | 1 |
| `SCTransaction` | core | 1 | 1 |
| `SCVitals` | core | 1 | 1 |

</details>

<details>
<summary>SCPersistence outgoing dependencies by target</summary>

| Target | Layer | Sites | References |
| --- | --- | --- | --- |
| `SCActor` | core | 7 | 19 |
| `SCBanditCaptivity` | feature | 3 | 6 |
| `SCBaseFuel` | feature | 1 | 3 |
| `SCBaseLife` | feature | 3 | 5 |
| `SCCommands` | feature | 1 | 3 |
| `SCDiary` | feature | 1 | 1 |
| `SCDowntime` | feature | 2 | 6 |
| `SCExpedition` | feature | 4 | 5 |
| `SCExpeditionNotes` | feature | 1 | 1 |
| `SCFactions` | feature | 3 | 8 |
| `SCFarmWork` | feature | 1 | 1 |
| `SCFolkIdentity` | feature | 2 | 7 |
| `SCGameplayUtil` | core | 2 | 5 |
| `SCGuardPost` | feature | 2 | 4 |
| `SCHandover` | feature | 1 | 3 |
| `SCHomeTrip` | feature | 1 | 2 |
| `SCHygieneClothing` | feature | 1 | 2 |
| `SCNames` | core | 2 | 12 |
| `SCNativeWorkout` | feature | 3 | 6 |
| `SCPerformance` | core | 8 | 19 |
| `SCPersonalItems` | feature | 4 | 11 |
| `SCPickupJourney` | feature | 1 | 1 |
| `SCPickupService` | feature | 4 | 7 |
| `SCRadioEndpoints` | feature | 2 | 2 |
| `SCTrade` | feature | 1 | 3 |
| `SCTraderVisits` | feature | 2 | 4 |
| `SCVehicle` | core | 10 | 35 |
| `SCViewSession` | feature | 3 | 8 |
| `SCWorkTransport` | feature | 1 | 1 |
| `SCCall` | core | 9 | 12 |
| `SCCampJobs` | feature | 2 | 4 |
| `SCConfig` | core | 20 | 33 |
| `SCDiagnostics` | core | 14 | 32 |
| `SCForceEntryState` | core | 2 | 2 |
| `SCLifecycle` | core | 2 | 3 |
| `SCNamespace` | core | 1 | 1 |
| `SCNativeList` | core | 1 | 3 |
| `SCRegistry` | core | 17 | 24 |
| `SCSaveSections` | core | 6 | 7 |
| `SCSpeechColors` | feature | 3 | 3 |
| `SCStableValue` | core | 5 | 5 |
| `SCVitals` | core | 3 | 3 |

</details>

<details>
<summary>SCRuntime outgoing dependencies by target</summary>

| Target | Layer | Sites | References |
| --- | --- | --- | --- |
| `SCALifeAdapter` | feature | 4 | 7 |
| `SCActionSupervisor` | core | 1 | 1 |
| `SCActor` | core | 6 | 18 |
| `SCAutonomy` | feature | 3 | 5 |
| `SCBackground` | core | 1 | 3 |
| `SCBanditCaptivity` | feature | 1 | 5 |
| `SCBanditsAdapter` | feature | 4 | 7 |
| `SCBanter` | feature | 2 | 6 |
| `SCBaseFuel` | feature | 1 | 1 |
| `SCBaseLife` | feature | 4 | 8 |
| `SCBaseWatch` | feature | 6 | 12 |
| `SCBaseWork` | feature | 3 | 5 |
| `SCBuildingControls` | feature | 2 | 3 |
| `SCBuildingScan` | feature | 1 | 2 |
| `SCBuildingSecurity` | feature | 1 | 1 |
| `SCCampFireResponse` | feature | 4 | 6 |
| `SCChefWork` | feature | 1 | 1 |
| `SCCombatActionTypes` | feature | 1 | 1 |
| `SCCommands` | feature | 2 | 4 |
| `SCCommunity` | feature | 2 | 2 |
| `SCCompanionGifts` | feature | 3 | 5 |
| `SCConvoy` | feature | 3 | 5 |
| `SCDecision` | feature | 3 | 4 |
| `SCDialogue` | feature | 2 | 4 |
| `SCDiary` | feature | 2 | 4 |
| `SCDowntimeActivities` | feature | 1 | 1 |
| `SCDowntimeRespect` | feature | 1 | 1 |
| `SCDowntimeStudy` | feature | 1 | 1 |
| `SCDriving` | core | 5 | 13 |
| `SCEncounter` | feature | 1 | 3 |
| `SCExpedition` | feature | 7 | 17 |
| `SCExpeditionCar` | feature | 1 | 1 |
| `SCExpeditionForests` | feature | 1 | 1 |
| `SCExpeditionIntegration` | feature | 1 | 1 |
| `SCExpeditionKinds` | feature | 1 | 1 |
| `SCExpeditionMap` | feature | 1 | 1 |
| `SCExpeditionNotes` | feature | 1 | 1 |
| `SCExpeditionPhases` | feature | 1 | 1 |
| `SCExpeditionPlaces` | feature | 1 | 1 |
| `SCExpeditionRoute` | feature | 1 | 2 |
| `SCExpeditionTargets` | feature | 1 | 1 |
| `SCExpeditionTrapLine` | feature | 1 | 1 |
| `SCFactionBehavior` | feature | 2 | 2 |
| `SCFactionContracts` | feature | 2 | 2 |
| `SCFactionRecruitment` | feature | 1 | 1 |
| `SCFactionWorld` | feature | 1 | 1 |
| `SCFactions` | feature | 6 | 18 |
| `SCFarmWork` | feature | 1 | 1 |
| `SCFieldWork` | feature | 1 | 5 |
| `SCFirstMeeting` | feature | 3 | 5 |
| `SCFishing` | feature | 2 | 4 |
| `SCFishingNets` | feature | 1 | 2 |
| `SCGameplayUtil` | core | 7 | 13 |
| `SCGatherWork` | feature | 1 | 1 |
| `SCGeneratorRefuel` | feature | 1 | 1 |
| `SCGeneratorServices` | feature | 1 | 2 |
| `SCGestures` | feature | 1 | 3 |
| `SCGridControl` | feature | 1 | 2 |
| `SCGuidance` | feature | 2 | 3 |
| `SCHabits` | feature | 1 | 1 |
| `SCHomeTrip` | feature | 1 | 1 |
| `SCHouseholdRefugee` | feature | 1 | 2 |
| `SCInfectionCrisis` | feature | 3 | 5 |
| `SCInventoryIndex` | core | 1 | 3 |
| `SCKeySpotter` | feature | 3 | 5 |
| `SCLifeEvents` | feature | 2 | 2 |
| `SCLoggingWork` | feature | 1 | 1 |
| `SCMedicalUI` | feature | 1 | 5 |
| `SCNativeVisualActions` | core | 1 | 1 |
| `SCOddballRoadside` | feature | 2 | 3 |
| `SCOddballs` | feature | 1 | 1 |
| `SCPZOptimizerAdapter` | feature | 3 | 4 |
| `SCPerformance` | core | 7 | 23 |
| `SCPersistence` | composition | 11 | 37 |
| `SCPickupService` | feature | 6 | 15 |
| `SCPickupUI` | feature | 1 | 1 |
| `SCPlayerCare` | feature | 2 | 4 |
| `SCPowerNight` | feature | 1 | 2 |
| `SCQuirks` | feature | 1 | 1 |
| `SCRadioEndpoints` | feature | 1 | 1 |
| `SCRadioOrders` | feature | 2 | 2 |
| `SCRadioOrdersUI` | feature | 2 | 2 |
| `SCRadioWork` | feature | 1 | 2 |
| `SCScheduler` | core | 8 | 13 |
| `SCSenses` | core | 2 | 6 |
| `SCSpawn` | core | 5 | 18 |
| `SCStayWithMeAdapter` | feature | 3 | 4 |
| `SCSteering` | core | 2 | 4 |
| `SCTVWatching` | feature | 1 | 3 |
| `SCTaxiBooking` | feature | 1 | 1 |
| `SCTaxiCab` | feature | 1 | 1 |
| `SCTaxiFares` | feature | 1 | 1 |
| `SCTaxiService` | feature | 3 | 8 |
| `SCTerminal` | feature | 1 | 1 |
| `SCTerminalDrawers` | feature | 3 | 6 |
| `SCTerminalHardware` | feature | 3 | 5 |
| `SCTerminalLockPhone` | feature | 1 | 2 |
| `SCTerminalLockRadio` | feature | 1 | 2 |
| `SCTrade` | feature | 3 | 5 |
| `SCTraderCatalog` | feature | 1 | 1 |
| `SCTraderSocial` | feature | 1 | 1 |
| `SCTraderTradeUI` | feature | 1 | 1 |
| `SCTraderVehicleGuard` | feature | 2 | 3 |
| `SCTraderVisits` | feature | 5 | 8 |
| `SCUI` | feature | 3 | 7 |
| `SCUIBridge` | feature | 6 | 20 |
| `SCUIGuidance` | feature | 1 | 1 |
| `SCVehicle` | core | 7 | 21 |
| `SCVehicleHotwire` | feature | 2 | 2 |
| `SCVehicleRefuel` | feature | 1 | 1 |
| `SCVehicleUnload` | feature | 1 | 1 |
| `SCVehicleUpkeep` | feature | 1 | 1 |
| `SCViewControl` | feature | 2 | 4 |
| `SCViewSession` | feature | 2 | 3 |
| `SCVitalsTrace` | feature | 2 | 4 |
| `SCWorkTransport` | feature | 1 | 1 |
| `SCWorkVoice` | feature | 2 | 4 |
| `SCZombieAttack` | feature | 4 | 13 |
| `SCZombieTargeting` | feature | 2 | 4 |
| `SCCall` | core | 6 | 12 |
| `SCConfig` | core | 9 | 27 |
| `SCDiagnostics` | core | 19 | 43 |
| `SCLifecycle` | core | 2 | 2 |
| `SCNamespace` | core | 1 | 1 |
| `SCRegistry` | core | 6 | 10 |
| `SCVitals` | core | 1 | 1 |

</details>

## Replay coverage and observations

L0 adds 18 car rows. Eight start timers after wall and active clocks diverge, nine pair adjacent bad descriptor groups, and one checks that a different blocker survives successful site unloading. The prior 577 rows and the other 21 goldens are preserved. The controls detect two wrong timer starts, swapped descriptor rejection order and clearing every site blocker.

Some existing optional providers use different guards. General work admission can treat an absent callable as a fallback and preserve a refusal from a present callable. Pickup accepts truthy booked-ride answers and Taxi checks explicit true. These are existing behaviors covered by their respective migrations.

## Completed roles

The final engine ceiling contains zero core-to-feature sites. The 35 existing
native-family sites and their 82 references are held at the L0 ceiling.
Composition remains responsible for feature wiring.

| Role | Provider order | Callable members | Readable values |
| --- | --- | --- | --- |
| `attackState` | `ZombieAttack` | `underAttack` | None |
| `bookedRides` | `PickupService`, `TaxiService` | `allowsBookedPassenger` | None |
| `camp` | `BaseLife` | `active`, `admitsWork`, `admitsStairTransit`, `allowsFloorTransit`, `isInside`, `isOutdoorSquare`, `job`, `noteWorkAccessChanged`, `restriction`, `watchMovementPermitted` | None |
| `campRelations` | `Community` | `relation` | None |
| `campThreats` | `BaseAlert` | `peek` | None |
| `combatIntent` | `Combat` | `peek` | None |
| `companionControls` | `UI` | `selectedActor`, `steerHotkey` | `DEFAULT_STEER_HOTKEY` |
| `crowdYield` | `Banter` | `crowdYield`, `crowdYieldClear` | None |
| `detentionState` | `BanditCaptivity` | `savedFacts` | None |
| `drivingFitness` | `Habits` | `isImpairedDriver` | None |
| `expeditionReturn` | `Expedition` | `stalledReturnReceiptFor` | None |
| `externalFollowerOwnership` | `StayWithMeAdapter` | `owns` | None |
| `externalNpcRecognition` | `ALifeAdapter` | `owns`, `relationship` | None |
| `homeApproach` | `HomeTrip` | `campUnchanged`, `current`, `finalApproachFor` | None |
| `hostileNpcOwnership` | `BanditsAdapter` | `owns` | None |
| `nearbySpeech` | `Dialogue` | `sayNearPlayer` | None |
| `orders` | `Commands` | `peek`, `restore` | None |
| `personalOwnership` | `PersonalItems` | `personalRecord` | None |
| `recruitArrival` | `FirstMeeting` | `attempted`, `ready`, `spawned`, `wants` | None |
| `rideDefense` | `TaxiService` | `canDefend` | None |
| `roadParkingFit` | `ExpeditionCar` | `footprint` | None |
| `roads` | `ExpeditionRoute` | `escapeRouteAllowed`, `plan`, `planAvoidingAll`, `returnEntryObserved`, `stalledReturnPathKey` | None |
| `seatingRestrictions` | `Oddballs` | `groupForActor` | None |
| `spacingDiagnostics` | `Positioning` | `debug` | None |
| `spacingReset` | `Positioning` | `reset` | None |
| `spawnPlacement` | `Encounter` | `chooseSpawnSquare` | None |
| `speechIdentity` | `SpeechColors` | `assign`, `forRecord`, `normalize`, `reset` | None |
| `stairThreats` | `StairCombat` | `incoming` | None |
| `survivorGroups` | `Factions` | `group`, `list`, `preparePartyAllyCheck`, `relationshipBetween` | None |
| `survivorIdentity` | `FolkIdentity` | `savedFacts`, `savedId` | None |
| `terminalPower` | `TerminalWorld` | `powered` | None |
| `vehicleReservations` | `TraderVisits` | `mayDrive` | None |

## Fixture registrations added during migration

The registration is tied to the named slot. A test can replace the slot without registering again. The resident-consumer UI reset starts its second phase with a fresh namespace before the UI provider loads.

| Harness or fixture | Declared roles |
| --- | --- |
| `tests/core/camp_role_navigation_harness.lua` | `camp` from `BaseLife` |
| `tests/core/driving_harness.lua` | `drivingFitness` from `Habits` |
| `tests/core/first_meeting_harness.lua` | `spawnPlacement` from `Encounter` |
| `tests/core/ladder_route_harness.lua` | `camp` from `BaseLife` |
| `tests/core/names_harness.lua` | `campRelations` from `Community` |
| `tests/core/navigation_traversal_regression_harness.lua` | `campThreats` from `BaseAlert` |
| `tests/core/nickname_life_harness.lua` | `campRelations` from `Community` |
| `tests/core/oddball_loretta_fixture.lua` | `orders` from `Commands` |
| `tests/core/oddball_loretta_vehicle_harness.lua` | `seatingRestrictions` from `Oddballs` |
| `tests/core/persistence_transaction_harness.lua` | `survivorGroups` from `Factions` |
| `tests/core/production_spawn_harness.lua` | `spawnPlacement` from `Encounter` |
| `tests/core/steering_harness.lua` | `companionControls` from `UI` |
| `tests/core/trade_persistence_recovery_harness.lua` | `survivorGroups` from `Factions` |
| `tests/essential/booked_ride_roles_harness.lua` | `vehicleReservations` from `TraderVisits` |
| `tests/essential/resident_absence_harness.lua` | `orders` from `Commands` |
| `tests/gameplay/allegiance_matrix_fixture.lua` | `externalFollowerOwnership` from `StayWithMeAdapter`, `externalNpcRecognition` from `ALifeAdapter`, `hostileNpcOwnership` from `BanditsAdapter`, `orders` from `Commands` |
| `tests/gameplay/diary_harness.lua` | `campRelations` from `Community` |
| `tests/gameplay/human_combat_regressions.lua` | `externalNpcRecognition` from `ALifeAdapter` |
| `tests/gameplay/stay_with_me_combat_harness.lua` | `externalNpcRecognition` from `ALifeAdapter` |
| `tests/gameplay/storage_route_yield_regression_harness.lua` | `camp` from `BaseLife`, `expeditionReturn` from `Expedition`, `orders` from `Commands` |
| `tests/ui/nickname_display_harness.lua` | `campRelations` from `Community` |

## Native family migration

The native inventory below measures 0.27.375 at `3c2a77f3` before the native-action changes. The lexical ceiling has 35 sites and 82 references across the native facade and traversal family. The six core-to-composition sites remain allowed. Each callback is a distinct lexical scope.

| Stage | Sites moved | References moved | Native sites after | Native references after |
| --- | --- | --- | --- | --- |
| N0 | 0 | 0 | 35 | 82 |
| N1 | 9 | 23 | 26 | 59 |
| N2 | 13 | 31 | 13 | 28 |
| N3 | 13 | 28 | 0 | 0 |

| Stage | Source | Scope | Target | Members | Role | References |
| --- | --- | --- | --- | --- | --- | --- |
| N1 | SCNativeActions.lua:302,303 | commandSerial | SCCommands | `peek` | `orders` | 3 |
| N1 | SCNativeActions.lua:395,396 | nativeAttackRange | SCCombat | `meleeRange` | `meleeRules` | 3 |
| N1 | SCNativeActions.lua:7088 | actions.friendInSwingArc | SCCombat | `friendlyFireBlocked` | `meleeRules` | 1 |
| N1 | SCNativeActions.lua:7172 | attack | SCStayWithMeAdapter | `owns` | `externalFollowerOwnership` | 2 |
| N1 | SCNativeActions.lua:7178,7179,7203,7204,7205 | attack | SCCommands | `peek` | `orders` | 6 |
| N1 | SCNativeActions.lua:7182,7183 | attack | SCBanditsAdapter | `owns`, `relationship` | `hostileNpcOwnership` | 3 |
| N1 | SCNativeActions.lua:7186,7187 | attack | SCALifeAdapter | `owns`, `relationship` | `externalNpcRecognition` | 3 |
| N1 | SCNativeTraversalActions.lua:152 | considerWallClimbReaction | SCCommands | `peek` | `orders` | 1 |
| N1 | SCNativeTraversalActions.lua:164 | considerWallClimbReaction | SCDialogue | `lastSpokenAt`, `say` | `companionSpeech` | 1 |
| N2 | SCNativeActions.lua:12 | file scope | SCNativeCareActions | File load | Remove require | 1 |
| N2 | SCNativeActions.lua:2551,2552 | restoreWorkInventory | SCBandageWash | `returnContainerAllowed` | `washReturn` | 2 |
| N2 | SCNativeActions.lua:4061,4062 | habitAction.stage | SCWorkTransport | `transferVerified` | `verifiedTransfer` | 3 |
| N2 | SCNativeActions.lua:5457 | actions.campRecipeStatus | SCCampCraft | `recipe` | `campRecipes` | 2 |
| N2 | SCNativeActions.lua:5466,5469 | actions.startCampCraft | SCCampCraft | `recipe`, `validSurface` | `campRecipes` | 3 |
| N2 | SCNativeActions.lua:5945 | actions.startDowntimeAction | SCNativeCareActions | `after`, `before`, `create`, `guardDrying`, `handles`, `valid` | `careActions` | 1 |
| N2 | SCNativeActions.lua:6319,6320,6321 | plankBarricadeValid | SCBaseLife | `barricadeJobCurrent` | `camp` | 3 |
| N2 | SCNativeActions.lua:6389,6390,6391,6392 | startBarricade | SCPersonalItems | `isProtected` | `personalOwnership` | 5 |
| N2 | SCNativeActions.lua:73 | file scope | SCNativeProcedures | File load | Remove require | 1 |
| N2 | SCNativeActions.lua:7890 | actions.activityStatus | SCNativeWorkout | `isActive` | `exerciseActivity` | 3 |
| N2 | SCNativeActions.lua:797,798 | leaveSeating | SCDowntime | `noteNativeBedExit` | `bedExitNotice` | 3 |
| N2 | SCNativeActions.lua:8046 | actions.interruptOwnedActivity | SCNativeWorkout | `interrupt` | `exerciseActivity` | 1 |
| N2 | SCNativeActions.lua:8172,8173 | actions.resetActivity | SCNativeWorkout | `interrupt` | `exerciseActivity` | 3 |
| N3 | SCNativeActions.lua:3080,3081 | actions.startVehicleRefuel/callback#1 | SCVehicleRefuel | `canContinue` | `vehicleFuelling` | 3 |
| N3 | SCNativeActions.lua:3111 | actions.startGeneratorService/callback#2 | SCGeneratorServices | `canContinue` | `generatorServicing` | 1 |
| N3 | SCNativeActions.lua:3135,3136,3137 | actions.startGeneratorRefuel/callback#1 | SCGeneratorRefuel | `canContinue` | `generatorFuelling` | 3 |
| N3 | SCNativeActions.lua:3151,3152,3153 | actions.startGeneratorRefuel/callback#2 | SCGeneratorRefuel | `recordTransfer` | `generatorFuelling` | 3 |
| N3 | SCNativeActions.lua:3177,3178 | actions.startTireInflation/callback#1 | SCVehicleUpkeep | `canContinue` | `vehicleUpkeep` | 2 |
| N3 | SCNativeActions.lua:3204,3205 | actions.startVehicleAreaApproach/callback#1 | SCVehicleUpkeep | `canApproach` | `vehicleUpkeep` | 2 |
| N3 | SCNativeActions.lua:3233,3234 | actions.startVehicleWash/callback#1 | SCVehicleUpkeep | `canContinue` | `vehicleUpkeep` | 2 |
| N3 | SCNativeActions.lua:3296 | actions.startVehicleWashFill/callback#1 | SCVehicleUpkeep | `canFill` | `vehicleUpkeep` | 2 |
| N3 | SCNativeActions.lua:34 | file scope | SCCleaningSupplies | File load | Remove require | 1 |
| N3 | SCNativeActions.lua:3793,3794 | actions.startCleaningFluidTransfer | SCBaseWork | `canMixCleaning` | `cleaningWork` | 2 |
| N3 | SCNativeActions.lua:3806 | actions.startCleaningFluidTransfer/callback#1 | SCBaseWork | `canMixCleaning` | `cleaningWork` | 1 |
| N3 | SCNativeActions.lua:3828 | actions.startCleaningFluidTransfer/callback#2 | SCBaseWork | `canMixCleaning` | `cleaningWork` | 2 |
| N3 | SCNativeActions.lua:3848,3849,3853,3854 | actions.startCleaningFluidTransfer/callback#3 | SCCleaningSupplies | `inspect` | `cleaningSupplies` | 4 |

### Native fixture stub ledger

Registrations preserve the members used by the migrated sites. A fixture that loads the real provider can keep replacing its owner slot or individual functions. The role resolves that slot at the next read.

| Group | Stub or missing owner | Migration |
| --- | --- | --- |
| Lifecycle/container-visuals | BaseLife | No registration. It supplies storage lookups only. |
| Lifecycle/character-depth-persistence | NativeWorkout | No registration. It supplies restoreLoan only. |
| Behaviour/bandit-camp | BaseLife, Dialogue | BaseLife supplies active only. Register companionSpeech for the say stub. |
| Behaviour/behaviour.stay-with-me-protection | ALifeAdapter | Existing externalNpcRecognition registration remains. |
| Behaviour/barricade-action | BaseLife | Register camp for the barricadeJobCurrent stub. |
| Behaviour/cleaning-mixtures | Downtime | No registration. Its cleaning stub lacks noteNativeBedExit. |
| Behaviour/native-drink-action | WorkTransport | Register verifiedTransfer for transferVerified. |
| Behaviour/native-smoking-action | WorkTransport | Register verifiedTransfer for transferVerified. |
| Behaviour/production | Downtime | No registration. Its workflow stubs lack noteNativeBedExit. |
| Cargo/fuel-native-transfers-generator-and-delivery | BaseLife, BaseWork, PersonalItems, VehicleRefuel, WorkTransport | No registration. The stubs lack the new members or preserve an absent slot. |
| Cargo/fuel-native-transfers-generator-and-delivery | Commands | Register orders for peek, including the command serial. |
| Cargo/navigation-traversal-regression | Dialogue | Register companionSpeech for the wall-climb speech and cooldown stub. |

### Native fixture changes by release

The original 22 golden files stayed byte-identical throughout. N0 added
184 dispatch rows, 80 attack rows and a separate regression group for role
ownership, speech colors and personal writing implements. The two new
goldens stayed byte-identical through N6.

N1 also registers the melee rules stub in the attack matrix. N2 places the
care and bedside fixtures after their explicit client providers and
preserves the stock action module order. The care contract includes the
existing before and after callbacks. N3 adds the namespace after the setup
fixture in four groups so the new providers register after fixture setup.
The cargo test binds the native refuel requesters and checks replacement,
absence and transfer receipt delivery through the queued callbacks.

### Follow-up gaps

- User kept this behavior. Order reads in attack propagate an exception. Command serial and wall-climb reactions use their existing protected reads.
- User kept this behavior. Attack returns the readiness refusal reason without forwarding its separate delay details. The readiness API still returns its original delay table.

## Voice, companion view and event review

The pool replay found 83 topics registered twice by the same Work Voice owner.
Its two existing registration paths retain their timing and line order. The
audit found no topic shared by competing owners. Extension records stay
registered if a later base definition has the same line. That line is shown
once while the base includes it, and the extension can contribute it again
if the owner replaces the base.

Unknown companion order or activity IDs map to `other` and log once per field
and value. The proposed health band cutoffs remain internal and are listed in
the API handoff. The source manifest keeps the view in the feature layer.

The lifecycle inventory keeps the original ten event names and their
argument expressions. Draft `order.changed` covers committed order changes
with a new serial. A temporary expedition Stay or restored state with the
same serial remains silent. Draft `trip.returned` covers completed returns
and completed Send Home trips. A failed trip or a team lost in full can end
without a return event. A trial companion can leave or die before qualifying
for a permanent recruitment event.
