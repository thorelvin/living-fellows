# Save your add-on's progress

Save facts such as a choice, a stage or a named person key. Game objects and callback functions belong to the current session. Store plain data and look up the current person or record when the world is ready.

## Follow one saved value

In [Companion Log](02-first-addon.md), `lf.save.data({ peak = 0 })` supplies the default for a new world. Keep the table it returns. Living Fellows fills that same table when it restores the save. The listeners update `saved.peak` and Living Fellows saves it with the world.

The log counts only the companions loaded when a listener runs. An early count of zero cannot lower the peak because `math.max` keeps the larger value. A brief change between observations can go unseen. [Check the log in two saves](02-first-addon.md#check-the-log) to see how each world keeps its own peak.

## Keep IDs and saved fields stable

Use `lf.save.data` for a small table the API saves for you, or `lf.save.section` for explicit capture and restore functions. Each add-on gets one section, shared by these two methods. With `save.data`, saved keys override defaults at the top level. If you add a field inside an existing nested table, fill it in when loading an older save.

Removing an add-on leaves its saved data under the add-on ID. Keep that ID when you re-enable or update it. [Compatibility and saves](../api/compatibility.md) explains what happens to unfinished work and people after removal.
