-- SPDX-License-Identifier: MIT
-- The smallest useful add-on: new lines for companions. No items, no menus.
-- Change the id and the lines, and you have a voice pack of your own.
local API = require "LivingFellowsAPI"
if not API then return end

-- Sign in first. The id must be yours alone, or the second add-on is refused.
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

-- extend adds lines to something companions already talk about. Your lines mix
-- with the built-in ones, and nothing is replaced. "common" suits everybody.
assert(lf.voice.extend("banter.follow", { common = {
    "A quiet road's like a quiet dog. I still watch its teeth.",
} }))
assert(lf.voice.extend("ambient.dusk", { common = {
    "Sky's turning the color of old dishwater. I'd like a roof before it goes black.",
} }))
-- define makes a topic of your own. Nobody says it until you ask for it, so
-- keep what it returns.
local porchLight = assert(lf.voice.define("porch_light", { common = {
    "Used to leave a light on for folks. Now I leave the front step clear.",
} }))

-- Say it at a moment that fits. It is a request: someone who is busy or already
-- talking skips it. Don't try again and again, wait for the next moment.
assert(lf.events.on("companion.recruited", function(event)
    lf.voice.say(event.companion, porchLight)
end))
