<!-- SPDX-License-Identifier: MIT -->

# Compatibility and saves

## API versions

Living Fellows versions and API versions advance independently. An add-on declares the lowest API version it needs in `API.addon`. API 1.x keeps published names, argument order, payload fields, return shapes and validation rules compatible. Releases can add names, fields and optional arguments. An older installation may refuse the request with a reason that gives both versions.

A deprecated function keeps working through 1.x and has a replacement listed in `API.deprecated`. The planned next major version will have a migration guide. The frozen 1.0 examples are tested with each later release.

## Inactive and disabled add-ons

In multiplayer, registration can return a handle, but `lf.isActive()` stays false and the add-on never binds. A failed Living Fellows startup also leaves handles inactive.

Callback errors are logged with the add-on ID and callback name. Repeated errors disable that surface until the next load. A failed save restore disables the add-on for the session and keeps its previous data. Check the Living Fellows support report for the add-on's state, task timings, dropped events and retained sections.

## Removing and re-enabling an add-on

Each add-on owns one save section under its add-on ID. Save data lives in the game's `LF_AddonsV1` data, alongside Living Fellows' own world data. Remove an add-on and keep playing. Its voice lines, listeners and tasks go away, and its last saved section stays in the save. Re-enable the same add-on with the same ID to restore the section.

Keep an ID stable across updates, or plan for the old ID's data to stay behind. Use a small version field in your own data if you expect its schema to evolve. Capture and restore receive plain values and tables. Each call has bounded depth, size and text length. A capture error keeps the last committed section without affecting the game's save.

## Downgrading Living Fellows

A pre-API Living Fellows release and a game without Living Fellows leave `LF_AddonsV1` alone because Project Zomboid preserves unread global data keys. The add-on is inactive until you re-enable an API-compatible version. This guarantee concerns the add-on's section. Project Zomboid build compatibility and the older mod's own save compatibility still follow their release requirements.
