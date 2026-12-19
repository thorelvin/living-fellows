# Expedition car state and field inventory

This inventory describes the 0.27.359 baseline at `c26e213201551a59e742dbb0dccfc84ee75b64ab`. Bare line numbers refer to `SCExpeditionCar.lua` in that revision. The descriptor is normally attached to `mission.scout.vehicle`. Scout phase, car state and car leg are distinct saved values. [SCExpeditionCar.lua](../LivingFellows/42/media/lua/client/SCExpeditionCar.lua)

## States and writers

The contract enumerates 16 states at 2871. The normal outbound constructor supplies `walking_to_car`, `outbound` and matching scout phase. The field Send Home constructor supplies `walking_to_car`, `home` and `field=true`. The installer sets the field scout phase from the car. Source `SCExpedition.lua` 1488–1522, this module 3708–3716 and `SCExpeditionKinds.lua` 281–286.

There are 38 assignments to `trip.state`, of which 25 are inside `pulse`. The conditional assignments at 1678, 2458, 2493, 2583 and 2604 are one site each. The radio resume commit at 3664 is one site with the local alternatives below. Four `result.state` assignments remap the validated save, and three restore assignments in two other modules are listed separately from constructors and serialization.

| State | Leg in ordinary play | Writers and conditions | Immediate scout phase | Ordinary cold restore |
| --- | --- | --- | --- | --- |
| `walking_to_car` | Outbound, or field home | Outbound and field constructors, plus gear-preparation restore overrides | Launch sets `walking_to_car` | `interrupted_by_load`, subject to preparation overrides |
| `boarding_out` | Outbound | 1678 road recovery due, 2458 outbound walk with key, 2493 restart checks and key | Same | `interrupted_by_load` |
| `driving_out` | Outbound | 2583 accepted native departure | Same | `interrupted_by_load` |
| `unloading_site` | Outbound | 2604 verified outbound native arrival | Same | Kept |
| `parked_at_site` | Outbound | 2829 engine stop and ownership-checked exit complete at site | `inbound` if recall pending, otherwise `outbound` | Kept |
| `returning_to_car` | Home, or outbound fuel resupply | 1938 parked recall, 1992 fuel station retarget, 2275 parked scout already inbound, 2283 returning hold with `car_not_loaded`, 3118 stream restore | Same for live transitions | `interrupted_by_load` for an ordinary return, `returning_to_car` for stream recovery, fishing override below |
| `boarding_home` | Home, or outbound multi-site fuel en route to its next drive | 1678 home road recovery due, 1906 verified stop on driving recall, 2458 field walk with key, 2466 return walk with key, 2493 home restart with key, 3664 radio resume | Same, including outbound fuel at 2466 | `interrupted_by_load` |
| `driving_home` | Home | 2583 successful home departure, 3664 radio drive restart | Same | `interrupted_by_load` |
| `parking_home` | Home | 2300 field hold recheck, 2341 ordinary parking retry, 2604 verified home native arrival, 2647 stopped within 15 tiles of the home road entry after a qualifying failure | Same | `interrupted_by_load` |
| `unloading_home` | Home | 2684 verified field roadside clearance, 2712 verified parking and settle, 3664 radio resume at an already clear field stop | Same | Kept |
| `boarding_rollback` | Either | 1925 recall before departure, 2506 door poll rollback, 2512 seating timeout, 2535 departure-readiness refusal without road hold, 2571 deferred drive exceeds boarding deadline, 2580 hard drive refusal without road hold | Recall sets `boarding_rollback`. All five pulse writes retain boarding phase | Kept |
| `fallback_unloading` | Either | 1655 road recovery timeout with car present, 1967 trap-line reunion when at least one member still needs to unload, 2249 parking failure fallback, 2359 loaded held timeout, 2391 fishing return expires with car present, 2479 restart checks require walking, 2657 failed drive without road hold, 2667 interrupted drive without player aboard, 3664 radio pass-through | Same | Kept |
| `held` | Either | 1481 `hold` records blocker and previous state. Its callers include road hold and pulse safety, restore and readiness checks | Retains previous phase | Kept normally. Field parking, radio and recovery can remap it |
| `interrupted_by_load` | Either | 2314 loaded car appears during restart hold, 3109/3113/3120 restore remaps | 2314 retains phase. Restore normally projects `interrupted_by_load` into scout phase | Kept or remapped by saved stream recovery |
| `abandoned` | Either | 1353 verified abandonment to walking, 1790 dead-driver recovery with no replacement through this path | `inbound` if recall requested or leg home, otherwise `outbound`. 1790 retains the phase if prior state was `parked_at_site` or `home_wait`, or if the scout was already `awaiting_player` | Kept |
| `home_wait` | Home | 1920 nearby recall before anyone boarded, 2844 home unload and save/arrival gates have passed | Camp unload `awaiting_player`, field unload `inbound`. Nearby recall chooses `awaiting_player` if already at camp, otherwise `inbound` | Kept |

The live leg is initialized in the two constructors. Further leg writes are 1893 (road-held recall), 1906 (driving recall), 1913 (pre-departure recall), 1938 (parked recall), 1961 (trap-line reunion), 1992 (fuel retarget to outbound) and 2275 (parked-to-return). A recall during `unloading_site` only records intent at 1932. The next unload writes `parked_at_site` with scout phase `inbound` and clears the car return flag before the following pulse changes the leg. When a trap-line reunion releases its old camp car, 1964 sets `inbound` after safe abandonment on foot, or 1968 sets `fallback_unloading` if the team still needs to unload.

Field radio pause records `radioResumeState` and retains the car state. The local `state` in `resumeHome` is initialized from `trip.radioResumeState` at 3634. 3640 selects `boarding_home` after a cold resume passes readiness and key checks, 3643 selects `unloading_home` if parking clearance is already established, and 3659 selects `driving_home` on accepted drive restart. The alternate saved states `walking_to_car`, `boarding_home`, `unloading_home`, `fallback_unloading` and `boarding_rollback` pass through. 3664 commits exactly once, publishes the phase at 3665 and clears the radio hold at 3666. Pending stop or failed readiness keeps the hold.

## Save and restore variants

- `copyDescriptor` validates the enum and two allowed leg values independently. It imposes field-home, anchor, held-resume, radio-resume and recovery constraints. It does not impose a whole-matrix state/leg rule. `returning_to_car` on the outbound leg is deliberate for fuel. Its next boarding write at 2466 is always `boarding_home`, and the native drive at 2583 still chooses the outbound destination/phase by leg.
- `savedTransitionPhaseMatches` at 3094 accepts the leg's prior boarding phase for `boarding_rollback`. For `held` it requires `resumeState` to match the previous phase. Prior `walking_to_car` is valid on outbound or field, prior `returning_to_car` on home or multi-site fuel, and prior `interrupted_by_load`/`fallback_unloading` on either leg. Its phase map validates outbound boarding/driving/site unload and home boarding/driving/parking/unload against the leg. This supplements ordinary phase-to-state matches in the fuel and home-save validators. The live recall rollback also pairs state and phase directly at 1925–1926.
- `restoreDescriptor` first remaps the seven ordinary interrupted states (walking, both boarding states, both driving states, returning, parking), and field `held` resuming parking, at 3109. A saved radio marker takes precedence at 3113, remapping both car state and radio resume target to `interrupted_by_load`. Recovery without a radio marker takes the last decision: stream at 3118 becomes `returning_to_car` and road at 3120 becomes `interrupted_by_load`. Each remap clears the standard `resumeState`.
- Outside restore assignments are `Restore.installCar` in `SCExpedition.lua` 2844 (saved homeward fishing with returning scout phase) and 2849 (original walking state during fishing, general gear or trap-line preparation), plus `SCExpeditionWood.lua` 1155 (original walking state during wood preparation). Both former rules operate on the validated car alias before attaching it. Wood tests the saved car and mutates the installed car, then applies saved scout phase. `Restore.phaseAfterCar` in `SCExpedition.lua` 2767–2769 chooses interrupted phase only for an interrupted restored car. Trap-line restore discards a field car or one whose site stop fails the trap-line anchor check and retains the staged walking fallback.
- `campSaveReceipt` is valid only on a non-field car in `home_wait` or `abandoned`. Recovery is invalid in those states or `parked_at_site`. Stream recovery requires the home leg with `returning_to_car`, `held` resuming that state, or `interrupted_by_load`. A radio resume state requires `field=true` and cannot be `held`, `abandoned` or `home_wait`. The fields `fallbackReason` and `parkingRefusalReason` have different purposes. Only the former can substitute for the serialized blocker, and only for rollback or fallback.

[SCExpedition.lua](../LivingFellows/42/media/lua/client/SCExpedition.lua) · [SCExpeditionWood.lua](../LivingFellows/42/media/lua/client/SCExpeditionWood.lua) · [SCHomeTrip.lua](../LivingFellows/42/media/lua/client/SCHomeTrip.lua) · [SCExpeditionKinds.lua](../LivingFellows/42/media/lua/client/SCExpeditionKinds.lua)

## Saved top-level fields

`Car.copyDescriptor` projects 29 keys at 3044–3075, including optional and field-only keys. `Car.exportDescriptor` updates a loaded car's position before calling it. Constructors start from preflight and the selected camp/stop, `copyDescriptor` validates/copies the fields and the three cold-restore exceptions above can override the copy.

| Field | Live source and mutations | Consumer or save rule |
| --- | --- | --- |
| `state` | Constructors, transition and restore sites above | Pulse dispatch, boarding/seat routing, custody/arrival gates, debrief and status |
| `leg` | Constructors and seven writes above | Boarding, route goal, recovery and recall; home or outbound |
| `sqlId` | Selected car in either constructor | Native loaded vehicle lookup, seat/key custody, save receipt validation and cross-module identity |
| `script` | Selected car in either constructor | Native car model and seat/door/recovery checks; required string |
| `seats` | Preflight roster allocation | Native boarding, driver ownership, unload and field stop checks; exact roster map, distinct indices 0–31, leader at 0 |
| `parkingZoneId` | Selected marked bay or field roadside sentinel | Verify marked parking, resume geometry, field parking identity |
| `parking` | Bay rectangle or field roadside synthetic rectangle | Home parking containment and final fit; validated ground rectangle of at most 256 tiles |
| `departure` | Camp car departure or reviewed field stop point | Origin reference on outbound, return parking bay and road attach |
| `home` | Dispatch camp return point or field camp core. Trap-line `reconcileCamp` replaces it at 299/322 | Save/field anchor validation and retained trap-line camp-return geometry |
| `siteStop` | Outbound route exit or field stop. `retargetFuelStation` replaces at 1990 | Drive destination and restart, trap-line stop check; field value matches departure |
| `homeRoadEntry` | Outbound preflight or field stop entry; refreshed by pulse at 2543 | Departure attach, home route, parking recovery, radio resume; old incompatible outbound entries can be dropped |
| `homeRoadEntrySource` | Outbound constructor uses `bay`; pulse updates at 2544 | Copy validator and legacy entry rejection; field clears it |
| `fuelMultiSite` | `retargetFuelStation` at 1991 | Distinguishes outbound fuel reboarding; permits matching held/return phase on either leg |
| `position` | Field constructor initial car position, pulse at 2379/2441, live export at 3083 | Boarding standoff, fishing/road streaming recovery, restart and forensic location |
| `sitePoint` | Site unload at 2828 | Parked car fallback/reference for boarding/return approach and abandonment |
| `abandonedAt` | Safe abandonment at 1358 or dead-driver recovery 1789 | Exported abandonment point and expedition report/reference |
| `departureFuel` | Preflight value in either constructor | Saved snapshot validated at 0–1000 |
| `departureHeading` | Preflight value in either constructor | Saved snapshot validated within ±360 |
| `resumeState` | `hold` at 1480, road recall at 1894, cleared by dead-driver abandonment, cold restore and 2285 | Hold recovery selection, phase validation and radio holding; ordinary copy keeps it only in `held` |
| `returnRequested` | Recall-at-unload at 1932, cleared at 1961/2832 | Arriving site phase and direction after abandonment; serialized boolean independent of scout recall |
| `blocker` | Boarding, drive, parking, recovery and settlement routines set and clear it | Failure/retry classification, availability and status. Export caps length and preserves the original fallback cause |
| `lastFailure` | `parkingFailed` 2245 and native drive failure at 2618 | Parking recovery retains cause; save includes `reason`, optional ground point `at` and optional `obstacle` |
| `parkingRefusal` | `parkingFailed` 2243 and first native refusal at 2717 | Preserve first geometry/parking failure through hold and report; validated optional string |
| `recovery` | `Recovery.begin` 1604; progress, retry, fallback, arrival and abandonment update or clear it | Stream/road recovery budget, attempts, cause and origin, plus runtime timestamps described below |
| `engineStopped` | Successful unload at 1474, dead-driver settlement at 1765/1779; native departure and radio restart clear at 2584/3659 | Camp custody and field arrival/cancellation; optional non-field true, explicit field boolean |
| `campSaveReceipt` | Atomic camp-save barrier at 1320 | `campReturnReady`, `campSaveReady`, delivery custody evidence and restored exact-car receipt |
| `field` | Field constructor | Changes boarding, physical parking, radio hold, unload and arrival policy; field-only true in copied shape |
| `homeStop` | Reviewed field stop in field constructor | Live field clearance and camp identity; cross-validates departure, home, road entry and parking |
| `radioResumeState` | `holdHome` at 3585/3594, cold remap at 3114, cleared at 1354/3666 | Suppresses boarding and ordinary pulse; verified field resume selects the next state |

Ground points require finite coordinates in the world range at z=0. The optional `position`, `sitePoint` and `abandonedAt` copy as absent when invalid. `homeStop` holds `kind`, `baseId`, `point`, `core`, `roadEntry`, `boundaries`, `label`, `warning`, `provisional` and `clearanceOnArrival`. Parking adds `parking` and `zoneId`. Roadside adds `radius` and `roadWidth`, and validates camp-boundary clearance. The camp plan creates these fields, `copyFieldStop` at 3329 validates/sanitizes them, and `fieldParkingCurrent`/`fieldStopClear` validate them against current geometry. `campSaveReceipt` copies `version`, `sqlId`, `tagUUID`, `x`, `y`, `z`, `worldVersion`, `byteLength` and `sha256` from the native save barrier through `SCHomeTrip.lua` 109–127.

## Runtime-only top-level fields

These 21 trip fields occur in the car module and are excluded from the saved projection.

| Field | Producer and consumer |
| --- | --- |
| `approachStage` | Pulse sets or clears the parking approach stage at 2726/2768/2798 and uses it to select the next parking leg |
| `approachStartedAt` | Pulse starts/resets driveway or bay approach at 2726/2733/2768/2800 and uses its 30-second bound. Parking failure and radio resume also clear it |
| `boardStartedAt` | Boarding transitions and radio resume stamp the active boarding clock. Safety adjusts its value at 1014; pulse uses it for seat wait and deferred drive-start deadline |
| `boardingRally` | `squadRally` at 584 replaces it on leg changes. Rally/door/safety routines retain assigned layouts, hold and retry times; pulse clears it on drive start |
| `boardingStatus` | `boardingResult` 624/641 stores per-member result; refreshed rally clears it. `boardingSummary` and pulse diagnostics use it |
| `campSaveRetryAt` | `_campSaveBarrier` stores and checks transient save retry time at 1301/1304/1309/1317 |
| `campSaveTicket` | `_campSaveBarrier` stores the in-flight ticket at 1304; it and `releaseCampSave` inspect or retire it |
| `engineStopAt` | `stopOwnedEngine` stamps/resets the last ordering time at 1407/1415/1424 and uses it for its retry gate |
| `engineStopAttempts` | `stopOwnedEngine` tracks/restarts native stop attempts at the same sites |
| `fallbackReason` | Saved before stop/unload can replace blocker at 2819, restored or cleared at 2856 and cleared on road retry at 1680; copied as blocker in fallback or rollback |
| `missingSince` | Pulse starts missing-car time at 2435, tests timeout, and clears at 2316/2447 |
| `nextRecoveryCheckAt` | Pulse schedules field/generic parking held rechecks at 2299/2340; radio resume clears it |
| `nextRestartCheckAt` | Pulse schedules restart-held loaded-car recheck at 2312 |
| `parkingAligning` | Pulse tracks native final alignment at 2731/2733; parking failure and radio resume clear it |
| `parkingRecovery` | Near-road stopped failure sets at 2649; pulse uses and clears it when choosing the next parking approach at 2767/2797 |
| `parkingRefusalReason` | `parkingFailed` remembers the runtime cause for suppressing duplicate reports at 2253 |
| `parkingSettleStartedAt` | Pulse starts/checks final parking settle at 2706 and clears it at 2711/2716/2739 |
| `radioHoldCar` | `holdHome` keeps the live native vehicle reference at 3587/3596 for verified resume. Abandon and resume discard it |
| `recoveryAt` | Pulse sets ordinary held timeout at 2332 or restart-not-loaded timeout at 2319. Return/road retry/radio resume clears it |
| `roadObstructions` | `Recovery.rememberFixedObstructions` keeps leg and fixed-circle geometry at 1563. `fixedCircles` returns up to five recent circles for native road checks; pulse clears it on native arrival at 2598 |
| `statusMissingSince` | Pulse starts 5-second missing native drive-status wait at 2671 and clears it when status returns at 2676 |

`boardingRally` contains `leg`, `layout`, `hold`, `nextCheckAt` and `doorRetry`. `boardingStatus[id]` contains `reason`, `accepted`, `navigationReason`, `x`, `y`, `z`, `at` and `reportedAt`. `recovery` saves `kind`, `remainingMs`, `attempts`, `reason` and `origin`. `Recovery.begin`/`advance`/`roadPulse` maintain runtime `lastAt` and `nextAttemptAt`, which are omitted by `copyRecovery`. Radio hold and supply preparation update `lastAt` before returning early. Road obstruction circles retain `x`, `y`, `radius` and `fixedTerrain`. `returnStreams` is a separate weak-keyed module table for streaming approach bookkeeping, with entries set/cleared by road or fishing return/loaded-car processing.

## Outside readers and writers

The counts below cover shipped client Lua reads of the descriptor's raw `state` field, including validated saved descriptors and local aliases of `scout.vehicle`. `Read lines` counts physical source lines once. `Literal clauses` counts each direct string comparison on those lines. Computed status values, projected UI fields, unrelated vehicle/work states, state writes and tests are outside these totals.

| File | Read lines | Literal clauses | State read lines in 0.27.359 |
| --- | ---: | ---: | --- |
| `SCExpedition.lua` | 27 | 32 | 1178, 2097, 2768, 2848, 2852, 3639, 3733, 4062, 4198, 4299, 5340, 5895, 6248, 6860, 7054–7055, 7093, 7096, 7101–7103, 7146, 7585, 7615, 8337, 8778, 9404 |
| `SCHomeTrip.lua` | 11 | 11 | 690, 723, 886, 961, 979, 1005, 1043, 1080, 1247, 1250, 1372 |
| `SCExpeditionKinds.lua` | 6 | 5 | 286, 408, 605, 725, 742–743 |
| `SCExpeditionTrapLine.lua` | 3 | 3 | 49, 52, 313 |
| `SCExpeditionFuel.lua` | 2 | 1 | 1374, 1382 |
| `SCWorkVoice.lua` | 2 | 0 | 519, 543 |
| `SCExpeditionWood.lua` | 1 | 1 | 1154 |
| `SCForageExpedition.lua` | 1 | 1 | 54 |
| `SCNavigation.lua` | 1 | 2 | 4364 |
| `SCSupport.lua` | 1 | 0 | 224 |
| **Total** | **55** | **56** | 67 raw accessor occurrences across these lines |

Derived comparisons add three literal clauses at `SCExpeditionKinds.lua` 606 (`travel == "driving_out"`) and `SCWorkVoice.lua` 527/562 (`vehicleState == "abandoned"`/`"parked_at_site"`). Voice also uses `DRIVING[vehicleState]` to map phases to speech. `SCHomeTrip.lua` 1080 and `SCExpeditionFuel.lua` 1382 compare saved scout phase with the car state dynamically. `SCExpedition.lua` 3733 and `SCHomeTrip.lua` 1043/1247/1250 project state for status/debrief. `SCSupport.lua` 224–226 exports state, leg and blocker into diagnostics. UI consumes projected status.

| File | Other use of the descriptor |
| --- | --- |
| `SCExpedition.lua` | Creates the outbound descriptor at 1488–1496, reads its leg for legacy recall and return support, supplies the descriptor to Car serialization/restore, installs or discards the restored descriptor, and reads blocker, failure, recovery and car coordinates in status and streaming approach. Cargo/final settlement use native car identity and the Car gates. The alias `car` in `Restore.installCar` writes the two restore overrides at 2844/2849. |
| `SCHomeTrip.lua` | Uses aliases `campCar` for exact SQL ID/root custody and `vehicle` for reported location and failure. `savedLegacy` validates copied field car identity, home/stop, leg and phase, then installs its copy into the legacy envelope. Home status/cancel/arrival can call native Car barriers. |
| `SCExpeditionKinds.lua` | Installs validated field descriptor at 284 and sets its initial scout phase. Uses original state/leg for trip-specific site return and exposes the state through scout report text. Wood cargo uses the trip SQL ID. |
| `SCExpeditionTrapLine.lua` | Checks active/homeward car status and writes `scout.vehicle.home` at 299/322 while reconciling valid camp return points. |
| `SCExpeditionFuel.lua` | Looks up the exact loaded car by SQL ID, uses the identity and save receipt for fuel custody and validates the saved trip phase against its copied descriptor. |
| `SCWorkVoice.lua` | Maps native assigned seats to a speaking passenger and uses the leg for homeward dialogue. |
| `SCExpeditionWood.lua` | Uses saved car state to restore preparation by writing `active.scout.vehicle.state` at 1155. |
| `SCForageExpedition.lua` | Selects the search center from the current car's site point/stop while the car remains active. |
| `SCNavigation.lua` | Checks for a settled car before the Send Home leader can use the verified final camp approach. |
| `SCSupport.lua` | Reports the car leg and blocker alongside the state. |
| `SCExpeditionIntegration.lua` | Pulls `campSaveReceipt` and SQL ID from `scout.vehicle` when preparing delivery custody. |
| `SCBuildingSecurity.lua` and `SCOddballEvacuationVehicle.lua` | Read the descriptor's SQL ID for routine tracking and car uniqueness. |
| `SCHandoverRescue.lua` | Tests the itinerary's vehicle presence. |

The only outside direct writes to car state are the three restore assignments above. The two outside `home` writes are separate from state. `SCExpedition.lua` 1514/2825/2837/2851, `SCExpeditionKinds.lua` 284 and `SCHomeTrip.lua` 1084 assign or detach the descriptor itself and preserve those outer ownership boundaries.

## Replay points

Four shipped calls reach `Car.pulse` from `SCExpedition.lua`. The forage return path at 7026, wood return at 7104 and ordinary vehicle processing at 7208 supply `scoutWorldHour()`. `ScoutPulse.trapReturn` at 7056 supplies only mission and real time. The outbound-deadline code in the car pulse is gated on the optional world-hour argument.

The current ordering prioritizes radio/supplies and boarding safety before `Recovery.advance`, then parked return, held recovery and the outbound deadline before fishing and car-loading logic. After verified boarding and drive, parking and unload use separate native ownership and clearance gates. The wait values use different clocks: 120-second active boarding age, 15-second generic hold, 60-second missing-car grace during restart, 30-second missing car and parking approach waits, 10-second settle, 5-second missing drive status, 10-second recovery retry and five-minute recovery budget. A shared stage context or transition recorder must preserve the ordering and the branches that leave phase unchanged.
