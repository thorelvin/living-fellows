# Modding Living Fellows

Living Fellows adds people to Project Zomboid. You can recruit companions, give them work and meet other survivors. The [Field Manual](https://thorelvin.github.io/living-fellows/) explains how those features play.

An add-on is a separate Project Zomboid mod that uses Living Fellows. The API is the list of calls, data and events Living Fellows makes available to add-ons. Use it to write a conversation, build a story or give companions a new job.

## What you will build

Companion Log prints a name when someone joins. Then you will make it save the largest party size it has observed. You can follow the chapters in order or go straight from [the first add-on](02-first-addon.md) to [saving its progress](13-saving.md), [testing](15-testing.md) and [publishing](16-publishing.md).

You need a text editor, a little Lua and a working Living Fellows installation for Build 42 single-player. The [test chapter](15-testing.md) explains what you need for the optional offline kit.

The starter uses API 1.0. Later chapters refer to features through API 1.4. Check your installed release for the API version it supports.
