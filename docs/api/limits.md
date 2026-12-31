<!-- SPDX-License-Identifier: MIT -->

# API limits

Display text counts UTF-8 bytes. A translated value must fit the same limit as plain text. Where a row says *units*, use Lua's `#` on the string in the game. It counts UTF-16 code units. For example, `é` takes two UTF-8 bytes and one unit.

A refused call gives its reason and, when available, the field path. See the [API reference](reference.md) for individual fields and [Timing and recovery](timing.md) for saved action records.

## Names and text

| What | Limit | What happens at the limit |
| --- | --- | --- |
| Add-on ID | 3 to 48 bytes | Registration refuses an ID outside the range. |
| Local names and receipt keys | 47 bytes | The call refuses the value. |
| Translation key | 160 bytes | The call refuses the key. |
| Add-on display name | 96 bytes | Registration refuses the name. |
| Add-on version | Up to 32 units | A blank or oversized version is refused with `addon_version_invalid`. |
| Private reason for sending a companion away | 120 bytes | `companions.sendAway` refuses a longer reason with `send_away_invalid`. |
| Job, activity and Talk topic labels, given names and surnames | 48 bytes | The definition or call using the text is refused. |
| Dialogue text, choice labels and speech | 189 bytes per line or choice | The definition or speech request is refused. |
| Voice line and clean twin | 189 bytes each | Registration refuses the line or clean twin. |
| Voice arguments and length of each string | 16 arguments, 189 units per string | `voice.say` refuses the arguments with `voice_arguments_invalid`. |
| Player thoughts | 189 bytes | The thought is refused. |
| Story start label and description | 48 bytes for the label, 400 for the description | The definition is refused. |
| Story outfit previews and clothing types | 120 bytes per preview, 1 to 8 distinct player clothing types, 160 units per type | The definition is refused if either preview or the list is invalid. Use `Base` clothing for a story with a required house. |
| Notebook title, body, giver and place | 64, 400, 96 and 96 bytes respectively | The entry is refused. |
| Paper note title and body | 80 and 3,000 bytes respectively | The definition is refused. |
| Voice definition data | Depth 5, 8,192 entries across pending voice definitions for an add-on | An oversized request is refused with `voice_limit_reached`. |

## Definitions

Use `lf.definitions.limits("groups")` for group sizes, kit capacity, available kinds, radii and registration limits. Use `lf.definitions.limits("dialogue")` for conversation sizes. The Talk topic label allows 48 UTF-8 bytes. Each spoken line and each answer label allows 189 bytes. Both calls return new tables without opening a world. The values describe the rules, so they stay the same as you register more definitions.

Shared limits are applied when Living Fellows binds definitions in add-on ID order. Check [definition results](author-tools.md) when the world is ready.

| What | Limit | What happens at the limit |
| --- | --- | --- |
| Saved timers per add-on and duration in game hours | 32 timers, 1/60 to 8760 hours | A due timer holds its name until delivery or cancellation. Starting it again returns `timer_name_taken`. |
| Named values per conversation | 32 | Opening or updating the conversation with too many values fails. |
| Conversations per add-on | 16 | The next conversation is refused. |
| Talk topics per add-on and worldwide | 4 per add-on, 16 worldwide | At the add-on limit the definition is refused. At the world limit the conversation can bind with a refused Talk topic. |
| Nodes, choices per node and lines per node | 32 nodes, 8 choices, 4 lines | An oversized definition is refused. |
| Interactions per add-on and worldwide | 4 per add-on, 16 worldwide | The extra interaction is refused. |
| Zombie targeting rules per add-on and worldwide | 2 per add-on, 8 worldwide | The extra rule is refused. |
| Orders, behaviors and timed actions, per kind per add-on and worldwide | 4 per add-on, 16 worldwide for each kind | The extra definition is refused. |
| Strange Folk definitions per add-on and worldwide | 32 per add-on, 32 worldwide | The extra definition is refused. |
| Search categories per add-on and worldwide | 16 per add-on, 16 worldwide | The extra category is refused. |
| Group definitions per add-on and worldwide | 4 per add-on, 16 worldwide | The extra definition is refused. |
| Members in a group or a story start | 4 people | An oversized definition is refused. |
| Other NPC kinds per add-on and worldwide | 2 per add-on, 8 worldwide | The extra kind is refused. |
| Story start definitions per add-on and worldwide | 2 per add-on, 8 worldwide | The extra story start is refused. |
| Paper note definitions per add-on and worldwide | 64 per add-on, 256 worldwide | The extra definition is refused. |
| Immediate definition refusals recorded per add-on | 64 | Later refusals still count toward the total. Read the reason when the call returns. Refusals during binding are recorded separately. |
| Recruitment checks queued at registration per add-on | 64 distinct keys | `people.setCanRecruit` can replace an existing check. A new key is refused with `can_recruit_limit_reached`. |
| Search items, room fragments and length per entry | 64 items, 16 room fragments, 160 units per entry | The category is refused if a list or entry is too long. |

## People, places and actions

| What | Limit | What happens at the limit |
| --- | --- | --- |
| Pending spawn requests per add-on and worldwide | 2 per add-on, 4 worldwide | The next request is refused with `spawn_limit_reached`. |
| Total companion population | 16 by default | The spawn check counts living people, pending arrivals and stored actors. At the cap it refuses new requests with `companion_limit_reached`. |
| Strangers waiting or present | 4 shared across add-ons | The next stranger request is refused with `spawn_limit_reached`. |
| Named people per add-on | 64 recorded keys | A request with a new key is refused with `spawn_limit_reached`. |
| Finished spawn requests worldwide | 64 retained results | The oldest finished request is dropped. Named people can still be read by key. |
| Spawn kit, clothes and body visuals | 20 kit entries, 24 clothing entries, 8 body visuals | An oversized list refuses the request. |
| Folk kit, line cues and lines per cue | 8 kit entries, 16 cues, 4 lines per cue | An oversized list refuses the definition. |
| Strange Folk story stage | 64 bytes | Use a nonblank stage. `folk.setStage` refuses an invalid value with `folk_stage_invalid`. |
| Folk route points and wait per stop | 2 to 16 points, up to 600 seconds per stop | The definition is refused if the route exceeds the limits. |
| Time to answer a rescue offer | 15,000 milliseconds | One offer can be open across all add-ons. It expires without a reply. |
| Distance of an assisted walk | 1 to 12 tiles | Measure between the centres of the starting and destination squares. Both people need a clear straight path on one level, and room to turn towards it. |
| Walks active at once | 32 worldwide | Companion and story walks share the limit. The next walk returns `companion_busy` or `person_busy`. |
| Stops per walking route and wait per stop | 16 stops, 600 seconds per stop | The route is refused with `move_invalid`. |
| Recent walk, scene and clear endings per add-on | 32 for each action | Companion walks and story walks each have their own history. The oldest ending of that action is dropped. |
| Scenes active at once, people and beats per scene | 4 active, 4 people and 32 beats per scene | Another active scene is refused with `scene_limit_reached`. An oversized scene is refused with `scene_invalid`. |
| Wait in a scene beat | 0.5 to 60 seconds when supplied | A wait outside the range refuses the scene. |
| Escort and standoff endings per kind per add-on and worldwide | 32 of each per add-on, 320 combined worldwide | The oldest ending in the full set is dropped. |
| Escort radius and duration | 100 metres and 72 game hours | An oversized destination radius or time limit is refused. |
| Standoff participants, exact demand and time to pay | 4 people, 7 items, 10 to 60 seconds | A request outside these limits is refused. |
| Story memories per companion per add-on | 8 | A new remark replaces the oldest one from the same add-on if full. |
| Thought display and per-add-on cooldown | 5,000 milliseconds global, 10,000 milliseconds per add-on | A thought during the wait is refused. Scene thoughts use the shared display wait. |
| Wait after a successful `voice.say` per add-on | 30,000 milliseconds | Another attempt during the wait can return `speech_cooldown`. |
| Building search distance | Up to 500 metres to the nearest wall, also the default maximum | A greater `maxDistance` is refused with `place_invalid`. |
| Prepared places per add-on and worldwide | 32 named orders per add-on, 128 worldwide, including found and failed orders | A new name beyond either limit is refused with `prepare_limit_reached`. You can reuse a failed order's name. |
| Things per prepared place, bodies per place and items on each body | 16 things, 3 bodies, 8 items per body | An oversized order is refused with `place_invalid`. |
| Named zones per add-on | 16 | Inactive zones still count. Another name returns `zone_limit_reached`. Use [`lf.places.stopZone`](reference.md#lfplacesstopzone) to forget the hours and free the name. |
| Watches per add-on, circle radius and box side | 64 watches, radius 100 metres, side 200 metres | An extra watch or oversized area is refused. |
| Clears per add-on per game day and clear radius | 10 clears, radius 30 metres | The next clear or an oversized area is refused. Only one clear per add-on can run at a time. |
| Active protections per add-on and worldwide | 4 per add-on, 16 worldwide | The next protection is refused with `protect_limit_reached`. |
| Protection openings, room doors and tracked parts | 96 candidate openings, 8 room doors, 128 tracked parts | Too many candidate openings or room doors refuse the request. The scan leaves later openings alone when there is no room to track their parts. |
| Protection lifetime | 168 game hours | Protection expires. The player can trigger release sooner. |
| Rooms waiting for their doors to open worldwide | 16 | The oldest remaining room hold opens to make room for another. |
| Recent protection endings per add-on | 32 | The oldest session ending is dropped. A room hold can still be active. |
| Exchange items per side, committed or pending receipts, rolled-back receipts and add-on receipt books | 20 items per side, 64 committed or pending and 16 rolled back per add-on, 16 add-on books | An oversized exchange is refused. A full receipt book refuses new keys. The oldest rolled-back receipt makes room for another. |
| Open and closed Notebook entries per add-on, and all entries worldwide | 10 open and 20 closed per add-on, 300 worldwide | Extra open entries are refused. Closing an entry can evict the oldest closed entry of that add-on. At the world limit a new entry evicts the oldest closed entry if one exists. |
| Steps in a Notebook entry | 8 | An oversized entry is refused. |
| Camp jobs per kind and per add-on at once | Up to 3 per kind, 8 per add-on | The next job plan cannot enqueue until there is room. |
| Camp jobs in one camp | 64 by default | The camp refuses another job at its shared limit. |
| Camp job target | Depth 2, 64 entries, 189 units per string key or value | An oversized target is refused with `job_plan_target_invalid`. |
| Camp job planning and retry intervals | At least 30,000 milliseconds per supplied interval | A shorter interval refuses the definition. Omit `retryMs` to use the camp schedule. |
| Steps in a camp job, pose or wait duration and downtime duration | 16 steps, 30,000 milliseconds per pose or wait, 1,200,000 milliseconds for downtime | An oversized plan or activity duration is refused. |

## Saves, events and tasks

| What | Limit | What happens at the limit |
| --- | --- | --- |
| Add-on save data | 2,048 entries, depth 8 | An oversized default is refused. An oversized capture keeps the last good value. |
| Custom save section, combined save sections and depth | 8,192 entries per section, 32,768 entries combined, depth 8 | Choose a limit within these bounds for your section. An oversized capture keeps the previous section. |
| String size in add-on save data | 4,096 units per string key or value | The data is refused. A failed capture keeps the previous section. |
| Queued events and deliveries per update | 256 queued, up to 16 deliveries per update | A full queue drops the oldest entry other than `game.ready`. Remaining deliveries wait for a later update. |
| Task interval | At least 250 milliseconds | A shorter interval is refused. Tasks share the available frame time. |
| Scheduler frame time and slow callback threshold | 3 milliseconds per frame by default, over 2 milliseconds counts as a slow callback | The scheduler checks time between calls and defers more work when it runs out. A running callback must return on its own. |
