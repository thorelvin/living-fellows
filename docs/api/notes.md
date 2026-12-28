# Notes and letters

API 1.4 add-ons can define a note during registration and make copies once
the world is ready. Give each note a local name. Other add-ons can use the
same name for their own notes.

`lf.notes.define` takes a title of up to 80 UTF-8 bytes and a body of up to
3000 UTF-8 bytes. The body can contain line breaks. Both fields accept
translation keys in the usual `{ translate = key }` form. Use a translation
key for text such as Cyrillic to preserve it through the stock Lua loader.
Use real line breaks or the Lua escape `\n` in the body. The reader changes
literal `<br>` and `<BR>` in either field and a literal backslash followed
by `n` in the body. Living Fellows refuses these definitions so the plain
page stays faithful to the original. At `game.ready`, check the result
with `lf.definitions.get("note", name)`.

The default look is `handwritten`. Use `look = "typed"` for type and a
different paper texture. The default item is `Base.Note`. You can choose
another installed literature item that the player cannot write in, such as
`Base.LetterHandwritten`. Choose Inspect on the item to open the game's paper
window. Its notebook button opens the plain text view.

After `game.ready`, call `lf.notes.create(name)` to make one loose item.
Place it in a container or elsewhere through the game's item APIs. You can
also put `{ note = name }` in a person's kit, a group member's kit, a story
start's kit or a Folk kit. A Folk choice's `give` list and the exchange's
`toPlayer` list can hand over a note the person already carries.
`lf.inventory.list` shows ordinary trade stock and leaves out these notes.
Use the exact note name to give one to the player. A Folk choice cannot
ask for a note, and an exchange cannot put one in `toPerson`.

Each copy keeps the text resolved when its definition bound. If you remove
the add-on, the copies still work while Living Fellows is installed. If you
also remove Living Fellows, choose a readable stock item such as
`Base.Magazine` when defining notes that need to remain readable. Build
42.23's Inspect action skips `Base.Note` and `Base.LetterHandwritten` without
Living Fellows. Companions keep carried notes for the player.
A camp sorter can put a note already read by the player into marked storage.

The owner receives `note.read` when Living Fellows first sees the player has
read a copy. The event contains `name` and `gameHour`. All copies share one
reading record per world. Use `lf.notes.readAt(name)` to recover if the event
was missed. The recorded hour is when Living Fellows noticed the reading.

See the [complete note example](../modding-guide/08-items.md#leave-a-note)
and the [API reference](reference.md#lfnotesdefine).
