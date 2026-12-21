-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "fixture.kit-translation", name = "Translation Kit Fixture", version = "1.0.0", api = "1.2",
})

lf.supplies.define {
    name = "stationery", label = { translate = "ContextMenu_LFKitStationery" },
    items = { "Base.Pencil" },
}
lf.voice.define("boxed", { common = {
    { { translate = "UI_LFKitBoxed" }, clean = { translate = "UI_LFKitClean" } },
    { translate = "UI_LFKitFallback" },
    "Le mot tile figure ici.",
} })
