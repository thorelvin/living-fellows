# Living Fellows add-on API reference

Generated from SCApiDescriptor.lua.

## Properties

### `API.deprecated`

Available since API 1.0.

**Type**

`table`

### `API.version`

Available since API 1.0.

**Type**

`string`

**Value**

`1.3`

### `lf.behaviors`

Available since API 1.3.

**Type**

`BehaviorHandle`

### `lf.camp`

Available since API 1.1.

**Type**

`CampHandle`

### `lf.companions`

Available since API 1.0.

**Type**

`CompanionHandle`

### `lf.downtime`

Available since API 1.1.

**Type**

`DowntimeHandle`

### `lf.events`

Available since API 1.0.

**Type**

`EventHandle`

### `lf.folk`

Available since API 1.2.

**Type**

`FolkHandle`

### `lf.interactions`

Available since API 1.3.

**Type**

`InteractionHandle`

### `lf.jobs`

Available since API 1.1.

**Type**

`JobHandle`

### `lf.orders`

Available since API 1.3.

**Type**

`OrderHandle`

### `lf.people`

Available since API 1.3.

**Type**

`PeopleHandle`

### `lf.save`

Available since API 1.0.

**Type**

`SaveHandle`

### `lf.supplies`

Available since API 1.2.

**Type**

`SupplyHandle`

### `lf.targets`

Available since API 1.3.

**Type**

`TargetHandle`

### `lf.tasks`

Available since API 1.0.

**Type**

`Tasks`

### `lf.timedActions`

Available since API 1.3.

**Type**

`TimedActionHandle`

### `lf.voice`

Available since API 1.0.

**Type**

`VoiceHandle`

## Functions

### `API.addon`

Available since API 1.0.

**Arguments**

- `definition:AddonDefinition`

**Returns**

- `lf:AddonHandle|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `addon_definition_invalid`
- `addon_id_invalid`
- `addon_id_taken`
- `addon_name_invalid`
- `addon_version_invalid`
- `addon_api_invalid`
- `api_version_unsupported`
- `text_key_not_found`

### `API.addons`

Available since API 1.0.

**Returns**

- `addons:AddonSummary[]`

### `API.supports`

Available since API 1.0.

**Arguments**

- `requested:string`

**Returns**

- `supported:boolean`

### `lf.behaviors.define`

Available since API 1.3.

**Arguments**

- `definition:BehaviorDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `behavior_invalid`
- `behavior_taken`
- `behavior_limit_reached`

**Detail**

`Queues a bounded idle or routine decision. Living Fellows owns priority, interruption and the native queue.`

### `lf.camp.get`

Available since API 1.1.

**Returns**

- `snapshot:CampSnapshot|nil`

**Detail**

`Returns a fresh copy of the active camp. Inactive handles and sessions without an active camp return nil.`

### `lf.companions.adjust`

Available since API 1.3.

**Arguments**

- `id:string`
- `changes:CompanionAdjustment`

**Returns**

- `measured:CompanionAdjustment|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `adjustment_invalid`
- `skill_cooldown`

**Detail**

`Returns measured deltas after the normal health, need and perk limits. A failed native change follows the checked rollback. A changed perk can change once per person per game day.`

### `lf.companions.get`

Available since API 1.0.

**Arguments**

- `id:string`

**Returns**

- `snapshot:CompanionSnapshot|nil`

**Detail**

`Reads the full companion state. A measured 16-companion batch averaged 4.44 ms in the stock Kahlua harness. Read after an event or on a slow interval.`

### `lf.companions.list`

Available since API 1.0.

**Returns**

- `ids:string[]`

**Detail**

`Returns a fresh sorted list of recruited companion IDs. Inactive handles return an empty list.`

### `lf.companions.sendAway`

Available since API 1.3.

**Arguments**

- `id:string`
- `reason?:string`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `send_away_invalid`

**Detail**

`Starts ordinary dismissal and departure. The optional reason is private printable text up to 120 UTF-8 bytes. The departure event uses sent_away when the actor has been removed.`

### `lf.companions.zombify`

Available since API 1.3.

**Arguments**

- `id:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `zombify_unavailable`

**Detail**

`Starts the ordinary body-damage and death flow for a loaded companion when the sandbox allows reanimation. One transformation may start per in-game hour.`

### `lf.downtime.define`

Available since API 1.1.

**Arguments**

- `definition:DowntimeDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `downtime_name_invalid`
- `downtime_name_taken`
- `downtime_family_invalid`
- `pose_not_found`
- `pose_unavailable`
- `downtime_definition_invalid`
- `text_key_not_found`

**Detail**

`Queues a downtime activity under the add-on's namespace. Accepted means queued. Living Fellows manages selection, safe approach, interruption and per-companion cooldown. Check the console or support report for seal refusals.`

### `lf.events.off`

Available since API 1.0.

**Arguments**

- `event:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `event_not_public`

### `lf.events.on`

Available since API 1.0.

**Arguments**

- `event:string`
- `fn:function(EventPayload)`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `event_not_public`
- `event_callback_invalid`
- `addon_disabled`

**Detail**

`Receives only future events on a background scheduler slice. Registering again replaces this add-on's listener for the event.`

### `lf.folk.define`

Available since API 1.2.

**Arguments**

- `definition:FolkDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `folk_definition_invalid`
- `folk_name_taken`
- `folk_limit_reached`
- `text_key_not_found`

**Detail**

`Queues a copied Strange Folk definition. Accepted means queued. Up to 32 bind in add-on ID order and share the stock spawn pool. The console and support report list seal refusals.`

### `lf.interactions.define`

Available since API 1.3.

**Arguments**

- `definition:InteractionDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `interaction_invalid`
- `interaction_taken`
- `interaction_limit_reached`
- `text_key_not_found`

**Detail**

`Queues up to four definitions per add-on. Up to 16 bind in add-on ID order. Entries appear on companions and that add-on's own strangers or Folk under a submenu with its registered display name.`

### `lf.isActive`

Available since API 1.0.

**Returns**

- `active:boolean`

### `lf.jobs.define`

Available since API 1.1.

**Arguments**

- `definition:JobDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `job_name_invalid`
- `job_name_taken`
- `job_affinity_invalid`
- `job_definition_invalid`
- `job_limit_invalid`
- `text_key_not_found`

**Detail**

`Queues a camp job under the add-on's namespace. Accepted means queued. Check the console or support report for refusals during the seal.`

### `lf.orders.define`

Available since API 1.3.

**Arguments**

- `definition:OrderDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `order_invalid`
- `order_taken`
- `order_limit_reached`
- `text_key_not_found`

**Detail**

`Queues an order for a person or ground menu. A rejected intent leaves the current order in place. All squad members must prepare successfully before a group order commits.`

### `lf.people.find`

Available since API 1.3.

**Arguments**

- `key:Name`

**Returns**

- `id:string|nil`
- `fate?:PersonFate`

**Detail**

`Locates the calling add-on's named person, including an accepted arrival still in progress. A finished person's last fate is left or died.`

### `lf.people.get`

Available since API 1.3.

**Arguments**

- `id:string`

**Returns**

- `person:PersonSnapshot|nil`

**Detail**

`Returns a fresh snapshot of a companion, a spawned add-on stranger or an add-on Folk member. A neutral person's order, activity and camp role are absent.`

### `lf.people.setCanRecruit`

Available since API 1.3.

**Arguments**

- `key:Name`
- `callback:function(PersonRecruitContext):boolean`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `can_recruit_invalid`
- `can_recruit_limit_reached`
- `person_not_found`
- `person_unavailable`

**Detail**

`Sets the recruitment check for the calling add-on's named guarded stranger. At file load it restores the check for a saved stranger, matched to the restored identity when Talk evaluates it. During play it replaces the check of an exact guarded stranger or pending request. Up to 64 named checks per add-on.`

### `lf.people.spawn`

Available since API 1.3.

**Arguments**

- `request:PersonSpawnRequest`

**Returns**

- `handle:number|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `spawn_invalid`
- `spawn_limit_reached`
- `companion_limit_reached`
- `spawn_key_taken`
- `square_unavailable`
- `square_unsafe`
- `bridge_unavailable`
- `multiplayer_unsupported`
- `spawn_interrupted`
- `text_key_not_found`

**Detail**

`A durable accepted request returns its handle. A later refusal appears in its status and spawn.finished event. Four requests may be pending globally and two per add-on. Named people allow up to 64 keys per add-on. Two add-on strangers share the companion cap.`

### `lf.people.spawnStatus`

Available since API 1.3.

**Arguments**

- `handle:number`

**Returns**

- `status:SpawnStatus`
- `idOrReason?:string`

**Reasons**

- `api_unavailable`
- `spawn_not_found`
- `spawn_invalid`
- `spawn_interrupted`
- `square_unsafe`
- `companion_limit_reached`
- `bridge_unavailable`

**Detail**

`Checks a retained request from the calling add-on. Pending has no second value. Spawned returns the exact person ID and failed returns a reason. The journal retains 64 finished requests across all add-ons.`

### `lf.save.section`

Available since API 1.0.

**Arguments**

- `section:SaveSection`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `save_section_invalid`
- `save_section_taken`

**Detail**

`Registers one section at file load. It uses the LF_AddonsV1 global ModData key. Missing add-ons keep their sections.`

### `lf.supplies.define`

Available since API 1.2.

**Arguments**

- `definition:SupplyDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `supply_definition_invalid`
- `supply_name_taken`
- `supply_items_invalid`
- `supply_limit_reached`
- `text_key_not_found`

**Detail**

`Queues a copied category for Search for supplies under Supplies to find. Accepted means queued. Up to 16 bind globally in add-on ID order. The console and support report list seal refusals.`

### `lf.targets.define`

Available since API 1.3.

**Arguments**

- `definition:TargetRuleDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `target_rule_invalid`
- `target_rule_taken`
- `target_rule_limit_reached`

**Detail**

`Queues up to two rules per add-on. Up to eight bind in add-on ID order. Native combat retains its close self-defence and active-grab priorities.`

### `lf.tasks.every`

Available since API 1.0.

**Arguments**

- `definition:TaskDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `task_definition_invalid`
- `task_name_invalid`
- `task_interval_invalid`
- `task_lane_invalid`
- `task_callback_invalid`
- `task_name_taken`

**Detail**

`Queues a task for later scheduler binding.`

### `lf.timedActions.define`

Available since API 1.3.

**Arguments**

- `definition:TimedActionDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `timed_action_invalid`
- `timed_action_taken`
- `timed_action_limit_reached`

**Detail**

`Queues a native start definition. The exact actor and work kit are available for the duration of its supervised start callback.`

### `lf.voice.define`

Available since API 1.0.

**Arguments**

- `name:Name`
- `lines:VoiceSpecification`

**Returns**

- `topic:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `voice_name_invalid`
- `voice_topic_taken`
- `voice_placeholder_invalid`
- `voice_line_taken`
- `voice_pool_invalid`
- `voice_key_invalid`
- `voice_lines_invalid`
- `voice_limit_reached`
- `text_key_not_found`

**Detail**

`Returns the qualified topic when it is queued. The console and support report list seal refusals.`

### `lf.voice.extend`

Available since API 1.0.

**Arguments**

- `topic:string`
- `lines:VoiceSpecification`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `voice_topic_not_public`
- `voice_key_not_public`
- `voice_placeholder_invalid`
- `voice_line_taken`
- `voice_pool_invalid`
- `voice_key_invalid`
- `voice_lines_invalid`
- `voice_limit_reached`
- `text_key_not_found`

**Detail**

`Queues a defensive copy. A seal conflict disables this add-on's voice and appears in the console and support report.`

### `lf.voice.say`

Available since API 1.0.

**Arguments**

- `companionId:string`
- `topic:string`
- `arguments?:VoiceArguments`

**Returns**

- `spoken:boolean`
- `reason?:string`

**Reasons**

- `voice_disabled`
- `api_unavailable`
- `voice_topic_not_public`
- `companion_not_found`
- `voice_topic_unavailable`
- `voice_arguments_invalid`
- `speech_cooldown`
- `speech_limit_reached`
- `speech_unavailable`

**Detail**

`One successful line per add-on per 30 seconds, subject to the existing party speech budget.`

## Records

### `AddonDefinition`

Available since API 1.0.

**Fields**

- `api` — required API major.minor version string
- `id` — string, 3–48 bytes using lowercase letters, digits, dots or dashes
- `name` — Label, up to 96 UTF-8 bytes
- `version` — string, 1–32 bytes

### `AddonHandle`

Available since API 1.0.

**Fields**

- `behaviors` — API 1.3 BehaviorHandle
- `camp` — CampHandle
- `companions` — CompanionHandle
- `downtime` — DowntimeHandle
- `events` — EventHandle
- `folk` — FolkHandle
- `interactions` — API 1.3 InteractionHandle
- `isActive` — function
- `jobs` — JobHandle
- `orders` — API 1.3 OrderHandle
- `people` — API 1.3 PeopleHandle
- `save` — SaveHandle
- `supplies` — SupplyHandle
- `targets` — API 1.3 TargetHandle
- `tasks` — Tasks
- `timedActions` — API 1.3 TimedActionHandle
- `voice` — VoiceHandle

### `AddonSummary`

Available since API 1.0.

**Fields**

- `id` — string
- `name` — string
- `version` — string

### `BehaviorDefinition`

Available since API 1.3.

**Fields**

- `intervalMs` — whole milliseconds from 250 to 60000
- `name` — Name
- `propose` — function(id, context):BehaviorOffer or nil
- `tier` — idle or routine

**Detail**

`Context holds the current order, position and known threat count. An explicit order also provides data and recentThreats, which indicates danger observed within five real-time seconds. Define up to four behaviors per add-on. Sixteen bind globally.`

### `BehaviorHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `BehaviorOffer`

Available since API 1.3.

**Fields**

- `action` — qualified timed action ID owned by this add-on
- `data` — optional bounded plain data

### `CampArea`

Available since API 1.1.

**Fields**

- `x1` — number
- `x2` — number
- `y1` — number
- `y2` — number
- `z` — number

### `CampHandle`

Available since API 1.1.

**Fields**

- `get` — function

### `CampPoint`

Available since API 1.1.

**Fields**

- `x` — number
- `y` — number
- `z` — number

### `CampResident`

Available since API 1.1.

**Fields**

- `companion` — stable companion ID
- `onDuty` — boolean
- `role` — CampRole

### `CampRole`

Available since API 1.1.

**Values**

- `generalist`
- `guard`
- `builder`
- `quartermaster`
- `medic`
- `farmer`
- `angler`
- `trapper`
- `forager`
- `chef`
- `woodcutter`
- `corpsekeeper`
- `maintainer`

### `ClothingEntry`

Available since API 1.2.

**Fields**

- `baseTexture` — optional zero-based base texture supported by the clothing item
- `texture` — optional zero-based texture selection supported by the clothing item
- `tint` — optional array of three finite RGB values from 0 to 1
- `type` — exact wearable item type

### `CompanionAdjustment`

Available since API 1.3.

**Fields**

- `health` — optional delta up to 50 points in either direction, clamped to 25–100
- `needs` — optional hunger, thirst, fatigue and stress deltas from -1 to 1, clamped to 0–1
- `skills` — optional exact perk IDs with whole deltas from -1 to 1, clamped to levels 0–10

### `CompanionHandle`

Available since API 1.0.

**Fields**

- `adjust` — API 1.3 function
- `get` — function
- `list` — function
- `sendAway` — API 1.3 function
- `zombify` — API 1.3 function

### `DowntimeDefinition`

Available since API 1.1.

**Fields**

- `candidate` — function(companionId, CampSnapshot): true or CampPoint or nil
- `cooldownMs` — nonnegative whole milliseconds after verified completion for the same companion and activity
- `durationMs` — whole milliseconds from 1 to 1,200,000 (20 minutes)
- `family` — DowntimeFamily
- `finish` — optional function(companionId, WorkOutcome), called on the deferred delivery slice
- `label` — Label
- `name` — Name
- `place` — DowntimePlace
- `pose` — WorkPose supported by the place

**Detail**

`Return true to offer a seat or floor activity. Return a plain x, y, z point inside camp work reach for point activities. Living Fellows evaluates candidates only during eligible camp downtime; false, nil or an error offers no activity.`

### `DowntimeFamily`

Available since API 1.1.

**Values**

- `chores`
- `habits`
- `media`
- `other`
- `reading_and_writing`
- `rest`
- `the_dead`
- `washing`

### `DowntimeHandle`

Available since API 1.1.

**Fields**

- `define` — function

### `DowntimePlace`

Available since API 1.1.

**Poses**

- `bed` — None
- `floor` — `work_hands`, `search`, `read`
- `point` — `work_hands`, `search`, `kneel`, `read`, `look_around`
- `seat` — `work_hands`, `search`, `read`

**Detail**

`The keys name the available places. A bed takes real sleep to play its native lying animation in Build 42.23.0, so none of the light poses is offered for beds. Use a chair, the floor or a standing point instead.`

### `EventHandle`

Available since API 1.0.

**Fields**

- `off` — function
- `on` — function

### `FolkChoiceResult`

Available since API 1.2.

**Fields**

- `ask` — optional list of up to eight exact item types taken from the player
- `give` — optional list of up to eight exact item types handed over by the Folk member
- `say` — optional beat ID from this template's lines
- `stage` — optional nonblank stage value, up to 64 bytes

**Detail**

`Repeating an item type requires another physical item. Living Fellows verifies exact transfers before committing stage and speech. Failed transfers are rolled back or kept in custody for recovery.`

### `FolkContext`

Available since API 1.2.

**Fields**

- `day` — integer world day
- `hour` — world hour from 0 up to 24
- `near` — boolean
- `standing` — FolkStanding

### `FolkDefinition`

Available since API 1.2.

**Fields**

- `appearance` — PersonAppearance; outfit required for Folk
- `canRecruit` — optional function(FolkStory):boolean, only true allows the normal recruitment checks
- `firstDay` — optional nonnegative whole world day, with the global first eligible day as a minimum
- `identity` — PersonIdentity
- `kit` — optional dense array of up to eight distinct exact item types, seeded once at spawn
- `lines` — optional FolkLines
- `menu` — optional ordered array of up to eight FolkMenuChoice rows with distinct names
- `moves` — FolkMovement that fits the placement
- `name` — Name
- `where` — FolkPlacement, exactly one selector

### `FolkHandle`

Available since API 1.2.

**Fields**

- `define` — function

### `FolkLines`

Available since API 1.2.

**Detail**

`Up to 16 local Name beat IDs with one to four Text lines each. Greet supplies the opening greeting when present. Menu choices can refer to any declared beat.`

### `FolkMenuChoice`

Available since API 1.2.

**Fields**

- `available` — optional function(FolkStory, FolkContext):boolean, defaults to normal availability
- `label` — Label
- `name` — Name, unique within the Folk menu
- `run` — function(FolkStory, FolkContext):FolkChoiceResult or nil

**Detail**

`A click revalidates the current actor interaction and passes fresh plain data to the guarded callbacks. A nil result declines the choice.`

### `FolkMovement`

Available since API 1.2.

**Values**

- `post`
- `pace`
- `landmark`
- `roadside`

### `FolkPlacement`

Available since API 1.2.

**Fields**

- `landmark` — one of four selectors, true
- `roadside` — one of four selectors, true
- `roomContains` — one of four selectors, dense array of 1–16 case-insensitive literal room fragments
- `rooms` — one of four selectors, dense array of 1–16 case-insensitive exact room names

**Detail**

`Each room name or fragment is at most 160 bytes. Post and Pace use a room selector. Roadside and Landmark each require the matching outside selector.`

### `FolkStanding`

Available since API 1.2.

**Values**

- `wary`
- `tolerated`
- `trusted`
- `hostile`

### `FolkStory`

Available since API 1.2.

**Fields**

- `stage` — current stage, starts at unmet

**Detail**

`A fresh plain-data copy within depth four and 64 entries. Only a returned choice stage commits a public story change.`

### `InteractionDefinition`

Available since API 1.3.

**Fields**

- `available` — function(id):boolean
- `label` — Label
- `name` — Name
- `run` — function(id)

**Detail**

`Available must return true. A valid click executes once and its result is informational.`

### `InteractionHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `JobDefinition`

Available since API 1.1.

**Fields**

- `affinity` — CampRole to number, 0–25 with at least one positive weight
- `finish` — optional function(JobRun, WorkOutcome), called on the deferred delivery slice
- `intervalMs` — integer, at least 30000
- `label` — Label
- `limit` — integer, 1–3 open jobs of this kind, 8 total per add-on
- `name` — Name
- `outdoor` — optional boolean, marks the entire job as outdoor work
- `plan` — function(CampSnapshot): JobPlan or nil
- `retryMs` — integer, at least 30000

### `JobHandle`

Available since API 1.1.

**Fields**

- `define` — function

### `JobKind`

Available since API 1.1.

**Values**

- `barricade`
- `build`
- `camp_craft`
- `clean`
- `cook`
- `craft_supply`
- `farm`
- `fetch`
- `forage`
- `gather_materials`
- `generator_service`
- `haul`
- `inflate_tires`
- `maintain`
- `preserve`
- `production`
- `radio_work`
- `refuel_generator`
- `refuel_vehicle`
- `repair`
- `replace_bandage`
- `sort`
- `sort_floor`
- `stack_logs`
- `trap`
- `trap_supply`
- `unload_vehicle`
- `wash_dressings`
- `wash_vehicle`

### `JobPlan`

Available since API 1.1.

**Fields**

- `steps` — WorkStep[]
- `target` — plain data table with up to 64 values, including the root

**Detail**

`The target can contain tables up to two levels below its root. String keys and values are limited to 189 bytes. Rejected plans are discarded during admission. Reasons include job_plan_invalid, job_plan_target_invalid, work_steps_invalid, work_steps_limit_reached, pose_not_found, work_target_unavailable, job_limit_reached, and camp_unavailable.`

**Reasons**

- `job_plan_invalid`
- `job_plan_target_invalid`
- `work_steps_invalid`
- `work_steps_limit_reached`
- `pose_not_found`
- `work_target_unavailable`
- `job_limit_reached`
- `camp_unavailable`

### `JobRun`

Available since API 1.1.

**Fields**

- `companion` — string
- `id` — string
- `kind` — string
- `target` — plain data table

### `Label`

Available since API 1.1.

**Detail**

`Display Text with a limit of 48 UTF-8 bytes unless the field specifies a different cap.`

### `Name`

Available since API 1.0.

**Detail**

`A local ID of 1–47 ASCII bytes. Start with a lowercase letter or digit, followed by lowercase letters, digits, underscores or hyphens.`

### `OrderDefinition`

Available since API 1.3.

**Fields**

- `apply` — function(id, payload, context):OrderIntent or nil
- `available` — function(id, context):boolean
- `groupable` — optional boolean
- `label` — Label
- `menu` — person or ground
- `name` — Name
- `payload` — optional function(id, context):plain data

**Detail**

`Context holds the menu location and at for a ground target. Define up to four orders per add-on. Sixteen bind globally.`

### `OrderHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `OrderIntent`

Available since API 1.3.

**Fields**

- `behavior` — qualified behavior ID owned by this add-on
- `data` — optional bounded plain data

### `PeopleHandle`

Available since API 1.3.

**Fields**

- `find` — function
- `get` — function
- `setCanRecruit` — function
- `spawn` — function
- `spawnStatus` — function

### `PersonAppearance`

Available since API 1.2.

**Fields**

- `beard` — spawn only, optional native beard model name up to 96 UTF-8 bytes
- `bodyVisuals` — spawn only, optional dense list of up to eight exact item types with a body visual
- `clothes` — optional dense array of up to eight exact clothing item types or ClothingEntry records
- `hair` — spawn only, optional native hair model name up to 96 UTF-8 bytes
- `hairColor` — spawn only, optional array of three finite RGB values from 0 to 1
- `outfit` — exact native outfit ID, up to 160 bytes
- `skin` — spawn only, optional native skin index from 0 to 31

**Detail**

`The outfit and clothes field limits above are for Folk. A spawn takes an outfit ID up to 96 UTF-8 bytes and up to 24 distinct wearable items.`

### `PersonFate`

Available since API 1.3.

**Values**

- `left`
- `died`

### `PersonIdentity`

Available since API 1.2.

**Fields**

- `background` — optional Living Fellows background ID for spawn
- `forename` — Label
- `gender` — female or male
- `personality` — optional Personality, defaults to practical for Folk
- `surname` — Label

**Detail**

`Folk require both names. A spawn can omit either name to use the native name generator.`

### `PersonRecruitContext`

Available since API 1.3.

**Fields**

- `person` — exact person ID
- `stage` — only for add-on Folk, current story stage

### `PersonSnapshot`

Available since API 1.3.

**Fields**

- `recruited` — boolean

**Detail**

`The CompanionSnapshot fields with recruited added. Neutral people have no order, activity or camp role.`

### `PersonSpawnPoint`

Available since API 1.3.

**Fields**

- `x` — finite map coordinate
- `y` — finite map coordinate
- `z` — finite whole map level

### `PersonSpawnRequest`

Available since API 1.3.

**Fields**

- `appearance` — optional PersonAppearance
- `at` — PersonSpawnPoint
- `canRecruit` — stranger only, optional function(PersonRecruitContext):boolean
- `greeting` — stranger only, optional own dialogue topic
- `health` — optional starting health from 25 to 100
- `how` — appear or walk_in
- `identity` — PersonIdentity
- `key` — optional local Name scoped to the calling add-on
- `kit` — optional dense list of up to 20 exact item types
- `needs` — optional hunger, thirst, fatigue and stress values from 0 to 1
- `recruited` — boolean
- `refusal` — stranger only, optional own dialogue topic
- `skills` — optional exact native perk IDs mapped to whole starting levels from 0 to 5, up to 64
- `stayGameHours` — stranger only, optional stay from 1 to 72 game hours, defaults to 24
- `weapon` — optional PersonSpawnWeapon

**Detail**

`Appear uses a loaded safe square within 30 m. Walk_in finds an unseen safe approach to the requested location. A guarded stranger is recruitable through ordinary Talk when its callback returns true.`

### `PersonSpawnWeapon`

Available since API 1.3.

**Fields**

- `ammo` — optional whole loose reserve rounds from 0 to 60 for a ranged weapon
- `loaded` — optional boolean for a ranged weapon
- `type` — exact weapon item type

**Detail**

`A loaded ranged weapon receives a full native magazine or tube and a chambered round if supported.`

### `Personality`

Available since API 1.2.

**Values**

- `brave`
- `caring`
- `cautious`
- `practical`

### `SaveHandle`

Available since API 1.0.

**Fields**

- `section` — function

### `SaveSection`

Available since API 1.0.

**Fields**

- `capture` — function returning plain data
- `depth` — integer from 0 to 8
- `entries` — integer from 1 to 8192
- `restore` — function receiving a fresh data copy or nil for a new section

**Detail**

`The root counts toward the entry cap and starts at depth zero. Strings and string keys are capped at 4096 bytes. All sections share a 32768-entry cap. Restore may refuse by returning false.`

### `SpawnStatus`

Available since API 1.3.

**Values**

- `pending`
- `spawned`
- `failed`

### `SupplyDefinition`

Available since API 1.2.

**Fields**

- `items` — dense array of 1–64 exact script item types or tag references, 160 bytes per entry
- `label` — Label
- `maxQuantity` — optional integer from 1 to 16, defaults to 8
- `name` — Name
- `roomContains` — optional list of up to 16 literal case-insensitive room fragments, 160 bytes per entry
- `storage` — optional stock storage category ID, defaults to general

**Detail**

`Exact script item types are case-sensitive. Use tag:Name for a base tag, or tag:namespace:name for a qualified tag. Tag matching is case-insensitive. The author kit checks item types against the installed game.`

### `SupplyHandle`

Available since API 1.2.

**Fields**

- `define` — function

### `TargetHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `TargetRuleDefinition`

Available since API 1.3.

**Fields**

- `modDataKey` — nonblank plain string
- `name` — Name
- `rule` — ignore or priority

**Detail**

`A zombie matches when the exact mod-data key has boolean value true.`

### `TaskDefinition`

Available since API 1.0.

**Fields**

- `intervalMs` — finite number of milliseconds, at least 250; rounded down
- `lane` — normal or background
- `name` — Name
- `run` — function(remainingMs:number) -> pending or nil

### `Tasks`

Available since API 1.0.

**Fields**

- `every` — function

### `Text`

Available since API 1.0.

**Detail**

`Nonblank, printable single-line text in any language or a TranslationKey. Limits count UTF-8 bytes. Lines and clean twins allow 189 bytes.`

### `TimedActionDefinition`

Available since API 1.3.

**Fields**

- `name` — Name
- `start` — function(actor, kit:TimedActionKit, data)

**Detail**

`The start callback can queue one exact supervised action on that actor. Define up to four timed actions per add-on. Sixteen bind globally.`

### `TimedActionHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `TimedActionKit`

Available since API 1.3.

**Fields**

- `invoke` — function(object, method, ...):called, result
- `limitWorkWaterFill` — function(action, maximum):accepted, reason
- `prepareWorkInventory` — function(items, primary?, secondary?):accepted, reason
- `queueTrackedWork` — function(action):accepted, reason
- `restoreWorkInventory` — function():accepted, reason

**Detail**

`Use dot calls during start. The kit belongs to the exact actor and expires when start returns. Queue one stock timed action. Living Fellows observes completion or cancellation before restoring staged inventory.`

### `TranslationKey`

Available since API 1.2.

**Fields**

- `translate` — a stock game translation key, up to 160 UTF-8 bytes

**Detail**

`Provide English text in the game translation files. Living Fellows resolves the current language when it shows a label, name or line. Missing or malformed localized values use English. Voice lines retain their numbered placeholders and use the same values in every language.`

### `VoiceArguments`

Available since API 1.0.

**Detail**

`A dense array of strings, finite numbers or booleans supplied to the numbered placeholders.`

**Maxvalues**

`16`

**Stringbytes**

`189`

### `VoiceHandle`

Available since API 1.0.

**Fields**

- `define` — function
- `extend` — function
- `say` — function

### `VoiceSpecification`

Available since API 1.0.

**Detail**

`Voice keys map to nonempty arrays of Text or {Text, clean = Text} pairs. The personalityMoods.brave.steady key selects a personality and mood together. An extension uses the keys and placeholders declared by its public topic.`

**Linebytes**

`189`

**Maxplaceholders**

`16`

**Maxqueuedentries**

`8192`

**Definitionname**

`Name`

### `WorkOutcome`

Available since API 1.1.

**Values**

- `completed`
- `cancelled`
- `failed`

### `WorkPose`

Available since API 1.1.

**Values**

- `work_hands`
- `search`
- `kneel`
- `read`
- `look_around`

### `WorkStep`

Available since API 1.1.

**Values**

- `move_to`
- `pose`
- `wait`
- `say`

**Detail**

`At most 16 steps. Use { "move_to", x = x, y = y, z = z }, { "pose", WorkPose, milliseconds }, { "wait", milliseconds }, or { "say", topic }. Move targets must be within camp work reach and have a 60000 ms timeout. Pose and wait durations are from 1 to 30000 ms. A refused voice line does not fail the run.`

## Topics

### `ambient.dusk`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`The group notices evening approaching away from camp.`

### `ambient.dusk.camp`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`The group notices evening approaching at camp.`

### `ambient.fog`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`A companion comments on fog.`

### `ambient.morning`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`The group notices morning arriving.`

### `ambient.rain`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`A companion comments on rain.`

### `banter.crowd.yield`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`
- `stressed`

**Placeholders**

- `%1` — the other survivor's name

**Trigger**

`A companion asks someone in their path to make room.`

### `banter.follow`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `steady`
- `stressed`

**Trigger**

`Companions make incidental conversation while following.`

### `banter.routine`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `steady`
- `stressed`

**Trigger**

`Companions make incidental conversation during quiet moments.`

### `burial.dig.done`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `common`
- `low`
- `practical`

**Trigger**

`A companion finishes digging a grave.`

### `burial.dig.start`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

`A companion starts digging a grave.`

### `burial.fallen`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Placeholders**

- `%1` — the deceased person's name

**Trigger**

`A companion acknowledges a named person who died.`

### `combat.kill`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`
- `personalityMoods.brave.steady`
- `stressed`

**Trigger**

`A companion comments after a credited zombie kill.`

### `gestures.sneeze`

Available since API 1.0.

**Owner**

`Gestures`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

`A companion sneezes outside stealth-specific contexts.`

### `gestures.stretch`

Available since API 1.0.

**Owner**

`Gestures`

**Voices**

- `common`

**Trigger**

`A resting companion stretches in an eligible quiet moment.`

### `guidance.first_meeting`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`The early survivor calls out to the player.`

### `guidance.recruit_hint`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`A newly recruited companion explains how they will follow.`

### `power_night.comment`

Available since API 1.0.

**Owner**

`PowerNight`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Placeholders**

- `%1` — the programme title

**Trigger**

`A companion reacts to a programme during a camp Power Night.`

### `radio_work.found_female`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`A camp radio search finds a woman.`

### `radio_work.found_male`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`A camp radio search finds a man.`

### `radio_work.quiet`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`A camp radio search ends after hearing no survivor.`

### `radio_work.start`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

`A companion starts a camp radio search.`

### `respects.act`

Available since API 1.0.

**Owner**

`DowntimeRespect`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

`A companion stops to pay respects at a body.`

### `respects.memento`

Available since API 1.0.

**Owner**

`DowntimeRespect`

**Voices**

- `caring`
- `common`

**Placeholders**

- `%1` — the memento's label

**Trigger**

`A companion comments on a memento left with the body.`

### `study.open`

Available since API 1.0.

**Owner**

`DowntimeStudy`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `stressed`

**Trigger**

`A companion starts studying a corpse.`

### `tales.open`

Available since API 1.0.

**Owner**

`Tales`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Placeholders**

- `%1` — the story title

**Trigger**

`A companion opens a story about a fight or narrow escape.`

### `voice.expedition.drive_home`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`The squad starts its return leg by car.`

### `voice.expedition.drive_out`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

`The squad starts the outbound leg by car.`

### `voice.expedition.park_site`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

`The squad parks at the expedition site.`

### `voice.expedition.turn_home.danger`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `common`

**Trigger**

`The squad turns back due to danger.`

### `voice.expedition.turn_home.done`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `cautious`
- `common`

**Trigger**

`The squad turns back after completing its task.`

### `voice.expedition.turn_home.full`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

`The squad turns back after filling its available storage.`

### `voice.expedition.turn_home.radio`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

`The squad turns back after a radio order.`

### `voice.job.done.dressings`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

`A companion finishes a dressing job.`

### `voice.job.done.store`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

`A companion finishes storing camp supplies.`

### `voice.job.start.dressings`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

`A companion starts a dressing job.`

### `voice.job.start.store`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `caring`
- `common`
- `low`
- `practical`

**Trigger**

`A companion starts storing camp supplies.`

### `voice.wood.chop`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

`The woodcutter starts chopping a tree.`

### `voice.wood.load`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `common`
- `practical`

**Trigger**

`A companion loads wood for the expedition.`

### `voice.wood.timber`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

`A tree falls during woodcutting.`

## Events

### `activity.finished`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `outcome`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID
- `outcome` — WorkOutcome

### `activity.started`

Available since API 1.1.

**Payload**

- `companion`
- `kind`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID

### `companion.died`

Available since API 1.0.

**Additions**

- `cause` — API 1.3 optional zombified cause

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `companion.left`

Available since API 1.0.

**Additions**

- `source` — API 1.3 origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID
- `reason` — departure reason

**Detail**

`A companion's death is followed by this event with reason retired once removal commits.`

### `companion.recruited`

Available since API 1.0.

**Additions**

- `key` — API 1.3 optional local Name
- `source` — API 1.3 origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `folk.met`

Available since API 1.2.

**Payload**

- `folk`

**Additions**

- `person` — API 1.3 optional exact add-on Folk member ID

**Fields**

- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

`Queued once when a Strange Folk group is first discovered through contact.`

### `folk.recruited`

Available since API 1.2.

**Payload**

- `folk`
- `companion`

**Fields**

- `companion` — committed companion ID
- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

`Queued after companion.recruited when a Strange Folk companion joins permanently.`

### `game.ready`

Available since API 1.0.

**Detail**

`The payload is an empty table.`

### `job.finished`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `job`
- `outcome`

**Fields**

- `companion` — companion ID
- `job` — stable camp job ID
- `kind` — JobKind or exact namespaced add-on job ID
- `outcome` — WorkOutcome

### `job.started`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `job`

**Fields**

- `companion` — companion ID
- `job` — stable camp job ID
- `kind` — JobKind or exact namespaced add-on job ID

### `order.changed`

Available since API 1.0.

**Fields**

- `companion` — companion ID
- `order` — new order
- `previous` — previous order or nil
- `serial` — order change sequence number

**Projection**

`API 1.3 includes exact add-on order IDs. Earlier handlers receive other for those orders.`

### `person.died`

Available since API 1.3.

**Payload**

- `id`
- `key`
- `source`
- `at`

**Optional**

- `key`

**Fields**

- `at` — real-time milliseconds
- `id` — exact person ID
- `key` — optional local Name
- `source` — creating add-on ID

### `person.left`

Available since API 1.3.

**Payload**

- `id`
- `key`
- `source`
- `reason`
- `at`

**Optional**

- `key`

**Fields**

- `at` — real-time milliseconds
- `id` — exact person ID
- `key` — optional local Name
- `reason` — stay_ended or addon_missing
- `source` — creating add-on ID

### `spawn.finished`

Available since API 1.3.

**Payload**

- `request`
- `key`
- `source`
- `how`
- `recruited`
- `outcome`
- `id`
- `reason`

**Optional**

- `key`
- `id`
- `reason`

**Fields**

- `how` — appear or walk_in
- `id` — exact person ID on success
- `key` — optional local Name
- `outcome` — spawned or failed
- `reason` — stable reason on failure
- `recruited` — boolean
- `request` — durable request handle
- `source` — creating add-on ID

**Detail**

`Queued once after an accepted request reaches its terminal result.`

### `trip.departed`

Available since API 1.0.

**Payload**

- `trip`
- `kind`
- `members`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category, added in API 1.2
- `kind` — expedition kind
- `members` — array of companion IDs
- `trip` — trip ID

**Detail**

`An add-on Search reports kind search and includes its category. Stock trips omit category.`

### `trip.returned`

Available since API 1.0.

**Payload**

- `trip`
- `kind`
- `members`
- `outcome`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category, added in API 1.2
- `kind` — expedition kind
- `members` — array of companion IDs
- `outcome` — return outcome
- `trip` — trip ID

**Detail**

`An add-on Search keeps the departed kind and category when it returns, including after removal of the add-on. Stock trips omit category.`

## Snapshot

### `ActivityId`

Available since API 1.0.

**Values**

- `idle`
- `following`
- `guarding`
- `moving`
- `working`
- `scavenging`
- `resting`
- `personal_care`
- `social`
- `combat`
- `vehicle`
- `away`
- `unavailable`
- `other`

### `CampSnapshot`

Available since API 1.1.

**Fields**

- `active` — boolean
- `areas` — CampArea[]
- `center` — CampPoint
- `id` — stable camp ID
- `outdoorWorkAllowed` — boolean, from the active camp policy at the current game hour
- `residents` — CampResident[] sorted by companion ID

### `CompanionSnapshot`

Available since API 1.0.

**Additions**

- `key` — API 1.3 optional local Name
- `mood` — API 1.3 observed mood
- `needs` — API 1.3 observed need bands
- `personality` — API 1.3 Personality
- `role` — API 1.3 optional camp role
- `skills` — API 1.3 positive observed perk levels
- `source` — API 1.3 origin add-on ID or builtin

**Detail**

`inVehicle is omitted while the companion is unavailable or their actor details are private.`

**Fields**

- `activity` — ActivityId
- `alive` — boolean or nil when unavailable
- `health` — HealthBand or nil when unavailable
- `id` — stable companion ID
- `inVehicle` — boolean
- `name` — string
- `nickname` — string or nil
- `onTrip` — boolean
- `order` — OrderId
- `x` — number or nil
- `y` — number or nil
- `z` — number or nil

### `HealthBand`

Available since API 1.0.

**Values**

- `fine (90% or more)`
- `hurt (60% to under 90%)`
- `badly_hurt (30% to under 60%)`
- `critical (under 30%)`

### `OrderId`

Available since API 1.0.

**Values**

- `base_duty`
- `check_room`
- `dismissed`
- `expedition`
- `faction_duty`
- `follow`
- `going_home`
- `guard`
- `interact`
- `move_to`
- `regroup`
- `retreat`
- `stay`
- `unavailable`
- `wander`
- `work`
- `other`
