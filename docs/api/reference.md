# Living Fellows add-on API reference

Generated from SCApiDescriptor.lua.

## How to read this reference

A `?` marks an optional value. The Functions section lists every call, including those without a separate entry in their handle record.

A refused action returns `nil` or `false`, followed by a reason and, when it points to an input, a `fieldPath` such as `members[1].kit[2]`. A read may return a bare `nil` when there is no result. Look for reasons in the call's returns and in any record it returns or reports.

**Audience: owner** means only the add-on that owns the request or record can receive that event.

See [Timing and recovery](timing.md) for call order and saved state.

## Properties

### `API.deprecated`

**Type**

`table`

### `API.version`

**Type**

`string`

**Value**

`1.2`

### `lf.behaviors`

**Type**

`BehaviorHandle`

### `lf.camp`

**Type**

`CampHandle`

### `lf.companions`

**Type**

`CompanionHandle`

### `lf.content`

**Type**

`ContentHandle`

### `lf.definitions`

**Type**

`DefinitionHandle`

### `lf.dialogue`

**Type**

`DialogueHandle`

### `lf.downtime`

**Type**

`DowntimeHandle`

### `lf.events`

**Type**

`EventHandle`

### `lf.folk`

**Type**

`FolkHandle`

### `lf.groups`

**Type**

`GroupHandle`

### `lf.interactions`

**Type**

`InteractionHandle`

### `lf.inventory`

**Type**

`InventoryHandle`

### `lf.jobs`

**Type**

`JobHandle`

### `lf.notes`

**Type**

`NoteHandle`

### `lf.npcs`

**Type**

`NpcHandle`

### `lf.orders`

**Type**

`OrderHandle`

### `lf.people`

**Type**

`PeopleHandle`

### `lf.places`

**Type**

`PlaceHandle`

### `lf.player`

**Type**

`PlayerHandle`

### `lf.quests`

**Type**

`QuestHandle`

### `lf.save`

**Type**

`SaveHandle`

### `lf.scenarios`

**Type**

`ScenarioHandle`

### `lf.supplies`

**Type**

`SupplyHandle`

### `lf.targets`

**Type**

`TargetHandle`

### `lf.tasks`

**Type**

`Tasks`

### `lf.timedActions`

**Type**

`TimedActionHandle`

### `lf.timers`

**Type**

`TimerHandle`

### `lf.voice`

**Type**

`VoiceHandle`

## Functions

### `API.addon`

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

**When it answers**

Final when the call returns. The handle collects registrations before the world starts.

**How long it lasts**

Session only. Register the add-on at file load.

### `API.addons`

**Arguments**

None.

**Returns**

- `addons:AddonSummary[]`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current registrations.

**Reasons**

This call returns no reason.

### `API.supports`

**Arguments**

- `requested:string`

**Returns**

- `supported:boolean`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Support describes the loaded Living Fellows version.

**Reasons**

This call returns no reason.

### `lf.behaviors.define`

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

Defines a bounded idle or routine decision. Living Fellows owns priority, interruption and the native queue.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.camp.get`

**Arguments**

None.

**Returns**

- `snapshot:CampSnapshot|nil`

**Detail**

Returns a fresh copy of the active camp. Inactive handles and sessions without an active camp return nil.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current camp state.

**Reasons**

This call returns no reason.

### `lf.companions.adjust`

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
- `relationship_limit_reached`

**Detail**

Returns measured deltas after the normal health, need and perk limits. A failed native change follows the checked rollback. A changed perk can change once per person per game day. Trust and bond each have a saved daily change budget of ten per companion.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Verified changes are saved with the person.

### `lf.companions.emote`

**Arguments**

- `id:string`
- `name:EmoteName`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `emote_invalid`
- `danger_nearby`
- `companion_busy`
- `emote_refused`

**Detail**

Plays a stock emote when the person is still and safe.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The emote is transient.

### `lf.companions.get`

**Arguments**

- `id:string`

**Returns**

- `snapshot:CompanionSnapshot|nil`

**Detail**

Reads the full companion state. A measured 16-companion batch averaged 4.44 ms in the stock Kahlua harness. Read after an event or on a slow interval.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current companion state.

**Reasons**

This call returns no reason.

### `lf.companions.list`

**Arguments**

None.

**Returns**

- `ids:string[]`

**Detail**

Returns a fresh sorted list of recruited companion IDs. Inactive handles return an empty list.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current roster.

**Reasons**

This call returns no reason.

### `lf.companions.moveStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:MoveOutcome|nil`
- `reason?:string`
- `point?:number`
- `round?:number`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Point and round are one-based. An ended move can report order_changed, companion_lost, addon_disabled, move_stopped, no_path or move_timed_out.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Pending move or one of the last 32 session endings.

### `lf.companions.moveTo`

**Arguments**

- `id:string`
- `target:ExactMapPoint|CompanionRoute`
- `onFinished?:function(MoveFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `move_invalid`
- `companion_busy`
- `danger_nearby`
- `destination_invalid`
- `move_refused`

**Detail**

Moves a loaded companion with a standing order along a point or route. A newer command or disabling the owner ends it. Arrival leaves the companion on Stay. During a scene the answer is companion_busy.

**When it answers**

Starts now. Reports on a later update. About once per second. Read the callback, move.finished or moveStatus.

**How long it lasts**

Session only. Active moves and the last 32 endings.

### `lf.companions.order`

**Arguments**

- `id:string`
- `name:BuiltinCompanionOrder`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `companion_busy`
- `order_invalid`
- `order_refused`

**Detail**

Issues Follow, Stay, Guard or Regroup through ordinary companion commands. During a scene the answer is companion_busy.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Uses the ordinary saved order.

### `lf.companions.remember`

**Arguments**

- `id:string`
- `text:Text`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `memory_invalid`

**Detail**

Keeps up to eight memories from this add-on per recruited companion. Repeating the same text moves it to the newest position. Text is limited to 189 bytes and resolved in the player's language when called. The journal shows the text and Talk gives untold story memories priority.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The text survives removal of the add-on.

### `lf.companions.sendAway`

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

The optional reason is private printable text up to 120 UTF-8 bytes. The event reason is sent_away.

**When it answers**

Starts now. Reports on a later update. Dismissal finishes through companion.left after departure.

**How long it lasts**

Saved with the world. A departure in progress is saved with the person.

### `lf.companions.stopMove`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Ends the owner's active move. If the move still owns the order it gives Stay.

**When it answers**

The finish callback runs before the call returns. move.finished is queued for later delivery.

**How long it lasts**

Session only. The last 32 endings are readable.

### `lf.companions.zombify`

**Arguments**

- `id:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `zombify_unavailable`

**Detail**

The sandbox must allow reanimation. One transformation may start per in-game hour.

**When it answers**

Starts now. Reports on a later update. The native injury is accepted before return. Death follows through the normal update and companion.died.

**How long it lasts**

Saved with the world. An accepted injury can be resumed after reload.

### `lf.content.get`

**Arguments**

- `name:ContentKey`

**Returns**

- `enabled:boolean|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `scenario_not_chosen`
- `content_name_invalid`

**Detail**

Only the chosen story's owner may read a switch. False means the player or the story turned it off. A refused read returns nil and a reason. Each switch is independent. Other requirements such as a working terminal or room to arrive still apply.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call.

### `lf.content.set`

**Arguments**

- `name:ContentKey`
- `enabled:boolean`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `scenario_not_chosen`
- `content_name_invalid`
- `content_value_invalid`
- `save_storage_unavailable`

**Detail**

Only the chosen story's owner may change a switch. False suspends the feature. True releases it to the player's setting. Turning off arrivals keeps existing people and does not stop authored arrivals. Turning off EMMA closes the terminal, including radio controls. A failed write leaves the previous choice in effect.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. If the story is absent or disabled, player settings apply until it returns.

### `lf.definitions.get`

**Arguments**

- `kind:DefinitionKind`
- `name:Name|string`

**Returns**

- `row:DefinitionStatus|nil`
- `reason?:string`

**Reasons**

- `definition_not_found`

**Detail**

Returns a copy. If several attempts use the same name, prefers the one that holds it. For voice.extend use the topic. Available at file load and when the add-on is inactive or disabled.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again after seal or disablement. The ledger is rebuilt at file load.

### `lf.definitions.limits`

**Arguments**

- `kind:groups|dialogue`

**Returns**

- `limits:GroupLimits|DialogueLimits|nil`
- `reason?:string`

**Reasons**

- `definition_kind_unsupported`

**Detail**

Reads the fixed limits for groups or dialogue. No world or registration required. Does not report remaining slots.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Each result is a fresh copy.

### `lf.definitions.list`

**Arguments**

None.

**Returns**

- `rows:DefinitionStatus[]`

**Detail**

One copy per define or extend call in call order. Keeps at most 64 immediate refusals per add-on. Available at file load and when the add-on is inactive or disabled.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again after seal or disablement. The ledger is rebuilt at file load.

**Reasons**

This call returns no reason.

### `lf.definitions.validate`

**Arguments**

- `kind:DraftKind`
- `draft:GroupDefinition|DialogueDefinition|NpcDefinition|ScenarioDefinition|NoteDefinition|FolkDefinition`

**Returns**

- `ok:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `definition_kind_unsupported`
- `group_definition_invalid`
- `dialogue_invalid`
- `npc_invalid`
- `scenario_invalid`
- `note_invalid`
- `folk_definition_invalid`

**Detail**

Checks the shape of a draft and references within it, including conversation branches. Uses note for a note. Returns the first structural error. Name conflicts, quotas, translations, external references and world checks wait for registration, binding or placement. Does not call author functions, log refusals or register a definition.

**When it answers**

Final when the call returns. Available before and after registration closes.

**How long it lasts**

Snapshot at the time of the call. Nothing is reserved.

### `lf.dialogue.define`

**Arguments**

- `definition:DialogueDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `dialogue_invalid`
- `dialogue_taken`
- `dialogue_limit_reached`
- `text_key_not_found`

**Detail**

Define up to 16 conversations and four Talk topics per add-on. Up to 16 topics bind across all add-ons. A refused topic leaves its conversation ready with the topic reason and fieldPath.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.dialogue.open`

**Arguments**

- `id:string`
- `name:Name`
- `options?:DialogueOptions`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `dialogue_invalid`
- `dialogue_value_missing`
- `addon_callback_failed`
- `dialogue_busy`
- `dialogue_not_found`
- `person_not_found`
- `person_unavailable`
- `person_too_far`
- `danger_nearby`

**Detail**

Opens a conversation for a companion or your own eligible stranger or Folk. Your unrecruited household members can open their assigned conversation. The player and speaker must be on the same floor and within 16 metres. Only one conversation can be held at once. A missing value returns dialogue_value_missing and the missing name as the third result.

**When it answers**

Final when the call returns. Opens the conversation before return. Its later close queues dialogue.closed.

**How long it lasts**

Session only. The open conversation and current node.

### `lf.downtime.define`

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

Living Fellows manages selection, safe approach, interruption and per-companion cooldown. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.events.off`

**Arguments**

- `event:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `event_not_public`

**When it answers**

Final when the call returns. The subscription is removed before return.

**How long it lasts**

Session only. Until subscribed again.

### `lf.events.on`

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

Registering again replaces this add-on's listener for the event.

**When it answers**

Final when the call returns. The listener attaches at seal or immediately after seal. Future events arrive on a later scheduler slice.

**How long it lasts**

Session only. Until replaced, removed, disabled or reloaded.

### `lf.folk.define`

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

Defines a Strange Folk. Up to 32 bind in add-on ID order. Random definitions share the stock spawn pool. Use definitions.get to check it at game.ready. Placed definitions wait for their own home and use a separate placement pass. They appear once per world.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The Folk story state is saved separately.

### `lf.folk.get`

**Arguments**

- `name:Name`

**Returns**

- `folk:FolkStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `folk_not_found`

**Detail**

Reads a detached copy of the caller's own Folk state by local name.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The saved story stage and terminal state are readable when the definition is present.

### `lf.folk.leave`

**Arguments**

- `name:Name`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `folk_not_found`
- `folk_unavailable`
- `folk_busy`

**Detail**

Request permanent departure for your active, unrecruited Strange Folk character from any distance. Wait for a busy character to finish their current interaction or trip. A repeat request while leaving returns folk_busy.

**When it answers**

Starts now. Reports on a later update. The character leaves when unseen. Watch person.left for addon_leave.

**How long it lasts**

Saved with the world. The pending request survives loading. The final state and stage remain readable with lf.folk.get.

### `lf.folk.setStage`

**Arguments**

- `name:Name`
- `stage:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `folk_not_found`
- `folk_stage_invalid`
- `folk_unavailable`
- `folk_busy`

**Detail**

Change the story stage of your own active Strange Folk character after their first appearance. They can be away from the player. Use a nonempty stage of at most 64 bytes. Recruitment, death and departure end control.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Read the stage with lf.folk.get.

### `lf.groups.checkSite`

**Arguments**

- `draft:GroupDefinition`
- `place?:string`

**Returns**

- `site:GroupSite|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `group_definition_invalid`
- `place_invalid`
- `place_not_found`

**Detail**

Checks whether this household or bandit camp fits now. The optional building ID from places.find previews a manual home and takes precedence over where.at. Without either, the error points to where.at. Read site.status even when a result was returned. Does not change the draft, reserve a home, clear, protect or create people.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Snapshot at the time of the call. Scheduling and first-day rules are separate.

### `lf.groups.define`

**Arguments**

- `definition:GroupDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `group_definition_invalid`
- `group_name_taken`
- `group_limit_reached`
- `text_key_not_found`

**Detail**

Defines a household or bandit camp with one to four members. Each add-on can define four and all add-ons together can define sixteen. Each group forms at most once in a world. Unrecruited group members retire when unseen after removal.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The group's world history is saved.

### `lf.groups.get`

**Arguments**

- `name:Name`

**Returns**

- `group:GroupStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`

**Detail**

Reads a detached copy of the caller's group. An unspawned group past its last day reads retired.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The saved state of the group and its members can be read again.

### `lf.groups.invite`

**Arguments**

- `name:Name`
- `hours:number`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`
- `household_invite_unavailable`
- `invite_hours_invalid`

**Detail**

Invites the player into your own formed household, even from a distance. Ask for at least one game minute and at most the normal visit length (12 game hours by default). A home with no remaining resident, hostile group, bandit camp, raised weapon or unresolved objection blocks the invitation. Grants entry only.

**When it answers**

Final when the call returns. Repeating the call can extend a visit but never shorten it.

**How long it lasts**

Saved with the world. Guest access lasts until expiry or revocation. The usual rules for theft and threats still apply.

### `lf.groups.place`

**Arguments**

- `name:Name`
- `id:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`
- `place_invalid`
- `place_taken`
- `group_already_created`
- `group_limit_reached`

**Detail**

Chooses a building for the calling add-on's manual group. Before the group is created, a different building can replace a home that is blocked for its owner or can no longer be found. Its people appear when the player is near the loaded building and their squares are reachable and out of sight.

**When it answers**

Starts now. Reports on a later update. Read groups.get for the group's status and home.

**How long it lasts**

Saved with the world. The assigned home and the group's once-per-world history persist.

### `lf.groups.setStanding`

**Arguments**

- `name:Name`
- `standing:FolkStanding`
- `options?:StandingOptions`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`
- `standing_invalid`
- `household_standing_unavailable`
- `murder_not_forgiven`

**Detail**

Since API 1.2. Changes how your own household feels about the player, even from a distance. Any standing but hostile also forgives old offenses and ends a fight. Bandit camps are refused.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. What the player does next can change it again.

### `lf.interactions.define`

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

Allows up to four definitions per add-on. Up to 16 bind in add-on ID order. Entries appear on companions and that add-on's own strangers or Folk under a submenu with its registered display name.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.inventory.exchange`

**Arguments**

- `id:string`
- `request:InventoryExchange`

**Returns**

- `receipt:Name|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `household_stash_unavailable`
- `exchange_invalid`
- `receipt_conflict`
- `receipt_limit_reached`
- `exchange_busy`
- `pending`
- `items_missing`
- `companion_too_far`
- `danger_nearby`
- `inventory_full`
- `exchange_failed`

**Detail**

Trades with a nearby companion or your own nearby unrecruited household member. Bandits are excluded. Moves the whole request or puts the items back. Repeat a committed receipt with the same person, storage and item lists to read it without moving items again.

**When it answers**

Final when the call returns unless recovery is pending. A successful transfer queues inventory.transferred. If it returns pending, check inventory.status for recovery.

**How long it lasts**

Saved with the world. Receipts survive reload and removal, subject to retention limits.

### `lf.inventory.list`

**Arguments**

- `id:string`

**Returns**

- `items:ItemCount[]|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`

**Detail**

Lists exact script item types and counts from the companion's exchangeable inventory. Equipped or protected items and containers with contents can be excluded.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Inventory contents can change after the read.

### `lf.inventory.status`

**Arguments**

- `receipt:Name`

**Returns**

- `state:ReceiptState`
- `reason?:string`

**Reasons**

- `api_unavailable`

**Detail**

Returns unknown when no receipt is available. A pending receipt can become rolled_back.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again while recovery is pending. The receipt is saved.

### `lf.isActive`

**Arguments**

None.

**Returns**

- `active:boolean`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The handle can become inactive as world or add-on state changes.

**Reasons**

This call returns no reason.

### `lf.jobs.define`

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

Defines a camp job under the add-on's namespace. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.notes.create`

**Arguments**

- `name:Name`

**Returns**

- `item:InventoryItem|nil`
- `reason?:string`

**Reasons**

- `note_not_found`
- `note_not_ready`
- `api_unavailable`

**Detail**

Creates one new copy of a note in no container. You can create more than one copy.

**When it answers**

Final when the call returns. Available from game.ready.

**How long it lasts**

Saved with the world. Once placed, the copy keeps its text and appearance even without the add-on.

### `lf.notes.define`

**Arguments**

- `definition:NoteDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `note_invalid`
- `note_taken`
- `note_limit_reached`
- `text_key_not_found`
- `api_sealed`
- `api_unavailable`

**Detail**

Registers a note under the add-on's local name. Allows 64 per add-on and 256 overall. Check definitions.get with kind note at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. Created items keep their own text with the world.

### `lf.notes.readAt`

**Arguments**

- `name:Name`

**Returns**

- `gameHour:number|nil`
- `reason?:string`

**Reasons**

- `note_not_found`
- `api_unavailable`

**Detail**

Returns the world age in hours when Living Fellows first noticed the player had read a copy. Returns nil before a reading is recorded.

**When it answers**

Final when the call returns. Living Fellows checks for new readings in bounded pulses after game.ready.

**How long it lasts**

Saved with the world. All copies of this add-on's note share one record.

### `lf.npcs.define`

**Arguments**

- `definition:NpcDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `npc_invalid`
- `npc_name_taken`
- `npc_limit_reached`

**Detail**

Recognizes a zombie-bodied kind by mod data. Allows two definitions per add-on and eight overall.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.npcs.status`

**Arguments**

- `name:Name`

**Returns**

- `counts:NpcStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `npc_not_found`

**Detail**

Reads the counts of observed neutral and hostile bodies for the caller's definition.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Recognition and retaliation counts are session state.

### `lf.orders.define`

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

Defines an order for a person or ground menu. A rejected intent leaves the current order in place. All squad members must prepare successfully before a group order commits.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.people.assist`

**Arguments**

- `id:string`

**Returns**

- `offered:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `rescue_unavailable`
- `rescue_busy`
- `rescue_too_far`
- `rescue_hands_full`
- `rescue_tired`
- `rescue_overloaded`

**Detail**

Asks the player to support a nearby recruit with an effective lower leg splint. Both need empty hands. An ordinary recruit first rests on acceptance. Ask separately for each stretch of walking.

**When it answers**

Starts now. Reports on a later update. True means the card opened. Wait for rescue.changed with action assist and state ready before offering walkWith.

**How long it lasts**

Session only. One open offer across add-ons. The player has 15 seconds to answer. Care for the injury can continue after reload.

### `lf.people.carry`

**Arguments**

- `id:string`

**Returns**

- `offered:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `rescue_unavailable`
- `rescue_busy`
- `rescue_too_far`
- `rescue_hands_full`
- `rescue_tired`
- `rescue_overloaded`

**Detail**

Asks the player to carry a nearby recruit with a fractured lower leg, with or without a splint. Both need empty hands. On first acceptance for an ordinary recruit, the companion stays to rest before the lift. The player controls travel.

**When it answers**

Starts now. Reports on a later update. True means the card opened. Wait for rescue.changed with action carry and state ready before counting on the lift.

**How long it lasts**

Session only. One open offer across add-ons. The player has 15 seconds to answer. Care for the injury can continue after reload.

### `lf.people.escort`

**Arguments**

- `id:string`
- `target:EscortTarget`
- `onFinished?:function(EscortFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `escort_invalid`
- `escort_refused`

**Detail**

Lets the caller's stranger follow as an escorted person. Arrival requires both people on foot inside the target circle, and waits for a scene with that person to end. A missing owner ends it quietly.

**When it answers**

Starts now. Reports on a later update. About once per second. Read the callback, escort.finished or escortStatus.

**How long it lasts**

Saved with the world. An active escort survives reload without its callback. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.escortStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:EscortOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `escort_not_found`

**Detail**

Reads status for the caller's own escort. It is pending while the person is still loading after a reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.find`

**Arguments**

- `key:Name`

**Returns**

- `id:string|nil`
- `fate?:PersonFate`

**Detail**

Locates the calling add-on's named person, including an accepted arrival still in progress. A finished person's last fate is left or died.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. A saved named person's arrival or last known fate can be read again.

**Reasons**

This call returns no reason.

### `lf.people.get`

**Arguments**

- `id:string`

**Returns**

- `person:PersonSnapshot|nil`

**Detail**

Returns a fresh snapshot of a companion, a spawned add-on stranger or an add-on Folk member. A neutral person's order, activity and camp role are absent.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current person state.

**Reasons**

This call returns no reason.

### `lf.people.leave`

**Arguments**

- `id:string`

**Returns**

- `accepted:true|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`

**Detail**

Recruitment closes while the stranger leaves. The event reason is addon_leave.

**When it answers**

Starts now. Reports on a later update. The stranger leaves when unseen. Read person.left or find by their saved key.

**How long it lasts**

Saved with the world. Departure is saved with the person.

### `lf.people.moveStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:MoveOutcome|nil`
- `reason?:string`
- `point?:number`
- `round?:number`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Point and round start at one. An ended walk can report order_changed, person_lost, addon_disabled, move_stopped, no_path or move_timed_out. Companion handles belong to a separate list.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Pending move or one of the last 32 session endings.

### `lf.people.moveTo`

**Arguments**

- `id:string`
- `target:ExactMapPoint|CompanionRoute`
- `onFinished?:function(MoveFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `move_invalid`
- `person_busy`
- `danger_nearby`
- `destination_invalid`
- `move_refused`

**Detail**

Send one of your loaded, unrecruited strangers or Strange Folk to a point or along a route. They pause for conversations and can defend themselves. A completed route leaves them at its final destination. Daily routes start from there.

**When it answers**

Starts now. Reports on a later update. About once per second. Read the callback, move.finished or moveStatus.

**How long it lasts**

Session only. A completed destination is saved with the world. Start an interrupted walk again after loading.

### `lf.people.playScene`

**Arguments**

- `scene:Scene`
- `onFinished?:function(SceneFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `scene_invalid`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `danger_nearby`
- `person_too_far`
- `player_unavailable`
- `player_too_far`
- `scene_limit_reached`

**Detail**

Runs copied beats for companions and your own strangers and Folk. They stop and stay until the scene ends, then carry on with the same order. The player's order to one of them or their group ends it. Someone on the way somewhere gives person_busy: on a moveTo route, also at its stops, or on the player's Move here. At most four scenes can run across add-ons. People must start within 12 metres of the first named person in alphabetical order, and the player within 20 metres of someone on the same floor.

**When it answers**

Starts now. Reports on a later update. The first beat plays on a later update. Read the callback, scene.finished or sceneStatus.

**How long it lasts**

Session only. An active scene and its recent endings are gone after reload.

### `lf.people.rescueStatus`

**Arguments**

- `id:string`

**Returns**

- `status:RescueStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `rescue_unavailable`

**Detail**

Reads the current assistance and preliminary choices for a loaded recruit. Any active add-on can ask. Does not show a card, put the companion on Stay or return medical details. An ordinary recruit with a broken lower leg appears here only when eligible for help.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again after a change or reload.

### `lf.people.say`

**Arguments**

- `id:string`
- `text:Text`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `speech_cooldown`
- `say_invalid`

**Detail**

Speaks exact text of up to 189 bytes for a companion or your own stranger or Folk. Danger is allowed. A displayed line or an active scene can refuse the request.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The line remains overhead for its display time.

### `lf.people.sceneStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:SceneOutcome|nil`
- `reason?:string`
- `beat?:number`

**Reasons**

- `api_unavailable`
- `scene_not_found`

**Detail**

Reads the caller's scene and the number of the last beat played. That is one less than from before the first one.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Reads active scenes and the last 32 endings per add-on in this session.

### `lf.people.setCanRecruit`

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

Sets the check for an exact guarded stranger or pending request. Talk matches the check to the restored identity. Up to 64 named checks per add-on.

**When it answers**

Final when the call returns. Runtime replacement is immediate. A file-load check binds at world start.

**How long it lasts**

Session only. Re-register callbacks at file load for saved people.

### `lf.people.setDown`

**Arguments**

- `id:string`

**Returns**

- `offered:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `rescue_unavailable`
- `rescue_busy`
- `rescue_landing_required`

**Detail**

Asks the player to set down a carried companion or stop supporting a walk. Stop on clear, level ground first. Even with canSetDown true, the game must find a safe resting place when the player accepts.

**When it answers**

Starts now. Reports on a later update. True means the card opened. Wait for rescue.changed with state released for a completed set-down.

**How long it lasts**

Session only. The player has 15 seconds to answer. A companion who still needs care rests after release.

### `lf.people.setLimp`

**Arguments**

- `id:string`
- `side:BodySide or none`

**Returns**

- `accepted:true|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `limp_invalid`
- `person_not_found`
- `person_unavailable`

**Detail**

Gives the calling add-on's own person a limp, moves it to the other leg or takes it off. It is independent of wounds: healing never removes it. A person with a limp walks slower and never runs. A worse leg wound shows instead while it lasts.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The limp is saved with the person.

### `lf.people.spawn`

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

Two people can't arrive on the same square at the same time: the second gets square_unsafe. Four requests may be pending globally and two per add-on. Named people allow up to 64 keys per add-on. At most four add-on strangers exist at once, all add-ons together, and they count toward the companion cap. An optional clear prepares the arrival site first. Visible or chasing zombies remain, and the spawn still needs a safe square. With appear, at can give a building ID as place and optionally a room name. The chosen room square must be loaded, clear, reachable and out of sight. A sealed room can fall back to the nearest suitable room. If no square qualifies, the call returns square_unsafe.

**When it answers**

Starts now. Reports on a later update. Arrival is reported by spawn.finished and spawnStatus.

**How long it lasts**

Saved with the world. Pending requests and the last 64 finished requests persist. Callback closures are not saved.

### `lf.people.spawnStatus`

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

Checks a retained request from the calling add-on. Pending has no second value. Spawned returns the exact person ID and failed returns a reason.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Pending requests and the last 64 finished requests are saved.

### `lf.people.standoff`

**Arguments**

- `ids:string[]`
- `demand:StandoffDemand`
- `onFinished?:function(StandoffFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `standoff_invalid`
- `player_too_far`
- `standoff_busy`

**Detail**

Challenges the player with one to four distinct strangers the add-on brought in. At least one must be within 30 metres on the player's floor. The player can pay, refuse, flee or fight. Missing owners' strangers retire.

**When it answers**

Starts now. Reports on a later update. About once per second for ongoing checks. Read the callback, standoff.finished or standoffStatus.

**How long it lasts**

Saved with the world. An active standoff survives reload without its callback. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.standoffStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:StandoffOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `standoff_not_found`

**Detail**

Reads status for the caller's own scene. It is pending while its people are still loading after a reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.stopEscort`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `escort_not_found`

**Detail**

Ends the owner's active escort as interrupted. A seated person is released when on foot.

**When it answers**

The finish callback runs before the call returns. escort.finished is queued for later delivery.

**How long it lasts**

Saved with the world. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.stopMove`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Stop a walk that your add-on started for this person. Stopping does not save an unfinished destination.

**When it answers**

The finish callback runs before the call returns. move.finished is queued for later delivery.

**How long it lasts**

Session only. The last 32 endings are readable.

### `lf.people.stopScene`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `scene_not_found`

**Detail**

Interrupts the caller's active scene with scene_stopped.

**When it answers**

The finish callback runs before the call returns. scene.finished is queued for later delivery.

**How long it lasts**

Session only. The last 32 endings per add-on are readable.

### `lf.people.stopStandoff`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `standoff_not_found`

**Detail**

Interrupts an owned scene and releases its people.

**When it answers**

The finish callback runs before the call returns. standoff.finished is queued for later delivery.

**How long it lasts**

Saved with the world. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.walkWith`

**Arguments**

- `id:string`
- `target:ExactMapPoint`

**Returns**

- `offered:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `rescue_unavailable`
- `rescue_busy`
- `rescue_target_invalid`
- `rescue_tired`
- `rescue_overloaded`

**Detail**

Asks the player to walk with a recruit already supported in help_walk. Use one loaded, level square with a clear straight path, 1 to 12 tiles between square centres. The pair turns on the spot first if needed. Allow room for both. The turn and safe passage are checked again when the player accepts.

**When it answers**

Starts now. Reports on a later update. True means the card opened. The walk has its own rescue.changed reports. Only arrived confirms the destination.

**How long it lasts**

Session only. The player has 15 seconds to answer. An arrival leaves the pair together.

### `lf.places.clear`

**Arguments**

- `area:ClearArea`
- `onFinished?:function(ClearFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `clear_invalid`
- `clear_busy`
- `clear_limit_reached`
- `area_unavailable`

**Detail**

Makes a bounded sweep of loaded squares. Visible or chasing zombies are left alone. One clear per add-on can run at a time, with ten starts per game day.

**When it answers**

Starts now. Reports on a later update. The clear steps about ten times per second. Read the callback, clear.finished or clearStatus.

**How long it lasts**

Session only. The clear, limit and last 32 endings.

### `lf.places.clearStatus`

**Arguments**

- `handle:string`

**Returns**

- `outcome:ClearOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `clear_not_found`

**Detail**

Returns the counts of zombies removed and left.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Active clear or one of the last 32 session endings.

### `lf.places.describe`

**Arguments**

- `point:DescribePoint`

**Returns**

- `place:PlaceDescription|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`

**Detail**

Returns building and street words for a square. Street details are absent when unavailable.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The last 128 squares are cached for the session.

### `lf.places.door`

**Arguments**

- `point:ExactMapPoint`
- `side:string`

**Returns**

- `door:DoorSnapshot|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`

**Detail**

Reads a door on the north, south, east or west edge of a square. Supply the side in lowercase. Both squares must be loaded. Unknown readings are absent.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Snapshot at the time of the call. Read again if the area changes.

### `lf.places.find`

**Arguments**

- `options:PlaceSearch`

**Returns**

- `place:FoundBuilding|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_not_found`

**Detail**

Chooses a matching available building from map data. Distance is to the nearest wall. Room names are compared without case.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Building descriptions are cached for the session.

### `lf.places.inspect`

**Arguments**

- `point:ExactMapPoint`

**Returns**

- `tile:TileSnapshot|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`

**Detail**

Reads one square on the exact floor, including basements. Never loads it. A missing square gives loaded = false. A missing world or failed grid lookup gives api_unavailable. Unknown properties are absent.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Snapshot at the time of the call. Read again if the area changes.

### `lf.places.prepare`

**Arguments**

- `request:PlacePreparation`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_taken`
- `prepare_limit_reached`

**Detail**

Records an order for up to sixteen things including up to three bodies. Room placements accept large connected areas or a way to another room or outdoors through open ways, doors or stairs. A window alone does not qualify as an exit. The search tries other parts of the requested room name, then the nearest suitable room. If no square qualifies, the order fails with home_no_clear_square. Exact x, y and z coordinates skip the room access check. A repeated order with the same name and content is accepted. Allows 32 names per add-on and 128 per world, found ones included, and then returns prepare_limit_reached. An order reserves its building until found or failed.

**When it answers**

Starts now. Reports on a later update. Sets things out when the player is near, the site is loaded and the squares are out of sight. When only sight blocks placement, it rechecks the chosen squares and searches again if one becomes unusable.

**How long it lasts**

Saved with the world. Pending orders resume and each thing is attempted once.

### `lf.places.prepareStatus`

**Arguments**

- `name:Name`

**Returns**

- `status:PreparationStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_not_found`
- `home_burned`
- `home_in_camp`
- `home_safehouse`
- `home_claimed`
- `home_protected`
- `home_no_clear_square`
- `note_not_found`

**Detail**

Reads the calling add-on's order. A failed order includes a reason. A found order stays found after reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Orders and their status are saved with the world.

### `lf.places.protect`

**Arguments**

- `point:ExactMapPoint`
- `options?:ProtectionOptions`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `protect_limit_reached`
- `place_unloaded`
- `not_in_building`
- `player_nearby`
- `place_protected`
- `building_too_large`
- `room_has_no_door`
- `nothing_to_protect`
- `place_in_camp`
- `place_safehouse`
- `place_claimed`

**Detail**

Locks and strengthens eligible doors and windows of a loaded house. Allows four active protections per add-on and sixteen overall. Caps the house at 96 exterior openings and 128 objects. Ends on release, removal, a player within 12 metres, or after 168 game hours.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Active protection survives reload. Check protectStatus for its end.

### `lf.places.protectStatus`

**Arguments**

- `handle:string`

**Returns**

- `protection:ProtectionStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `protection_not_found`

**Detail**

Returns state, reason, scope, counts and bounds.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Active records and outstanding holds can survive reload. Recent endings are session state.

### `lf.places.release`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `protection_not_found`

**Detail**

Opens room locks still held by the caller's protection.

**When it answers**

Final when the call returns. The protection ends before return. Unloaded openings are restored when their squares load.

**How long it lasts**

Saved with the world. Outstanding opening and room holds can survive reload.

### `lf.places.stopZone`

**Arguments**

- `name:Name`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `zone_name_invalid`
- `zone_not_found`

**Detail**

Forget one of your active or saved zones and all its hours. The name becomes available immediately.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Saved with the world. The next save records the removal.

### `lf.places.stove`

**Arguments**

- `point:ExactMapPoint`

**Returns**

- `stove:StoveSnapshot|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`

**Detail**

Reads one stove or microwave on the selected square, including its switch, power and food. Unknown readings are absent. Never loads an area or changes the appliance.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Snapshot at the time of the call. Read again if the area changes.

### `lf.places.trackZone`

**Arguments**

- `name:Name`
- `area:WatchCircle|WatchBox`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `zone_name_invalid`
- `place_invalid`
- `zone_name_taken`
- `zone_limit_reached`

**Detail**

Track the single player in a named circle or box. Omit who or set it to player. Your add-on can save 16 names. Repeating the same bounds keeps progress. Stop the zone before changing its bounds.

**When it answers**

Final when the call returns. Call on every game.ready. Checks the player now, about once a second, on reads and on saves. For crossing events use watch.

**How long it lasts**

Saved with the world. Separate for each add-on and character. A matching side resumes the confirmed interval. Time while the world is closed never counts.

### `lf.places.unwatch`

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `watch_not_found`

**Detail**

Removes a watch belonging to the caller.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. Removes the watch for the rest of the session.

### `lf.places.watch`

**Arguments**

- `area:WatchCircle|WatchBox`
- `onEnter?:function(PlaceEntered)`
- `onLeave?:function(PlaceLeft)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `watch_limit_reached`

**Detail**

Watch the player, companions or your own strangers and Strange Folk. An escort counts as one of your people. First observations are silent. Loading, death and disappearance do not count as crossings. Up to 64 watches per add-on.

**When it answers**

Starts now. Reports on a later update. Checks about once a second. Confirmed crossings reach the matching callback and place.entered or place.left.

**How long it lasts**

Session only. Until unwatched, disabled or reloaded.

### `lf.places.zoneStatus`

**Arguments**

- `name:Name`

**Returns**

- `zone:ZoneSnapshot|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `zone_name_invalid`
- `zone_not_found`

**Detail**

Read one of your active player zones. Check known before using the side or hours. Total time includes the current interval once. A gap in observation breaks the interval and keeps confirmed totals.

**When it answers**

Final when the call returns. Samples now. A crossing counts when observed. A trip between samples can be missed.

**How long it lasts**

Snapshot at the time of the call. Read again before acting.

### `lf.player.hurt`

**Arguments**

- `wounds:PlayerWound[]`

**Returns**

- `accepted:true|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `hurt_invalid`
- `player_unavailable`
- `player_too_hurt`

**Detail**

Applies one or two wounds to different parts. Refuses below 50 health or if the result would leave more than two parts bleeding. Scratches and lacerations carry no zombie infection.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The game saves the wounds normally.

### `lf.player.think`

**Arguments**

- `text:Text`

**Returns**

- `accepted:true|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `think_invalid`
- `think_cooldown`
- `player_unavailable`

**Detail**

Shows a thought over the living, awake local player. Wait five real seconds across add-ons and ten per add-on.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The thought is transient.

### `lf.quests.finish`

**Arguments**

- `name:Name`
- `outcome?:QuestOutcome`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`
- `quest_finished`

**Detail**

Ends an open entry as done or failed. Leaving the outcome out means done.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Keeps the latest twenty ended entries per add-on.

### `lf.quests.get`

**Arguments**

- `name:Name`

**Returns**

- `entry:QuestSnapshot|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`

**Detail**

Returns a detached copy of one owned Notebook entry.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The entry is saved and can be read again.

### `lf.quests.list`

**Arguments**

None.

**Returns**

- `names:Name[]|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`

**Detail**

Returns an array of the caller's entry names. Read each entry with get.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current list of saved entries.

### `lf.quests.remove`

**Arguments**

- `name:Name`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`

**Detail**

Deletes an owned open or ended entry.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The deletion is stored with the world.

### `lf.quests.set`

**Arguments**

- `name:Name`
- `entry:QuestEntry`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_finished`
- `quest_limit_reached`

**Detail**

Creates or updates the caller's open Notebook entry. Repeating the same entry has no effect. Allows ten open entries per add-on and 300 rows overall.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The open entry stays until changed or removed. Removal of its owner hides it.

### `lf.save.data`

**Arguments**

- `defaults:table`

**Returns**

- `data:table|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `save_section_taken`
- `save_data_invalid`

**Detail**

Restore copies defaults then overlays saved top-level keys. Limits are 2048 values, depth eight and 4096 UTF-16 code units per string. A rejected capture leaves the previous section intact.

**When it answers**

Final when the call returns. Returns the stable root at file load. Restore refills it before game.ready.

**How long it lasts**

Saved with the world. Bounded plain values persist in the world even if the owner is removed.

### `lf.save.section`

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

Uses the LF_AddonsV1 global ModData key.

**When it answers**

Final when the call returns. Registers callbacks at file load. Restore runs before game.ready and capture runs on save.

**How long it lasts**

Saved with the world. Section data survives removal. Register the callbacks again at file load.

### `lf.scenarios.current`

**Arguments**

None.

**Returns**

- `name:string|nil`
- `state:ScenarioState|api_unavailable`

**Reasons**

- `api_unavailable`

**Detail**

Reads the saved answer or waiting state. The owner gets its local name and others get the qualified ID. An unavailable handle returns nil and api_unavailable as its second result.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world's answer is saved.

### `lf.scenarios.define`

**Arguments**

- `definition:ScenarioDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `scenario_invalid`
- `scenario_name_taken`
- `scenario_limit_reached`
- `text_key_not_found`

**Detail**

Allows two story starts per add-on and eight overall. Solo setup previews stories. The new world checks the choice again and saves it before the optional callback runs. At game.ready you can read the accepted choice or see that the in-world question is still waiting. Pending arrivals retry for one game day. Joined companions stay after the owner is removed.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The world's choice and pending arrivals are saved.

### `lf.supplies.define`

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

Adds a copied category for Search for supplies under Supplies to find. Up to 16 bind globally in add-on ID order. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.targets.define`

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

Allows up to two rules per add-on. Up to eight bind in add-on ID order. Native combat retains its close self-defence and active-grab priorities.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.tasks.every`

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

**When it answers**

Queued until the world starts. Task callbacks run on later scheduler slices.

**How long it lasts**

Session only. Register the task again at file load.

### `lf.timedActions.define`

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

The exact actor and work kit are available for the duration of the supervised start callback.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.timers.get`

**Arguments**

- `name:Name`

**Returns**

- `hours:number|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `timer_name_invalid`
- `timer_not_found`

**Detail**

Returns game hours remaining or zero while the finish awaits delivery. An absent timer returns nil and timer_not_found.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Snapshot at the time of the call.

### `lf.timers.start`

**Arguments**

- `name:Name`
- `hours:number`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `timer_name_invalid`
- `timer_hours_invalid`
- `timer_name_taken`
- `timer_limit`

**Detail**

Choose 1/60 to 8760 game hours inclusive. Each add-on can have 32 timers. Reusing a name leaves the old deadline intact, even when its finish is due.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Saved with the world. Time passes while the add-on is removed. Ends on stop or delivery of timer.finished.

### `lf.timers.stop`

**Arguments**

- `name:Name`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `timer_name_invalid`
- `timer_not_found`

**Detail**

Cancels the timer and any undelivered finish for this add-on. The name can be used again.

**When it answers**

Final when the call returns. Use from game.ready onward.

**How long it lasts**

Saved with the world.

### `lf.voice.define`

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

Returns the qualified topic. Use definitions.get with the local name to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.voice.extend`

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

Copies the lines. A seal conflict disables this add-on's voice. Use definitions.list to check the extension at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.voice.say`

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

One successful line per add-on per 30 seconds, subject to the existing party speech budget.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The displayed line and API cooldown are transient.

## Records

### `AddonDefinition`

**Fields**

- `api` — required API major.minor version string
- `id` — string, 3–48 bytes using lowercase letters, digits, dots or dashes
- `name` — Label, up to 96 UTF-8 bytes
- `version` — string, 1–32 UTF-16 code units

### `AddonHandle`

**Fields**

- `behaviors` — BehaviorHandle
- `camp` — CampHandle
- `companions` — CompanionHandle
- `content` — ContentHandle
- `dialogue` — DialogueHandle
- `downtime` — DowntimeHandle
- `events` — EventHandle
- `folk` — FolkHandle
- `groups` — GroupHandle
- `interactions` — InteractionHandle
- `inventory` — InventoryHandle
- `isActive` — function
- `jobs` — JobHandle
- `notes` — NoteHandle
- `npcs` — NpcHandle
- `orders` — OrderHandle
- `people` — PeopleHandle
- `places` — PlaceHandle
- `player` — PlayerHandle
- `quests` — QuestHandle
- `save` — SaveHandle
- `scenarios` — ScenarioHandle
- `supplies` — SupplyHandle
- `targets` — TargetHandle
- `tasks` — Tasks
- `timedActions` — TimedActionHandle
- `timers` — TimerHandle
- `voice` — VoiceHandle

### `AddonSummary`

**Fields**

- `id` — string
- `name` — string
- `version` — string

### `BehaviorDefinition`

**Fields**

- `intervalMs` — whole milliseconds from 250 to 60000
- `name` — Name
- `propose` — function(id, context):BehaviorOffer or nil
- `tier` — idle or routine

**Detail**

Context holds the current order, position and known threat count. An explicit order also provides data and recentThreats, which indicates danger observed within five real-time seconds. Define up to four behaviors per add-on. Sixteen bind globally.

### `BehaviorHandle`

**Fields**

- `define` — function

### `BehaviorOffer`

**Fields**

- `action` — qualified timed action ID owned by this add-on
- `data` — optional bounded plain data

### `BodyPartName`

**Detail**

Use the exact game IDs Hand_L, Hand_R, ForeArm_L, ForeArm_R, UpperArm_L, UpperArm_R, Torso_Upper, Torso_Lower, Head, Neck, Groin, UpperLeg_L, UpperLeg_R, LowerLeg_L, LowerLeg_R, Foot_L or Foot_R.

### `BodySide`

**Values**

- `left`
- `right`

### `BuiltinCompanionOrder`

**Values**

- `follow`
- `stay`
- `guard`
- `regroup`

### `CampArea`

**Fields**

- `x1` — number
- `x2` — number
- `y1` — number
- `y2` — number
- `z` — number

### `CampHandle`

**Fields**

- `get` — function

### `CampPoint`

**Fields**

- `x` — number
- `y` — number
- `z` — number

### `CampResident`

**Fields**

- `companion` — stable companion ID
- `onDuty` — boolean
- `role` — CampRole

### `CampRole`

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

### `ClearArea`

**Fields**

- `radius` — metres from 1 to 30
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `ClearFinished`

**Fields**

- `handle` — string, owner-scoped handle
- `left` — whole number left
- `outcome` — ClearOutcome other than pending
- `reason` — optional string
- `removed` — whole number removed

**Detail**

Reports a clear's ending and counts.

### `ClearOutcome`

**Values**

- `pending`
- `cleared`
- `failed`
- `interrupted`

### `ClothingEntry`

**Fields**

- `baseTexture` — optional zero-based base texture supported by the clothing item
- `texture` — optional zero-based texture selection supported by the clothing item
- `tint` — optional array of three finite RGB values from 0 to 1
- `type` — exact wearable item type

### `CompanionAdjustment`

**Fields**

- `bond` — optional whole bond delta from -10 to 10
- `health` — optional delta up to 50 points in either direction, clamped to 25–100
- `needs` — optional hunger, thirst, fatigue and stress deltas from -1 to 1, clamped to 0–1
- `skills` — optional exact perk IDs with whole deltas from -1 to 1, clamped to levels 0–10
- `trust` — optional whole trust delta from -10 to 10

### `CompanionHandle`

**Fields**

- `adjust` — function
- `emote` — function
- `get` — function
- `list` — function
- `moveStatus` — function
- `moveTo` — function
- `order` — function
- `sendAway` — function
- `stopMove` — function
- `zombify` — function

### `CompanionRoute`

**Fields**

- `loop` — optional boolean, default false, needs at least two points
- `points` — CompanionStop[], 1 to 16

### `CompanionStop`

**Fields**

- `dialogue` — optional Name of a bound conversation owned by the add-on
- `emote` — optional EmoteName
- `say` — optional Text, up to 189 UTF-8 bytes
- `wait` — optional real seconds from 0 to 600, default 0
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

**Detail**

Set say or dialogue for stop talk. A conversation holds the route until it closes. Wait and emote start afterward.

### `ContentHandle`

**Fields**

- `get` — function
- `set` — function

### `ContentKey`

**Values**

- `strangeFolk`
- `survivors`
- `firstMeeting`
- `households`
- `bandits`
- `emma`
- `lockedComputers`
- `rareComputers`
- `diaries`
- `nicknames`
- `famousNames`
- `intrusiveThoughts`

### `DefinitionHandle`

**Fields**

- `get` — function
- `limits` — function
- `list` — function
- `validate` — function

### `DefinitionKind`

**Values**

- `behaviors`
- `dialogue`
- `downtime`
- `folk`
- `groups`
- `interactions`
- `jobs`
- `note`
- `npcs`
- `orders`
- `scenarios`
- `supplies`
- `targets`
- `timedActions`
- `voice`

### `DefinitionState`

**Values**

- `queued`
- `ready`
- `refused`
- `disabled`

**Detail**

queued means accepted before world start. ready means bound and working. refused means Living Fellows rejected the call or could not bind the definition. disabled means its kind or add-on is off.

### `DefinitionStatus`

**Fields**

- `fieldPath` — optional string
- `kind` — DefinitionKind
- `name` — optional string
- `reason` — optional string
- `state` — DefinitionState

**Detail**

An unusable local name is omitted. queued and ready have no reason except when a ready conversation's Talk topic was refused. In that case the row carries the topic reason and path.

### `DescribePoint`

**Fields**

- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — optional map level, default 0

### `DialogueChoice`

**Fields**

- `available` — optional function(id) returning true to allow the choice, false to hide it or false and a reason to grey it out
- `close` — optional true, exactly one of next or close is required
- `label` — Text, up to 189 UTF-8 bytes
- `next` — optional Name of a node
- `run` — optional function(id) returning true to proceed and optionally a table of changed values for the following lines

### `DialogueCloseReason`

**Values**

- `finished`
- `player`
- `danger`
- `distance`
- `departed`
- `died`
- `disabled`
- `error`

### `DialogueDefinition`

**Fields**

- `name` — Name
- `nodes` — table mapping 1 to 32 Names to DialogueNode
- `start` — Name of the first node
- `topic` — optional DialogueTopic
- `values` — optional function(id) returning a table of up to 32 named text or number values when the conversation opens

### `DialogueHandle`

**Fields**

- `define` — function
- `open` — function

### `DialogueLimits`

**Fields**

- `maxChoices` — 8 choices per node
- `maxLines` — 4 text lines per node
- `maxNodes` — 32 nodes per conversation
- `maxTextBytes` — 189 UTF-8 bytes per text line or choice label
- `maxTopicLabelBytes` — 48 UTF-8 bytes for a Talk topic label
- `maxValues` — 32 named values per conversation

### `DialogueNode`

**Fields**

- `choices` — DialogueChoice[], 1 to 8
- `text` — Text or a dense list of 1 to 4 Text lines

### `DialogueOptions`

**Fields**

- `values` — optional table of up to 32 Names mapped to printable text or finite numbers

**Detail**

These entries override values(id) at opening. Use {count} in text, labels or reasons. Double each brace to print it literally. Expanded text must fit 189 UTF-8 bytes.

### `DialogueTopic`

**Fields**

- `available` — optional function(id) returning true to show the topic
- `label` — Label
- `under` — DialogueTopicCategory

### `DialogueTopicCategory`

**Values**

- `check_in`
- `get_to_know`
- `support`

### `DoorSnapshot`

**Fields**

- `barricaded` — optional boolean, a barricade is attached
- `doorBlocksSight` — optional boolean, the door itself blocks sight. Other obstacles can block the view
- `instance` — optional number, compare only during this session while the object is observed
- `loaded` — boolean, both squares are loaded
- `locked` — optional boolean, false while open
- `open` — optional boolean
- `passageBlocked` — optional boolean, movement across the edge is blocked from the selected side
- `planks` — optional whole number, boards on both sides combined
- `present` — optional boolean, an intact game door is on this edge

### `DowntimeDefinition`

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
- `priority` — optional DowntimePriority, default normal

**Detail**

Return true to offer a seat or floor activity. Return a plain x, y, z point inside camp work reach for point activities. Living Fellows evaluates candidates only during eligible camp downtime; false, nil or an error offers no activity. The scores for low, normal and high are 14, 24 and 39. Needs such as rest still take priority.

### `DowntimeFamily`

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

**Fields**

- `define` — function

### `DowntimePlace`

**Poses**

- `bed` — None
- `floor` — `work_hands`, `search`, `read`
- `point` — `work_hands`, `search`, `kneel`, `read`, `look_around`
- `seat` — `work_hands`, `search`, `read`

**Detail**

The keys name the available places. A bed takes real sleep to play its native lying animation in Build 42.23.0, so none of the light poses is offered for beds. Use a chair, the floor or a standing point instead.

### `DowntimePriority`

**Values**

- `low`
- `normal`
- `high`

### `DraftKind`

**Values**

- `dialogue`
- `folk`
- `groups`
- `note`
- `npcs`
- `scenarios`

### `EmoteName`

**Values**

- `wavehi`
- `wavebye`
- `clap`
- `thumbsup`
- `thankyou`
- `insult`
- `stop`
- `surrender`
- `thumbsdown`
- `followme`
- `comehere`
- `yes`
- `no`
- `shrug`
- `undecided`
- `ceasefire`
- `signalok`
- `moveout`
- `freeze`
- `followbehind`
- `signalfire`
- `comefront`
- `salute`

### `EscortFinished`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — EscortOutcome other than pending
- `reason` — optional string
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Detail**

Reports the end after the person is released. A missing owner ends the escort quietly.

### `EscortOutcome`

**Values**

- `pending`
- `arrived`
- `died`
- `abandoned`
- `timed_out`
- `interrupted`

### `EscortTarget`

**Fields**

- `at` — DescribePoint
- `dialogue` — optional Name of a bound conversation owned by the add-on
- `hours` — optional game hours from 1 to 72
- `radius` — metres from 1 to 100
- `say` — optional Text, up to 189 UTF-8 bytes
- `stayGameHours` — optional game hours from 1 to 72, default 24

**Detail**

Use at most one of say or dialogue. The talk runs on arrival after release.

### `EventHandle`

**Fields**

- `off` — function
- `on` — function

### `ExactMapPoint`

**Fields**

- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `FolkChoiceResult`

**Fields**

- `ask` — optional list of up to eight exact item types taken from the player
- `give` — optional list of up to eight exact item types handed over by the Folk member
- `say` — optional beat ID from this template's lines
- `stage` — optional nonblank stage value, up to 64 bytes

**Detail**

Repeating an item type requires another physical item. Living Fellows verifies exact transfers before committing stage and speech. Failed transfers are rolled back or kept in custody for recovery. The give list also accepts NoteReference entries for notes the Folk member carries.

### `FolkContext`

**Fields**

- `day` — integer world day
- `hour` — world hour from 0 up to 24
- `near` — boolean
- `standing` — FolkStanding

### `FolkDefinition`

**Fields**

- `appearance` — PersonAppearance; outfit required for Folk
- `canRecruit` — optional function(FolkStory):boolean, only true allows the normal recruitment checks
- `clear` — optional radius in metres from 1 to 30, needs where.at
- `firstDay` — optional nonnegative whole world day, with the global first eligible day as a minimum
- `identity` — PersonIdentity
- `kit` — optional dense array of up to eight distinct exact item types, seeded once at spawn
- `lines` — optional FolkLines
- `menu` — optional ordered array of up to eight FolkMenuChoice rows with distinct names
- `moves` — FolkMovement that fits the placement
- `name` — Name
- `protect` — optional ProtectionScope, needs where.at
- `relationship` — optional StartingRelationship
- `route` — optional FolkRoute, required when moves is route
- `skills` — optional StartingSkills
- `where` — FolkPlacement, exactly one selector

**Detail**

A placed Folk waits for the player to approach its loaded home, then looks for a safe unseen square. It does not use a random Folk slot. It appears once per world and stays dead after death. The kit also accepts NoteReference entries.

### `FolkHandle`

**Fields**

- `define` — function
- `get` — function
- `leave` — function
- `setStage` — function

### `FolkLines`

**Detail**

Up to 16 local Name beat IDs with one to four Text lines each. Greet supplies the opening greeting when present. Menu choices can refer to any declared beat.

### `FolkMenuChoice`

**Fields**

- `available` — optional function(FolkStory, FolkContext):boolean, defaults to normal availability
- `dialogue` — optional Name of an owned conversation, used in place of run
- `label` — Label
- `name` — Name, unique within the Folk menu
- `run` — function(FolkStory, FolkContext):FolkChoiceResult or nil

**Detail**

A click revalidates the current actor interaction and passes fresh plain data to the guarded callbacks. A nil result declines the choice.

### `FolkMovement`

**Values**

- `post`
- `pace`
- `landmark`
- `roadside`
- `route`

### `FolkPlacement`

**Fields**

- `at` — ExactMapPoint, exclusive with the other selectors
- `landmark` — one of four selectors, true
- `radius` — optional whole metres from 1 to 30, default 20, requires at
- `roadside` — one of four selectors, true
- `roomContains` — one of four selectors, dense array of 1–16 case-insensitive literal room fragments
- `rooms` — one of four selectors, dense array of 1–16 case-insensitive exact room names

**Detail**

Each room name or fragment is at most 160 bytes. Post and Pace use a room selector. Roadside and Landmark each require the matching outside selector.

### `FolkRoute`

**Fields**

- `hours` — optional FolkRouteHours
- `points` — FolkRoutePoint[], 2 to 16, inside the home radius

### `FolkRouteHours`

**Fields**

- `from` — whole hour 0 to 23
- `to` — whole hour 0 to 23, distinct from from

**Detail**

The window can wrap midnight. Outside it the person holds the home.

### `FolkRoutePoint`

**Fields**

- `emote` — optional EmoteName
- `say` — optional Text, up to 189 UTF-8 bytes
- `wait` — optional real seconds from 0 to 600, default 0
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `FolkStanding`

**Values**

- `wary`
- `tolerated`
- `trusted`
- `hostile`

### `FolkState`

**Values**

- `waiting`
- `active`
- `recruited`
- `dead`
- `left`
- `retired`

### `FolkStatus`

**Fields**

- `companion` — optional string, recruited companion ID
- `folk` — string, qualified Folk ID
- `met` — boolean
- `person` — optional string, active person ID
- `stage` — string, initially unmet
- `state` — FolkState

### `FolkStory`

**Fields**

- `stage` — current stage, starts at unmet

**Detail**

A fresh plain-data copy within depth four and 64 entries. Only a returned choice stage commits a public story change.

### `FoundBuilding`

**Fields**

- `id` — string, building ID
- `kind` — PlaceKind
- `rooms` — list of game room names
- `text` — string
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

### `GroupDefinition`

**Fields**

- `alarm` — since API 1.2, optional boolean, true for a live burglar alarm
- `clear` — optional radius in metres from 1 to 30, requires where or manual spawning
- `firstDay` — optional whole day from 0 to 1000000, default 0
- `kind` — GroupKind
- `label` — optional Label
- `lastDay` — optional whole day from firstDay to 1000000
- `members` — GroupMember[], 1 to 4
- `name` — Name
- `protect` — optional ProtectionScope, requires where or manual spawning
- `spawn` — optional manual, exclusive with where
- `visitors` — optional HouseholdVisitors, only for a household, default warn
- `where` — optional GroupPlacement

### `GroupHandle`

**Fields**

- `checkSite` — function
- `define` — function
- `get` — function
- `invite` — function
- `place` — function
- `setStanding` — function

### `GroupHostileCause`

**Detail**

Later versions can add words. Treat one you don't know as other.

**Values**

- `weapon`
- `trespass`
- `theft`
- `violence`
- `murder`
- `story`
- `other`

### `GroupIdentity`

**Fields**

- `background` — optional Living Fellows background ID
- `forename` — optional Label, supply both names or neither
- `gender` — female or male
- `personality` — optional Personality
- `surname` — optional Label, supply both names or neither

### `GroupKind`

**Values**

- `household`
- `bandits`

### `GroupLimits`

**Fields**

- `defaultRadius` — squares by kind, household = 20 and bandits = 24
- `kinds` — GroupKind[] in order, household then bandits
- `maxGlobal` — 16 groups across all add-ons
- `maxKitItems` — 20 per member
- `maxPerAddon` — 4 groups per add-on
- `members` — inclusive integer bounds, min = 1 and max = 4
- `radius` — inclusive integer bounds, min = 1 and max = 30
- `visitors` — HouseholdVisitors[] in order, warn first

### `GroupMember`

**Fields**

- `appearance` — optional PersonAppearance
- `dialogue` — optional local Name of this household member's extra conversation. Excludes bandits. A missing binding reports dialogue_not_found when definitions are sealed
- `identity` — GroupIdentity
- `kit` — optional list of exact item types or NoteReference entries, up to 20
- `relationship` — optional StartingRelationship
- `skills` — optional StartingSkills
- `weapon` — optional PersonSpawnWeapon

### `GroupMemberState`

**Values**

- `waiting`
- `active`
- `recruited`
- `dead`
- `left`
- `prisoner`

### `GroupMemberStatus`

**Fields**

- `companion` — optional string, companion ID
- `person` — optional string, person ID
- `state` — GroupMemberState

### `GroupPlacement`

**Fields**

- `at` — ExactMapPoint
- `radius` — optional whole home and chase radius from 1 to 30 metres, default 20 for households or 24 for bandits

### `GroupSite`

**Fields**

- `availableSquares` — optional number of usable out-of-sight squares, only after a complete count
- `issues` — GroupSiteIssue[] empty when valid, otherwise one entry
- `requiredSquares` — number of distinct positions needed
- `status` — valid, invalid or unknown

**Detail**

Valid means enough positions are usable now. Invalid means a rule fails. Unknown means the area is unavailable, the search was incomplete or the player needs to look away.

### `GroupSiteIssue`

**Fields**

- `code` — GroupSiteReason
- `fieldPath` — optional string, place or where.at

### `GroupSiteReason`

**Values**

- `home_burned`
- `home_claimed`
- `home_has_no_ground_floor`
- `home_in_camp`
- `home_no_clear_square`
- `home_not_a_house`
- `home_protected`
- `home_safehouse`
- `home_searching`
- `home_unloaded`
- `home_waiting_unseen`

### `GroupState`

**Values**

- `waiting`
- `retired`
- `active`
- `destroyed`
- `dispersed`

### `GroupStatus`

**Fields**

- `availableSquares` — optional usable out-of-sight positions from a complete current check
- `discovered` — boolean
- `firstDay` — optional first eligible world day while waiting for that day
- `group` — string, qualified group ID
- `home` — optional ExactMapPoint
- `hostileCause` — since API 1.2, optional GroupHostileCause, only while hostile and once something turned them
- `kind` — GroupKind
- `members` — GroupMemberStatus[] in definition order
- `requiredSquares` — optional count of positions needed while waiting at a site
- `standing` — FolkStanding
- `state` — GroupState
- `waitingReason` — optional GroupWaitReason, only while waiting and known to the owner

### `GroupWaitReason`

**Values**

- `actor_provider_unavailable`
- `bandits_disabled`
- `clearing`
- `faction_save_limit_reached`
- `first_day_not_reached`
- `home_burned`
- `home_claimed`
- `home_has_no_ground_floor`
- `home_in_camp`
- `home_no_clear_square`
- `home_not_a_house`
- `home_protected`
- `home_safehouse`
- `home_searching`
- `home_unloaded`
- `home_waiting_unseen`
- `households_disabled`
- `native_actor_capacity_reached`

### `HouseholdVisitors`

**Values**

- `warn`
- `welcome`
- `ignore`
- `attack`

### `InteractionDefinition`

**Fields**

- `available` — function(id):boolean
- `label` — Label
- `name` — Name
- `run` — function(id)

**Detail**

Available must return true. A valid click executes once and its result is informational.

### `InteractionHandle`

**Fields**

- `define` — function

### `InventoryExchange`

**Fields**

- `receipt` — Name, stable for this transaction
- `storage` — omit for companions, required for a resident. Use resident, stash or both
- `toPerson` — optional exact item types, up to 20, default empty
- `toPlayer` — optional list of exact item types or NoteReference entries, up to 20, default empty

**Detail**

At least one item must move. Repeat a type to transfer multiple items. The both option takes from the resident first, then the stash, and puts payment in the stash. For stash or both, both people must be home and at least one must have direct access to the unlocked stash. A save can hold receipts for 16 add-ons. Each can keep 64 committed or pending and 16 rolled-back receipts.

### `InventoryHandle`

**Fields**

- `exchange` — function
- `list` — function
- `status` — function

### `ItemCount`

**Fields**

- `count` — positive whole number
- `type` — string, exact item type

### `JobDefinition`

**Fields**

- `affinity` — CampRole to number, 0–25 with at least one positive weight
- `finish` — optional function(JobRun, WorkOutcome), called on the deferred delivery slice
- `intervalMs` — integer, at least 30000
- `label` — Label
- `limit` — integer, 1–3 open jobs of this kind, 8 total per add-on
- `name` — Name
- `outdoor` — optional boolean, marks the entire job as outdoor work
- `plan` — function(CampSnapshot): JobPlan or nil
- `retryMs` — optional integer, at least 30000. Fixed delay in milliseconds between attempts. Omit to use the camp schedule. The third consecutive failure ends the job.

### `JobHandle`

**Fields**

- `define` — function

### `JobKind`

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

**Fields**

- `steps` — WorkStep[]
- `target` — plain data table with up to 64 values, including the root

**Detail**

The target can contain tables up to two levels below its root. String keys and values are limited to 189 UTF-16 code units. Rejected plans are discarded during admission. Reasons include job_plan_invalid, job_plan_target_invalid, work_steps_invalid, work_steps_limit_reached, pose_not_found, work_target_unavailable, job_limit_reached, and camp_unavailable. Steps may include emote. The first move step supplies the work position. Without a move step, the plan uses the camp centre as its target position.

**Reasons**

- `job_plan_invalid`
- `job_plan_target_invalid`
- `work_steps_invalid`
- `work_steps_limit_reached`
- `pose_not_found`
- `work_target_unavailable`
- `job_limit_reached`
- `camp_unavailable`
- `emote_invalid`

### `JobRun`

**Fields**

- `companion` — string
- `id` — string
- `kind` — string
- `target` — plain data table

### `Label`

**Detail**

Display Text with a limit of 48 UTF-8 bytes unless the field specifies a different cap.

### `MoveFinished`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — MoveOutcome other than pending
- `reason` — optional string

**Detail**

Reports a move's terminal state after it can be read.

### `MoveOutcome`

**Values**

- `pending`
- `arrived`
- `interrupted`
- `failed`

### `Name`

**Detail**

A local ID of 1–47 ASCII bytes. Start with a lowercase letter or digit, followed by lowercase letters, digits, underscores or hyphens.

### `NoteDefinition`

**Fields**

- `item` — optional exact type of a nonwritable literature item, default Base.Note
- `look` — optional handwritten or typed, default handwritten
- `name` — Name
- `text` — Text with optional line breaks, up to 3000 UTF-8 bytes
- `title` — Text, up to 80 UTF-8 bytes

### `NoteHandle`

**Fields**

- `create` — function
- `define` — function
- `readAt` — function

### `NoteReference`

**Fields**

- `note` — Name of a note defined by the calling add-on

### `NpcDefinition`

**Fields**

- `hostileKey` — optional nonblank printable string, hostile only when its value is true
- `modDataKey` — nonblank printable string whose presence marks the kind
- `name` — Name

### `NpcHandle`

**Fields**

- `define` — function
- `status` — function

### `NpcStatus`

**Fields**

- `hostile` — whole number of observed hostile bodies
- `neutral` — whole number of observed neutral bodies

### `OrderDefinition`

**Fields**

- `apply` — function(id, payload, context):OrderIntent or nil
- `available` — function(id, context):boolean
- `groupable` — optional boolean
- `label` — Label
- `menu` — person or ground
- `name` — Name
- `payload` — optional function(id, context):plain data

**Detail**

Context holds the menu location and at for a ground target. Define up to four orders per add-on. Sixteen bind globally.

### `OrderHandle`

**Fields**

- `define` — function

### `OrderIntent`

**Fields**

- `behavior` — qualified behavior ID owned by this add-on
- `data` — optional bounded plain data

### `PeopleHandle`

**Fields**

- `assist` — function
- `carry` — function
- `escort` — function
- `escortStatus` — function
- `find` — function
- `get` — function
- `leave` — function
- `moveStatus` — function
- `moveTo` — function
- `playScene` — function
- `rescueStatus` — function
- `say` — function
- `sceneStatus` — function
- `setCanRecruit` — function
- `setDown` — function
- `setLimp` — function
- `spawn` — function
- `spawnStatus` — function
- `standoff` — function
- `standoffStatus` — function
- `stopEscort` — function
- `stopMove` — function
- `stopScene` — function
- `stopStandoff` — function
- `walkWith` — function

### `PersonAppearance`

**Fields**

- `beard` — spawn only, optional native beard model name up to 96 UTF-8 bytes
- `bodyVisuals` — spawn only, optional dense list of up to eight exact item types with a body visual
- `clothes` — optional dense array of up to eight exact clothing item types or ClothingEntry records
- `hair` — spawn only, optional native hair model name up to 96 UTF-8 bytes
- `hairColor` — spawn only, optional array of three finite RGB values from 0 to 1
- `outfit` — exact native outfit ID, up to 160 bytes
- `skin` — spawn only, optional native skin index from 0 to 31

**Detail**

The outfit and clothes field limits above are for Folk. A spawn takes an outfit ID up to 96 UTF-8 bytes and up to 24 distinct wearable items.

### `PersonFate`

**Values**

- `left`
- `died`

### `PersonIdentity`

**Fields**

- `background` — optional Living Fellows background ID for spawn
- `forename` — Label
- `gender` — female or male
- `personality` — optional Personality, defaults to practical for Folk
- `surname` — Label

**Detail**

Folk require both names. A spawn can omit either name to use the native name generator. A Folk definition may also supply background. Its value must name a Living Fellows background.

### `PersonLegWound`

**Fields**

- `kind` — cut (can walk) or broken (needs a splint, and recruited = true, how = appear and a key)
- `leg` — BodySide

**Detail**

On the lower leg. Cut bleeds, needs a bandage and lets the person walk. Broken keeps the person on the ground until someone splints the leg or carries them. It needs recruited = true, how = appear and a key. Both heal by the game's rules.

### `PersonModData`

**Fields**

- `<key>` — text up to 256 bytes, a finite number, true or false, or a small table of them

**Detail**

Up to 16 keys. A key starts with a letter or underscore, takes up to 64 letters, digits, dots, dashes or underscores, and can't start with LF_ or SC_. Only these keys are saved, with any later changes to them, also by other mods. They are on the person before spawn.finished, and after a load from the moment the person is back in the world. That is later than game.ready: lf.people.get(id).x is set once they are there.

### `PersonRecruitContext`

**Fields**

- `person` — exact person ID
- `stage` — only for add-on Folk, current story stage

### `PersonSnapshot`

**Fields**

- `care` — optional table for the add-on that owns this named companion under care. Read part (LowerLeg_L or LowerLeg_R) and current booleans fractured, bandaged, bleeding and splinted. Optional lastAttempt, lastBandage and lastSplint report kind (bandage or splint), state (completed or cancelled), by (player, self or companion), helperId for another companion, fullType and worldAgeHours. Optional lastMeal gives fullType, hungerRelief, interrupted and worldAgeHours.
- `injury` — optional table for the add-on that owns this named companion while a lower leg fracture under care can be read. Read part (LowerLeg_L or LowerLeg_R), fractureTime (positive number), splinted (boolean), splintFactor (nonnegative number) and mobility (down or assisted).
- `recruited` — boolean

**Detail**

The CompanionSnapshot fields with recruited added. Neutral people have no order, activity or camp role. A recruited person can include the relationship block. A neutral person has no relationship block.

### `PersonSpawnPoint`

**Fields**

- `x` — finite map coordinate
- `y` — finite map coordinate
- `z` — finite whole map level

### `PersonSpawnRequest`

**Fields**

- `appearance` — optional PersonAppearance
- `at` — PersonSpawnPoint
- `canRecruit` — stranger only, optional function(PersonRecruitContext):boolean
- `clear` — optional radius in metres from 1 to 30, best-effort clear before arrival
- `greeting` — stranger only, optional own dialogue topic
- `health` — optional starting health from 25 to 100
- `how` — appear or walk_in
- `identity` — PersonIdentity
- `key` — optional local Name scoped to the calling add-on
- `kit` — optional dense list of up to 20 exact item types or NoteReference entries
- `legWound` — since API 1.1, optional PersonLegWound
- `limp` — since API 1.1, optional BodySide, a limp that stays until lf.people.setLimp changes it
- `modData` — since API 1.1, optional PersonModData, starting values on the person's mod data
- `needs` — optional hunger, thirst, fatigue and stress values from 0 to 1
- `recruited` — boolean
- `refusal` — stranger only, optional own dialogue topic
- `relationship` — optional StartingRelationship
- `skills` — optional exact native perk IDs mapped to whole starting levels from 0 to 5, up to 64
- `stayGameHours` — stranger only, optional stay from 1 to 72 game hours, defaults to 24
- `weapon` — optional PersonSpawnWeapon

**Detail**

Appear uses a loaded safe square within 30 m. Walk_in finds an unseen safe approach to the requested location. A guarded stranger is recruitable through ordinary Talk when its callback returns true.

### `PersonSpawnWeapon`

**Fields**

- `ammo` — optional whole loose reserve rounds from 0 to 60 for a ranged weapon
- `loaded` — optional boolean for a ranged weapon
- `type` — exact weapon item type

**Detail**

A loaded ranged weapon receives a full native magazine or tube and a chambered round if supported.

### `Personality`

**Values**

- `brave`
- `caring`
- `cautious`
- `practical`

### `PlaceDescription`

**Fields**

- `direction` — optional compass direction in words
- `kind` — PlaceKind
- `meters` — optional number
- `street` — optional string
- `text` — optional string, display phrase

### `PlaceEntered`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — stable person ID, omitted for the player
- `who` — player, companion or person
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Detail**

The observed position just inside the watched area.

### `PlaceHandle`

**Fields**

- `clear` — function
- `clearStatus` — function
- `describe` — function
- `door` — function
- `find` — function
- `inspect` — function
- `prepare` — function
- `prepareStatus` — function
- `protect` — function
- `protectStatus` — function
- `release` — function
- `stopZone` — function
- `stove` — function
- `trackZone` — function
- `unwatch` — function
- `watch` — function
- `zoneStatus` — function

### `PlaceKind`

**Values**

- `house`
- `store`
- `gas_station`
- `police`
- `fire_station`
- `building`
- `outdoors`

### `PlaceLeft`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — stable person ID, omitted for the player
- `who` — player, companion or person
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Detail**

The observed position just outside the watched area.

### `PlacePreparation`

**Fields**

- `name` — Name
- `place` — optional building ID, required when using a room
- `things` — list of 1 to 16 PreparedThing entries

### `PlaceSearch`

**Fields**

- `allowVisited` — optional boolean, default false
- `kind` — optional PlaceKind, excluding outdoors
- `maxDistance` — optional metres, default and maximum 500
- `minDistance` — optional metres, default 0
- `near` — optional table with x and y, defaults to the player
- `rooms` — optional list of game room names

### `PlayerHandle`

**Fields**

- `hurt` — function
- `think` — function

### `PlayerWound`

**Fields**

- `part` — BodyPartName
- `wound` — PlayerWoundKind

**Detail**

Lacerations are refused on the neck. Pain raises stiffness to at least 40.

### `PlayerWoundKind`

**Values**

- `scratch`
- `laceration`
- `pain`

### `PreparationStatus`

**Values**

- `pending`
- `placed`
- `found`
- `failed`

### `PreparedBody`

**Fields**

- `gender` — male or female
- `items` — optional list of up to eight exact item types
- `outfit` — optional outfit name

**Detail**

The game chooses which way the body lies.

### `PreparedThing`

**Fields**

- `at` — ExactMapPoint
- `blood` — whole count from 1 to 30
- `body` — PreparedBody
- `inside` — optional boolean for note or item
- `item` — exact item type
- `note` — Name of a defined note
- `room` — game room name

**Detail**

Give one of note, item, body or blood, and one of room or at.

### `ProtectionBounds`

**Fields**

- `x1` — whole first x coordinate
- `x2` — whole last x coordinate
- `y1` — whole first y coordinate
- `y2` — whole last y coordinate
- `z` — map level

### `ProtectionOptions`

**Fields**

- `scope` — optional ProtectionScope, default building

**Detail**

Room scope includes up to eight interior room doors.

### `ProtectionScope`

**Values**

- `building`
- `room`

### `ProtectionState`

**Values**

- `protected`
- `ended`

### `ProtectionStatus`

**Fields**

- `bounds` — ProtectionBounds
- `doors` — number
- `handle` — string, owner-scoped handle
- `reason` — optional string
- `scope` — ProtectionScope
- `state` — ProtectionState
- `windows` — number

### `QuestEntry`

**Fields**

- `at` — optional ExactMapPoint
- `canDrop` — optional boolean, default false
- `giver` — optional Text, up to 96 UTF-8 bytes
- `place` — optional Text, up to 96 UTF-8 bytes
- `quiet` — optional boolean, default false
- `steps` — optional QuestStep[], up to 8
- `text` — optional Text, up to 400 UTF-8 bytes
- `title` — Text, up to 64 UTF-8 bytes

### `QuestHandle`

**Fields**

- `finish` — function
- `get` — function
- `list` — function
- `remove` — function
- `set` — function

### `QuestOutcome`

**Values**

- `done`
- `failed`

### `QuestSnapshot`

**Fields**

- `at` — optional ExactMapPoint
- `canDrop` — optional boolean, default false
- `giver` — optional Text, up to 96 UTF-8 bytes
- `name` — Name
- `place` — optional Text, up to 96 UTF-8 bytes
- `quiet` — optional boolean, default false
- `state` — QuestState
- `steps` — optional QuestStep[], up to 8
- `text` — optional Text, up to 400 UTF-8 bytes
- `title` — Text, up to 64 UTF-8 bytes

### `QuestState`

**Values**

- `open`
- `done`
- `failed`
- `dropped`

### `QuestStep`

**Fields**

- `done` — optional boolean, default false
- `text` — Text, up to 120 UTF-8 bytes

### `ReceiptState`

**Values**

- `unknown`
- `committed`
- `pending`
- `rolled_back`

### `RelationshipSnapshot`

**Fields**

- `bond` — number, 0 to 100
- `score` — number
- `tier` — RelationshipTier
- `trust` — number, 0 to 100

### `RelationshipTier`

**Values**

- `cautious`
- `ally`
- `trusted`
- `close`
- `family`

### `RescueStatus`

**Fields**

- `canAssist` — boolean, preliminary check for assist
- `canCarry` — boolean, preliminary check for carry
- `canSetDown` — boolean, preliminary check for setDown, with final landing safety checked on acceptance
- `state` — available for a recruit who can enter care, down or assisted when the player is not helping, carry or help_walk while the player is helping

**Detail**

Assisted means a splint can support the leg. The active walking mode is help_walk. Active modes include transitions. This read does not reserve a card or confirm an earlier action.

### `SaveHandle`

**Fields**

- `data` — function
- `section` — function

### `SaveSection`

**Fields**

- `capture` — function returning plain data
- `depth` — integer from 0 to 8
- `entries` — integer from 1 to 8192
- `restore` — function receiving a fresh data copy or nil for a new section

**Detail**

The root counts toward the entry cap and starts at depth zero. Strings and string keys are capped at 4096 UTF-16 code units. All sections share a 32768-entry cap. Restore may refuse by returning false.

### `ScenarioArrival`

**Fields**

- `id` — optional string, present on spawn
- `key` — Name
- `outcome` — spawned or failed
- `reason` — optional string, present on failure

### `ScenarioContext`

**Fields**

- `name` — Name

### `ScenarioDefinition`

**Fields**

- `content` — optional StoryContent, applied only when this story is chosen
- `description` — Text, up to 400 UTF-8 bytes
- `label` — Label
- `name` — Name
- `outfit` — optional ScenarioOutfit. Requires site. Solo setup lets the player keep their clothes or opt in.
- `people` — optional ScenarioPerson[], 0 to 4, default empty
- `run` — optional function(ScenarioContext), called once after the choice is saved
- `site` — optional ScenarioSite for a fresh Solo start. Only appear is allowed. The choice stays waiting through game.ready and the loaded house check.

### `ScenarioHandle`

**Fields**

- `current` — function
- `define` — function

### `ScenarioOutfit`

**Fields**

- `clothes` — dense list of 1 to 8 distinct exact Base clothing types for the player
- `partner` — Text describing the companion look, up to 120 UTF-8 bytes
- `player` — Text describing the optional player look, up to 120 UTF-8 bytes

**Detail**

Only a player who opts in during Solo setup can change clothes. The change is tried once after the house is accepted. Displaced clothing stays in inventory. Set the companion's clothes separately in ScenarioPerson.appearance.

### `ScenarioPerson`

**Fields**

- `appearance` — optional PersonAppearance
- `bed` — optional map point { x, y, z } at the foot of the east lane of a south-facing double bed. Requires fracture. The person stays seated if the bed or its approach is unsuitable.
- `fracture` — optional left or right lower leg fracture. Requires appear. The initial fracture time is 30.
- `health` — optional starting health from 25 to 100
- `how` — optional appear or walk_in, default appear
- `identity` — GroupIdentity
- `key` — Name, unique within the story
- `kit` — optional list of exact item types or NoteReference entries, up to 20
- `needs` — optional hunger, thirst, fatigue and stress values from 0 to 1
- `relationship` — optional StartingRelationship or family to start with 80 trust and 80 bond
- `skills` — optional StartingSkills
- `weapon` — optional PersonSpawnWeapon

### `ScenarioSite`

**Fields**

- `approach` — ExactMapPoint outdoors on level 0, 8 to 24 squares from the house. Used only if the house needs to load.
- `at` — ExactMapPoint inside that room, on the ground floor or higher
- `building` — exact lf.places building ID for a house up to 40 squares wide and deep
- `label` — Label shown with the story before play
- `room` — room type at the anchor, up to 64 UTF-8 bytes, case insensitive

### `ScenarioState`

**Values**

- `chosen`
- `waiting`
- `none`
- `not_offered`

### `Scene`

**Fields**

- `beats` — ordered SceneBeat[] with 1 to 32 beats
- `from` — optional whole number, the first beat to play. 1 when left out. One past the last beat finishes the scene without a line
- `people` — table mapping 1 to 4 local Names to distinct person IDs

**Detail**

The scene is copied and validated before it starts. Beats keep their number in the list, also when the scene starts later in it.

### `SceneBeat`

**Fields**

- `emote` — optional EmoteName
- `say` — optional Text up to 189 bytes
- `think` — optional Text up to 189 bytes
- `wait` — optional number from 0.5 to 60 seconds
- `who` — optional Name from people

**Detail**

Use who with say or emote. A thought can have a wait, and a wait can stand alone. A busy actor may skip an emote.

### `SceneFinished`

**Fields**

- `beat` — whole number from 0 to 32, last beat played
- `handle` — string, owner-scoped handle
- `outcome` — SceneOutcome other than pending
- `reason` — optional interruption reason

**Detail**

An interruption reports danger_nearby, person_unavailable, person_busy, order_changed, person_too_far, player_too_far, player_unavailable or scene_stopped.

### `SceneOutcome`

**Values**

- `pending`
- `finished`
- `interrupted`

### `SpawnStatus`

**Values**

- `pending`
- `spawned`
- `failed`

### `StandingOptions`

**Fields**

- `forgiveMurder` — optional true, needed once the player has killed one of them

### `StandoffDemand`

**Fields**

- `after` — optional leave or stay, default leave
- `seconds` — optional real seconds from 10 to 60, default 20
- `take` — toll or ItemCount[], at most seven items in all

### `StandoffFinished`

**Fields**

- `handle` — string, owner-scoped handle
- `items` — ItemCount[] of paid goods
- `outcome` — StandoffOutcome other than pending
- `people` — string[] of robber IDs
- `reason` — optional string

**Detail**

Reports the scene's outcome when decided.

### `StandoffOutcome`

**Values**

- `pending`
- `paid`
- `refused`
- `fought`
- `fled`
- `interrupted`

### `StartingRelationship`

**Fields**

- `bond` — optional whole number from 0 to 50
- `trust` — optional whole number from 0 to 50

**Detail**

Supply at least one. These are starting values.

### `StartingSkills`

**Detail**

Map up to 64 exact native perk IDs to whole levels from 0 to 5.

### `StopTalk`

**Values**

- `said`
- `opened`
- `skipped`

### `StoryContent`

**Fields**

- `bandits` — optional boolean, false suspends new LF bandit camps
- `diaries` — optional boolean, false suspends new diary writing
- `emma` — optional boolean, false suspends all terminal services
- `famousNames` — optional boolean, false suspends new famous names and recognition
- `firstMeeting` — optional boolean, false suspends the first visitor
- `households` — optional boolean, false suspends new LF households
- `intrusiveThoughts` — optional boolean, false suspends intrusive thoughts
- `lockedComputers` — optional boolean, false suspends ordinary locks on newly opened computers
- `nicknames` — optional boolean, false suspends nickname features
- `rareComputers` — optional boolean, false suspends discovery of new unusual computers
- `strangeFolk` — optional boolean, false suspends new LF Strange Folk
- `survivors` — optional boolean, false suspends random LF survivor encounters

### `StoveFood`

**Fields**

- `burnt` — optional boolean
- `cooked` — optional boolean
- `cookingTime` — optional number, current cooking progress reported by the game
- `fullType` — full item type
- `itemId` — game item number
- `rotten` — optional boolean

### `StoveSnapshot`

**Fields**

- `active` — optional boolean, switched on
- `broken` — optional boolean
- `foods` — optional list of StoveFood, direct contents only. Absent with more than 16 total items or uncertain identity
- `instance` — optional number, compare only during this session while the object is observed
- `loaded` — boolean, the selected square is loaded
- `microwave` — optional boolean
- `powered` — optional boolean, electricity is available
- `present` — optional boolean, a single stove or microwave was found
- `temperature` — optional number, game appliance temperature

### `SupplyDefinition`

**Fields**

- `items` — dense array of 1–64 exact script item types or tag references, 160 UTF-16 code units per entry
- `label` — Label
- `maxQuantity` — optional integer from 1 to 16, defaults to 8
- `name` — Name
- `roomContains` — optional list of up to 16 literal case-insensitive room fragments, 160 UTF-16 code units per entry
- `storage` — optional stock storage category ID, defaults to general

**Detail**

Exact script item types are case-sensitive. Use tag:Name for a base tag, or tag:namespace:name for a qualified tag. Tag matching is case-insensitive. The author kit checks item types against the installed game.

### `SupplyHandle`

**Fields**

- `define` — function

### `TargetHandle`

**Fields**

- `define` — function

### `TargetRuleDefinition`

**Fields**

- `modDataKey` — nonblank plain string
- `name` — Name
- `rule` — ignore or priority

**Detail**

A zombie matches when the exact mod-data key has boolean value true.

### `TaskDefinition`

**Fields**

- `intervalMs` — finite number of milliseconds, at least 250; rounded down
- `lane` — normal or background
- `name` — Name
- `run` — function(remainingMs:number) -> pending or nil

### `Tasks`

**Fields**

- `every` — function

### `Text`

**Detail**

Nonblank, printable single-line text in any language or a TranslationKey. Limits count UTF-8 bytes. Lines and clean twins allow 189 bytes.

### `TileSnapshot`

**Fields**

- `burntOut` — optional boolean, the game marks the square as burnt out
- `hasBuilding` — optional boolean
- `hasFloor` — optional boolean, supports standing
- `loaded` — boolean, true if the square was available to read
- `occupied` — optional boolean, whether the square has any moving objects
- `onFire` — optional boolean, the square currently has fire or is burning
- `outside` — optional boolean
- `room` — optional game room name
- `walkable` — optional boolean, solid floor and locally free without moving objects. Does not check a route.
- `x` — whole map coordinate
- `y` — whole map coordinate
- `z` — selected floor

### `TimedActionDefinition`

**Fields**

- `name` — Name
- `start` — function(actor, kit:TimedActionKit, data)

**Detail**

The start callback can queue one exact supervised action on that actor. Define up to four timed actions per add-on. Sixteen bind globally.

### `TimedActionHandle`

**Fields**

- `define` — function

### `TimedActionKit`

**Fields**

- `invoke` — function(object, method, ...):called, result
- `limitWorkWaterFill` — function(action, maximum):accepted, reason
- `prepareWorkInventory` — function(items, primary?, secondary?):accepted, reason
- `queueTrackedWork` — function(action):accepted, reason
- `restoreWorkInventory` — function():accepted, reason

**Detail**

Use dot calls during start. The kit belongs to the exact actor and expires when start returns. Queue one stock timed action. Living Fellows observes completion or cancellation before restoring staged inventory.

### `TimerHandle`

**Fields**

- `get` — function
- `start` — function
- `stop` — function

### `TranslationKey`

**Fields**

- `translate` — a stock game translation key, up to 160 UTF-8 bytes

**Detail**

Provide English text in the game translation files. Living Fellows resolves the current language when it shows a label, name or line. Missing or malformed localized values use English. Voice lines retain their numbered placeholders and use the same values in every language.

### `VoiceArguments`

**Detail**

A dense array of strings, finite numbers or booleans supplied to the numbered placeholders.

**Maxvalues**

`16`

**Stringbytes**

`189`

### `VoiceHandle`

**Fields**

- `define` — function
- `extend` — function
- `say` — function

### `VoiceSpecification`

**Detail**

Voice keys map to nonempty arrays of Text or {Text, clean = Text} pairs. The personalityMoods.brave.steady key selects a personality and mood together. An extension uses the keys and placeholders declared by its public topic.

**Linebytes**

`189`

**Maxplaceholders**

`16`

**Maxqueuedentries**

`8192`

**Definitionname**

`Name`

### `WatchBox`

**Fields**

- `who` — optional player (default), companions or people
- `x1` — whole first x coordinate
- `x2` — whole last x coordinate, at most 200 more than x1
- `y1` — whole first y coordinate
- `y2` — whole last y coordinate, at most 200 more than y1
- `z` — optional map level, omit for all floors

### `WatchCircle`

**Fields**

- `radius` — metres from 1 to 100, measured from the square centre
- `who` — optional player (default), companions or people
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — optional map level, omit for all floors

### `WorkOutcome`

**Values**

- `completed`
- `cancelled`
- `failed`

### `WorkPose`

**Values**

- `work_hands`
- `search`
- `kneel`
- `read`
- `look_around`

### `WorkStep`

**Values**

- `move_to`
- `pose`
- `wait`
- `say`
- `emote`

**Detail**

At most 16 steps. Use { "move_to", x = x, y = y, z = z }, { "pose", WorkPose, milliseconds }, { "wait", milliseconds }, or { "say", topic }. Move targets must be within camp work reach and have a 60000 ms timeout. Pose and wait durations are from 1 to 30000 ms. A refused voice line does not fail the run. Add { "emote", EmoteName } to play a stock emote once during the job.

### `ZoneSnapshot`

**Fields**

- `inside` — boolean when known, true inside the zone
- `insideHours` — current stay in game hours, zero while outside
- `known` — boolean, false when the player or game time is uncertain. All other fields are then absent
- `lastInsideHours` — optional game hours of the last completed stay
- `lastOutsideHours` — optional game hours of the last completed trip
- `outsideHours` — current trip in game hours, zero while inside
- `totalInsideHours` — confirmed game hours inside, including this stay
- `totalOutsideHours` — confirmed game hours outside, including this trip

## Topics

### `ambient.dusk`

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

The group notices evening approaching away from camp.

### `ambient.dusk.camp`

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

The group notices evening approaching at camp.

### `ambient.fog`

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

A companion comments on fog.

### `ambient.morning`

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

The group notices morning arriving.

### `ambient.rain`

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

A companion comments on rain.

### `banter.crowd.yield`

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

A companion asks someone in their path to make room.

### `banter.follow`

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

Companions make incidental conversation while following.

### `banter.routine`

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

Companions make incidental conversation during quiet moments.

### `burial.dig.done`

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `common`
- `low`
- `practical`

**Trigger**

A companion finishes digging a grave.

### `burial.dig.start`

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

A companion starts digging a grave.

### `burial.fallen`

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

A companion acknowledges a named person who died.

### `combat.kill`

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

A companion comments after a credited zombie kill.

### `gestures.sneeze`

**Owner**

`Gestures`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

A companion sneezes outside stealth-specific contexts.

### `gestures.stretch`

**Owner**

`Gestures`

**Voices**

- `common`

**Trigger**

A resting companion stretches in an eligible quiet moment.

### `guidance.first_meeting`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

The early survivor calls out to the player.

### `guidance.recruit_hint`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A newly recruited companion explains how they will follow.

### `power_night.comment`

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

A companion reacts to a programme during a camp Power Night.

### `radio_work.found_female`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search finds a woman.

### `radio_work.found_male`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search finds a man.

### `radio_work.quiet`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search ends after hearing no survivor.

### `radio_work.start`

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A companion starts a camp radio search.

### `respects.act`

**Owner**

`DowntimeRespect`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

A companion stops to pay respects at a body.

### `respects.memento`

**Owner**

`DowntimeRespect`

**Voices**

- `caring`
- `common`

**Placeholders**

- `%1` — the memento's label

**Trigger**

A companion comments on a memento left with the body.

### `study.open`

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

A companion starts studying a corpse.

### `tales.open`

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

A companion opens a story about a fight or narrow escape.

### `voice.expedition.drive_home`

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

The squad starts its return leg by car.

### `voice.expedition.drive_out`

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

The squad starts the outbound leg by car.

### `voice.expedition.park_site`

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

The squad parks at the expedition site.

### `voice.expedition.turn_home.danger`

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `common`

**Trigger**

The squad turns back due to danger.

### `voice.expedition.turn_home.done`

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `cautious`
- `common`

**Trigger**

The squad turns back after completing its task.

### `voice.expedition.turn_home.full`

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

The squad turns back after filling its available storage.

### `voice.expedition.turn_home.radio`

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

The squad turns back after a radio order.

### `voice.job.done.dressings`

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

A companion finishes a dressing job.

### `voice.job.done.store`

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

A companion finishes storing camp supplies.

### `voice.job.start.dressings`

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

A companion starts a dressing job.

### `voice.job.start.store`

**Owner**

`WorkVoiceLines`

**Voices**

- `caring`
- `common`
- `low`
- `practical`

**Trigger**

A companion starts storing camp supplies.

### `voice.wood.chop`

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

The woodcutter starts chopping a tree.

### `voice.wood.load`

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `common`
- `practical`

**Trigger**

A companion loads wood for the expedition.

### `voice.wood.timber`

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

A tree falls during woodcutting.

## Events

### `activity.finished`

**Payload**

- `companion`
- `kind`
- `outcome`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID
- `outcome` — WorkOutcome

### `activity.started`

**Payload**

- `companion`
- `kind`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID

### `clear.finished`

**Payload**

- `handle`
- `outcome`
- `reason`
- `removed`
- `left`

**Fields**

- `handle` — string, owner-scoped handle
- `left` — whole number left
- `outcome` — ClearOutcome other than pending
- `reason` — optional string
- `removed` — whole number removed

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports a clear's ending and counts.

### `companion.died`

**Additions**

- `cause` — optional zombified cause

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `companion.left`

**Additions**

- `source` — origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID
- `reason` — departure reason

**Detail**

A companion's death is followed by this event with reason retired once removal commits.

### `companion.recruited`

**Additions**

- `key` — optional local Name
- `source` — origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `dialogue.closed`

**Payload**

- `id`
- `name`
- `reason`

**Fields**

- `id` — string, stable person ID
- `name` — Name
- `reason` — DialogueCloseReason

**Audience**

`owner`

**Detail**

Reports why a conversation closed.

### `escort.finished`

**Payload**

- `id`
- `handle`
- `outcome`
- `reason`
- `talk`
- `talkReason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — EscortOutcome other than pending
- `reason` — optional string
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Optional**

- `reason`
- `talk`
- `talkReason`

**Audience**

`owner`

**Detail**

Reports the end after the person is released. A missing owner ends the escort quietly.

### `folk.met`

**Payload**

- `folk`

**Additions**

- `person` — optional exact add-on Folk member ID

**Fields**

- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

Queued once when a Strange Folk group is first discovered through contact.

### `folk.recruited`

**Payload**

- `folk`
- `companion`

**Fields**

- `companion` — committed companion ID
- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

Queued after companion.recruited when a Strange Folk companion joins permanently.

### `game.ready`

**Fields**

- `firstLoad` — boolean, first recorded load of this add-on in the world
- `worldAgeHours` — optional number, engine world age in game hours

**Detail**

World state and saved add-on data are available. The save keeps a bounded list of up to 256 seen add-ons.

### `group.appeared`

**Payload**

- `name`
- `kind`
- `standing`

**Fields**

- `kind` — GroupKind
- `name` — Name
- `standing` — FolkStanding

**Audience**

`owner`

**Detail**

Reports once when your group comes into the world. The player may not have seen anybody yet.

### `group.changed`

**Payload**

- `name`
- `kind`
- `standing`
- `previous`
- `cause`

**Optional**

- `cause`

**Fields**

- `cause` — optional GroupHostileCause, when they turned hostile
- `kind` — GroupKind
- `name` — Name
- `previous` — FolkStanding before the change
- `standing` — FolkStanding

**Audience**

`owner`

**Detail**

Reports a new standing. Several quick changes can arrive as one. If the add-on was away it is told the result when it returns.

### `group.gone`

**Payload**

- `name`
- `kind`
- `outcome`

**Fields**

- `kind` — GroupKind
- `name` — Name
- `outcome` — destroyed when everyone died, otherwise dispersed

**Audience**

`owner`

**Detail**

Reports once when nobody is left in the group. Read groups.get for what became of each member.

### `group.met`

**Payload**

- `name`
- `kind`
- `standing`

**Fields**

- `kind` — GroupKind
- `name` — Name
- `standing` — FolkStanding

**Audience**

`owner`

**Detail**

Reports once when the player has come close enough for the household to notice, or a bandit camp has seen the player.

### `health.changed`

**Payload**

- `id`
- `health`
- `previous`

**Fields**

- `health` — HealthBand
- `id` — string, stable person ID
- `previous` — HealthBand before the change

**Detail**

Reports that a companion, or a person an add-on brought in, got worse or better. Somebody who dies is reported by companion.died or person.died. Nothing is sent for the state a load starts with.

### `inventory.transferred`

**Payload**

- `id`
- `receipt`
- `toPerson`
- `toPlayer`

**Fields**

- `id` — string, stable person ID
- `receipt` — Name
- `toPerson` — string[] of exact types
- `toPlayer` — list of exact types or NoteReference entries

**Audience**

`owner`

**Detail**

Reports a committed exchange once. Checking or repeating a receipt does not publish it again.

### `job.finished`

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

**Payload**

- `companion`
- `kind`
- `job`

**Fields**

- `companion` — companion ID
- `job` — stable camp job ID
- `kind` — JobKind or exact namespaced add-on job ID

### `move.finished`

**Payload**

- `id`
- `handle`
- `outcome`
- `reason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — MoveOutcome other than pending
- `reason` — optional string

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports a move's terminal state after it can be read.

### `move.reached`

**Payload**

- `id`
- `handle`
- `point`
- `round`
- `talk`
- `talkReason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `point` — whole point index, 1 to 16
- `round` — whole loop round, starting at 1
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Optional**

- `talk`
- `talkReason`

**Audience**

`owner`

**Detail**

Reports arrival at a route stop after attempting its talk.

### `note.read`

**Payload**

- `name`
- `gameHour`

**Fields**

- `gameHour` — number, world age in hours
- `name` — Name

**Audience**

`owner`

**Detail**

Reports the first reading of a note in this world. Use notes.readAt to recover after a missed event.

### `order.changed`

**Fields**

- `companion` — companion ID
- `order` — new order
- `previous` — previous order or nil
- `serial` — order change sequence number

**Projection**

`Includes exact add-on order IDs.`

### `person.died`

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
- `reason` — stay_ended, addon_missing, addon_leave, captured or departed
- `source` — creating add-on ID

### `place.entered`

**Payload**

- `handle`
- `x`
- `y`
- `z`
- `who`
- `id`

**Optional**

- `id`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — stable person ID, omitted for the player
- `who` — player, companion or person
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Audience**

`owner`

**Detail**

The observed position just inside the watched area.

### `place.found`

**Payload**

- `name`
- `x`
- `y`
- `z`
- `gameHour`

**Fields**

- `gameHour` — number, world age in hours
- `name` — Name
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Audience**

`owner`

**Detail**

Reports the first sighting within six metres of a prepared note, item or body square, including the saved square of a body omitted in a world without zombies. Blood squares count when there are no note, item or body squares to find. It is checked about once a second. Read places.prepareStatus after a missed event or reload.

### `place.left`

**Payload**

- `handle`
- `x`
- `y`
- `z`
- `who`
- `id`

**Optional**

- `id`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — stable person ID, omitted for the player
- `who` — player, companion or person
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Audience**

`owner`

**Detail**

The observed position just outside the watched area.

### `quest.dropped`

**Payload**

- `name`

**Fields**

- `name` — Name

**Audience**

`owner`

**Detail**

Reports that the player confirmed letting go of an entry. Read it back with state dropped.

### `relationship.changed`

**Payload**

- `id`
- `trust`
- `bond`
- `tier`

**Fields**

- `bond` — number
- `id` — string, stable person ID
- `tier` — string
- `trust` — number

**Detail**

Reports committed changes to a recruited companion's relationship.

### `rescue.changed`

**Payload**

- `id`
- `action`
- `state`

**Fields**

- `action` — carry, assist, walkWith or setDown
- `id` — string, recruited companion ID
- `state` — declined, expired, changed, started, ready, arrived, released or interrupted

**Audience**

`owner`

**Detail**

Queued only for the add-on that suggested this action. Before movement the player can decline, the card can expire or a change can prevent a start. After started, a lift reports ready, a walk reports arrived and a set-down reports released. The original carry or assist also reports released when it ends. Interruption can end a started action. Read rescueStatus for current help after a missed event.

### `scenario.started`

**Payload**

- `name`
- `people`

**Fields**

- `name` — Name
- `people` — ScenarioArrival[] in definition order

**Audience**

`owner`

**Detail**

Reports once after the chosen story's arrivals settle. If the owner is absent when they settle it is told when it returns.

### `scene.finished`

**Payload**

- `handle`
- `outcome`
- `reason`
- `beat`

**Fields**

- `beat` — whole number from 0 to 32, last beat played
- `handle` — string, owner-scoped handle
- `outcome` — SceneOutcome other than pending
- `reason` — optional interruption reason

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Queued after the ending is readable and before the callback. A disabled add-on's scene ends quietly.

### `spawn.finished`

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

Queued once after an accepted request reaches its terminal result.

### `standoff.finished`

**Payload**

- `handle`
- `outcome`
- `reason`
- `people`
- `items`

**Fields**

- `handle` — string, owner-scoped handle
- `items` — ItemCount[] of paid goods
- `outcome` — StandoffOutcome other than pending
- `people` — string[] of robber IDs
- `reason` — optional string

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports the scene's outcome when decided.

### `timer.finished`

**Payload**

- `name`
- `hoursLate`

**Fields**

- `hoursLate` — number of game hours since the deadline, zero when on time
- `name` — Name

**Audience**

`owner`

**Detail**

Register the listener at file load. A due timer waits for the owner and listener, then fires once after game.ready. Its name is free when the callback starts, even if the callback later fails.

### `trip.departed`

**Payload**

- `trip`
- `kind`
- `members`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category
- `kind` — expedition kind
- `members` — array of companion IDs
- `trip` — trip ID

**Detail**

An add-on Search reports kind search and includes its category. Stock trips omit category.

### `trip.returned`

**Payload**

- `trip`
- `kind`
- `members`
- `outcome`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category
- `kind` — expedition kind
- `members` — array of companion IDs
- `outcome` — return outcome
- `trip` — trip ID

**Detail**

An add-on Search keeps the departed kind and category when it returns, including after removal of the add-on. Stock trips omit category.

## Snapshot

### `ActivityId`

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

**Fields**

- `active` — boolean
- `areas` — CampArea[]
- `center` — CampPoint
- `id` — stable camp ID
- `outdoorWorkAllowed` — boolean, from the active camp policy at the current game hour
- `residents` — CampResident[] sorted by companion ID

### `CompanionSnapshot`

**Detail**

inVehicle is omitted while the companion is unavailable or their actor details are private.

**Fields**

- `activity` — ActivityId
- `alive` — boolean or nil when unavailable
- `health` — HealthBand or nil when unavailable
- `id` — stable companion ID
- `inVehicle` — boolean
- `key` — optional local Name
- `mood` — observed mood
- `name` — string
- `needs` — observed need bands
- `nickname` — string or nil
- `onTrip` — boolean
- `order` — OrderId
- `personality` — Personality
- `relationship` — optional RelationshipSnapshot for a recruited companion
- `role` — optional camp role
- `skills` — positive observed perk levels
- `source` — origin add-on ID or builtin
- `x` — number or nil
- `y` — number or nil
- `z` — number or nil

### `HealthBand`

**Values**

- `fine (90% or more)`
- `hurt (60% to under 90%)`
- `badly_hurt (30% to under 60%)`
- `critical (under 30%)`

### `OrderId`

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
