-- SPDX-License-Identifier: MIT
LivingFellows=LivingFellows or {}
local SC=LivingFellows
local R={catalogs={},pools={}} SC.RecallLines=R
local function pool(id,requires,asserts,lines)
    local topic="recall."..id
    local variants,display={},{}
    for n,line in ipairs(lines) do
        variants[#variants+1]={id=tostring(n),text=line,clean=line}
        display[#display+1]={line,clean=line}
    end
    local packets={{id=topic,scene=topic,ideaId=topic,shape="spoken_memory",
        voiceWeights={common=1},requires=requires,asserts=asserts,variants=variants}}
    R.pools[id]={topic=topic,packets=packets} R.catalogs[#R.catalogs+1]=packets
    if SC.Dialogue then SC.Dialogue.define(topic,{common=display}, "RecallLines") end
end
pool("escape",{"known","direct","close_call","has_place","has_when"},{"known_escape_place_date"},{
    "I remember the close call at {place}, {when}. A quiet seat means more after that.",
    "That close call at {place}, {when}, still comes back when things go quiet.",
    "{place}, {when}. Getting through that close call wasn't something I'd take for granted.",
    "I keep a little room in my head for the close call at {place}, {when}. A reminder to be careful.",
    "After that escape at {place}, {when}, I appreciate a plain evening.",
    "I can still place that close call: {place}, {when}. I'd prefer fewer like it.",
    "{place}, {when}. An escape I'd rather remember than repeat.",
    "That narrow escape at {place}, {when}, makes ordinary worries feel smaller.",
})
pool("counted_fight",{"known","direct","fight","has_place","has_when","has_count","has_weapon","has_name"},
    {"credited_kills","recorded_weapon_place_date"},{
    "{who} accounted for {count} of them at {place}, {when}, with {weapon}.",
    "The count at {place}, {when}, was {count}. {who}, using {weapon}. That's the plain version.",
    "{who} brought down {count} at {place}, {when}, with {weapon}. I don't need a taller story.",
    "{count} at {place}, {when}. {who} used {weapon}; the number doesn't need polishing.",
    "I remember the count: {count}. {name}, {weapon}, {place}, {when}.",
    "The memory is specific enough: {name}, {count} of them, {weapon}, at {place}, {when}.",
    "{place}, {when}: {who} dealt with {count}, using {weapon}. Enough for one story.",
    "No extra bodies for effect. {who} accounted for {count} with {weapon} at {place}, {when}.",
})
pool("fight_plain",{"known","direct","fight","has_count","has_place","has_when","has_name"},{"confirmed_kill_count_place_date"},{
    "{who} accounted for {count} of them {when}, {place}. That's the number I remember.",
    "The count was {count}: {name}, {when}, {place}. No need to add to it.",
    "{when}, {place}, {who} brought down {count}. The plain story is enough.",
    "{count} of them, {name}, {place}, {when}. I like keeping the actual details.",
    "I remember the tally from {place}, {when}: {count}, down to {by}.",
    "{who} dealt with {count}, {place}, {when}. I don't want a larger number for effect.",
    "{place}, {when}. {who} accounted for {count}. We can leave the count alone.",
    "The number at {place}, {when}, was {count}, down to {by}. I remember that much clearly."})
pool("cover",{"known","direct","player_close_call","covered","has_you","has_place","has_when"},{"accepted_cover_during_player_release"},{
    "There was cover while {you} got free at {place}, {when}. I remember that.",
    "{place}, {when}. {you} got free with cover. A memory worth keeping straight.",
    "I remember {you} getting clear at {place}, {when}, while cover was given.",
    "{you} got free at {place}, {when}. There was cover; I won't turn it into a fairy tale.",
    "That moment at {place}, {when}: cover, then {you} getting free.",
    "I think of {place}, {when}, and {you} making it clear under cover.",
    "{you} got out with cover at {place}, {when}. That's enough of a story.",
    "At {place}, {when}, {you} got free while there was cover. I remember both parts.",
})
pool("player_free",{"known","direct","player_close_call","has_you","has_place","has_when"},{"observed_player_restriction_release"},{
    "I remember {you} getting free at {place}, {when}. I don't need to add anything to that.",
    "{place}, {when}. {you} got clear. A small sentence for a large relief.",
    "That close call with {you} at {place}, {when}, stays with me.",
    "{you} got free at {place}, {when}. I'd rather remember that than imagine another ending.",
    "I think about {place}, {when}, and {you} getting clear again.",
    "The part I keep from {place}, {when}, is {you} getting free.",
    "That moment with {you} at {place}, {when}, reminds me to keep close.",
    "I remember the close call at {place}, {when}. {you} got clear; that's the important part.",
})
pool("death",{"known","direct","death","has_name","has_when"},{"known_named_death_date"},{
    "I remember losing {name}, {when}. Some quiet moments still belong to that loss.",
    "{name}, lost {when}. I don't want the name to fade into a number.",
    "We lost {name}, {when}. Saying it still takes a little time.",
    "I keep thinking of {name}. {when} doesn't feel very far away when I do.",
    "The loss of {name}, {when}, is part of what this place means to me now.",
    "I remember {name}, and the loss {when}. I don't need a better way to phrase it.",
    "{name} died {when}. I'd like to leave room for the person, not just the end.",
    "When things settle, I find myself remembering {name}, lost {when}.",
})
pool("homecoming",{"known","direct","homecoming","has_place","has_when"},{"actual_expedition_return_place_date"},{
    "I remember that expedition coming home to {place}, {when}. A return is worth remembering.",
    "{place}, {when}: the expedition came home. I like a story that reaches home.",
    "That return to {place}, {when}, belongs among the memories worth keeping.",
    "The expedition got back to {place}, {when}. I still like hearing the word 'back'.",
    "I think of the homecoming at {place}, {when}. A little less road in the world for a moment.",
    "{when}, at {place}, the expedition returned. That's the part I want to keep.",
    "I remember the return to {place}, {when}. Nothing grand needed adding.",
    "The expedition came home at {place}, {when}. A useful reminder of what the trip was for.",
})
pool("haul",{"known","direct","homecoming","verified_haul","has_count","has_place","has_when"},{"verified_returned_item_count"},{
    "That expedition returned {count} items at {place}, {when}. Actual supplies, not promises.",
    "{count} items came back from that expedition at {place}, {when}. I remember the real haul.",
    "The haul was {count} items, at {place}, {when}. A useful number to remember.",
    "{place}, {when}: {count} items returned with the expedition. That's the count we could keep.",
    "I remember the expedition haul at {place}, {when}. {count} items made it back.",
    "The expedition returned {count} items to {place}, {when}. I prefer that kind of arithmetic.",
    "{count} things actually returned at {place}, {when}. The expedition gave us something concrete.",
    "At {place}, {when}, that expedition's returned haul was {count} items. No imaginary extras.",
})
pool("alarm",{"known","direct","alarm","all_clear","has_place","has_when"},{"fought_off_alarm_place_date"},{
    "I remember the alarm at {place}, {when}, and being able to call it clear afterwards.",
    "{place}, {when}. That alarm is a sound I don't need repeated.",
    "The alarm at {place}, {when}, ended. I try to remember the ending as well as the noise.",
    "I think of that alarm at {place}, {when}. Quiet seemed valuable afterwards.",
    "{when}, at {place}, we got through the alarm. I can still place the sound.",
    "That fought-off alarm at {place}, {when}, earned a place in my memory.",
    "The alarm at {place}, {when}, is one reason I appreciate an ordinary noise.",
    "I remember {place}, {when}: the alarm, then the all clear.",
})
pool("camp_night",{"known","direct","camp_night","has_place","has_when"},{"recorded_first_camp_night"},{
    "That first night at {place}, {when}. A place starts meaning something when it has a night behind it.",
    "I remember the first camp night at {place}, {when}. It gave the days a beginning here.",
    "{place}, {when}: our first camp night. I like having that small landmark.",
    "The first night at {place} was {when}. It's part of how I count this place as home.",
    "I keep the first camp night at {place}, {when}, separate from all the nights since.",
    "{when}, at {place}, that first camp night became something to remember.",
    "The first camp night at {place}, {when}, still feels like a little boundary in my life.",
    "I remember {place}, {when}, as the first camp night here. A modest beginning.",
})
pool("meeting",{"known","direct","meeting","has_name","has_when"},{"actual_first_meeting"},{
    "I remember meeting {name}, {when}. A stranger becoming a familiar face starts somewhere.",
    "{name}, {when}. That was the first meeting; now the name feels ordinary to say.",
    "I keep the first meeting with {name}, {when}, among the small beginnings.",
    "I remember when {name} was still a new face, {when}.",
    "That first hello with {name} was {when}. A little thing with a long shadow.",
    "Meeting {name}, {when}, gave me another name to remember.",
    "{when}, I met {name}. I like remembering people before they were familiar.",
    "The first meeting with {name}, {when}, belongs in the story too."})
pool("recruitment",{"known","direct","recruitment","has_when"},{"actual_recruitment"},{
    "I remember joining up, {when}. Choosing company still seems worth remembering.",
    "Joining this group, {when}, gave the road a different shape for me.",
    "{when}, I joined. I keep that decision among the ones I can still call mine.",
    "I remember being recruited, {when}. A plain invitation can carry a lot.",
    "That decision to join, {when}, is a beginning I haven't forgotten.",
    "I joined {when}. It's a small date beside some things, but it matters to me.",
    "I remember choosing to come along, {when}. Company was part of the reason.",
    "{when}, I became part of this group. I like keeping track of that."})
pool("burial",{"known","direct","burial","has_place","has_when"},{"verified_closed_grave"},{
    "I remember the burial at {place}, {when}. It deserved the time we gave it.",
    "The burial at {place} was {when}. I don't want that care to disappear into the days.",
    "{place}, {when}. That burial is a quiet part of the story.",
    "I remember the burial at {place}, {when}, without needing to make a speech about it.",
    "That burial at {place}, {when}, still asks for a gentle sort of quiet.",
    "{when}, at {place}, we had that burial. Some work deserves remembering softly.",
    "The burial at {place}, {when}, belongs among the things we took care with.",
    "I keep the burial at {place}, {when}, in mind when the days begin to blur."})
pool("milestone",{"known","direct","milestone","has_count","has_when"},{"actual_world_day_milestone"},{
    "Day {count}, {when}. It was worth noticing that the days were still adding up.",
    "I remember marking day {count}, {when}. A number can mean more than arithmetic.",
    "{when}, day {count} came round. We could still count another day.",
    "Day {count} was {when}. I like keeping a few ordinary dates among the hard ones.",
    "I remember day {count}, {when}. A small place to stop the days blurring together.",
    "That day {count} milestone, {when}, deserved a place in the memory.",
    "{when}, we reached day {count}. Nothing needs adding to the number.",
    "I keep day {count}, {when}, as a little mark on the road through all this."})
pool("bite",{"known","direct","observed_bite","has_name","has_when"},{"witnessed_bite_only"},{
    "I remember {name}'s bite, {when}. It's a hard memory to carry without turning it into a verdict.",
    "That bite involving {name}, {when}, still calls for care in how we speak.",
    "{name} was bitten {when}. I remember the wound, not an answer to every question after it.",
    "I remember the bite {name} suffered, {when}. Fear shouldn't erase the person.",
    "The bite involving {name}, {when}, is something I know about. I won't invent the rest.",
    "I keep {name}'s bite, {when}, separate from guesses about what came next.",
    "{when}, {name} was bitten. I remember why we needed to be careful and decent.",
    "I remember that bite involving {name}, {when}. I don't need to add rumours to it."})
pool("heard",{"known","heard","has_heard_from","has_summary","has_when"},{"on_screen_told_by_receipt"},{
    "{heard_from} told me about {summary}. It happened {when}; I wasn't there myself.",
    "I heard about {summary} from {heard_from}. It happened {when}; I'm keeping the source with the story.",
    "{summary} happened {when}. That's a story {heard_from} told me, not one I witnessed.",
    "I remember {heard_from} telling me about {summary}, which happened {when}.",
    "What I know of {summary} came from {heard_from}. The event was {when}.",
    "{heard_from} gave me the account of {summary}. It happened {when}; I won't pretend I saw it.",
    "I wasn't there for {summary}, which happened {when}. {heard_from} told me afterwards.",
    "That account of {summary} came from {heard_from}. It happened {when}; I remember who said it.",
})
pool("heard_undated",{"known","heard","has_heard_from","has_summary"},{"on_screen_told_by_without_invented_date"},{
    "{heard_from} told me about {summary}. I wasn't given a date, and I wasn't there myself.",
    "What I know of {summary} came from {heard_from}. I'm keeping the source with the story.",
    "I heard about {summary} from {heard_from}. I don't know more than I was told.",
    "{heard_from} gave me the account of {summary}. I won't pretend I witnessed it."})
local detailLines={
    agree="{who} was there. That's another part of the plain story.",
    tease="{who} was there. Don't add a second copy for dramatic effect.",
    pushback="{who} was there. Let's keep the rest separate from guessing.",
    comfort="{who} was there. We can remember the people without rushing it.",
    deflect="{who} was there. That's the detail I can add.",
}
for tag,line in pairs(detailLines) do
    pool("detail_"..tag,{"known","direct","has_source","source_present"},{"observed_named_participant"},{line})
end
-- The first line takes a place only when the join receipt recorded one.
local folkJoins = {
    duelist_clem_sutter = {
        "I remember {place}, {when}. For once I figured two standing together beat ten paces apart.",
        "I joined {when}. Best result I ever got without making anybody draw.",
        "There wasn't a scorecard when I signed on {when}. I managed to live with that.",
    },
    duchess_hollis_burkett = {
        "I remember {place}, {when}. Choosing where to stick is like judging stock. Look steady, look twice.",
        "I came along {when}. I was looking for steady hands. I'm still fond of those.",
        "I decided {when}. If you mean to tend something, you show up again tomorrow.",
    },
    forest_soldier_hatcher = {
        "I remember {place}, {when}. New assignment, fewer badges. Same rule about counting heads.",
        "I signed on {when}. A short roster's a reason to learn the names fast.",
        "I joined up {when}. I can still mark that change of watch in my head.",
    },
    milli_tea_and_trouble = {
        "I remember {place}, {when}. I decided there might be room for one more chair.",
        "I came with you {when}. You can tell a lot about people by whether they leave a seat open.",
        "I joined {when}. It seemed silly to save all my good manners for an empty room.",
    },
    morton_buster = {
        "I remember {place}, {when}. That was a change of company I didn't have to rehearse.",
        "I joined {when}. There are audiences you don't have to win over before you sit down.",
        "I joined the company {when}. Funny how much easier it is to find a chair than a stage.",
    },
    doctor_pest = {
        "I remember {place}, {when}. A coalition, I called it in my head. Important to have a title.",
        "I entered into our alliance {when}. It sounded considerably grander in my head.",
        "I signed on {when}. Some of my better plans are embarrassingly straightforward.",
    },
    bluegrass_bolt = {
        "I remember {place}, {when}. Justice became a team concern. The paperwork remains informal.",
        "I joined {when}. It's easier to check both directions with a partner.",
        "I decided {when}. Every good patrol starts with agreeing who's coming back.",
    },
    loretta_ten_and_two = {
        "I remember {place}, {when}. That's when this became a two-person trip in my head.",
        "I came with you {when}. I don't mind the unknown road if somebody's reading the other side.",
        "I joined {when}. One gentle turn can put you on a whole different road.",
    },
    checkpoint_deputy_rhonda = {
        "I remember {place}, {when}. No form for joining up, so I kept the particulars myself.",
        "I joined {when}. If I had a report to file, that's the time I'd put down.",
        "I took my place in the group {when}. An agreement works better when people know they'll see you again.",
    },
    ringmaster_rusty_pell = {
        "I remember {place}, {when}. Joining a company again felt like hearing the first cue.",
        "I joined {when}. Every company has a moment when it stops being a row of strangers.",
        "I took the offer {when}. It's a rare entrance you only make once.",
    },
    postman_virgil_toombs = {
        "I remember {place}, {when}. Put a new stop on my route that day.",
        "I joined up {when}. It put an address at the end of the day again.",
        "I came along {when}. A change of address doesn't make you less responsible for where you turn up.",
    },
    party_room12_delbert = {
        "I remember {place}, {when}. A change of company beats another evening listening to a wall.",
        "I joined {when}. I'd been acting like the evening could go on forever. It was all right to leave.",
        "I came along {when}. A man can have enough of being the last one at his own party.",
    },
    ranger_june_whitlock = {
        "I remember {place}, {when}. Leaving a familiar trail was the part that took the thinking.",
        "I joined {when}. That's a fork in the trail I can still point to.",
        "I came along {when}. Somebody ought to know your route even if you know the woods.",
    },
    sin_wrath_duane = {
        "I remember {place}, {when}. First time in a while I wanted a corner somebody else could stand in.",
        "I joined {when}. Turns out having somebody in your corner does change a fight.",
        "I came with you {when}. Some decisions you can make plain without having to square up over them.",
    },
    dewey_prentice_hollowell = {
        "I remember {place}, {when}. There was room to take my own next step, so I took it.",
        "I joined {when}. The hard thing about going on is that you do eventually have to go.",
        "I came along {when}. I still think about how strange a simple yes felt.",
    },
    seer_aunt_velma_crisp = {
        "I remember {place}, {when}. An open hand can tell you more than a fancy spread.",
        "I joined {when}. There's no card that can do the deciding for you.",
        "I came with you {when}. Call it a judgment, honey. I don't have to call it a prophecy.",
    },
    fan_corey_biggs = {
        "I remember {place}, {when}. That's one change of chapter I wouldn't start halfway through.",
        "I joined {when}. I'd put that date in the margin even if I forgot the page number.",
        "I came along {when}. A person finds a different story once he's in it.",
    },
    knight_sir_dwight = {
        "I remember {place}, {when}. A fellow needs someone to answer to besides his own grand title.",
        "I took my place {when}. I thought it a proper undertaking. I still do.",
        "I joined {when}. A small company can have a code if everybody bothers to keep it.",
    },
    trickster_lucky_royce = {
        "I remember {place}, {when}. A partnership I could take without doing the sums twice.",
        "I joined {when}. Sometimes a fair offer saves you an awful lot of cleverness.",
        "I came along {when}. I reckoned company was worth the trouble. Put that one in the good column.",
    },
    ["tupelo_boys/member-2"] = {
        "I remember {place}, {when}. Changing the company changes what you can do with the same old song.",
        "I joined {when}. First night with a new crowd is always the part you remember.",
        "I came along {when}. I'm glad I didn't wait for somebody to announce me.",
    },
    ["rosewood_auxiliary/member-3"] = {
        "I remember {place}, {when}. There was room to lend a hand, so I made up my mind.",
        "I joined {when}. I've seen a lot of busy hands do better once they work together.",
        "I decided {when}. When you've got something to give, you ought to get it where it'll do some good.",
    },
    ["crabtree_sheep_farm/member-1"] = {
        "I remember {place}, {when}. I looked where I was headed and made my own mind up.",
        "I came along {when}. Staying put's a choice too. I figured I'd already made that one enough.",
        "I joined {when}. A man can give a straight answer without standing there all day worrying it.",
    },
    ["crabtree_sheep_farm/member-2"] = {
        "I remember {place}, {when}. For me that was more than a walk to the next fence.",
        "I came along {when}. I took the time to think about what I was leaving.",
        "I joined {when}. I remember deciding it was all right to want a place of my own.",
    },
    jedediah_cattle_drive = {
        "I remember {place}, {when}. There's a time for minding the old herd and a time to change pasture.",
        "I joined {when}. A change of country never made a man any less himself.",
        "I came along {when}. A road goes a shade easier with somebody else watching the weather.",
    },
    gideon_mister_buttons = {
        "I remember {place}, {when}. That was a chance to say yes without talking myself out of it.",
        "I joined {when}. I got farther once I quit counting all the ways I might say no.",
        "I came along {when}. There's some comfort in hearing somebody else move around in the morning.",
    },
    ["sleeping_it_off/darla_jo"] = {
        "I remember {place}, {when}. I knew my choice better once I heard myself say yes.",
        "I joined {when}. Some days you remember clear as anything, even when you'd rather forget the rest.",
        "I came along {when}. I was ready to see something different when I opened my eyes.",
    },
    ["sleeping_it_off/kenny_hoskins"] = {
        "I remember {place}, {when}. I figured I could sleep on the question forever and still have to answer.",
        "I joined {when}. There's only so long a man can call staying still a plan.",
        "I came along {when}. Once I made up my mind, there wasn't a lot left to talk around.",
    },
    man_in_the_chair = {
        "I remember {place}, {when}. That's when I figured I could get used to another seat.",
        "I joined {when}. I like a place to sit, but it helps if there's somebody worth sitting with.",
        "I came along {when}. Getting up is usually the hard part. After that you just go.",
    },
    big_chris_rascal = {
        "I remember {place}, {when}. I'd have called it a good find even if I'd come away empty-handed.",
        "I joined {when}. Some things are worth taking a second look at, especially if it's people.",
        "I came along {when}. A fellow can sort through a lot of rubbish before he runs into good company.",
    },
    tommy_two_lengths = {
        "I remember {place}, {when}. I still think of it as the start, not how I finished.",
        "I joined {when}. It was a start that didn't need a bell.",
        "I came along {when}. For once I didn't care who got to the next stretch first.",
    },
    gordon_pettibone = {
        "I remember {place}, {when}. I put a little less faith in doors and a little more in people.",
        "I joined {when}. It takes some practice to call somebody else part of the arrangement.",
        "I came with you {when}. You can count everything on your shelves and still be missing somebody.",
    },
    mien_ward = {
        "I remember {place}, {when}. That's where I stopped thinking this was a solo.",
        "I joined {when}. You won't hear the whole piece if you keep playing over everybody.",
        "I came along {when}. Takes good company to make me listen for anything besides the loud part.",
    },
    grinder_berg = {
        "I remember {place}, {when}. You can put a crew together without making a speech over the intercom.",
        "I joined {when}. I prefer knowing somebody will come back to check the other end of the job.",
        "I came along {when}. I reckon it's sensible to have somebody who can tell when you've gone quiet.",
    },
    pyromaniac_earl_kessler = {
        "I remember {place}, {when}. Thought I'd give keeping company a fair chance before I went wandering again.",
        "I joined {when}. Took me a minute to believe a steady spot wasn't the same as being stuck.",
        "I came along {when}. Funny how one quiet decision can stick longer than all the loud ones.",
    },
    fenced_rescue_otto_bryant = {
        "I remember {place}, {when}. Having a choice of where I went next stayed with me.",
        "I joined {when}. I remember how much it meant to be the one doing the choosing.",
        "I came along {when}. It was good to think about a destination again.",
    },
    garage_rescue_eli_rourke = {
        "I remember {place}, {when}. That was a job I'd have signed for with no idea how long it'd take.",
        "I joined {when}. It was one of the easier decisions, once I quit looking for a catch.",
        "I came along {when}. I like keeping company with people who give you room to get your feet set.",
    },
    survivalist05_mid_storyteller = {
        "I remember {place}, {when}. Some days you don't have to tidy the story to make it worth telling.",
        "I joined {when}. Keeping an ending open is easier once there's somebody to tell it to.",
        "I came along {when}. A quiet beginning's a good one. You can hear what happens after.",
    },
    radio_rescue_nate_duvall = {
        "I remember {place}, {when}. A decision that sounded better in person than it ever would over the air.",
        "I joined up {when}. It was a relief to stop thinking in terms of who might come through.",
        "I came along {when}. It's a good thing to know who's supposed to answer.",
    },
    window_smoker_mara_voss = {
        "I remember {place}, {when}. It took me longer to make up my mind than to say it.",
        "I joined {when}. You can take an idea apart all day and still have to live with your answer.",
        "I came with you {when}. The interesting thing about doubt is it doesn't make every choice a bad one.",
    },
    radio_preacher_dwayne = {
        "I remember {place}, {when}. I made a plain promise, the sort that asks you to turn up again.",
        "I joined {when}. The company mattered to me before I had words ready for it.",
        "I came along {when}. I've said plenty over a microphone. The quiet decisions have held up better.",
    },
    gunshop_bob_kenley = {
        "I remember {place}, {when}. I finally made a decision that didn't need an entry in a till.",
        "I joined {when}. It was pleasant to get to the end of a conversation without making change.",
        "I came along {when}. I'd spent enough time on my side of a counter.",
    },
    jogger_denny_ruckle = {
        "I remember {place}, {when}. First time in ages I stopped and my legs didn't argue.",
        "I joined {when}. I'd forgotten that running toward somebody is also an option.",
        "I came along {when}. I told myself it was one lap. I'm still on it.",
    },
}
R.folkJoins = {}
for folk, lines in pairs(folkJoins) do
    local topic = "recall.folk_joined." .. folk
    local packets = {
        { id = topic .. ".placed", scene = topic, ideaId = topic .. ".placed", shape = "spoken_memory",
            voiceWeights = { common = 1 }, requires = { "known", "direct", "folk_joined", "has_when", "has_place" },
            asserts = { "actual_folk_join_place_date" }, variants = { { id = "1", text = lines[1], clean = lines[1] } } },
        { id = topic .. ".dated", scene = topic, ideaId = topic .. ".dated", shape = "spoken_memory",
            voiceWeights = { common = 1 }, requires = { "known", "direct", "folk_joined", "has_when" },
            asserts = { "actual_folk_join_date" }, variants = {
                { id = "1", text = lines[2], clean = lines[2] },
                { id = "2", text = lines[3], clean = lines[3] },
            } },
    }
    R.folkJoins[folk] = { topic = topic, packets = packets }
end

return R
