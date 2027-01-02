-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Farewells = {}
SC.FolkFarewells = Farewells

-- The death ledger proves whom a named line is about. These lines avoid
-- asserting a manner of death, optional encounter outcomes or current items.
local profiles = {
    loretta_ten_and_two = {
        lastWords = { "Ten and two... drive safe, sweetheart.", "Look where you're going. Let the rest of it go." },
        grief = "I keep waiting for {name} to tell us what we did wrong. I wish she could.",
        fond = "I still signal on empty roads. That's what {name} would have wanted.",
    },
    milli_tea_and_trouble = {
        lastWords = { "Sit a minute, dear. You can go after.", "Anyone still at the table... make room for the next one." },
        grief = "I'd give anything to hear {name} tell us to sit down for a minute.",
        fond = "When I put an extra cup out, I think of {name}. There was always room for another, with her.",
    },
    checkpoint_deputy_rhonda = {
        lastWords = { "Note the time... for the report.", "Keep the way clear. That's the last thing I'm asking." },
        grief = "I don't have words for the report {name} would have asked us to write.",
        fond = "{name} could make an ordinary pencil sound like a badge. I miss hearing that voice.",
    },
    ringmaster_rusty_pell = {
        lastWords = { "Don't applaud yet... wait for the bow.", "That's the last act. See everybody out, will you?" },
        grief = "I can't think of a word big enough for the hole {name} left.",
        fond = "{name} made a pause feel like the best part of the show. I can still hear one now.",
    },
    postman_virgil_toombs = {
        lastWords = { "Mark it... delivered.", "Leave it where somebody will find it." },
        grief = "I keep thinking there's one more stop {name} ought to come back from.",
        fond = "{name} made an old address sound like it still mattered. I try to remember them that way.",
    },
    duelist_clem_sutter = {
        lastWords = { "Take the slow walk home, partner.", "Reckon that's my last draw." },
        grief = "I can't make this sound right without {name} here to call the start.",
        fond = "A bit of noon still belongs to {name}. I don't mind giving it that bit.",
    },
    duchess_hollis_burkett = {
        lastWords = { "Easy now... there's no hurry.", "Look after the small ones when you can." },
        grief = "It feels wrong having to go on with the chores without {name}.",
        fond = "{name} had a way of making patience sound like an ordinary part of the work.",
    },
    party_room12_delbert = {
        lastWords = { "Save a place for the next one through.", "Leave the good song till the end." },
        grief = "I don't want to fill the quiet {name} left. Give it a minute.",
        fond = "{name} could make sharing a chair sound like an invitation to a party.",
    },
    ranger_june_whitlock = {
        lastWords = { "Say the names you remember.", "Check on the little ones... first." },
        grief = "I'd like to hear {name} say one more name. Just one would do.",
        fond = "When I remember {name}, I think a name can make a person look twice.",
    },
    sin_wrath_duane = {
        lastWords = { "That's enough fighting. Give it a rest.", "Save your strength. You'll need it." },
        grief = "I don't know how to talk about {name} in a room that's gone this quiet.",
        fond = "{name} could make telling you to take care of yourself sound like picking a fight.",
    },
    dewey_prentice_hollowell = {
        lastWords = { "If anyone asks... tell them I remembered.", "Leave a little room for the ones still looking." },
        grief = "If anybody asks after {name}, I don't know what to tell them yet.",
        fond = "{name} took a stranger's question seriously. I could stand to do more of that.",
    },
    seer_aunt_velma_crisp = {
        lastWords = { "Don't turn over... the last card.", "Leave a little of tomorrow to tomorrow." },
        grief = "I'd ask {name} what to make of this if she were still here.",
        fond = "When the weather turns, I wonder what {name} would have made of it.",
    },
    fan_corey_biggs = {
        lastWords = { "Finish... the chapter for me.", "Promise the next one gets a decent ending." },
        grief = "I don't want to hear anybody say this was the end of {name}'s story yet.",
        fond = "{name} could make an ordinary day sound worth writing down. I wish we'd done more of that.",
    },
    knight_sir_dwight = {
        lastWords = { "Tell them... I relocated bravely.", "Hold the line a moment. Then see yourselves home." },
        grief = "I wish there were something I could say for {name} that sounded half as brave.",
        fond = "{name} could give an ordinary doorway a title worth defending.",
    },
    trickster_lucky_royce = {
        lastWords = { "No hard feelings... business is business.", "Give the next one a fair chance at the deal." },
        grief = "I keep waiting for {name} to tell me there's a catch. I wish there were.",
        fond = "{name} made you think about the terms before you shook hands. Some of that rubbed off.",
    },
    ["tupelo_boys/member-2"] = {
        lastWords = { "Thank you... very much.", "Leave a little room for the silence after the song." },
        grief = "The quiet feels different without {name}. I can't fill it yet.",
        fond = "A bad note makes me think of {name}. I reckon he'd have let me keep singing.",
    },
    ["rosewood_auxiliary/member-3"] = {
        lastWords = { "Set a place. Somebody might come.", "Keep the good recipes for friends." },
        grief = "I wish I'd stayed long enough to ask {name} another question.",
        fond = "{name} made 'have a seat' sound like you already belonged there.",
    },
    doctor_pest = {
        lastWords = { "That's the end... of my inspection.", "Write a good report for the next one." },
        grief = "I can't bring myself to call this a closed case. Not with {name} gone.",
        fond = "{name} could turn a crack in a wall into a full inspection. I still give the little things a second look.",
    },
    bluegrass_bolt = {
        lastWords = { "Justice... takes a break.", "Take the next watch for me, if you can." },
        grief = "I wish justice had something to say about losing {name}.",
        fond = "{name} could make an ordinary favor sound heroic. It was nice to hear it that way.",
    },
    ["crabtree_sheep_farm/member-1"] = {
        lastWords = { "Count everybody... then count again.", "Leave the gate the way you'd want to find it." },
        grief = "I don't know how to count us now that {name} is gone.",
        fond = "{name} made a count sound like a promise to the people in it.",
    },
    ["crabtree_sheep_farm/member-2"] = {
        lastWords = { "Give the little ones their share first.", "Don't leave the quiet ones behind." },
        grief = "I'd say {name}'s name out loud if I thought I could finish it.",
        fond = "{name} made you remember the quiet ones had a place in the count too.",
    },
    jedediah_cattle_drive = {
        lastWords = { "Louisville... by Sunday, if you can.", "Get everybody in before dark." },
        grief = "I wish there were some road we could take to bring {name} back.",
        fond = "Sunday makes me think of {name}. He could make it sound close from anywhere.",
    },
    gideon_mister_buttons = {
        lastWords = { "Tell them... I'm going on ahead.", "Leave some quiet for whoever's still listening." },
        grief = "I'd give anything to hear {name} explain something I couldn't make sense of.",
        fond = "{name} made the sky seem like something a person could have a conversation with.",
    },
    ["sleeping_it_off/darla_jo"] = {
        lastWords = { "Tell the DJ... five more minutes.", "Play something gentle when it gets quiet." },
        grief = "I'm not ready for the quiet without {name}.",
        fond = "When a song gets to the good part, I think of {name} and try to let it finish.",
    },
    ["sleeping_it_off/kenny_hoskins"] = {
        lastWords = { "Let me sit a minute. You keep going.", "You can skip the introduction next time." },
        grief = "I wish we could give {name} a little more time. I'd give him some of mine.",
        fond = "{name} made me laugh about things I usually lost sleep over.",
    },
    man_in_the_chair = {
        lastWords = { "Count me in... one last time.", "Save a place for the ones that come back." },
        grief = "Leave {name} in the count a little longer. I can't take him out yet.",
        fond = "Some counts come up short forever. Thinking of {name} is a good reason to count anyway.",
    },
    big_chris_rascal = {
        lastWords = { "Keep looking. Good things turn up.", "Give the next one a chance, will you?" },
        grief = "Everything I can think to say about {name} feels too small.",
        fond = "{name} made me look twice at things I'd have thrown away. I'd thank him for that now.",
    },
    tommy_two_lengths = {
        lastWords = { "Down the stretch... two lengths.", "Call the finish straight. That's all." },
        grief = "I can't find a way to call this one for {name}.",
        fond = "{name} could make a short walk sound like a race worth coming out to see.",
    },
    gordon_pettibone = {
        lastWords = { "Rotate... the stores.", "Count it for everybody this time." },
        grief = "I can't think about the number we're down by. I can only think of {name}.",
        fond = "I put the beans before the corn now. That's a little bit of {name} I'll keep.",
    },
    morton_buster = {
        lastWords = { "Morton: You can let the quiet have its turn.", "Morton: I had a good bit for the ending. Give me a minute." },
        grief = "I keep waiting for {name} to say the part that takes the hurt out of it.",
        fond = "{name} could get a laugh out of a long pause. I miss both sides of that conversation.",
    },
    mien_ward = {
        lastWords = { "Play track four... loud.", "Bring it in on four. I'll hear it." },
        grief = "I can't bring myself to fill {name}'s silence yet.",
        fond = "I think of {name} when I count to four. It makes me wish I knew what came next.",
    },
    grinder_berg = {
        lastWords = { "Leave the switch alone... till you know.", "Put a good label on whatever you finish." },
        grief = "{name} ought to be here to tell us what we missed.",
        fond = "{name} could make a loose screw sound worth a whole afternoon. Sometimes it is.",
    },
    pyromaniac_earl_kessler = {
        lastWords = { "Don't burn me... bury me.", "Let it cool... then go." },
        grief = "I don't have anything to say for {name} yet. I can stay here, though.",
        fond = "When I think of {name}, I remember how much care it takes to keep a small fire small.",
    },
    fenced_rescue_otto_bryant = {
        lastWords = { "Check the fence... once more.", "Leave a way out for the next one." },
        grief = "I can't picture making the rounds and passing {name}'s place without him.",
        fond = "A good latch makes me think of {name}. I pull it twice now.",
    },
    garage_rescue_eli_rourke = {
        lastWords = { "Splint first... then brave.", "Slow is a direction. Keep going." },
        grief = "I'd give anything to have {name} tell me we could take it slow.",
        fond = "Listening for the second noise makes me think of {name}. I do that with people now too.",
    },
    survivalist05_mid_storyteller = {
        lastWords = { "Keep... the ending.", "Sit a little longer if there's time." },
        grief = "Nobody tell a story yet. I can't hear one without {name}.",
        fond = "{name} would tell this better. Sit closer. I'll try anyway.",
    },
    radio_rescue_nate_duvall = {
        lastWords = { "Water... the others first.", "Before you go... take a drink." },
        grief = "I wish I had something I could bring {name} that would help now.",
        fond = "I think of {name} when I check how much water we've got. I remember to tell the next person.",
    },
    window_smoker_mara_voss = {
        lastWords = { "Tell my sister... yes.", "Give the next person a chance to answer." },
        grief = "I'd open a window for {name} if I knew which way to look.",
        fond = "{name} would have made us argue about this. I miss the arguing.",
    },
    radio_preacher_dwayne = {
        lastWords = { "That was... the last tape.", "Keep a light on. Somebody may be listening." },
        grief = "I can't read aloud yet. I keep waiting to hear {name}.",
        fond = "Reading slowly makes me think of {name}. The quiet parts sound better that way.",
    },
    gunshop_bob_kenley = {
        lastWords = { "If you see Emma... tell her I thought of her.", "Check the bolt. Give it one more pull." },
        grief = "I keep waiting for {name} to tell us the door caught wrong.",
        fond = "I check the bolt twice now. That little habit is what I kept from {name}.",
    },
    forest_soldier_hatcher = {
        lastWords = { "Hatcher... out.", "Keep it short. Tell them what you know." },
        grief = "I don't know how to give a report that ends with losing {name}.",
        fond = "Dusk makes me think of {name}. Short and true, the way a report should be.",
    },
    jogger_denny_ruckle = {
        lastWords = { "Huh. So this is... stopping.", "Tell Karen... I was nearly home." },
        grief = "I keep looking down the road for {name}. He was always just about to come around the corner.",
        fond = "I took the stairs two at a time today and thought of {name}. He'd have taken three.",
    },
}

local dayMs = 86400000
local pools = {}

function Farewells.lastWords(state)
    if type(state) ~= "table" or state.recruited ~= true then return nil end
    local profile = profiles[state.folk]
    if profile and SC.FolkIdentity.known(state.folk) then return profile.lastWords end
end

local function poolFor(folk, phase, text)
    local topic = "recall.folk_memorial." .. string.gsub(folk, "/", ".") .. "." .. phase
    local pool = pools[topic]
    if not pool then
        pool = { topic = topic, packets = { {
            id = topic, scene = topic, ideaId = topic, shape = "memorial",
            voiceWeights = { common = 1 },
            requires = { "known", "direct", "death", "has_name" },
            asserts = { "observed_or_told_loss" },
            variants = { { id = "1", text = text, clean = text } },
        } } }
        pools[topic] = pool
    end
    return pool
end

function Farewells.memorialPool(row, context, actor)
    local evidence = context and context.evidence
    if not evidence or not evidence.known or not evidence.direct or not evidence.death
        or not evidence.has_name or type(row) ~= "table" or row.factsQuarantined
        or (row.kind ~= "companion_died" and row.kind ~= "companion_death")
        or row.outcome ~= "died" or type(row.sourceId) ~= "string"
        or row.sourceId == "" or row.sourceId ~= row.targetId then return nil end
    local folk = row.subjectFolk
    local profile = profiles[folk]
    if not profile or not SC.FolkIdentity.known(folk) then return nil end
    local at = tonumber(row.at)
    if not at or at < 0 then return nil end
    local age = SC.LifeEvents.now() - at
    if age ~= age or age < 0 or age == math.huge then return nil end
    local phase
    if age < 3 * dayMs then phase = "grief"
    elseif age >= 7 * dayMs then phase = "fond"
    else return nil end
    local pool = poolFor(folk, phase, profile[phase])
    local lines = SC.DiaryText.spokenCandidates(context, pool.packets)
    local first = lines[1]
    if not first or actor and SC.VoiceMemory and SC.VoiceMemory.count(actor, first[1]) > 0 then
        return nil
    end
    return pool
end

return Farewells
