-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T, D, V, I = SC.TestFixture, SC.Dialogue, SC.VoiceMemory, SC.FolkIdentity
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "folk voice " .. checks .. ": " .. message)
end

local ids = {
    "duelist_clem_sutter", "duchess_hollis_burkett", "forest_soldier_hatcher",
    "milli_tea_and_trouble", "morton_buster", "doctor_pest", "bluegrass_bolt",
}
local profiles = SC.FolkVoiceLines
local allIds, definitions = {}, {}
for profile in pairs(profiles) do
    allIds[#allIds + 1] = profile
    definitions[profile:match("^[^/]+")] = { recruitment = true }
end
table.sort(allIds)
SC.Oddballs = { definition = function(id) return definitions[id] end }
local minimum = {
    ["faction.recruit.candidate"] = 1, ["faction.recruit.trial"] = 1,
    ["faction.recruit.return"] = 1, ["faction.recruit.join"] = 1,
    ["faction.recruit.more_time"] = 1, ["status.ready"] = 3,
    ["opinion.general"] = 1, ["opinion.camp"] = 1,
    ["relationship.cautious"] = 1, ["relationship.ally"] = 1,
    ["relationship.trusted"] = 1, ["relationship.close"] = 1, ["relationship.family"] = 1,
    ["encourage.accept"] = 1, ["praise.accept"] = 1,
    ["banter.routine"] = 6, ["banter.follow"] = 6,
}
local facts = {
    duchess_alive = true, duchess_dead = true, dumpling_alive = true, dumpling_dead = true,
    bandit_alive = true, bandit_dead = true, buster_held = true, buster_missing = true,
    clem_lost_duel = true, clem_gear_claimed = true, feud_settled = true,
    rival_alive = true, rival_joined = true, noon = true, four_pm = true,
}
local rough = { "bastard", "damn", "fuck", "hell", "shit" }
local reserved = { "moodle", "moodles", "xp", "player", "mod", "reload", "tile", "tiles",
    "unbroken", "usable", "working" }
local speechStyles = { brave = true, caring = true, cautious = true, practical = true }
local heardBy, profileBeingChecked = {}, nil
local function hasTerm(line, term) return line:lower():find("%f[%a]" .. term .. "%f[%A]") ~= nil end
local function validate(line, limit)
    for _, rendering in ipairs(type(line) == "table" and { line[1], line.clean } or { line }) do
        local _, count = rendering:gsub("%S+", "")
        check(#rendering > 0 and not rendering:find("[^ -~]") and count <= limit, rendering)
        for _, word in ipairs(reserved) do check(not hasTerm(rendering, word), "reserved word " .. word) end
        if profileBeingChecked then
            check(not heardBy[rendering] or heardBy[rendering] == profileBeingChecked,
                "copied dialogue between " .. tostring(heardBy[rendering]) .. " and " .. profileBeingChecked
                    .. " (" .. rendering .. ")")
            heardBy[rendering] = profileBeingChecked
        end
    end
    local spoken = type(line) == "table" and line[1] or line
    for _, word in ipairs(rough) do
        if hasTerm(spoken, word) then
            check(type(line) == "table" and type(line.clean) == "string" and not hasTerm(line.clean, word),
                "rough bark requires a radio edit: " .. spoken)
        end
        if type(line) == "table" and line.clean then
            check(not hasTerm(line.clean, word), "clean text contains " .. word)
        end
    end
    if type(line) == "table" then
        for _, slot in ipairs({ "requires", "forbids" }) do
            for _, fact in ipairs(line[slot] or {}) do check(facts[fact], "unregistered fact " .. fact) end
        end
    end
end
for _, id in ipairs(allIds) do
    local kit = assert(profiles[id])
    check(I.known(id) and speechStyles[kit.voice] and #kit.background == 7 and #kit.deep == 3,
        "complete voice profile " .. id)
    profileBeingChecked = id
    for topic, count in pairs(minimum) do
        local pool = assert(kit.topics[topic], topic)
        local neutral = 0
        for _, line in ipairs(pool) do
            if type(line) == "string" or not (line.requires or line.forbids) then neutral = neutral + 1 end
            validate(line, 18)
        end
        check(topic == "status.ready" and #pool >= count or neutral >= count,
            "enough ordinary entries in " .. id .. " " .. topic .. ", got " .. neutral)
    end
    for _, group in ipairs({ kit.background, kit.deep }) do
        for _, pool in ipairs(group) do
            check(#pool > 0, "background/story entry must exist")
            for _, line in ipairs(pool) do validate(line, 30) end
        end
    end
end
profileBeingChecked = ids[4]
for _, line in ipairs(profiles[ids[4]].tableTea) do validate(line, 18) end
check(#allIds == 41 and not profiles.sleeping_it_off,
    "all 40 planned people and the second Sleeper have distinct profiles")

local actor = T.actor("folk-voice-clem", 2, 1, { recruited = true })
local other = T.actor("folk-voice-neutral", 2, 2, { recruited = true })
local state = SC.Commands.peek(actor)
state.folk = ids[1]
SC.Community.reset()
D.reset()
V.reset()
local ordinaryLines = {}
for n = 1, 14 do ordinaryLines[n] = "Ordinary test remark number " .. n end
D.register("banter.follow", { common = ordinaryLines })
D.register("banter.routine", { common = ordinaryLines })

local milliState = SC.Commands.peek(other)
milliState.folk = ids[4]
local awayFromTable = D.poolSize("banter.routine", other, milliState)
check(D.poolSize("banter.routine", other, milliState, { folkTable = true })
    == awayFromTable + #profiles[ids[4]].tableTea, "a verified table enables the tea variants on an existing turn")
milliState.folk = nil
local testActor = T.actor("folk-voice-full-roster", 3, 2, { recruited = true })
local seenJoin, seenBackground = {}, {}
local function primary(line) return type(line) == "table" and line[1] or line end
for _, id in ipairs(allIds) do
    D.reset(testActor)
    local testState = SC.Commands.peek(testActor)
    testState.folk, testState.reveals, testState.trust = id, { background = 0 }, 1
    local join, detail = D.choose(testActor, "faction.recruit.join")
    check(join == primary(profiles[id].topics["faction.recruit.join"][1])
        and detail.folk == id and not seenJoin[join], "distinct authored join for " .. id)
    seenJoin[join] = true
    local answer = SC.Relationship.respond("background", testActor, nil, testState)
    check(answer == primary(profiles[id].background[1][1]) and not seenBackground[answer],
        "distinct first Background reveal for " .. id)
    seenBackground[answer] = true
end

local line, result = D.choose(actor, "faction.recruit.join")
check(line == profiles[ids[1]].topics["faction.recruit.join"][1] and result.folk == ids[1],
    "the true join line uses Clem's authored voice")
line, result = D.choose(other, "faction.recruit.candidate", nil, nil, { folk = ids[2] })
check(line == profiles[ids[2]].topics["faction.recruit.candidate"][1] and result.folk == ids[2],
    "a validated recruitment receipt can carry the voice before a command save")
line, result = D.choose(other, "status.ready", nil, nil, { folk = ids[2] })
check(line and not result.folk, "an override cannot attribute ordinary Talk to another survivor")
SC.Commands.peek(other).folk = "unknown_future_profile"
line, result = D.choose(other, "banter.follow")
check(line and not result.folk, "an unknown profile uses the default voice")
line, result = D.choose(actor, "combat.urgent_probe", "Get back.")
check(line == "Get back." and not result.folk, "practical warnings keep the existing wording")

local excludes = {}
for _, entry in ipairs(profiles[ids[1]].topics["status.ready"]) do
    excludes[type(entry) == "table" and entry[1] or entry] = true
end
line, result = D.choose(actor, "status.ready", nil, nil, { excludedLines = excludes })
check(line and not result.folk, "a stale or excluded authored pool falls back")
local _, quiet = D.choose(actor, "faction.recruit.join", nil, nil, { packetReceipts = {} })
check(quiet and not quiet.folk, "a pinned speech packet owns its wording")

local originalEvidence = I.evidence
local liveFacts = {}
I.evidence = function() return liveFacts end
local hollis = T.actor("folk-voice-hollis", 3, 1, { recruited = true })
local hollisState = SC.Commands.peek(hollis)
hollisState.folk = ids[2]
local _, base, _, blend = SC.FolkVoice.pools(hollis, hollisState, "banter.routine", {})
local unknownSize = D.poolSize("banter.routine", hollis, hollisState)
liveFacts.duchess_alive = true
check(base == ids[2] and blend and D.poolSize("banter.routine", hollis, hollisState) > unknownSize,
    "poolSize counts real current gates using the same rules as the selector")
local living = SC.FolkVoice.pools(hollis, hollisState, "banter.routine", {})
for _, entry in ipairs(living) do
    check(type(entry) ~= "table" or type(entry.clean) == "string", "gated clean copy is renderable")
end
liveFacts = {}
I.evidence = originalEvidence

-- Fresh actors and different salts make both pools available for each draw.
SC.VoiceMemory = nil
local own = 0
local repeated = {}
for n = 1, 1000 do
    D.reset(actor)
    local sample, detail = D.choose(actor, "banter.follow", nil, nil, { salt = "pilot:" .. n })
    if detail.folk == ids[1] then own = own + 1 end
    check(sample and (not detail.folk or detail.folk == ids[1]), "fresh draw must stay with its actor")
end
check(own >= 450 and own <= 550, "ambient blend should be close to half, got " .. own)
for n = 1, 10 do
    local sample = D.choose(actor, "banter.follow", nil, nil, { salt = "sequence:" .. n })
    if n <= 4 then check(not repeated[sample], "avoids immediate repeat within cadence") end
    repeated[sample] = true
end
SC.VoiceMemory = V

local raw, clean
local onlyRough = {}
for _, entry in ipairs(profiles[ids[1]].topics["banter.follow"]) do
    if type(entry) == "table" and entry.clean then raw, clean = entry[1], entry.clean
    else onlyRough[entry] = true end
end
for _, entry in ipairs(ordinaryLines) do onlyRough[entry] = true end
SC.Config._setForTests("profanityEnabled", false)
D.reset(actor)
line = D.choose(actor, "banter.follow", nil, nil, { excludedLines = onlyRough })
check(line == clean and line ~= raw, "clean mode resolves the paired personal bark")
SC.Config._setForTests("profanityEnabled", nil)

local authored = profiles[ids[1]]
state.trust, state.bond = 100, 100
state.reveals = { background = 3 }
local occupation = state.background.occupation
local backgroundLine, _, changed = SC.Relationship.respond("background", actor, nil, state)
check(backgroundLine == authored.background[4][1] and changed and state.reveals.background == 4
    and state.background.occupation == occupation, "a migrated companion continues its reveal sequence")
local days = V.daysTogether
V.daysTogether = function() return 6.99 end
state.reveals.background = 7
check(not SC.DeepBackground.prepare(actor, state), "deep story is gated on days together")
V.daysTogether = function() return 7 end
local story, receipt = SC.DeepBackground.line(actor, state)
check(story == authored.deep[1][1] and receipt.folk == ids[1] and not state.reveals.depth_profession,
    "preparing an authored story does not record it as heard")
SC.DeepBackground.commit(actor, receipt)
check(state.reveals.depth_profession == true, "accepted delivery commits the original story milestone")
V.daysTogether = days

SC_TEST_REPORT = "FOLK_VOICE_PASS checks=" .. checks .. " blend_personal=" .. own .. "/1000"
