# LF API Test Bench

A test add-on for Living Fellows modders. It calls every function and event of
API 1.4 (which keeps every 1.0 to 1.3 call) and shows PASS, FAIL, SKIP or WAIT
with the reason for each. It is never part of a release.

## Install

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-ApiTestBench.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-ApiTestBench.ps1 -Uninstall
```

Enable **LF API Test Bench** in the mod list, below Living Fellows and above any
other Living Fellows add-on. API 1.4 is still a preview: the bench opens it,
and that works only before the first add-on registers.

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

Some rows fill in from normal play: camp jobs and downtime need an active camp,
trip events need a trip, and Quinn Bench is a Strange Folk the bench adds while
it is installed. To test the save round trip, press Run all, save, quit, load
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
  install, removal and reinstall (`tests\api\bench_checks.lua`).
- `scripts\Invoke-LiveSandboxTests.ps1 -ApiBenchProbe` runs it in the real game
  with every opt-in ticked and judges every row.
