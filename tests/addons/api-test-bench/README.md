# LF API Test Bench

This test add-on runs 148 checks on Living Fellows API 1.0. Each row shows
PASS, FAIL, SKIP or WAIT and a reason. Checks include queued and bound
definitions, calls refused at file load and event payloads. The bench checks
that both add-ons have the paper note, building search, placement and manual
home calls. Use the [places examples](../../../docs/modding-guide/07-places.md)
to try a placement in the world. The bench is separate from the release.

## Install

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-ApiTestBench.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-ApiTestBench.ps1 -Uninstall
```

Enable **LF API Test Bench** alongside Living Fellows in a disposable save.

In a new world, **Bench: with Robin** turns off intrusive thoughts.
**Bench: on your own** turns off companion diaries. In Solo setup, open
**Story** beside the starting location to pick a bench story. Keeping the
default **Normal play** leaves both stories out. If the game asks in the
world instead, **On your own** leaves them out too.

## Use

Right-click the ground and pick **LF API Test Bench**.

- **Run all** runs every automatic row. The bench spawns its own companion,
  Avery Bench, and its own stranger, Morgan Bench, and tests only on them.
- Rows marked **WAIT** need you: step out of the circle and back, finish the
  bench conversation, pick the bench topic in Avery's Talk tab and on Morgan's
  right-click menu, or click the bench entries on Avery's right-click menu.
  The row says what to do.
- **Finish** sends the stranger off and dismisses Avery. With the zombie test
  ticked, it then spawns one more companion, Casey Bench, and turns her.
- **Save report** writes `report.txt` to the bench's mod storage
  (`Zomboid\mod_storage\lfapitestbench`). Run all writes it too.

Four ticks opt in to tests that touch you or the world: two safe wounds on you,
clearing zombies within 10 m, locking and strengthening the nearest house 14 to
40 m away and then releasing it, and turning Casey Bench into a zombie at
Finish. A protection the bench never got to release ends when you walk within
12 m of that house, or after seven game days.

The inventory rows hand you a comb and take it back, so keep a little room in
your inventory. Inside your camp, stay is camp duty and an idle behavior waits
behind camp work, so there the behavior row passes through the Bench: hold
here order instead; run the bench outside the camp to test the idle path too.
An idle behavior gets a turn only when the companion has no looting or shelving
of their own, so that row asks you to untick Scavenge when safe on Avery's
panel.

Morgan walks to a nearby square before the escort. The bench checks the
arrival against the callback, the event and the move status, then stops a
second walk. The second add-on cannot see or stop Morgan's walk.
For the watch row, start inside the circle, walk out, pause and step back
in. Starting inside should be silent. Each crossing needs a callback and
an event with the same position and the right person. The second add-on
should hear neither event.

The two story settings rows check that only the chosen story can read or
change settings. With a bench story selected, the bench briefly turns
nicknames off and releases them again if they were on. It leaves existing
restrictions in place. In an older world or without a bench story, both
add-ons should get `scenario_not_chosen`.

The five rescue rows call `rescueStatus`, `carry`, `assist`, `walkWith` and
`setDown` with an empty person ID. Each should return `rescue_unavailable`.
The bench never opens or answers a rescue card. Its `rescue.changed` row
should stay unreported because only the add-on that asked receives the event.

Some rows fill in from normal play: camp jobs and downtime need an active camp,
trip events need a trip, and Quinn Bench is a Strange Folk the bench adds while
it is installed. The rows for `folk.setStage` and `folk.leave` test refusals
so Quinn keeps the same story stage and stays in the world.
To test the save round trip, press Run all, save, quit, load
the game and press Run all again.

Two author tools have no row, because they aren't calls: start the game with
`-debug` and right-click the ground for the add-on debug menu, and copy the
support report for the bench's callback numbers (`API health`).

The notebook rows create and read a note, tick a step, finish two entries, and
remove one. The hands-on row asks you to open **More > Notebook** and let go of
**Spare bench note**. It waits for the entry and the owning add-on's
`quest.dropped` event.

## Checks

- `tests\api\AddonHarness.ps1 -Suite` boots the bench in stock Kahlua through
  install, removal and reinstall (`tests\api\bench_checks.lua`). The kit
  saves a later nickname restriction alongside the diary setting. Your
  settings apply while the story is absent. Both restrictions return with it.
- `scripts\Invoke-LiveSandboxTests.ps1 -ApiBenchProbe` runs it in the real game
  with every opt-in ticked and judges every row.
