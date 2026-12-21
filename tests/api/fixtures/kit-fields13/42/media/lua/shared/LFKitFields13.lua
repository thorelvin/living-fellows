-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon { id = "fixture.fields13", name = "Field Paths", version = "1.0", api = "1.3" })

lf.orders.define { name = "fixture", label = "Hold", menu = "any" }
lf.behaviors.define { name = "fixture", tier = "urgent" }
lf.timedActions.define { name = "fixture", start = false }
lf.interactions.define { name = "fixture", label = "Talk", available = false }
lf.targets.define { name = "fixture", modDataKey = "", rule = "ignore" }
lf.people.bindRecruitment("fixture", false)
