# Internal native work kit

A feature owns the stock action it starts. It selects the native class and inputs, checks that its job or target is still valid, and verifies the effect before declaring success. The client native host supplies five shared operations through `SC.NativeWorkKit`. Use dot calls. Generic status, finishing and cancellation still use the existing work ledger on `SC.NativeActions`.

| Operation | Arguments | Results and failure |
| --- | --- | --- |
| `invoke` | Object, string method name, followed by native arguments. | Returns `true` followed by the original results, including nil values. Returns `false, reason` if lookup or the protected call fails. A method's own false result is distinct from a call failure. |
| `prepareWorkInventory` | Companion actor, optional list of exact items, optional primary and secondary hand items. | Returns a work record containing the original hand state and original containers for moved items. On failure, attempts to restore staged items and returns `nil, reason`. |
| `restoreWorkInventory` | The same actor and its work record. | Returns `true, "work_inventory_restored"` when restoration settles or `true, "work_inventory_unchanged"` for a record with no inventory mutation. Returns `false, reason` if the inventory or equipment cannot settle. Surviving-item checks preserve consumed input and can leave rejected returns in the actor's inventory for retry. |
| `queueTrackedWork` | Actor, constructed timed action, work record, and string work kind. | Checks that the actor has a quiet native queue and the action accepts its inputs. Returns `true, "<kind>_timed_action_started"` after the exact action enters the actor's queue and is registered in the work ledger. Returns `false, reason` and attempts inventory restoration if the action cannot be started or retained. |
| `limitWorkWaterFill` | Actor, constructed stock water action, optional maximum in litres, and optional validation callback returning true while the work is current. | Returns true after limiting the action in place and installing identity, validity and carry-capacity checks. Returns false if capacity or the required action data is unavailable. A rejected fill still needs the caller to restore any prepared inventory and hand state. |

The work record belongs to the same actor throughout its lifecycle. A successful queue result means the action is retained. The feature still needs its own completion receipt. Availability and cancellation stay with the feature and the generic work ledger. The kit is internal to Living Fellows.
