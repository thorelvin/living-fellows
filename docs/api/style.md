<!-- SPDX-License-Identifier: MIT -->

# Writing companion dialogue

Keep speech grounded in Kentucky in July 1993. A survivor can talk about the price of a tank of gas, a bad summer, a tool passed down by a parent or the light in the next house. Give each line a reason to be spoken there. Details and understatement carry more weight than exposition or a joke in every line.

Use the topic's [approved trigger and voice keys](reference.md#topics). A frightened companion may be more direct, while a practical one notices a usable distraction or somewhere to stop. If you use numbered placeholders, read the line with a long name or place filled in. Use only the placeholders listed for the topic when extending a built-in pool. A custom topic declares its own through its lines and supplies its values when calling `voice.say`.

Living Fellows checks printability. The author kit applies the English wording rules to English text. Declare the language of plain non-English text with `-PlainTextLanguage`, or keep multilingual text in the game translation files.

- Use printable text in any language. Each line and clean twin can use up to 189 UTF-8 bytes. In quoted Lua, use decimal UTF-8 escapes for non-ASCII characters, such as \195\169 for é.
- Supply a clean twin for a line with profanity. Keep the twin free of profanity and give both variants the same numbered placeholders.
- Avoid game terminology that a companion would never use in-world. `tile`, `moodle`, `XP`, `NPC`, `respawn` and `mod` fail the check. `game`, `player`, `save` and `reload` warn because they also have ordinary uses.
- Keep modern terms and references out. The checker recognizes a reviewed set of post-July-1993 terms.
- Aim for 18 words or fewer. Longer lines produce a warning.

Living Fellows checks the line's shape and chooses the clean variant when profanity is disabled. It uses the runtime speech budget for lines you explicitly request. A refused request is a normal outcome when the speaker is asleep, when the party already spoke or while your add-on is on cooldown. Let the next ordinary cue provide another chance.

## Job and activity labels

A `label` is the name players see in camp job lists, companion activity and saved summaries. Write a short action phrase such as **Walk the perimeter** for a job and **Whittling** for downtime. A label works best when a player can recognize it on its own in the camp panel or in a report. Use sentence case and skip trailing punctuation.

Use a separate `name` for the stable identifier. The example registers the name `perimeter_walk`, which Living Fellows publishes as `example.perimeter:perimeter_walk`. Keep that identifier stable when you revise its display label.

Living Fellows accepts printable labels up to 48 UTF-8 bytes. The author kit also checks the wording against the companion text rules above. Run it after changing a label or a line. [API reference](reference.md)

## Translate add-on text

Use a plain string or a record such as `{ translate = "UI_YourAddon_Walk" }` for a label, a given name, a surname or a line. In Lua, place the keys in your existing definitions. Put the values in the game's flat JSON files under `42/media/lua/shared/Translate/EN` and in the equivalent folder for each language you ship. A `UI_` key belongs in `UI.json`. Shared libraries can use the game's common root.

A missing English key refuses the definition with `text_key_not_found` and its field path. During initial Lua load the translation reader may still be starting. In that case registration queues the definition, and the seal reports the same code and field in the console before it can bind. Missing or invalid local text uses English. Write the same numbered placeholders in each locale, including clean twins. Living Fellows resolves the value when it shows the name, label or line. A saved label keeps the key so a later load can show it in the new language.

Use the optional kit to check each language and report missing keys. Set `-PlainTextLanguage` to the locale of your plain authored text when that text is not English. The kit still checks printability and length for every locale. [API reference](reference.md#translationkey)
