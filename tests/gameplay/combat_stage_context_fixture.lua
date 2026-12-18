-- SPDX-License-Identifier: MIT
SC_TEST_LOCAL_WRAPPERS = { ["SCCombat.lua"] = "execute" }
function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCCombat" and name == "execute")
    return function(actor, player, snapshot, target, weapon, action, ...)
        if actor.returnTwoNils and action.stairStepBack then
            actor.nilNativeReceipts = (actor.nilNativeReceipts or 0) + 1
            return nil, nil
        end
        return original(actor, player, snapshot, target, weapon, action, ...)
    end
end
