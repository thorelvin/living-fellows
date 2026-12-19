<!-- SPDX-License-Identifier: MIT -->

# Writing companion dialogue

Keep speech grounded in Kentucky in July 1993. A survivor can talk about the price of a tank of gas, a bad summer, a tool passed down by a parent or the light in the next house. Give each line a reason to be spoken there. Details and understatement carry more weight than exposition or a joke in every line.

Use the topic's [approved trigger and voice keys](reference.md#topics). A frightened companion may be more direct, while a practical one notices a usable distraction or somewhere to stop. If you use numbered placeholders, read the line with a long name or place filled in. Use only the placeholders listed for the topic when extending a built-in pool. A custom topic declares its own through its lines and supplies its values when calling `voice.say`.

The author kit enforces these rules.

- Use printable ASCII and keep each line and clean twin within 189 bytes.
- Supply a clean twin for a line with profanity. Keep the twin free of profanity and give both variants the same numbered placeholders.
- Avoid game terminology that a companion would never use in-world. `tile`, `moodle`, `XP`, `NPC`, `respawn` and `mod` fail the check. `game`, `player`, `save` and `reload` warn because they also have ordinary uses.
- Keep modern terms and references out. The checker recognizes a reviewed set of post-July-1993 terms.
- Aim for 18 words or fewer. Longer lines produce a warning.

Living Fellows checks the line's shape and chooses the clean variant when profanity is disabled. It uses the runtime speech budget for lines you explicitly request. A refused request is a normal outcome when the speaker is asleep, when the party already spoke or while your add-on is on cooldown. Let the next ordinary cue provide another chance.
