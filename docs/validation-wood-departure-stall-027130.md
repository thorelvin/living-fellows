# Wood expedition departure stall in a reused test save

Stable Living Fellows 0.27.130 at `b9dc1b2c`, tested in native Project Zomboid 42.22.2 on disposable save copies.

## Cause

The replay called `BaseLife.reset()` on a completed timber camp and then placed new storage crates over the existing ones. The reset restarted the camp's object serial at 1. The old crates kept their native persistent references, so two Tools crates at `(7104, 8310, 0)` both had `object:1`. The saved chunk contained two copies of that ID, and the live replay found both native crates on the same square.

The storage resolver reported `ambiguous_object_identity`. The marked Tools row therefore exposed zero available axes, even though the new crate physically held a usable axe. Wood preparation reported `wood_axe_missing` for the leader and `departure_waiting_for_tools` for the passenger. The game kept updating during the 136-second observation. Vehicle boarding waits for mandatory gear preparation, so the boarding timer never started.

[Camp storage and reset](../LivingFellows/42/media/lua/client/SCBaseLife.lua) · [Object resolution](../LivingFellows/42/media/lua/client/SCBaseObjectRef.lua) · [Wood preparation](../LivingFellows/42/media/lua/client/SCExpeditionWood.lua) · [Vehicle preparation gate](../LivingFellows/42/media/lua/client/SCExpeditionCar.lua)

## Live control

The replay kept the same expedition, crew positions, vehicle, and storage tile. It left both duplicate crates in place and moved the exact axe into a third crate on that tile with a unique Tools ID. The eligible axe count rose from zero to one. The leader borrowed that axe 7.775 seconds later, both companions entered their assigned native seats, and the car began moving.

The car traveled 2.072 tiles along its path before a separate solid obstruction produced `no_route`. Its net displacement was 1.987 tiles, which fell below the observer's two-tile threshold for a complete departure. The live control verifies recovery of axe borrowing, boarding, and initial movement. The separate original-layout Wood replay completed the trip and stored all four original logs after a mid-trip crate change.

The focused storage identity, Wood controller ownership, and Wood mission and reload test groups passed.

## Replay setup

Use a pre-expedition seed when creating a fresh camp layout. When reusing an established camp, keep the camp document and its storage objects together. The public Abandon camp action preserves the object serial. The resolver's duplicate guard prevents work from binding to an uncertain crate.
