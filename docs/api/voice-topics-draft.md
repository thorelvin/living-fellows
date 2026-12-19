# Voice topics proposed for add-ons

**Approved for API 1.0 on 2026-12-19.** These are ordinary gameplay speech with fixed topic IDs. The [API reference](reference.md#topics) is the published list.

The owner supplies the base lines. An extension adds lines to a listed voice key while the existing speaker selection, timing and conditions still apply. Placeholder labels describe the arguments supplied by the trigger. Use a placeholder only when it is listed for that topic.

## Company and surroundings

| Topic | Owner | Voice keys | Placeholders | Trigger |
| --- | --- | --- | --- | --- |
| `ambient.morning` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | The group notices morning arriving. |
| `ambient.dusk` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | The group notices evening approaching away from camp. |
| `ambient.dusk.camp` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | The group notices evening approaching at camp. |
| `ambient.fog` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | A companion comments on fog. |
| `ambient.rain` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | A companion comments on rain. |
| `banter.follow` | `Banter` | `brave`, `caring`, `cautious`, `common`, `hopeful`, `low`, `practical`, `steady`, `stressed` | None | Companions make incidental conversation while following. |
| `banter.routine` | `Banter` | `brave`, `caring`, `cautious`, `common`, `hopeful`, `low`, `practical`, `steady`, `stressed` | None | Companions make incidental conversation during quiet moments. |
| `banter.crowd.yield` | `Banter` | `brave`, `caring`, `cautious`, `common`, `practical`, `stressed` | %1 is the other survivor's name | A companion asks someone in their path to make room. |
| `gestures.stretch` | `Gestures` | `common` | None | A resting companion stretches in an eligible quiet moment. |
| `gestures.sneeze` | `Gestures` | `brave`, `caring`, `cautious`, `common`, `practical` | None | A companion sneezes outside stealth-specific contexts. |
| `tales.open` | `Tales` | `brave`, `caring`, `cautious`, `common`, `practical` | %1 is the story title | A companion opens a story about a fight or narrow escape. |
| `power_night.comment` | `PowerNight` | `brave`, `caring`, `cautious`, `common`, `practical` | %1 is the programme title | A companion reacts to a programme during a camp Power Night. |

## Combat and encounters

| Topic | Owner | Voice keys | Placeholders | Trigger |
| --- | --- | --- | --- | --- |
| `combat.kill` | `Dialogue` | `brave`, `caring`, `cautious`, `common`, `practical`, `registers.brave.steady`, `stressed` | None | A companion comments after a credited zombie kill. |
| `guidance.first_meeting` | `Dialogue` | `common` | None | The early survivor calls out to the player. |
| `guidance.recruit_hint` | `Dialogue` | `common` | None | A newly recruited companion explains how they will follow. |

## Expeditions and camp work

| Topic | Owner | Voice keys | Placeholders | Trigger |
| --- | --- | --- | --- | --- |
| `voice.expedition.drive_out` | `WorkVoiceLines` | `brave`, `caring`, `cautious`, `common`, `low`, `practical`, `stressed` | None | The squad starts the outbound leg by car. |
| `voice.expedition.drive_home` | `WorkVoiceLines` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | The squad starts its return leg by car. |
| `voice.expedition.park_site` | `WorkVoiceLines` | `brave`, `caring`, `cautious`, `common`, `practical` | None | The squad parks at the expedition site. |
| `voice.expedition.turn_home.danger` | `WorkVoiceLines` | `brave`, `caring`, `common` | None | The squad turns back due to danger. |
| `voice.expedition.turn_home.done` | `WorkVoiceLines` | `brave`, `cautious`, `common` | None | The squad turns back after completing its task. |
| `voice.expedition.turn_home.full` | `WorkVoiceLines` | `common`, `practical` | None | The squad turns back after filling its available storage. |
| `voice.expedition.turn_home.radio` | `WorkVoiceLines` | `common` | None | The squad turns back after a radio order. |
| `voice.wood.chop` | `WorkVoiceLines` | `brave`, `caring`, `cautious`, `common`, `low`, `practical`, `stressed` | None | The woodcutter starts chopping a tree. |
| `voice.wood.timber` | `WorkVoiceLines` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | None | A tree falls during woodcutting. |
| `voice.wood.load` | `WorkVoiceLines` | `brave`, `common`, `practical` | None | A companion loads wood for the expedition. |
| `voice.job.start.store` | `WorkVoiceLines` | `caring`, `common`, `low`, `practical` | None | A companion starts storing camp supplies. |
| `voice.job.done.store` | `WorkVoiceLines` | `common`, `practical` | None | A companion finishes storing camp supplies. |
| `voice.job.start.dressings` | `WorkVoiceLines` | `common` | None | A companion starts a dressing job. |
| `voice.job.done.dressings` | `WorkVoiceLines` | `common` | None | A companion finishes a dressing job. |
| `radio_work.start` | `Dialogue` | `common` | None | A companion starts a camp radio search. |
| `radio_work.quiet` | `Dialogue` | `common` | None | A camp radio search ends after hearing no survivor. |
| `radio_work.found_female` | `Dialogue` | `common` | None | A camp radio search finds a woman. |
| `radio_work.found_male` | `Dialogue` | `common` | None | A camp radio search finds a man. |
| `burial.dig.start` | `Production` | `brave`, `caring`, `cautious`, `common`, `low`, `practical`, `stressed` | None | A companion starts digging a grave. |
| `burial.dig.done` | `Production` | `brave`, `caring`, `common`, `low`, `practical` | None | A companion finishes digging a grave. |
| `burial.fallen` | `Production` | `brave`, `caring`, `cautious`, `common`, `low`, `practical` | %1 is the deceased person's name | A companion acknowledges a named person who died. |
| `respects.act` | `DowntimeRespect` | `brave`, `caring`, `cautious`, `common`, `practical` | None | A companion stops to pay respects at a body. |
| `respects.memento` | `DowntimeRespect` | `caring`, `common` | %1 is the memento's label | A companion comments on a memento left with the body. |
| `study.open` | `DowntimeStudy` | `brave`, `caring`, `cautious`, `common`, `hopeful`, `low`, `practical`, `stressed` | None | A companion starts studying a corpse. |
