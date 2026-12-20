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

`1.2`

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

### `lf.jobs`

Available since API 1.1.

**Type**

`JobHandle`

### `lf.save`

Available since API 1.0.

**Type**

`SaveHandle`

### `lf.trips`

Available since API 1.2.

**Type**

`TripHandle`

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

**Reasons**

- `api_sealed`
- `addon_definition_invalid`
- `addon_id_invalid`
- `addon_id_taken`
- `addon_name_invalid`
- `addon_version_invalid`
- `addon_api_invalid`
- `needs API <requested>; this Living Fellows provides <current>`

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

### `lf.camp.get`

Available since API 1.1.

**Returns**

- `snapshot:CampSnapshot|nil`

**Detail**

`Returns a fresh copy of the active camp. Inactive handles and sessions without an active camp return nil.`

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

### `lf.downtime.define`

Available since API 1.1.

**Arguments**

- `definition:DowntimeDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_sealed`
- `invalid_name`
- `duplicate_kind`
- `invalid_family`
- `unknown_pose`
- `pose_unavailable_for_place`
- `invalid_downtime_definition`

**Detail**

`Collects an ambient downtime activity at file load. Living Fellows assigns its namespace and manages selection, safe approach, interruption and per-companion cooldown.`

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

**Reasons**

- `api_sealed`
- `folk_definition_invalid`
- `folk_name_taken`
- `folk_limit_reached`

**Detail**

`Queues a copied Strange Folk template under the owner's add-on ID. Up to 32 added definitions bind in add-on ID order and share the normal Strange Folk spawn pool.`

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

**Reasons**

- `api_sealed`
- `invalid_name`
- `duplicate_kind`
- `invalid_affinity`
- `invalid_job_definition`
- `job_limit`

**Detail**

`Collects a camp job at file load. The namespace is added by Living Fellows.`

### `lf.save.section`

Available since API 1.0.

**Arguments**

- `section:SaveSection`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_sealed`
- `save_section_invalid`
- `save_section_taken`

**Detail**

`Registers one section at file load. It uses the LF_AddonsV1 global ModData key. Missing add-ons keep their sections.`

### `lf.tasks.every`

Available since API 1.0.

**Arguments**

- `definition:TaskDefinition`

**Returns**

- `ok:boolean`
- `reason?:string`

**Reasons**

- `api_sealed`
- `task_definition_invalid`
- `task_name_invalid`
- `task_interval_invalid`
- `task_lane_invalid`
- `task_callback_invalid`
- `task_name_taken`

### `lf.trips.search`

Available since API 1.2.

**Arguments**

- `definition:SearchDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_sealed`
- `trip_definition_invalid`
- `trip_name_taken`
- `trip_items_invalid`
- `trip_limit_reached`

**Detail**

`Queues a copied add-on category for Search for supplies under Supplies to find. Living Fellows qualifies its name with the owner's add-on ID and binds categories in add-on ID order at seal. Up to 16 categories bind globally.`

### `lf.voice.define`

Available since API 1.0.

**Arguments**

- `name:string`
- `lines:VoiceSpecification`

**Returns**

- `accepted:boolean`
- `topic_or_reason:string`

**Reasons**

- `api_sealed`
- `voice_name_invalid`
- `voice_topic_taken`
- `dialogue_placeholder_unapproved`
- `dialogue_line_duplicate`
- `invalid_dialogue_pool`
- `invalid_dialogue_voice_key`
- `invalid_dialogue_lines`
- `voice_registration_limit`

**Detail**

`On success, returns the registered name prefixed with the add-on ID and a colon.`

### `lf.voice.extend`

Available since API 1.0.

**Arguments**

- `topic:string`
- `lines:VoiceSpecification`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_sealed`
- `topic_not_public`
- `voice_key_not_public`
- `dialogue_placeholder_unapproved`
- `dialogue_line_duplicate`
- `invalid_dialogue_pool`
- `invalid_dialogue_voice_key`
- `invalid_dialogue_lines`
- `voice_registration_limit`

**Detail**

`Collects a defensive copy. A conflict discovered in a later pool or add-on disables this add-on's voice at seal and logs the reason.`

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

- `addon_voice_disabled`
- `api_inactive`
- `topic_not_public`
- `unknown_companion`
- `topic_unavailable`
- `voice_arguments_invalid`
- `addon_speech_cooldown`
- `speech_budget`
- `speaker_asleep`
- `speech_rejected`
- `speech_unavailable`

**Detail**

`One successful line per add-on per 30 seconds, subject to the existing party speech budget.`

## Records

### `AddonDefinition`

Available since API 1.0.

**Fields**

- `api` — required API major.minor version string
- `id` — string, 3–48 bytes using lowercase letters, digits, dots or dashes
- `name` — string, 1–96 bytes
- `version` — string, 1–32 bytes

### `AddonHandle`

Available since API 1.0.

**Fields**

- `camp` — CampHandle
- `companions` — CompanionHandle
- `downtime` — DowntimeHandle
- `events` — EventHandle
- `folk` — FolkHandle
- `isActive` — function
- `jobs` — JobHandle
- `save` — SaveHandle
- `tasks` — Tasks
- `trips` — TripHandle
- `voice` — VoiceHandle

### `AddonSummary`

Available since API 1.0.

**Fields**

- `id` — string
- `name` — string
- `version` — string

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

### `CompanionHandle`

Available since API 1.0.

**Fields**

- `get` — function
- `list` — function

### `DowntimeDefinition`

Available since API 1.1.

**Fields**

- `candidate` — function(companionId, CampSnapshot): true or CampPoint or nil
- `cooldownMs` — nonnegative whole milliseconds after verified completion for the same companion and activity
- `durationMs` — whole milliseconds from 1 to 1,200,000 (20 minutes)
- `family` — DowntimeFamily
- `finish` — optional function(companionId, WorkOutcome), called on the deferred delivery slice
- `label` — printable ASCII string, at most 48 bytes
- `name` — string, 1–47 bytes, starts with a lowercase letter or digit, then lowercase letters, digits, underscores or dashes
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

- `canRecruit` — optional function(FolkStory):boolean, only true allows the normal recruitment checks
- `firstDay` — optional nonnegative whole world day, with the global first eligible day as a minimum
- `identity` — FolkIdentity
- `kit` — optional dense array of up to eight distinct exact item types, seeded once at spawn
- `lines` — optional FolkLines
- `menu` — optional ordered array of up to eight FolkMenuChoice rows with distinct IDs
- `moves` — FolkMovement that fits the placement
- `name` — local ID, 1–47 ASCII bytes, starts with a lowercase letter or digit, followed by lowercase letters, digits, underscores or dashes
- `voice` — optional FolkVoice, defaults to practical and applies to Dialogue after recruitment
- `where` — FolkPlacement, exactly one selector

### `FolkHandle`

Available since API 1.2.

**Fields**

- `define` — function

### `FolkIdentity`

Available since API 1.2.

**Detail**

`For non-ASCII text in quoted Lua source, use decimal UTF-8 escapes or a translated string.`

**Fields**

- `extras` — optional dense array of up to eight exact clothing or appearance item types, up to 160 bytes per entry
- `forename` — nonblank printable text, up to 48 UTF-8 bytes
- `gender` — female or male
- `outfit` — native outfit ID, up to 160 bytes
- `surname` — nonblank printable text, up to 48 UTF-8 bytes

### `FolkLines`

Available since API 1.2.

**Detail**

`Up to 16 local beat IDs with one to four lines each. Lines are printable ASCII and at most 189 bytes. Greet supplies the opening greeting when present. Menu choices can refer to any declared beat.`

### `FolkMenuChoice`

Available since API 1.2.

**Fields**

- `choose` — function(FolkStory, FolkContext):FolkChoiceResult or nil
- `enabled` — optional function(FolkStory, FolkContext):boolean, defaults to normal availability
- `id` — unique local choice ID, same format as a Folk name
- `label` — nonblank printable text, up to 48 UTF-8 bytes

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

- `Wary`
- `Tolerated`
- `Trusted`
- `Hostile`

### `FolkStory`

Available since API 1.2.

**Fields**

- `stage` — current stage, starts at unmet

**Detail**

`A fresh plain-data copy within depth four and 64 entries. Only a returned choice stage commits a public story change.`

### `FolkVoice`

Available since API 1.2.

**Values**

- `brave`
- `caring`
- `cautious`
- `practical`

### `JobDefinition`

Available since API 1.1.

**Fields**

- `affinity` — CampRole to number, 0–25 with at least one positive weight
- `finish` — optional function(JobRun, WorkOutcome), called on the deferred delivery slice
- `intervalMs` — integer, at least 30000
- `label` — printable ASCII string, at most 48 bytes
- `limit` — integer, 1–3 open jobs of this kind, 8 total per add-on
- `name` — string, 1–47 bytes, starts with a lowercase letter or digit, then lowercase letters, digits, underscores or dashes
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

`The target can contain tables up to two levels below its root. String keys and values are limited to 189 bytes. Rejected plans are discarded during admission. Reasons include invalid_steps, step_limit, unknown_pose, addon_target_out_of_reach, job_limit, and camp_unavailable.`

### `JobRun`

Available since API 1.1.

**Fields**

- `companion` — string
- `id` — string
- `kind` — string
- `target` — plain data table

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

### `SearchDefinition`

Available since API 1.2.

**Fields**

- `items` — dense array of 1–64 exact script item types or tag references, 160 bytes per entry
- `label` — nonblank printable ASCII string, at most 48 bytes
- `maxQuantity` — optional integer from 1 to 16, defaults to 8
- `name` — string, 1–47 bytes, starts with a lowercase letter or digit, then lowercase letters, digits, underscores or dashes
- `roomContains` — optional list of up to 16 literal case-insensitive room fragments, 160 bytes per entry
- `storage` — optional stock storage category ID, defaults to general

**Detail**

`Exact script item types are case-sensitive. Use tag:Name for a base tag, or tag:namespace:name for a qualified tag. Tag matching is case-insensitive. The author kit checks item types against the installed game.`

### `TaskDefinition`

Available since API 1.0.

**Fields**

- `intervalMs` — finite number of milliseconds, at least 250; rounded down
- `lane` — normal or background
- `name` — string, 1-48 bytes using lowercase letters, digits, underscores or dashes
- `run` — function(remainingMs:number) -> pending or nil

### `Tasks`

Available since API 1.0.

**Fields**

- `every` — function

### `TripHandle`

Available since API 1.2.

**Fields**

- `search` — function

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

`Voice keys map to nonempty arrays of text or {text, clean = text} pairs. Registers map brave to a steady line array. An extend uses the keys and placeholders declared by its public topic.`

**Linebytes**

`189`

**Maxplaceholders**

`16`

**Maxqueuedentries**

`8192`

**Definitionname**

`1–48 lowercase letters, digits, dots, underscores or dashes, starting with a letter or digit`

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

- `moveTo`
- `pose`
- `wait`
- `say`

**Detail**

`At most 16 steps. Use { "moveTo", x = x, y = y, z = z }, { "pose", WorkPose, milliseconds }, { "wait", milliseconds }, or { "say", topic }. Move targets must be within camp work reach and have a 60000 ms timeout. Pose and wait durations are from 1 to 30000 ms. A refused voice line does not fail the run.`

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
- `registers.brave.steady`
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

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `companion.left`

Available since API 1.0.

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID
- `reason` — departure reason

**Detail**

`A companion's death is followed by this event with reason retired once removal commits.`

### `companion.recruited`

Available since API 1.0.

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `folk.met`

Available since API 1.2.

**Payload**

- `folk`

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
