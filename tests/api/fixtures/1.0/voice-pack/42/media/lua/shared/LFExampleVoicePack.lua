-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "lf-example.voice-pack",
    name = "Living Fellows Voice Pack",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[LF Voice Pack] " .. tostring(reason))
    return
end

assert(lf.voice.extend("banter.follow", { common = {
    "A quiet road's like a quiet dog. I still watch its teeth.",
} }))
assert(lf.voice.extend("ambient.dusk", { common = {
    "Sky's turning the color of old dishwater. I'd like a roof before it goes black.",
} }))
local defined, porchLight = lf.voice.define("porch_light", { common = {
    "Used to leave a light on for folks. Now I leave the front step clear.",
} })
assert(defined, porchLight)

assert(lf.events.on("companion.recruited", function(event)
    lf.voice.say(event.companion, porchLight)
end))
