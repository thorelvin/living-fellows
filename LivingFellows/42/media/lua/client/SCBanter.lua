-- SPDX-License-Identifier: MIT

-- Party banter and small social encounters. Most lines are speech-only; camp
-- conversations and first meetings briefly use SC.Positioning so both people
-- face one another without taking over ordinary movement for long. Cooldowns
-- keep the moments from piling up:
--   * a rare cause-specific explanation when combat decides to withdraw,
--   * a deadpan distraction shout when a companion is surrounded or held by a
--     grab (or a taunt when an ally is grabbed nearby),
--   * a joke when the player has stood still for a few minutes,
--   * a remark the first time the party walks into a notable room type,
--   * a one-time hello when a companion meets a calm new survivor,
--   * a short two-person conversation while residents are idle at camp.
-- Every line goes through SC.Dialogue in the speaker's own voice.

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Dialogue and type(require) == "function" then pcall(require, "SCDialogue") end

SC.Banter = SC.Banter or {}
local Banter = SC.Banter

local function U() return SC.GameplayUtil end

-- Live Mod Options affect only the start of optional chatter. A conversation
-- already in progress, a direct greeting, and urgent speech keep their timing.
function Banter.chatterMultiplier()
    local options = SC.UserOptions
    if type(options) ~= "table" or type(options.get) ~= "function" then return 1 end
    local ok, level = pcall(options.get, "chatter")
    if not ok then return 1 end
    if level == "less" then return 2 end
    if level == "rare" then return 4 end
    return 1
end

local function scaledChatterGap(gap)
    return math.max(0, gap) * Banter.chatterMultiplier()
end

-- ---------------------------------------------------------------------------
-- Lines
-- ---------------------------------------------------------------------------

local POOLS = {
    ["banter.interior.dread"] = {
        common = {
            "Did you hear that? Something in here does not feel right.",
            "That sound is getting under my skin.",
            "I know you are calm, but this place is making me nervous.",
            "There is something in these walls. I can feel it.",
            "This room has the atmosphere of a sealed coffin.",
            "The quiet in here is listening back.",
            "I'd like to leave before this feeling gets a name.",
            { "This room feels wrong as hell. Watch those corners.", clean = "This room feels wrong as heck. Watch those corners." },
        },
        brave = { "I heard it. I am fine. Mostly.",
            "Room's trying to scare me. It can get in line." },
        cautious = { "That noise came from inside. We should check our way out.",
            "I counted the doors twice. I'd feel better near one." },
        caring = { "Tell me you heard that too.",
            "Stay close. This place makes me worry about all of us." },
        practical = { "Unidentified sound, close by. Stay alert.",
            "No visible threat. The room still warrants another sweep." },
        stressed = { "There! Again. You heard that, right?" },
    },
    ["banter.interior.panic_onset"] = {
        common = {
            "I need a second. I cannot get my breathing right.",
            "This is too close. I am starting to lose it.",
            "My hands are shaking. Give me a moment.",
            "I am panicking. I know it. Just stay near me.",
            "My chest thinks we're already dead. Give me a second.",
            "I can't hear the room over my own heartbeat.",
            { "Shit. My hands won't listen. Stay close while I breathe.", clean = "Crap. My hands won't listen. Stay close while I breathe." },
            "I know where the door is. My legs haven't got the message.",
        },
        brave = { "I can do this. I just need one breath.",
            "I'm scared. Fine. I'm still here. Let me settle." },
        cautious = { "We need space. Now. I cannot think in this crowd.",
            "Everything feels like a trap. I need the door in sight." },
        caring = { "Stay where I can see you, please.",
            "Talk to me a moment. Your voice helps me stay here." },
        practical = { "Panic is setting in. I need a clean exit.",
            "Hands unsteady, breathing too fast. Pausing until both settle." },
        stressed = { "I cannot breathe. I cannot breathe." },
    },
    ["banter.interior.panic_recovery"] = {
        common = {
            "All right. I have my breathing back.",
            "I am steady again. Sorry about that.",
            "The shaking stopped. I can think now.",
            "I am okay. Not good, but okay.",
            "Pulse is slowing. My chest has cancelled the funeral.",
            "I can hear things besides my heartbeat again.",
            "Got my hands back. They were on leave without asking.",
            { "Hell of a minute. I'm back with you now.", clean = "Heck of a minute. I'm back with you now." },
        },
        brave = { "Back in control. Let us keep moving.",
            "Fear had its turn. My turn now." },
        cautious = { "Better. I still want an exit close.",
            "I can judge the gaps again. Let's keep one open." },
        caring = { "Thank you for staying close. I am all right now.",
            "You stayed. That helped more than you probably know." },
        practical = { "Okay. I can think straight again.",
            "Grip steady. Breathing controlled. Ready to continue." },
    },
    ["banter.interior.nicotine"] = {
        common = {
            "I could really use a cigarette right now.",
            "If you see a pack, remember me. This is getting rough.",
            "I hate to ask, but have you seen any cigarettes?",
            "The nicotine is wearing off. I am getting twitchy.",
            "My nerves keep asking for a cigarette. Persistent little clerks.",
            "I'd trade a week's bad television for one smoke.",
            { "Damn craving picked a fine time to get loud.", clean = "Darn craving picked a fine time to get loud." },
            "My nerves have reduced the whole apocalypse to one cigarette.",
        },
        brave = { "I can face the dead. Apparently quitting is harder.",
            "Teeth, blood, apocalypse. Somehow the cigarette's what I miss." },
        cautious = { "Keep an eye out for cigarettes, if it is safe.",
            "A smoke can wait. Keep an eye on the next counter." },
        caring = { "Sorry. I know we have bigger problems. I just need a smoke.",
            "If we find cigarettes, save me one. I'll share the rest." },
        practical = { "If you find cigarettes, save me one.",
            "I'm getting twitchy. Let me know if you find cigarettes." },
        stressed = { "I need a cigarette. Badly." },
    },
    ["banter.crowd.yield"] = {
        common = {
            "Get out of my way, %1.",
            "Coming through, %1.",
            "%1, give me a little room.",
            "Move over, %1. I need through.",
            "Excuse me, %1. Let me past.",
        },
        brave = { "Make a hole, %1. Coming through." },
        cautious = { "%1, could you step aside? Just for a second." },
        caring = { "Sorry, %1. Can I squeeze past?" },
        practical = { "%1, clear the path, please." },
        stressed = { "%1! Move!" },
    },
    ["banter.camp.open"] = {
        common = {
            "%1, you holding up all right?",
            "Quiet minute. How are you doing, %1?",
            "%1, tell me something that is not about zombies.",
            "You know, %1, this almost feels like a normal evening.",
            "%1, what is the first thing you would do if this ended tomorrow?",
            "I keep forgetting what ordinary conversation sounds like. Help me out, %1.",
            "%1, sit with me a minute. The work can wait that long.",
            "Long day, %1. At least we made it back together.",
        },
        brave = { "%1, when this is over, I am buying the first round." },
        cautious = { "Doors are shut, windows are clear. We can breathe for a minute, %1." },
        caring = { "%1, you have been quiet. I wanted to make sure you are okay." },
        practical = { "Supplies are counted and the place is standing. How are you, %1?" },
    },
    ["banter.camp.reply"] = {
        common = {
            "Still here. That counts for a lot, %1.",
            "Ask me again after coffee, %1. Real coffee.",
            "I miss terrible television. There, no zombies in that sentence.",
            "For a minute, it almost does feel normal.",
            "If this ends tomorrow, I sleep until next week.",
            "We could talk about the old days. I miss complaining about TV.",
            "I can sit a minute. It's good to hear your voice.",
            "We made it back. I will take that victory, %1.",
        },
        brave = { "Doing fine, %1. The dead should be worried about us." },
        cautious = { "I will feel better after one more check of the windows." },
        caring = { "I am all right. You can lean on me too, you know." },
        practical = { "Fed, dry, and breathing. That is a good day now." },
    },
    ["banter.shelter.open"] = {
        common = {
            "%1, did you hear anything outside?",
            "This room is quiet enough to talk. How are you holding up, %1?",
            "%1, remind me what we're doing after we get home.",
            "You have been quiet, %1. Want some company?",
            "We have a minute before moving on. What is on your mind, %1?",
        },
        cautious = { "%1, keep your voice low. I think this place is clear." },
        caring = { "You look tired, %1. Talk to me." },
        practical = { "%1, take a breath. We can check the next room together." },
    },
    ["banter.shelter.reply"] = {
        common = {
            "Nothing outside yet. I'll keep listening, %1.",
            "I'm all right. It helps to hear another voice.",
            "After this? A locked door, a hot meal, and an hour asleep.",
            "Company sounds good. Just for a minute.",
            "I was thinking about the people we left behind. Let's keep moving soon.",
        },
        cautious = { "Quiet so far. I'd still watch the windows." },
        caring = { "I'm tired, but I'm glad you're here, %1." },
        practical = { "One room at a time. We'll manage." },
    },
    ["banter.meeting.hello"] = {
        common = {
            "Hey there. I am %1. We are not looking for trouble.",
            "Hello. Easy now. My name is %1.",
            "Hi. Another living face is good to see. I am %1.",
            "Hey. We can keep our distance. Just wanted to say hello.",
            "Hello there. You alone out here?",
            "Easy. Friendly voice, friendly hands. I am %1.",
            "Hi. Been a while since I met somebody who could answer back.",
            "Hey, survivor. Good to meet you while we are both still breathing.",
        },
        brave = { "Hey! Nice to meet somebody with a pulse. I am %1." },
        cautious = { "Hello. Stay where I can see you, please. I am %1." },
        caring = { "Hi. Are you hurt? I am %1." },
        practical = { "Hello. We can talk before anybody makes a bad decision. I am %1." },
    },
    ["banter.meeting.reply"] = {
        common = {
            "Hi, %1. I was starting to think everyone was gone.",
            "Good to meet you, %1. I do not want trouble either.",
            "Hello. Been a rough few days, but I am still here.",
            "Hey. Thanks for saying something before pointing a weapon.",
            "Just me for now. It's good to hear a friendly voice.",
            "Good to meet you. Let us both keep this calm.",
            "Hello, %1. Nice to remember people can still be polite.",
            "Hey. Alive, tired, and glad to see company.",
        },
        brave = { "Good to meet you, %1. I can handle myself." },
        cautious = { "Hello, %1. I will keep my hands where you can see them." },
        caring = { "Hi, %1. I am okay. Thank you for asking." },
        practical = { "Hello, %1. Talking first works for me." },
    },
    ["banter.distraction.self"] = {
        common = {
            "HEY! Is that a Spiffo's coupon on the ground?!",
            "Look over there! A mule in a hospital gown!",
            "Attention! Free brains at the Muldraugh water tower!",
            "Behind you! It's the tax man!",
            "Your fly's down! ...Worth a shot.",
            "Excuse me! I believe you dropped your dignity!",
        },
        brave = { "Over there! Your mother, and she's disappointed!" },
        cautious = { "Look, a way out! For you! Over there! Please!" },
        caring = { "Hey! Somebody out there misses you! Go find them!" },
        practical = { "Distraction attempt one: look left. No? Noted." },
        stressed = { "LOOK! SOMETHING! ANYTHING! OVER THERE!" },
    },
    ["banter.distraction.ally"] = {
        common = {
            "HEY, UGLY! Over here! I taste better!",
            "Leave 'em be! I'm the one wearing cologne!",
            "Yoo-hoo! Fresh meat, other direction!",
            "Over here, you walking rash! Come get me instead!",
            "HEY! Come chew on someone with worse manners!",
            "Leave them alone! I'm the louder bad decision!",
            "This way! I've got a pulse and terrible judgment!",
            { "Over here, you bastard! Pick on me!", clean = "Over here, you creep! Pick on me!" },
        },
        brave = { "Come on! They hit softer than I do!" },
        cautious = { "HEY! Follow me! Nice clear path this way!" },
        caring = { "Get off them! I'm right here!" },
        practical = { "HEY! Moving target! This direction!" },
    },
    ["banter.distraction.verdict"] = {
        common = {
            "Tough crowd.",
            "They never fall for it.",
            "Didn't think so.",
            "Worth a try. Wasn't worth much.",
            "Apparently brains don't come with ears.",
            "That joke died before they did.",
            "Fine. Keep your terrible taste.",
            { "Shit. Tough room, worse listeners.", clean = "Crap. Tough room, worse listeners." },
        },
        brave = { "Their loss. I had a whole encore." },
        cautious = { "No reaction. Time for an actual escape." },
        caring = { "Didn't help. Stay close anyway." },
        practical = { "Attention diverted: none. Revising approach." },
    },
    ["banter.refusal.immediate_count"] = {
        common = {
            "That's three of them. I'm not going in there.",
            "Too many right on top of me. I'm backing out.",
            "They're already in reach. No. I'm coming back.",
            "I can't take that many at arm's length.",
            "That many hands? No. I'm stepping back before they vote.",
            "Too close for heroics. I'm buying myself a few feet.",
            { "Three hungry bastards. I'm not supper. Backing out.", clean = "Three hungry creeps. I'm not supper. Backing out." },
            "They're within grabbing distance. I'm stepping back with both arms.",
            "No opening between them. I'm waiting for a better one.",
            "That's a queue for my funeral. I'm leaving the line.",
        },
        brave = { "That's not a fight. That's a pile-on. I'm out.",
            "They can fight over me later. I'm making some room." },
        cautious = { "They're too close already. We need another way.",
            "One grabs, the others finish. I'm retreating while I can." },
        caring = { "I won't make you drag me out of that crowd.",
            "Too close to save each other. I'm returning to you." },
        practical = { "Three in striking distance. Bad trade. Backing off.",
            "Multiple immediate threats. Rejecting contact and opening distance." },
    },
    ["banter.refusal.directional_pressure"] = {
        common = {
            "Too much coming from that side. I'm pulling back.",
            "That whole line is pushing this way. Not safe.",
            "Pressure's building too fast. I'm giving ground.",
            "I can't hold that approach. Coming back.",
            "That side's pouring dead people. I'm moving across the flow.",
            "Their line keeps growing. I'm retreating before it reaches me.",
            "One side's all teeth. I'm taking the quieter direction.",
            "No holding that tide. I'm stepping away from the shore.",
        },
        brave = { "They've got the weight on that side. I'll reset." },
        cautious = { "That side is folding in. We need room now." },
        caring = { "They're pushing through. Stay back with me." },
        practical = { "Too much pressure on one side. Repositioning." },
    },
    ["banter.refusal.close_pressure"] = {
        common = {
            "More close than I can handle. I'm backing off.",
            "I don't have room for all of them.",
            "They're crowding my reach. I need distance.",
            "Too many in my face. Give me room.",
            "Too crowded for a clean swing. I'm clearing some space.",
            "No elbow room, no fight. I'm backing through that gap.",
            { "Hell of a crush. I'm getting clear.", clean = "Heck of a crush. I'm getting clear." },
            "They're close enough to count my teeth. I'm retreating.",
            "Too many grabbing hands. I'm keeping mine and stepping back.",
            "Can't swing without catching somebody. I'm moving to open ground.",
        },
        brave = { "I can take a few, not the whole doorway. Moving.",
            "Even I need room to miss. I'm stepping out." },
        cautious = { "They're inside my safe distance. I'm leaving it.",
            "No margin for a stumble. I'm opening the distance now." },
        caring = { "I can't cover anyone from inside that crush.",
            "We're too close to them. Come back with me." },
        practical = { "Their numbers exceed my reach. Creating distance.",
            "Contact range overloaded. Moving beyond grabbing distance." },
    },
    ["banter.refusal.occupied_sectors"] = {
        common = {
            "They're coming from three sides. I'm falling back.",
            "Too many angles. I can't hold this spot.",
            "They've got every side of me. Moving out.",
            "No clean front anymore. I'm coming back.",
            "Too many directions to die from. I'm backing toward a wall.",
            "Every turn finds another mouth. I'm heading for clear ground.",
            "Can't cover three approaches. I'm withdrawing to one.",
            "They're spreading round both flanks. I'm leaving before they meet.",
        },
        brave = { "I don't mind a fight. I mind three fronts. Backing off." },
        cautious = { "They're on every side. I knew this spot was bad." },
        caring = { "I can't watch all those angles and watch you too." },
        practical = { "Three occupied sectors. Position's gone." },
    },
    ["banter.refusal.internal_risk"] = {
        common = {
            "I'm not steady enough for this. Not right now.",
            "Something's off. I need a second before I fight.",
            "I'm too worn down to make that safe.",
            "I don't have a clean fight in me. Backing off.",
            "My nerves won't take orders. I'm holding until they do.",
            "Too shaken to aim properly. I'm stepping back to breathe.",
            { "My head's a damn mess. I'm sitting this approach out.", clean = "My head's a darn mess. I'm sitting this approach out." },
            "I don't trust my hands yet. I'm staying clear.",
        },
        brave = { "I can force it, but I won't win it like this." },
        cautious = { "I'm not right. I need to settle before we go in." },
        caring = { "I need a breath. I don't want to become your problem." },
        practical = { "Readiness is too low. Resetting before contact." },
    },
    ["banter.refusal.escape_danger"] = {
        common = {
            "That way out is worse than staying put. I'm not committing.",
            "The exit's covered. I need another route.",
            "I can get in, but not back out safely.",
            "That retreat path is hot. Not going yet.",
            "Can't fight with a blocked retreat. I'm finding another route.",
            "Leaving would cost more than entering. I'm holding here.",
            "They're waiting on the way back. I'm taking another approach.",
            "That exit offers teeth instead of daylight. I'm staying clear.",
        },
        brave = { "I'll fight forward when I know I can come back." },
        cautious = { "The way back is crawling. We need another exit." },
        caring = { "If I go there, you can't reach me. No." },
        practical = { "Withdrawal route is compromised. Holding here." },
    },
    ["banter.refusal.footing"] = {
        common = {
            "I can't get my feet under me. I'm backing off.",
            "Bad footing. I'm not fighting from here.",
            "I keep getting tangled up. Give me clear ground.",
            "No room to plant my feet. Moving.",
            "The floor wants me dead too. I'm finding level ground.",
            "Can't fight while stumbling. I'm getting clear of this mess.",
            "One trip and I'm lunch. I'm moving somewhere flatter.",
            "No solid footing here. I'm backing toward the clear patch.",
        },
        brave = { "Put me on clear ground and I'll take them." },
        cautious = { "I'm boxed in by the ground itself. Backing away." },
        caring = { "I can't keep anyone safe while I'm tripping over this." },
        practical = { "Footing's compromised. Relocating." },
    },
    ["banter.refusal.encircled"] = {
        common = {
            "They're all round me. I'm coming back.",
            "I'm surrounded. Breaking out now.",
            "They've closed the circle. I'm not staying in it.",
            "No front, no flank, just teeth. I'm leaving.",
            "Ring of teeth. I don't do rings. Pulling out.",
            "They're closing round my back. I'm breaking through the gap.",
            { "Surrounded? Hell no. I'm making an exit.", clean = "Surrounded? Heck no. I'm making an exit." },
            "Too many fronts, one of me. I'm leaving this circle.",
            "Can't fight a whole compass. I'm heading for that opening.",
            "They've boxed me in. I'm getting out before the lid.",
        },
        brave = { "They got around me. Fine. I break out first.",
            "Whole circle wants a fight. I'm punching through one side." },
        cautious = { "They're everywhere. I'm coming back, right now.",
            "The last gap's closing. I'm taking it while it exists." },
        caring = { "I'm surrounded. Don't come in after me.",
            "No room for both of us. I'm coming toward you." },
        practical = { "Encircled. Position lost. Withdrawing.",
            "All sectors occupied. Breaking contact through the weakest side." },
    },
    ["banter.refusal.no_escape"] = {
        common = {
            "No way out of that room. Not doing it.",
            "That's a dead end. I'm not walking into it.",
            "I don't see an exit. We need another plan.",
            "One door in and no way back. No.",
            "That room's a coffin with curtains. I'm staying outside.",
            "Can't retreat from a dead end. I'm finding another entrance.",
            "One entrance, plenty of undertakers. I'm holding at the door.",
            "No second exit means no second chance. I'm waiting here.",
        },
        brave = { "Give me an exit and I'll go. Not before." },
        cautious = { "No escape route. Absolutely not." },
        caring = { "If I go in there, you can't get me out." },
        practical = { "Zero exits. The approach is rejected." },
    },
    ["banter.refusal.indoors"] = {
        common = {
            "Not in here. Too tight.",
            "I need more room than this. Backing out.",
            "Walls this close turn one mistake into a grave.",
            "Too cramped to fight clean. I'm moving.",
            "Can't swing through walls. I'm taking this outside.",
            "Too many corners, too little space. I'm backing through the door.",
            "This room's smaller than my chances. I'm heading outside.",
            "No room for mistakes in here. I'm retreating to daylight.",
        },
        brave = { "Outside, I'll take them. In this box, no." },
        cautious = { "It's too tight in here. I don't like this at all." },
        caring = { "There's no room to pull each other clear in here." },
        practical = { "Interior spacing is bad. Taking it outside." },
    },
    ["banter.refusal.health"] = {
        common = {
            "I'm in no state for this.",
            "I'm hurt. Another fight can wait.",
            "I won't last through that in this condition.",
            "Not with these wounds. I'm pulling back.",
            "I'm bleeding enough already. I'm coming back for bandages.",
            "Can't trade blows on credit. I'm stopping to patch up.",
            "My wounds vote against it. I'm listening and pulling back.",
            "Another hit finishes the job. I'm staying out and healing.",
        },
        brave = { "I'm still standing, but I won't waste what's left." },
        cautious = { "I'm already hurt. I'm not making it worse." },
        caring = { "I need help before I can help anyone in there." },
        practical = { "Health's too low for another exchange." },
    },
    ["banter.refusal.unarmed"] = {
        common = {
            "I've got nothing to fight with. I'm not going in.",
            "Bare hands against that? No chance.",
            "I need a weapon before I take this on.",
            "Not armed, not ready. I'm backing off.",
            "Empty hands make a short obituary. I'm finding a weapon.",
            "Can't hit them with optimism. I'm coming back for equipment.",
            "My fists aren't a plan. I'm holding until I'm armed.",
            "Nothing between me and their teeth. I'm keeping my distance.",
        },
        brave = { "Give me something with an edge, then ask again." },
        cautious = { "I don't even have a weapon. No." },
        caring = { "Going in empty-handed only gives you someone else to save." },
        practical = { "No weapon. Engagement isn't viable." },
    },
    ["banter.refusal.weapon_condition"] = {
        common = {
            "My axe is about done. You want this?",
            "This weapon won't survive that fight.",
            "One more hard hit and this thing's finished.",
            "My weapon's failing. I need another one.",
            "This thing's writing its will. I'm finding a replacement.",
            "Can't trust it for another swing. I'm backing off.",
            "Too worn to last the fight. I'm checking our spares.",
            "One hit from breaking. I'm keeping clear until I replace it.",
        },
        brave = { "I'll finish it when I've got steel that will last." },
        cautious = { "This thing's nearly broken. I'm not trusting my life to it." },
        caring = { "If my weapon breaks in there, you have to come get me." },
        practical = { "Weapon condition is critical. Replacing it first." },
    },
    ["banter.refusal.ammo_dry"] = {
        common = {
            "I'm dry. Give me a second.",
            "Empty. I need to reload before I move in.",
            "No rounds left. I'm backing off.",
            "Gun's dry. This isn't the time to bluff.",
            "Click. That's the whole speech. I'm reloading.",
            "Can't shoot a promise. I'm pulling back to reload.",
            "Empty chamber, full crowd. I'm staying back for now.",
            "No bullets means no advance. I'm checking my pockets.",
        },
        brave = { "I'm empty, not stupid. Cover me while I reload." },
        cautious = { "No ammunition. I'm not going any closer." },
        caring = { "I'm dry. Stay behind me while I sort it out." },
        practical = { "Magazine empty. Disengaging to reload." },
    },
    ["banter.refusal.stamina"] = {
        common = {
            "I've got nothing left. Not yet.",
            "I can't swing again and still get away.",
            "I'm spent. I need air before I go back in.",
            "No breath, no fight. I'm falling back.",
            "My lungs declined the invitation. I'm stopping for air.",
            "Can't swing and breathe together. I'm taking a breather.",
            { "I'm too damn spent. I'm backing out to recover.", clean = "I'm too darn spent. I'm backing out to recover." },
            "Got one good step left. I'm spending it on retreat.",
            "No strength for another round. I'm resting where it's clear.",
            "Can't fight on fumes. I'm holding back till I recover.",
        },
        brave = { "Give me one breath and I'll be dangerous again.",
            "Can't flatten them wheezing. I'm catching air, then coming back." },
        cautious = { "I'm exhausted. I have to stop before they catch me.",
            "I couldn't outrun a mistake now. I'm resting behind cover." },
        caring = { "I'm out of breath. Don't risk yourself waiting on me.",
            "Too tired to watch your back. I'm recovering beside you." },
        practical = { "Endurance reserve is gone. Recovering first.",
            "No stamina for safe withdrawal afterward. Recovering before contact." },
    },
    ["banter.refusal.risk_score"] = {
        common = {
            "This is turning bad. I'm pulling back.",
            "I don't like the odds anymore. Coming back.",
            "Too much is wrong at once. I'm not committing.",
            "That fight doesn't add up. I'm moving out.",
            { "Math says hell no. I'm backing off until it improves.", clean = "Math says heck no. I'm backing off until it improves." },
            "Too many ways this ends badly. I'm holding for better odds.",
            "Can't win that wager. I'm keeping my stake and retreating.",
            "That's a funeral looking for a guest. I'm stepping away.",
            "The numbers want me dead. I'm finding a better angle.",
            "Bad ground, bad crowd, bad bet. I'm coming back.",
        },
        brave = { "Bad odds are one thing. These are worse. Resetting.",
            "Can't beat them from here. I'm lining up another shot." },
        cautious = { "Everything about this feels wrong. I'm backing away.",
            "Nothing leaves room for error. I'm keeping the exit close." },
        caring = { "This isn't worth losing someone over. I'm coming back.",
            "The odds cost us somebody. I'm bringing myself back instead." },
        practical = { "Overall risk is too high. Withdrawing.",
            "Loss exceeds any gain. Holding until conditions improve." },
    },
    ["banter.routine"] = {
        common = {
            "Keep an ear on the doors. I'll mind this side.",
            "Quiet places make me listen harder.",
            "Somebody used to have a normal day here.",
            "If you see trouble first, say it plain.",
            "We have time. Let's use it carefully.",
            "The road outside looks calm. I don't trust it yet.",
            "I'll keep looking. You keep watch.",
            "No need to rush into a bad surprise.",
            "If we split up, keep your voice low and close.",
            "Remember, folks: idle hands get eaten.",
            "Another productive day in scenic Knox County.",
            "Nothing like routine to keep the screaming on the inside.",
            "Mind the mess. Civilization left in a hurry.",
            "Good news, no commute. Bad news, the reason why.",
            "Maybe a radio's still promising help. Bless its heart.",
            "If anybody asks, I'm on break. Have been since July.",
            "Funny thing, the end of the world. Still got chores.",
            "Keeping busy at the end of the world. Mama would be proud.",
            "Dry county jokes hit different when clean water's scarce.",
            "Folks round here used to wave at strangers. Now we count them.",
            "Tobacco farmers knew the secret: keep your hands busy.",
            "This used to count as a work party. Minus the potluck.",
            "Hard to picture a Derby with nobody in the stands.",
            "Kentucky weather never cared who was left to complain about it.",
            "I'd trade every dollar in this county for cold sweet tea.",
            "I still pat my pocket for house keys before I go anywhere.",
            "A grocery list used to start with milk. Now it starts with a pencil.",
            "I keep thinking I'll get home in time to take something out of the freezer.",
            "My favorite radio station had a fellow who read the school lunch menu.",
            "I used to let the answering machine pick up if I was eating.",
            "Somebody always wanted exact change at the laundromat.",
            "There was a bakery that gave you the bent rolls if you got there late.",
            "I'd like a sandwich somebody else made. They can even cut it wrong.",
            "I can remember my old phone number better than what day it is.",
            "I used to put off going to the dentist. I feel downright vindicated.",
            "I could waste a whole Saturday at a yard sale with five dollars.",
            "I miss falling asleep to a ballgame I didn't care about.",
            "Used to be a treat getting the house to myself for an hour.",
            "We used to argue about whether the thermostat ought to be on seventy or seventy-two.",
            "There was always one good pen in the house, and nobody knew where it was.",
            "I miss getting somewhere early and having nothing to do about it.",
            "I never did learn who won that bowling league.",
            "I used to peel the address labels off magazines before I threw them out.",
            "Sometimes I swear I can remember the smell of the school library.",
            "I wouldn't mind hearing an ice cream truck from two streets over.",
            "The first hot day of the year used to smell like new garden hose.",
            "I'd settle for an orange that still smells like an orange.",
            "We used to let a pie cool by the window. Nobody had much patience for that.",
            "Fresh laundry in cold air is worth getting up early for.",
            "I miss the little clunk a screen door makes when somebody forgets to catch it.",
            "Some mornings I miss traffic reports. All those people on their way somewhere.",
            "I used to make coffee for the smell and forget to drink it.",
            "I'd like one more rainy afternoon with a book and nowhere I have to be.",
            "I still hear that weather jingle whenever I think about rain.",
            "I wonder if my old alarm clock is still set for six.",
            "I have enough loose buttons in my pockets to start a small business.",
            "If we find a good pencil sharpener, I get first turn.",
            "My handwriting's getting worse. I didn't think that was possible.",
            "I used to save nice wrapping paper. It was usually still in the drawer next Christmas.",
            "What's the first thing you'd put in a real fridge again? Mine's butter.",
            "I might spend a whole afternoon picking out work gloves if we ever get the choice.",
            "One day I'd like a drawer full of spoons that all match.",
            "I miss borrowing things and being embarrassed when I forgot to bring them back.",
            "I can make a list if somebody else has the patience to read it.",
            "I never gave a decent pair of socks the respect it deserved.",
            "I still start a job by picking a place to set things down. Half the job is finding them again.",
            "I'll go a little easier on my hands this time. I need them again tomorrow.",
            "Wouldn't say no to a clean chair and ten minutes to use it.",
            "I think better when I've got one small job in front of me.",
            "I don't need a plan for the whole week. Next hour will do.",
            "I'll take another ordinary day. I don't need to earn it.",
            "Good company is somebody you can be tired around.",
            "You can just carry on. I only wanted to hear my own voice for a second.",
            "Still getting used to having other people around. In a good way.",
            "If I go quiet, I'm probably counting something I've already counted.",
            "I'll tell you when I've got a story with an ending.",
            "I used to hum while I worked. Still catch myself starting.",
            "It takes me a while to notice when I'm having a decent day.",
            "The small jobs are still worth doing. Somebody gets to use what you made.",
            "I'd like to get good enough at something to show somebody else how.",
            "I hope we get far enough that we can disagree about dinner.",
            "When I get a spare minute, I want to write down the things we're doing right.",
            "There's no reason we can't have a day off someday. We'll just have to be annoying about it.",
            "Someone'll have to teach the next lot how to mend a hem.",
            "I'd like to give somebody a present that isn't medicine or ammunition.",
            "I'd keep a calendar if we had anything to mark besides birthdays and how long beans take.",
            "I still make a point of looking up when I hear birds.",
            "If you offered me a soft bed and a hard pillow, I'd manage somehow.",
            "It's been a while since anybody asked me what I do for fun.",
            "I used to call my biggest pot the Sunday pot. Nice if it got that name back.",
            "I can't whistle quiet. Believe me, I've tried.",
            "I finally learned how to fold a fitted sheet right before it stopped mattering.",
            "I never did get the hang of sewing a straight line.",
            "I used to drag my feet about putting the kettle on. Now I'd enjoy the whole business.",
            "If you think of something that'll make tomorrow easier, tell me while I'm listening.",
            "Some days I want to hear a song I already know all the words to.",
            "I remember restocking shelves before opening. I liked that hour.",
            "If somebody starts a lending library, I'm bringing back every book on time.",
            "I used to keep a few dollars in my coat for emergencies. Funny what I meant by emergencies.",
            "If we ever get cherries, I want to eat them one at a time.",
            "I picked out nice curtains once. Never learned to get the bottom even.",
        },
        brave = { "I'm still here. Whatever comes through, we'll handle it.",
            "World ended and I'm still on shift. Figures.",
            "Keep it coming. I've had worse jobs.",
            "If a job needs two people, say so. I can put down what I'm doing.",
            "We could get this done without making a production of it.",
            "I reckon I can manage one more thing before I quit for the day.",
            "Give me the part you don't want. We'll trade off next time.",
            "I'd rather fix a thing badly once than spend a week afraid to touch it.",
            "I used to jump off the high dive just to quit thinking about it.",
            "I'm saving my nerves for something worth the trouble.",
            "You ever get tired of feeling brave? Some days I just want to be handy.",
            "I'll feel better after I've got something to show for today." },
        cautious = { "I keep checking the exits. Habit now.",
            "Work quiet when we can. Noise draws them like hogs to a bucket.",
            "Every creak takes a year off my life.",
            "I leave a little room around my feet now. Saves tripping if I have to get up.",
            "I like to know who's close before I get too wrapped up in a job.",
            "Give me a second to listen once in a while. Then I can get back to it.",
            "I put the useful things back in the same pockets. Less fumbling that way.",
            "I breathe easier when everybody knows where to meet if we get split up.",
            "I try to stop before I'm too tired to look where I'm stepping.",
            "If I stop in the middle of a sentence, odds are I heard something.",
            "I'll ask a stupid question if it saves us having the answer the hard way.",
            "I prefer doing one noisy job at a time. Easier to hear when it stops." },
        caring = { "You holding up? You don't have to answer right away.",
            "Remember to drink some water when you can.",
            "Take a breath if you need one. I'll keep going.",
            "Tell me if I've got the easy end. We can switch.",
            "I won't mind if you need a minute with nobody talking at you.",
            "Come get me before you wear yourself out trying to do it alone.",
            "I never know what to say when somebody's had a hard day. I can still sit with them.",
            "We ought to keep a little something good for whoever comes in last.",
            "I'd like to know what you did for fun before all this, whenever you feel like telling me.",
            "I used to bring an extra lunch in case somebody forgot theirs.",
            "Try to eat something before you start on the next thing.",
            "We can call it a day when the work starts making us mean." },
        practical = { "We should count what we carry before moving on.",
            "Busy hands, full shelves. That's the whole plan.",
            "We keep going, then we eat. That's the deal.",
            "Put the stuff we use every day where we won't have to dig for it.",
            "Old cloth still has some use. I keep the sound pieces.",
            "I'd rather do fewer jobs and finish the ones we start.",
            "If we can finish the small part today, the big part can wait.",
            "There's always one thing you think you can carry that ought to be two trips.",
            "Save the last bit of string. It's the last bit until we find more.",
            "I'm starting to write lists short enough to finish.",
            "If I need the same tool again tomorrow, it deserves a regular spot.",
            "A good pair of scissors is worth bringing back twice if somebody leaves it behind." },
        steady = { "Nothing moving nearby. Let's keep it that way.",
            "Quiet enough to hear myself think. Almost.",
            "I can keep this up awhile. You manage your own pace.",
            "At least I know what I'm doing for the next few minutes.",
            "I'm getting the hang of days that don't have much of a name.",
            "I'm glad for the dull bits. They give me a chance to catch up.",
            "It's good to get into the part of a job where your hands know what to do.",
            "A little talk and then back to it. Suits me fine.",
            "I think I'll leave worrying until I've finished this much." },
        stressed = { "Keep talking. The quiet's got teeth today.",
            "I'm wound tight today. Work helps. A little.",
            "I put things down too hard when I can't settle. If I do that, tell me.",
            "I keep losing my place halfway through counting. Let me start again.",
            "It's taking me longer to get my hands to do what I tell them.",
            "I know we're all right this minute. Just waiting for the rest of me to catch on.",
            "Sorry if I'm short with you. I haven't been able to let my shoulders down.",
            "The first thing I think of is still the worst thing that could happen.",
            "I'll stick to this bit until my head clears." },
        low = { "Some days I forget why we bother. Then I keep working anyway.",
            "Used to think somebody would come for us. Now I just fix things.",
            "Funny how a room can feel crowded with nobody in it.",
            "I still think of people when I see something I would've bought for them.",
            "Sometimes I can remember the little things from before, but I can't put the days in order.",
            "I had a whole list of things I'd do when I had more time.",
            "I still feel the urge to phone home when it's been a long day.",
            "I can do the work today. That's about as far ahead as I can see.",
            "Some days I miss people I barely talked to." },
        hopeful = { "Give it a year, maybe we'll have the only porch light in Kentucky.",
            "Feels almost like an ordinary day. Don't tell anybody.",
            "I want to get far enough ahead to make something nice just because we can.",
            "I like thinking somebody might eat fruit off a tree we planted.",
            "Maybe next time we can teach somebody how to do this instead of rushing through it.",
            "I'd like to get to the point where a visitor means finding another cup.",
            "I'm looking forward to having a favorite day of the week again.",
            "One day we'll put a thing aside because it's pretty. I'd like that day.",
            "I can picture us getting better at this without getting harder on each other." },
    },
    -- Walking with the player. Followers have no owned task, so routine
    -- banter never picks them and the idle jokes wait for a long stop.
    ["banter.follow"] = {
        common = {
            "Right behind you.",
            "You lead. I'll listen behind us.",
            "Watch the corners. They don't announce themselves.",
            "I'm counting the turns, in case we need to come back fast.",
            "Every quiet street still makes me look twice.",
            "Mind the cars. Something always hides behind one.",
            "If we stop, I'll take the side you're not watching.",
            "I keep expecting to hear a bus.",
            "Knox County never looked this empty on a weekday.",
            "Walking together beats walking alone. Even now.",
            "Funny. I used to come this way for groceries.",
            "Keep going. I've got your back.",
            "Lovely day for a walk through the end of everything.",
            "Scenic route again? You spoil me.",
            "Welcome to Knox County. Enjoy your stay. It's mandatory.",
            "If a billboard still promises tomorrow, that's bold of it.",
            "If the army's holding the county line, they're doing it real quiet.",
            "Nobody's paying bills anymore. Silver lining, I reckon.",
            "Walking the county like a census taker. Head count's way down.",
            "We walk much farther, I'm calling it a pilgrimage.",
            "I miss the smell of cut hay more than I expected.",
            "If a horse looks out of a barn, I'm stopping to say hello.",
            "Brandenburg roads could lead you to a church or a liquor store.",
            "Ohio River's still out there, rolling along. Must be nice.",
            "A Kentucky mile always was longer than it looks.",
            "Roadside ditches never used to worry me. Funny how that changed.",
            "They call it bluegrass country. Nobody told the dead.",
            "I miss seeing people sit out on their porches.",
        },
        brave = { "Point the way. I'll handle whatever's on it.",
            "I'd rather be out front, but fine. Lead on.",
            "Pick a direction. I'll make it work.",
            "Keep moving. I'll cover our back." },
        cautious = { "Slow is fine. Slow is alive.",
            "I keep checking behind us. Don't mind me.",
            "Keep off open fields if we can. Nothing to hide behind there.",
            "Stay off rotten porches. Worse things wait behind the doors." },
        caring = { "Shout if you need a breather. I won't think less of you.",
            "Say if you need a breather. We can take one.",
            "Talk to me now and then. Helps me know you're all right." },
        practical = { "Let's not carry more than we can run with.",
            "Water towers and church steeples make decent landmarks.",
            "Every mile out is a mile back. Pack for both." },
        steady = { "Same road, same rules. Eyes open.",
            "Nothing behind us. I checked twice.",
            "Still with you. Long road ahead." },
        stressed = { "Let's keep moving. Standing still makes my skin crawl.",
            "Every shadow's got teeth today." },
        low = { "Another road, another day. Hard to tell them apart.",
            "Sometimes I wonder who'll walk these roads after us." },
        hopeful = { "Somewhere out there's a town with the lights on. I'd bet my boots.",
            "Keep this pace and we'll outlast the whole county." },
    },
    ["banter.idle.first"] = {
        common = {
            "If you're waiting for a sign, this is it. It says 'beans'.",
            "Take your time. The zombies sure are.",
            "I'll just stand here and age, then.",
            "Is this a strategy, or are we lost?",
            "Mamaw could shell a bushel of beans in the time you've been standing there.",
            "Waiting's a skill too. You're maxing it out.",
        },
        brave = { "Standing still makes me itch. Point me at something." },
        cautious = { "Quiet is good. Quiet is fine. I'll keep an eye out." },
        caring = { "You all right? You've gone real quiet on me." },
        practical = { "If we're staying, I could be checking the doors." },
        steady = { "Another day nobody's going to write down.",
            "Nothing's on fire. Let's not tempt it." },
    },
    ["banter.idle.second"] = {
        common = {
            "Ten minutes. I've named every fly in this room.",
            "I'm starting to think you're a very lifelike statue.",
            "If we're waiting, I'm getting my reps in. In my head.",
            "Knox County's longest staring contest. You're winning.",
            "I've watched that shadow move. It's got more ambition than us.",
            "We could charge admission for this. Nobody would pay.",
            "Even the dust has somewhere to be.",
            "Wake me when waiting becomes a profession. I'd qualify.",
            { "Hell, at this rate the dead will die of boredom.", clean = "Heck, at this rate the dead will die of boredom." },
            "The world's ending at a very leisurely pace here.",
        },
        brave = { "Say the word. I'll punch the clock, or something moving." },
        cautious = { "Standing still gives every nearby walker time to make a plan." },
        caring = { "If you need a minute, take it. I'll complain quietly." },
        practical = { "No movement, no new orders. Continuing to gather dust." },
        steady = { "Still waiting. Fine. Not good. Fine.",
            "Could be worse. I can't think how, but it could." },
    },
    ["banter.idle.vehicle"] = {
        common = {
            "Engine's not gonna fix itself. Neither is my mood.",
            "Are we parked, or are we thinking about being parked?",
            "Nice car. Nicer when it moves.",
            "I could walk faster than this. Sitting down.",
            "Seat's comfortable. That's how they get you.",
            "At this rate, the tires will retire before we do.",
            "Dashboard clock's wrong. Still making better progress than us.",
            "Do we need gas, or a written invitation?",
            "I've counted every crack in the windshield. Want the report?",
            { "Damn fine parking. Shame about the rest of the trip.", clean = "Darn fine parking. Shame about the rest of the trip." },
        },
        brave = { "I'd challenge this car to a race. I like my odds." },
        cautious = { "Parked this long, I'd like to know which way we're leaving." },
        caring = { "Everybody comfortable? We seem committed to staying in these seats." },
        practical = { "Travel time increasing. Distance unchanged. Interesting fuel economy." },
        steady = { "Vehicle remains stationary. Strong performance so far.",
            "We're still parked. At least the scenery is dependable." },
    },
}

if not SC.IntrusiveLines and type(require) == "function" then
    pcall(require, "SCIntrusiveLines")
end
for topic, specification in pairs(SC.IntrusiveLines or {}) do
    POOLS[topic] = specification
end

-- Each table theme has six indexed beats. An exchange selects one beat and
-- keeps its opener, answer and closing line together.
local TABLE_TALKS = {
    tea = {
        open = {
            "Milli's kettle is making its rounds. Who wants cold tea?",
            "I found one of Milli's teabags. She says it has one more cup in it.",
            "Milli says tea tastes better when nobody is shooting. Let's test that, %1.",
            "There's tea, if you don't mind it cold and a little suspicious.",
            "Milli calls this tea. The kettle declined to comment.",
            "If tea came with a biscuit, %1, you'd pass it to me, wouldn't you?",
        },
        reply = {
            "Cold tea and company beat hot tea alone.",
            "One more cup from one bag? Milli would be proud.",
            "Pour me one. I'll drink while it's quiet.",
            "Suspicious or not, I'll take a cup.",
            "Then I'll judge the kettle after one sip.",
            "I'd split it with you. I'd even let you pick the half.",
        },
        close = {
            "Put the kettle back by Milli. She'll want it tomorrow.",
            "That was almost an ordinary afternoon. I'll take it.",
            "Best cup I've had today. Don't tell Milli it was the only one.",
            "Rinse the cups. Milli counts them every night.",
            "The kettle has nothing left to say now.",
            "That's how you tell good company. Nobody argues over the crumbs.",
        },
    },
    meal = {
        open = {
            "This table used to mean supper. What would you put on it tonight, %1?",
            "It's strange how a table makes a small meal feel less lonely.",
            "If we could cook one proper meal, what would you ask for, %1?",
            "Remember when somebody else worried about what was for dinner?",
            "These chairs make canned beans feel almost respectable.",
            "I keep imagining fresh bread on this table. That smell, you know?",
        },
        reply = {
            "Hot soup would do. Something with a spoon and no hurry.",
            "Even eggs and toast would feel better with company.",
            "Roast potatoes and anything fresh would do.",
            "I miss complaining about supper. I'd take any of it now.",
            "Beans taste better when someone stays to eat with you.",
            "Bread, if we ever get the flour. I'd even wash the dishes.",
        },
        close = {
            "I'd like that. One decent meal, all of us at this table.",
            "I'll save you a seat if we ever get that breakfast.",
            "For now, pass the tin. Company helps.",
            "Funny how much a plate can make a place feel like home.",
            "We should eat together more often, even when the menu's grim.",
            "Maybe we'll smell fresh bread here again.",
        },
    },
    chores = {
        open = {
            "The work can wait five minutes. How are your hands holding up?",
            "I spent half the day fixing things that broke yesterday.",
            "If the roof starts leaking, do we have a better plan than a bucket?",
            "We have a list of jobs longer than this table, %1.",
            "Who decided a safe house would need this much sweeping?",
            "Every house has one loose board that waits until you're tired.",
        },
        reply = {
            "My hands are sore, but the wall's still standing.",
            "I hear you. Every repair seems to invite another.",
            "A bucket buys us time. Dry boards will take longer.",
            "We can do one job at a time. That's how we got this far.",
            "I'd trade a week's sweeping for one working mop.",
            "The place has more faults than people. We'll catch up.",
        },
        close = {
            "Take a breather first, then we'll see what needs doing.",
            "That can be tomorrow's problem. Tonight the walls held.",
            "Put it on the list. I'll help when these legs remember their job.",
            "You're right. A house gets fixed one stubborn piece at a time.",
            "Leave the broom for tomorrow. It'll still be there.",
            "Good. Nobody has to carry the whole place alone.",
        },
    },
    rain = {
        open = {
            "Rain on the roof sounds like gravel from this chair.",
            "Does the weather ever give us a day without an argument?",
            "I used to like a storm when I had a warm room to watch it from.",
            "The rain keeps tapping at the windows like it wants in.",
            "You can almost smell the wet fields through the walls.",
            "The rain makes every light in this room look warmer.",
        },
        reply = {
            "I hear it too. At least we're on the dry side.",
            "If the shutters hold, I can almost sleep to it.",
            "I miss that too. A warm room and nowhere urgent to be.",
            "Let it knock. I'd rather stay here with you.",
            "Wet fields might give us something to grow next month.",
            "Makes me want to stay in this chair a little longer.",
        },
        close = {
            "We'll listen from this side of the glass, then.",
            "Maybe the morning will smell clean, for once.",
            "Maybe we can make a warm room of this one.",
            "A dry chair and someone to talk to. I'll take it.",
            "If the ground drinks enough, maybe the garden will too.",
            "We'll put another log on before the cold gets ideas.",
        },
    },
    before = {
        open = {
            "What did your kitchen sound like before all this, %1?",
            "I keep trying to remember the last ordinary Sunday.",
            "There was a diner outside town. The coffee was terrible. I miss it.",
            "My family used to argue over who sat by the window.",
            "This table reminds me of one my grandmother kept under a yellow lamp.",
            "I used to complain about crowded dinners. Can you believe that?",
        },
        reply = {
            "Mine was loud. Cutlery, radio, somebody laughing too hard.",
            "Sunday meant dishes in the sink and nowhere urgent to be.",
            "Bad coffee sounds good now. I'd drink the whole pot.",
            "We argued about seats too. Nobody wanted the wobbly chair.",
            "I remember a lamp like that. Warm light on the tablecloth.",
            "Crowded meant there was always someone to pass the salt.",
        },
        close = {
            "Keep telling me those things. I don't want to forget the sound.",
            "The old days weren't perfect. They were ours.",
            "If we ever find a diner again, I'll buy the bad coffee.",
            "Maybe that's why I like this table. It gives the memories a place.",
            "I can see that yellow light when you talk about it.",
            "Thanks. For a minute, I remembered something besides July.",
        },
    },
    tomorrow = {
        open = {
            "If the road's clear tomorrow, what do we need most?",
            "We should decide which chore gets daylight first.",
            "Before the next supply run, we should agree on what matters most.",
            "If there's trouble outside, I'd rather check it in daylight.",
            "Let's talk tomorrow before everyone scatters, %1.",
            "One good tool always seems to be needed in two places.",
        },
        reply = {
            "Water first. Everything else waits if the cans are empty.",
            "I'll check the fence before anyone heads out.",
            "A short run for food beats a long one with tired legs.",
            "Those tracks can wait until we can see both ends of the road.",
            "Leave the tools where everybody can find them. We'll take turns.",
            "Then we take turns. Nobody has to lose a day waiting.",
        },
        close = {
            "Fair. We'll make the call after breakfast.",
            "I'll tell the others when they come in.",
            "No heroic detours, then. We get what we need and come home.",
            "That sounds like a plan people might survive.",
            "We'll leave a note by the door so nobody misses it.",
            "Good. We'll write down who gets it first.",
        },
    },
    little_things = {
        open = {
            "Someone straightened these chairs. I noticed.",
            "There was a bird on the sill this morning. Just watching us.",
            "I found a blue cup in the cupboard. Kept it for no reason.",
            "The floor creaks in the same place every time. It's becoming familiar.",
            "I heard somebody humming while they worked today.",
            "This room still smells a little like coffee after the fire goes out.",
        },
        reply = {
            "A chair in the right place makes it easier to sit a while.",
            "Birds don't know the world ended. I envy them for that.",
            "Keep the cup. We're allowed to like things.",
            "Familiar sounds are better than surprising ones.",
            "I heard it too. I almost joined in.",
            "Coffee or smoke, I'll take a warm room either way.",
        },
        close = {
            "We should hold on to the little things. They add up.",
            "I hope the bird comes back tomorrow.",
            "I'll keep the blue cup a little longer, then.",
            "If it stops creaking, then I'll worry.",
            "I needed that thought more than I knew.",
            "All right. One quiet minute, then back to the world.",
        },
    },
}
local TABLE_THEME_KEYS = { "meal", "chores", "rain", "before", "tomorrow",
    "little_things" }
local function tableThemeAvailable(theme)
    if theme ~= "rain" then return true end
    if type(getClimateManager) ~= "function" then return false end
    local ok, manager = pcall(getClimateManager)
    return ok and manager ~= nil
        and select(1, U().call(manager, "isRaining")) == true
end
for theme, stages in pairs(TABLE_TALKS) do
    for stage, lines in pairs(stages) do
        POOLS["banter.table." .. theme .. "." .. stage] = { common = lines }
    end
end

-- The two book pools have many independently authored voice lines. These five
-- short beats keep the question and its answer together when used as a pair.
local BOOK_BEATS = {
    { "%1, what are you reading these days?", "An old paperback. I keep rereading the good parts, %1." },
    { "I found a good page today, %1. Want to hear it in my own words?", "Please. Tell me the part that stayed with you." },
    { "%1, if you could keep one book, which would it be?", "The one my mother read to me. I still remember her voice." },
    { "This book made me think of you, %1. In a good way.", "In a good way? Then you can tell me why." },
    { "%1, tell me whether you agree with this: people can change.", "I think they can. It takes more than saying it, though." },
}

local PAIRED_VOICES = {
    ["banter.camp.open"] = {
        [1] = { caring = { "%1, you have been quiet. I wanted to make sure you are okay." },
            practical = { "Supplies are counted and the place is standing. How are you, %1?" } },
    },
    ["banter.camp.reply"] = {
        [1] = { brave = { "Doing fine, %1. The dead should be worried about us." },
            practical = { "Fed, dry, and breathing. That is a good day now." } },
    },
    ["banter.shelter.open"] = {
        [2] = { caring = { "You look tired, %1. Talk to me." } },
    },
    ["banter.shelter.reply"] = {
        [2] = { caring = { "I'm tired, but I'm glad you're here, %1." } },
    },
    ["banter.meeting.hello"] = {
        [1] = {
            brave = { "Hey! Nice to meet somebody with a pulse. I am %1." },
            cautious = { "Hello. Stay where I can see you, please. I am %1." },
            caring = { "Hi. It's good to see you standing. I am %1." },
            practical = { "Hello. We can talk before anybody makes a bad decision. I am %1." },
        },
    },
    ["banter.meeting.reply"] = {
        [1] = {
            brave = { "Good to meet you, %1. I can handle myself." },
            cautious = { "Hello, %1. I'll keep my hands where you can see them." },
            caring = { "Hi, %1. It's good to see another person." },
            practical = { "Hello, %1. Talking first works for me." },
        },
    },
}

local function pairedBeatCount(topic)
    if topic == "banter.books.open" then return #BOOK_BEATS end
    local pool = POOLS[topic]
    return pool and type(pool.common) == "table" and #pool.common or 0
end

local function pairedSpec(topic, beat)
    if type(beat) ~= "number" then return nil end
    if topic == "banter.books.open" or topic == "banter.books.reply" then
        local pair = BOOK_BEATS[beat]
        return pair and { common = { pair[topic == "banter.books.open" and 1 or 2] } }
            or nil
    end
    local pool = POOLS[topic]
    local line = pool and type(pool.common) == "table" and pool.common[beat] or nil
    if line == nil then return nil end
    local result = { common = { line } }
    for voice, lines in pairs((PAIRED_VOICES[topic] or {})[beat] or {}) do
        result[voice] = lines
    end
    return result
end

-- Room definition names (Build 42 Distributions) grouped into one set of lines.
local ROOM_GROUPS = {
    policestorage = "police", policelocker = "police",
    prisoncells = "prison",
    church = "church",
    bar = "bar",
    liquorstore = "liquor",
    whiskeybottling = "whiskey",
    brewery = "brewery",
    classroom = "school", elementaryschool = "school",
    library = "library",
    gunstore = "gunstore",
    pharmacy = "pharmacy",
    hospitalroom = "hospital", medical = "hospital",
    morgue = "morgue",
    dentist = "dentist",
    spiffo_dining = "spiffos", spiffoskitchen = "spiffos",
    jayschicken_dining = "jays",
    gigamart = "grocery", grocery = "grocery",
    gasstore = "gas", fossoil = "gas",
    mechanic = "garage",
    hunting = "hunting",
    firestorage = "firehouse",
    armystorage = "army",
    theatre = "theatre",
    bowlingalley = "bowling",
    stripclub = "stripclub",
    laboratory = "lab",
    motelroom = "motel",
    laundry = "laundry",
    gym = "gym",
    musicstore = "music",
    bookstore = "books",
    zippeestore = "zippee",
}

-- First-visit remarks. `professions` lines replace the common ones when the
-- speaker used to work in a place like this.
local PLACE_LINES = {
    police = {
        common = {
            "Evidence locker. Somebody's finally getting away with it.",
            "If there's coffee left in the pot, nobody's been brave enough to try it.",
            "Wanted posters. Most of these fellas are walking around dead now. Still wanted.",
            "The sign says 'Serve and Protect'. Somebody should tell the sign.",
            "Nobody's answering the desk bell. Best service this place ever gave me.",
            "Crime scene tape. Bit late to cordon off the whole county.",
            "Leave the handcuffs. Freedom's got enough problems.",
            { "The paperwork survived. Of course the damn paperwork survived.", clean = "The paperwork survived. Of course the darn paperwork survived." },
        },
        professions = {
            policeofficer = {
                "Feels like every station I ever worked in. I know where I'd look first.",
                "A desk like this used to mean paperwork. Now I'd settle for a working radio.",
            },
            securityguard = { "Real cops. I used to wave at these guys from the mall." },
        },
    },
    prison = {
        common = {
            "Funny. Everybody in here's finally free.",
            "Three meals a day and a lock on the door. Doesn't sound so bad anymore.",
            "Somebody scratched a calendar in the wall. They stopped in July.",
            "Cells kept people in. Right now I'd settle for keeping things out.",
        },
        professions = {
            policeofficer = { "I used to bring people to cells like these. I never liked the sound of the locks." },
        },
    },
    church = {
        common = {
            "Pastor said the end was coming. Nobody asked for details.",
            "Pews are still warm. That's not a good sign.",
            "If there's a collection plate, it's the only thing in Kentucky still full.",
            "Say a word if you've got one. I ran out in July.",
        },
        caring = { "Mind your language in here. Even now." },
    },
    bar = {
        common = {
            "Last call was in July. Nobody told the regulars.",
            "Jukebox is out. Small mercies.",
            "Tab's still open. I'm not paying it.",
            "That barstool's got a dent shaped like a man. He's not coming back for it.",
            "The mirror behind the bottles makes this place look twice as disappointing.",
            "Bar nuts. Finally, something older than the disaster.",
            "Pool table's intact. Nobody left to argue over the rules.",
            { "Hell of a happy hour. Everybody's still here.", clean = "Heck of a happy hour. Everybody's still here." },
        },
    },
    liquor = {
        common = {
            "Kentucky's pharmacy. Open all hours now.",
            "Every bottle's a painkiller if you believe hard enough.",
            "Somebody got here first. Somebody always gets here first.",
            "Grab the cheap stuff. The good stuff makes you brave.",
        },
    },
    whiskey = {
        common = {
            "Kentucky's finest. I'd weep, but it'd waste water.",
            "Barrels as far as you can see. Heaven's got a waiting room.",
            "Forty years in oak. Shame to drink it now. Shame not to.",
            "Smell that? That's the state flower.",
        },
    },
    brewery = {
        common = {
            "Vats of beer and nobody to drink them. The real tragedy of the Knox Event.",
            "Warm beer is still beer. Don't let anybody tell you different.",
            "This place smells like every bad decision I made before '93.",
            "If the world ends, at least it ended here.",
        },
    },
    school = {
        common = {
            "Pop quiz. Capital of Kentucky? Wrong. It's Frankfort. It's always Frankfort.",
            "Somebody's still got a hall pass. Hope it covers the apocalypse.",
            "Chalkboard says 'Test on Monday'. Test's cancelled, kids.",
            "Always hated these little chairs. Now I hate them more.",
            "Gold stars in a drawer. We could use one for attendance.",
            "Lockers full of homework. The kids finally got their wish.",
            "Cafeteria trays. Lunch survived mostly unchanged, I expect.",
            "Report cards on the floor. Everybody gets an incomplete.",
        },
    },
    library = {
        common = {
            "Overdue since July. The fine's gotta be astronomical.",
            "Quiet in here. Library quiet, not dead quiet. I think.",
            "Every book on surviving is checked out. Figures.",
            "The librarian would shush the zombies. I'd pay to see it.",
        },
    },
    gunstore = {
        common = {
            "Second Amendment's still standing. The rest of us, less so.",
            "Check the racks. Somebody else may have had the same idea first.",
            "A gun shop in Kentucky. Let's see what was left behind.",
            "Loud is the enemy. Remember that before you fall in love in here.",
        },
        professions = {
            veteran = { "Army taught me to count rounds. This place teaches you to count what's missing." },
        },
    },
    pharmacy = {
        common = {
            "Somebody cleaned out the good stuff. The vitamins survived. Of course.",
            "Pharmacist's still in the back, I bet. Don't check.",
            "Aspirin's aspirin. Grab it.",
            "Prescriptions for the whole county. Most of them won't need it now.",
            "Childproof caps. Civilization's last line of defense.",
            "Read the labels. Guesswork's already killed enough people.",
            "The headache aisle looks popular. Can't imagine why.",
            "Bandages behind the counter. We finally have a reason to cut the line.",
        },
        professions = {
            doctor = { "Check the expiry dates. Then ignore them if you have to." },
            nurse = { "Antibiotics first, then bandages, then anything that says 'extra strength'." },
        },
    },
    hospital = {
        common = {
            "Hospitals went first. Everybody came here to get better.",
            "Don't look in the beds. Just don't.",
            "Visiting hours are over. Permanently.",
            "Smell of bleach and worse. Let's be quick.",
            "Wheelchairs by the door. Nobody came back to fold them.",
            "Waiting room magazines. Everyone here was waiting for something.",
            "Follow the clean floor. Stop when it starts looking occupied.",
            { "Damn place still smells like bad news and disinfectant.", clean = "Darn place still smells like bad news and disinfectant." },
        },
        professions = {
            doctor = { "I remember triage tags. We never had enough hands for every patient." },
            nurse = { "Hospitals like this ran on double shifts. I still dream about the call buttons." },
        },
    },
    morgue = {
        common = {
            "Guess the staff went home early. Then came back.",
            "The cold room's warm now. That's not how it's supposed to work.",
            "Everybody in here was dead before it was cool.",
            "Toe tags. At least somebody got a name.",
        },
        professions = {
            doctor = { "Tags on the toes. We used to be so organized." },
            nurse = { "I used to wheel patients down corridors like this. I can still hear the wheels." },
        },
    },
    dentist = {
        common = {
            "Nobody wants to be here. Not even now.",
            "That drill sound still gives me chills. Just the memory.",
            "Lollipops by the door. The good dentists had lollipops.",
            "Floss daily. Doctor's orders. Doctor's gone, but the order stands.",
        },
    },
    spiffos = {
        common = {
            "Spiffo's. Every meal came with a free existential crisis.",
            "Spiffo's still smiling. Somebody should stop him.",
            "Kids' meals and a mascot costume. This place was already a horror show.",
            "I had my tenth birthday at one of these. Nobody's cake survived.",
        },
        professions = {
            chef = { "I wouldn't feed this grill to a raccoon. And I've fed raccoons." },
            burgerflipper = { "I worked fryers for three summers. I can still hear the timer." },
        },
    },
    jays = {
        common = {
            "Jay's Chicken. Finger-licking and then some.",
            "Still smells like fry oil. The last good smell in Knox County.",
            "Bucket's empty. Story of '93.",
            "I'd kill for a biscuit. Carefully. Quietly.",
        },
        professions = {
            chef = { "Twelve herbs and spices my foot. It was salt and prayer." },
            burgerflipper = { "Every fast-food kitchen smells familiar. I know how to work a fryer." },
        },
    },
    grocery = {
        common = {
            "Aisle five, canned hope. Mostly gone.",
            "Shopping carts everywhere. Everybody left in a hurry.",
            "Dairy section. Hold your breath and keep walking.",
            "Price check on everything. Everything's free now. Everything's gone.",
            "Loyalty cards didn't prepare anybody for this.",
            "Take the cans without dents. We've had enough surprises inside things.",
            "Checkout lanes are clear. First time in county history.",
            "There's a sale sign. Finally, prices that match our wages.",
        },
    },
    gas = {
        common = {
            "Gas, snacks, and a bathroom key on a hubcap. Civilization.",
            "Pumps are dry, candy's stale, still better than most places.",
            "Somebody bought a lottery ticket here. Bad timing.",
            "Beef jerky lasts forever. It's about to prove it.",
            "Windshield cleaner's still here. Priorities survived.",
            "Road maps by the counter. Somebody might still need directions.",
            "Restroom key's gone. Last decent decision anybody made here.",
            "The pump says pay inside. We can negotiate with the floor.",
        },
        professions = {
            mechanics = { "Somebody left the air pump running. Old habits." },
        },
    },
    garage = {
        common = {
            "Somebody left a car on the lift. Rude.",
            "Smells like oil and regret. Good tools, though.",
            "Every garage has a calendar on the wall. This one's stuck on July.",
            "If there's a working battery in here, I want it.",
            "A mechanic's radio. Three songs, two stations, no good news.",
            "Someone labeled the drawers. Let's respect the one useful thing they did.",
            "Spare parts don't care how bad the world gets. They still don't fit.",
            "Keep the clean rags. Everything else here is wearing its own history.",
        },
        professions = {
            mechanics = { "Torque wrench, good sockets, and nobody took the creeper. Heaven." },
        },
    },
    firehouse = {
        common = {
            "Firehouse. Brave folks. Bad luck.",
            "The engine's still here. They never made it out.",
            "The pole's still there. Don't tempt me.",
            "Everybody runs from fire. These folks ran toward it. Toward everything.",
        },
        professions = {
            fireofficer = { "Lockers like these used to belong to people I knew. I don't want to open any." },
        },
    },
    army = {
        common = {
            "Army surplus. Mostly surplus now.",
            "Ration boxes. They taste like duty.",
            "Somebody stocked this for a war. Wrong war.",
            "If the army couldn't hold Knox, I'm not sure a shelf of helmets will.",
        },
        professions = {
            veteran = { "Smells like basic training. I didn't miss it." },
        },
    },
    theatre = {
        common = {
            "Last picture show in Knox County. Two thumbs down.",
            "Popcorn machine's still full. Stale, but full.",
            "Everybody loved a zombie movie. Right up until July.",
            "Quiet in the back row. Always was.",
        },
    },
    bowling = {
        common = {
            "Strike. Spare. Everybody else.",
            "Rental shoes. The true horror.",
            "Scoreboard still shows the last game. Somebody was winning.",
            "League night's cancelled. Forever.",
        },
    },
    stripclub = {
        common = {
            "I'm not saying anything. I'm just... not saying anything.",
            "Well. We're adults. Let's be adults and keep moving.",
            "Cash still in the tip jar. Nobody's that desperate. Yet.",
            "Mama would want me to cover my eyes. Mama's not here.",
        },
    },
    lab = {
        common = {
            "Whatever started this started somewhere. This room looks guilty.",
            "Biohazard stickers. Great. Love that for us.",
            "Somebody was running tests. The test ran them.",
            "Don't touch anything that glows. Or hums. Or breathes.",
        },
    },
    motel = {
        common = {
            "No vacancy. Plenty of vacancy.",
            "Ice machine's broken. Some things never change.",
            "Somebody hung the 'Do Not Disturb' sign. Respect it.",
            "Cheap sheets make good bandages. Just saying.",
            "Checkout at eleven. Looks like everybody missed it.",
            "Bible in the drawer. Somebody was hedging their bets.",
            "The towel deposit seems difficult to collect now.",
            "Two beds, one lock. Used to be a holiday.",
        },
    },
    laundry = {
        common = {
            "Somebody's still waiting on their spin cycle.",
            "Warm socks. Clean socks. I could cry.",
            "Coin-op. I've got coins. Nothing to feed.",
            "Lost-and-found box. Everybody's lost now.",
        },
    },
    gym = {
        common = {
            "Membership expired. So did the members.",
            "No pain, no gain. Plenty of pain lately.",
            "Treadmills. Running in place. We've all been doing that since July.",
            "Leg day's every day now. Running counts.",
        },
        professions = {
            fitnessinstructor = { "I used to yell 'one more rep' in gyms like this. Now I yell 'run'." },
        },
    },
    music = {
        common = {
            "A guitar with a busted string. Still more hopeful than the radio.",
            "Bluegrass section. Somebody grab a banjo. Or don't.",
            "Records don't need power. Just a turntable and faith.",
            "If I find a harmonica, you'll never hear the end of it.",
        },
    },
    books = {
        common = {
            "Self-help section's picked clean. Of course it is.",
            "Mystery novels. I know who did it. Everybody did it.",
            "Maps and field guides. Grab those before the romance.",
            "Smell of old paper. Almost like nothing happened.",
        },
    },
    hunting = {
        common = {
            "Field guides. Take one before we need it.",
            "The racks are empty. Somebody planned a long season.",
            "A store for hunting things that hunt back now.",
            "I used to come here for boots. I'd still take a good pair.",
        },
    },
    zippee = {
        common = {
            "Zippee Market. Zip in, zip out, like the jingle said.",
            "The hot dog roller's still rolling. No, it isn't. I just wish it was.",
            "Slushie machine. Blue flavor. A mystery forever.",
            "Twenty-four hours, seven days. They meant it.",
        },
    },
}

-- Hopeful companions sometimes read the dead county's institutional optimism
-- back to the room. These are place-specific so the register stays occasional
-- without becoming the same two poster jokes in every building.
local PLACE_HOPEFUL = {
    police = { "Sign says remain calm and await instructions. I'm doing my part.",
        "'Your County Cares.' Past tense, I think." },
    prison = { "Emergency shelter: secure doors, controlled entry. They certainly managed that.",
        "The notice promises orderly release. We may be a little outside office hours." },
    church = { "Poster calls this a community refuge. The community seems delayed.",
        "'Shelter, comfort, fellowship.' Two out of three would be excellent." },
    bar = { "County morale station. Refreshments subject to availability.",
        "The sign says drink responsibly. At last, an instruction still in force." },
    liquor = { "Emergency morale supplies. Somebody planned ahead after all.",
        "'Please ration purchases.' The county's honor system has seen better days." },
    whiskey = { "Strategic Kentucky reserve. National morale is apparently in barrels.",
        "Tour notice says every barrel is part of our future. Optimistic, that." },
    brewery = { "Poster says quality brings people together. It neglected to specify alive people.",
        "'Serving the community since 1948.' Service is currently self-directed." },
    school = { "Civil Defense assembly point. Form one orderly line, children.",
        "Poster says preparedness starts in the classroom. Class dismissed." },
    library = { "Public information center. Further updates are in the fiction aisle.",
        "Says here knowledge is protection. Good. We can carry several books." },
    gunstore = { "Personal defense guidance: stay calm, check your target, conserve ammunition.",
        "The safety poster says every weapon has an owner. Applications are open." },
    pharmacy = { "County health notice: keep three days of medicine. Optimistic, that.",
        "'Ask your pharmacist.' I'd love to. Office hours appear irregular." },
    hospital = { "Sign says report symptoms promptly. We are a few weeks behind schedule.",
        "Poster says the situation is under control. It's dated July." },
    morgue = { "Public Health says every case will be recorded. They ran out of tags first.",
        "The form says final disposition pending. We can help with that part." },
    dentist = { "Emergency notice says routine appointments may be delayed. Fair assessment.",
        "Poster says a healthy smile builds confidence. The model has all his teeth." },
    spiffos = { "Approved family feeding station. Mascot remains calm and operational.",
        "Poster promises a meal and a smile. We may have to supply both." },
    jays = { "Community hot-meal site. Hot is aspirational, but meal sounds good.",
        "The sign says every bucket brings folks together. Bring a can opener." },
    grocery = { "Leaflet here: three days of water per person. Optimistic, that.",
        "'No need to panic-buy.' Somebody printed that with a straight face." },
    gas = { "Evacuation route fuel point. Please have exact change and a working nation.",
        "Sign says check fuel before travel. Clear, practical, several weeks late." },
    garage = { "Emergency motor pool instructions. Step one: locate an authorized mechanic.",
        "Poster says preventive maintenance keeps Kentucky moving. We'll do our part." },
    firehouse = { "County Emergency Services: always ready. They were. That was the trouble.",
        "The board says help is one call away. Telephone service not included." },
    army = { "Notice says the situation is contained. Someone laminated this.",
        "'Cooperate with military authorities.' Awaiting authorities." },
    theatre = { "Civil Defense information film at seven. Feature presentation postponed.",
        "The screen promises important public guidance. Concessions sold separately." },
    bowling = { "County notice says recreation maintains public morale. Roll carefully.",
        "'League play builds community resilience.' Finally, a plan with lanes." },
    stripclub = { "Approved recreation venue. Official guidance remains tactfully vague.",
        "Poster says support local workers. The county really did think of everything." },
    lab = { "Biohazard notice says trained personnel only. Good news: nobody is checking.",
        "The placard says the situation is under control. Strong wording for this room." },
    motel = { "Temporary evacuation lodging. Checkout time has been generously extended.",
        "Sign says clean rooms and friendly service. One of those may still be true." },
    laundry = { "Sanitation protects the community. At last, advice we can actually use.",
        "Poster says cleanliness is everyone's duty. Quarters are everyone's problem." },
    gym = { "Prepared citizens stay fit. The county would be proud of all this running.",
        "Civil Defense fitness standard: remain mobile. We are exceeding expectations." },
    music = { "Morale broadcast equipment. Stay tuned for further updates. I'm all ears.",
        "Poster says music keeps communities strong. Power supply not pictured." },
    books = { "Official preparedness guides, revised annually. July interrupted revisions.",
        "Says here informed citizens make calm citizens. Let's take two." },
    zippee = { "Designated emergency supply point, open twenty-four hours. Technically true.",
        "The sign promises fast service in any crisis. Self-service counts." },
}

local VOICE_KEYS = { "common", "brave", "cautious", "caring", "practical", "stressed" }

local poolsRegistered = false
local function registerPools()
    if poolsRegistered then return end
    if not SC.Dialogue or type(SC.Dialogue.define) ~= "function" then return end
    for topic, specification in pairs(POOLS) do SC.Dialogue.define(topic, specification, "Banter") end
    for group, entry in pairs(PLACE_LINES) do
        local specification = {}
        for _, key in ipairs(VOICE_KEYS) do specification[key] = entry[key] end
        specification.hopeful = PLACE_HOPEFUL[group]
        SC.Dialogue.define("banter.place." .. group, specification, "Banter")
        for profession, lines in pairs(entry.professions or {}) do
            SC.Dialogue.define("banter.place." .. group .. "." .. profession, {
                common = lines, hopeful = PLACE_HOPEFUL[group],
            }, "Banter")
        end
    end
    poolsRegistered = true
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

local function freshParty()
    return {
        lastFlavorAt = -math.huge,
        lastDistractionAt = -math.huge,
        lastRefusalAt = -math.huge,
        lastPlaceAt = -math.huge,
        lastJokeAt = -math.huge,
        lastRoutineAt = -math.huge,
        lastFollowAt = -math.huge,
        lastPassengerAt = -math.huge,
        lastIntrusiveAt = -math.huge,
        intrusiveRecent = {},
        intrusiveRecentSet = {},
        routineRecent = {},
        routineRecentSet = {},
        lastMovedAt = -math.huge,
        idle = nil,
        placeKeys = {},
        placeKeyCount = 0,
        exchange = nil,
        metPairs = {},
        metPairCount = 0,
        campPairs = {},
        campPairCount = 0,
        lastCampConversationAt = -math.huge,
        lastInteriorAt = -math.huge,
        interiorCursor = 0,
    }
end

local party = freshParty()
local actors = setmetatable({}, { __mode = "k" })

local function actorState(actor)
    local state = actors[actor]
    if not state then
        state = { seenPlaces = {} }
        actors[actor] = state
    end
    return state
end

local function commandState(actor, supplied)
    if type(supplied) == "table" then return supplied end
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, state = pcall(SC.Commands.peek, actor)
        if ok and type(state) == "table" then return state end
    end
    return {}
end

local function enabled()
    return U() ~= nil and U().config("banterEnabled") ~= false
end

-- Chance in percent. ZombRand in game; a stable hash of actor and second in
-- the headless harness.
local function roll(percent, actor, current)
    percent = tonumber(percent) or 0
    if percent >= 100 then return true end
    if percent <= 0 then return false end
    if type(ZombRand) == "function" then
        local ok, value = pcall(ZombRand, 100)
        if ok and tonumber(value) then return tonumber(value) < percent end
    end
    local hash = U().stableHash(tostring(U().idOf(actor)) .. ":"
        .. tostring(math.floor((tonumber(current) or 0) / 1000)))
    return math.abs(tonumber(hash) or 0) % 100 < percent
end

local function speak(actor, topic, commands, arguments, options)
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return false end
    registerPools()
    local settings = type(options) == "table" and options or {}
    settings.state = commands
    local specification = settings.specification
    local ok, spoken, line, detail = pcall(SC.Dialogue.say,
        actor, topic, specification, arguments, settings)
    return ok and spoken == true, line, detail
end

local function lastSpokenAt(actor)
    if SC.Dialogue and type(SC.Dialogue.lastSpokenAt) == "function" then
        return tonumber(SC.Dialogue.lastSpokenAt(actor))
    end
    return nil
end

local function awake(actor)
    local asleep, known = U().call(actor, "isAsleep")
    return known and asleep == false
end

-- Optional company must not take the small gaps between a sleep survey, door
-- interaction and bed entry. Native isAsleep becomes true only after arrival.
local function sleepHasPriority(actor)
    local downtime = SC.Downtime
    local state = downtime and type(downtime.peek) == "function" and downtime.peek(actor)
    if state and state.active and state.active.kind == "rest_bed" then return true end
    local supervisor = SC.ActionSupervisor
    local token = supervisor and type(supervisor.current) == "function" and supervisor.current(actor)
    if token and token.owner == "downtime" and token.action == "rest_bed" then return true end
    local utility = U()
    local fatigue = type(utility.characterStatValue) == "function"
        and utility.characterStatValue(actor, "FATIGUE", 0) or 0
    return (tonumber(fatigue) or 0) >= U().config("needsFatigueEmergency")
end

local function calm(snapshot)
    if type(snapshot) ~= "table" then return true end
    if (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) > 0 then return false end
    if (tonumber(snapshot.immediateCount) or 0) > 0 then return false end
    if (tonumber(snapshot.pressure) or 0) > 0 then return false end
    local playerState = snapshot.player
    if type(playerState) == "table" and (tonumber(playerState.danger) or 0) > 0 then return false end
    return true
end

local function recordSnapshot(record)
    local runtime = type(record) == "table" and record.runtime or nil
    if type(runtime) ~= "table" then return nil end
    return type(runtime.senses) == "table" and runtime.senses.current or runtime.snapshot
end

local function professionOf(commands)
    local profile = type(commands) == "table" and commands.personalityProfile or nil
    local value = type(profile) == "table" and profile.profession or nil
    if value == nil then return nil end
    value = string.lower(tostring(value))
    value = string.match(value, "[^:%.]+$") or value
    return (string.gsub(value, "[^%w]", ""))
end

-- Speech-only observations can coexist with an owned action. Exchanges that
-- face or move actors still require an idle speaker.
local function available(record, player, current, radius, speechOnly)
    local actor = type(record) == "table" and record.actor or nil
    local utility = U()
    if actor == nil or not utility.isValidActor(actor) or utility.isDead(actor)
        or not awake(actor) or sleepHasPriority(actor) then return nil end
    -- Routine remarks can usually overlap work. A rescue needs both people.
    if SC.ActionSupervisor and SC.ActionSupervisor.peekOwner
        and SC.ActionSupervisor.peekOwner(actor) == "rescue" then return nil end
    local commands = commandState(actor)
    if commands.recruited ~= true then return nil end
    if not calm(recordSnapshot(record)) then return nil end
    if not utility.sameFloor(actor, player) or utility.distance(actor, player) > radius then
        return nil
    end
    if not speechOnly and SC.ActionSupervisor
        and type(SC.ActionSupervisor.current) == "function"
        and SC.ActionSupervisor.current(actor) ~= nil then return nil end
    if not speechOnly and SC.Positioning
        and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(actor) ~= nil then return nil end
    local spokenAt = lastSpokenAt(actor)
    if spokenAt and current - spokenAt < U().config("banterSpeakerQuietMs") then return nil end
    return commands
end

local budgetAllows
local intrusiveRemember

local function callName(speaker, listener, context)
    if SC.Names and type(SC.Names.callName) == "function" then
        local ok, name = pcall(SC.Names.callName, speaker, listener, context)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    local name = tostring(U().nameOf(listener) or "")
    return string.match(name, "^(%S+)") or "friend"
end

local function pairKey(first, second)
    local firstId, secondId = tostring(U().idOf(first)), tostring(U().idOf(second))
    if secondId < firstId then firstId, secondId = secondId, firstId end
    return firstId .. "|" .. secondId
end

local function rememberPair(mapName, countName, key, current, limit)
    local map = party[mapName]
    if map[key] ~= nil then map[key] = current return end
    if party[countName] >= limit then
        party[mapName], party[countName] = {}, 0
        map = party[mapName]
    end
    map[key] = current
    party[countName] = party[countName] + 1
end

local function recordForActor(records, actor)
    for _, record in ipairs(records or {}) do
        if type(record) == "table" and record.actor == actor then return record end
    end
    return nil
end

local function freeSurvivor(record, current)
    local actor = type(record) == "table" and record.actor or nil
    local utility = U()
    if not actor or not utility.isValidActor(actor) or utility.isDead(actor)
        or not awake(actor) or sleepHasPriority(actor)
        or not calm(recordSnapshot(record)) then return nil end
    if SC.ActionSupervisor and type(SC.ActionSupervisor.current) == "function"
        and SC.ActionSupervisor.current(actor) ~= nil then return nil end
    if SC.Positioning and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(actor) ~= nil then return nil end
    local spokenAt = lastSpokenAt(actor)
    if spokenAt and current - spokenAt < U().config("banterSpeakerQuietMs") then return nil end
    return commandState(actor)
end

local function faceConversation(first, second, action, firstEmote, secondEmote,
        exchangeId)
    if SC.Positioning and type(SC.Positioning.beginConversation) == "function" then
        local firstOk, firstAccepted = pcall(SC.Positioning.beginConversation,
            first, second, { action = action, emote = firstEmote,
                exchangeId = exchangeId, timeoutMs = 30000 })
        if not firstOk or firstAccepted ~= true then return false end
        local secondOk, secondAccepted = pcall(SC.Positioning.beginConversation,
            second, first, { action = action, emote = secondEmote,
                exchangeId = exchangeId, timeoutMs = 30000 })
        if not secondOk or secondAccepted ~= true then
            SC.Positioning.cancelConversation(first, "conversation_rejected")
            return false
        end
        return true
    end
    U().move(first, "walk", { action = "face_conversation", target = second,
        socialMovement = true, stableFacing = true })
    U().move(second, "walk", { action = "face_conversation", target = first,
        socialMovement = true, stableFacing = true })
    return true
end

local tableServesPair
local quietAction = {
    sit = true, rest_floor = true,
    read = true, write_diary = true,
    window_watch = true, tv_watch = true, gear_check = true, radio_check = true,
    tidy_camp = true, weather_recovery = true, clean_base = true,
}

local function beginExchange(first, second, openTopic, replyTopic,
        firstCommands, secondCommands, current, kind, faceToFace)
    local key = pairKey(first, second)
    local salt = kind .. ":open:" .. key .. ":" .. tostring(current)
    local count = pairedBeatCount(openTopic)
    local beat = count > 0 and math.abs(tonumber(U().stableHash(salt)) or 0)
        % count + 1 or nil
    local exchangeId = key .. ":" .. tostring(current)
    local posed = faceToFace ~= false
    if posed and not faceConversation(first, second, kind,
        kind == "meeting" and "wave" or "yes", "yes", exchangeId) then
        return false, "conversation_position_unavailable"
    end
    local firstArgument = kind == "meeting" and tostring(
        SC.Names and type(SC.Names.displayName) == "function"
            and SC.Names.displayName(first, false) or U().nameOf(first))
        or callName(first, second, { salt = salt })
    local spoken, line, detail = speak(first, openTopic, firstCommands,
        { firstArgument }, { salt = salt, specification = pairedSpec(openTopic, beat) })
    if not spoken then
        if posed and SC.Positioning then
            SC.Positioning.cancelConversation(first, "conversation_speech_rejected")
            SC.Positioning.cancelConversation(second, "conversation_speech_rejected")
        end
        return false, "conversation_speech_rejected"
    end
    local beatDelay = U().config("companionConversationReplyMs")
    party.exchange = {
        id = exchangeId, first = first, second = second, replyTopic = replyTopic,
        firstCommands = firstCommands, secondCommands = secondCommands,
        firstRecruited = firstCommands.recruited == true,
        secondRecruited = secondCommands.recruited == true,
        firstSpokenAt = lastSpokenAt(first), firstSpokenTopic = openTopic,
        secondSpokenAt = lastSpokenAt(second),
        secondSpokenTopic = SC.Dialogue.lastSpokenTopic(second),
        firstReadableUntil = type(detail) == "table" and detail.displayUntil
            or current + (U().speechDisplayMillis and U().speechDisplayMillis(line) or 8000),
        beat = beat, faceToFace = posed,
        nextAt = current + beatDelay,
        expiresAt = current + math.max(U().config("companionConversationTimeoutMs"),
            beatDelay + 5000), kind = kind,
    }
    party.lastFlavorAt = current
    if kind=="meeting" and SC.LifeEvents and SC.LifeEvents.observed then
        local firstId,secondId=U().idOf(first),U().idOf(second)
        local known=false
        for _,row in ipairs(SC.Community and SC.Community.historyRows and SC.Community.historyRows() or {}) do
            if row.kind=="first_meeting" and (row.sourceId==firstId and row.targetId==secondId
                or row.sourceId==secondId and row.targetId==firstId) then known=true break end
        end
        if not known then SC.LifeEvents.observed("first_meeting",first,{
            participants={firstId,secondId},targetId=secondId,targetName=U().nameOf(second),outcome="introduced"}) end
    end
    return true, openTopic
end

local function exchangeParticipantReady(record, actor, other, exchange, recruited)
    local utility = U()
    if not record or not utility.isValidActor(actor) or utility.isDead(actor)
        or not awake(actor) or sleepHasPriority(actor)
        or not calm(recordSnapshot(record)) then return false end
    if recruited ~= nil and (commandState(actor).recruited == true) ~= recruited then
        return false
    end
    if exchange.kind ~= "intrusive" then
        local supervisor = SC.ActionSupervisor
        local token = supervisor and type(supervisor.current) == "function"
            and supervisor.current(actor) or nil
        if token ~= nil and (exchange.faceToFace or exchange.kind == "meeting"
            or token.owner ~= "downtime" or quietAction[token.action] ~= true) then
            return false
        end
        local positioning = SC.Positioning
        local pose = positioning and type(positioning.activeConversation) == "function"
            and positioning.activeConversation(actor) or nil
        if exchange.faceToFace then
            if not pose or pose.exchangeId ~= exchange.id
                or pose.partner ~= other then return false end
        elseif pose then
            return false
        end
    end
    return true
end

local function speechUnchanged(actor, priorAt, priorTopic)
    if priorAt == nil then return true end
    local now = lastSpokenAt(actor) or -math.huge
    if now > priorAt then return false end
    return now < priorAt or SC.Dialogue.lastSpokenTopic(actor) == priorTopic
end

local function releaseExchangePositions(exchange, reason)
    if not exchange.faceToFace or not SC.Positioning
        or type(SC.Positioning.activeConversation) ~= "function"
        or type(SC.Positioning.cancelConversation) ~= "function" then return end
    for _, actor in ipairs({ exchange.first, exchange.second }) do
        local pose = SC.Positioning.activeConversation(actor)
        if pose and pose.exchangeId == exchange.id then
            SC.Positioning.cancelConversation(actor, reason)
        end
    end
end

-- Whether this person is only chatting with another one of LF's people.
function Banter.inSmallTalk(actor)
    local exchange = party.exchange
    if not exchange or actor ~= exchange.first and actor ~= exchange.second then return false end
    local pose = SC.Positioning and SC.Positioning.activeConversation(actor)
    return pose ~= nil and pose.exchangeId == exchange.id
end

function Banter.releaseExchangeFor(actors)
    local exchange = party.exchange
    if not exchange then return end
    for _, actor in ipairs(actors) do
        if actor == exchange.first or actor == exchange.second then
            party.exchange = nil
            if exchange.ticket and SC.Scenes then SC.Scenes.cancel(exchange.ticket) end
            releaseExchangePositions(exchange, "conversation_interrupted")
            return
        end
    end
end

local sceneHost
local function exchangePulse(records, current)
    local exchange = party.exchange
    if type(exchange) ~= "table" then return false, "no_exchange", false end
    if exchange.kind == "intrusive" and U().config("intrusiveThoughtsEnabled") == false then
        releaseExchangePositions(exchange, "intrusive_disabled")
        party.exchange = nil
        return false, "intrusive_disabled", false
    end
    if exchange.generalized and SC.Scenes then
        local spoken, reason, busy = SC.Scenes.advance(exchange, records, current, sceneHost())
        if not busy then party.exchange = nil end
        return spoken, reason, busy
    end
    if current >= (exchange.expiresAt or 0) then
        releaseExchangePositions(exchange, "conversation_timed_out")
        party.exchange = nil
        return false, "conversation_expired", false
    end
    local firstRecord = recordForActor(records, exchange.first)
    local secondRecord = recordForActor(records, exchange.second)
    if not exchangeParticipantReady(firstRecord, exchange.first, exchange.second,
            exchange, exchange.firstRecruited)
        or not exchangeParticipantReady(secondRecord, exchange.second, exchange.first,
            exchange, exchange.secondRecruited)
        or not speechUnchanged(exchange.first, exchange.firstSpokenAt,
            exchange.firstSpokenTopic)
        or not speechUnchanged(exchange.second, exchange.secondSpokenAt,
            exchange.secondSpokenTopic)
        or not U().sameFloor(exchange.first, exchange.second)
        or U().distance(exchange.first, exchange.second)
            > U().config("campConversationDistance")
        or (exchange.kind ~= "intrusive" and not (U().canSee(exchange.first,
            exchange.second) or U().canSee(exchange.second, exchange.first)))
        or (exchange.kind ~= "intrusive" and SC.Factions
            and type(SC.Factions.isHostileBetween) == "function"
            and SC.Factions.isHostileBetween(exchange.first, exchange.second,
                exchange.player)) then
        releaseExchangePositions(exchange, "conversation_interrupted")
        party.exchange = nil
        return false, "conversation_interrupted", false
    end
    if exchange.kind == "table" and not tableServesPair(exchange.first,
        exchange.second, exchange.tableObject) then
        releaseExchangePositions(exchange, "table_conversation_interrupted")
        party.exchange = nil
        return false, "table_conversation_interrupted", false
    end
    if exchange.kind == "intrusive" then
        local replyCommands = freeSurvivor(secondRecord, current)
        if not replyCommands or replyCommands.recruited ~= true
            or select(1, U().call(exchange.second, "isMoving")) == true then
            releaseExchangePositions(exchange, "intrusive_reply_busy")
            party.exchange = nil
            return false, "intrusive_reply_busy", false
        end
    end
    if current < (exchange.nextAt or 0) then return false, "conversation_waiting", true end
    local closing = exchange.stage == "close"
    local speaker = closing and exchange.first or exchange.second
    local topic = closing and exchange.closeTopic or exchange.replyTopic
    local commands = commandState(speaker)
    local other = closing and exchange.second or exchange.first
    local salt = exchange.kind .. ":" .. (closing and "close" or "reply") .. ":"
        .. pairKey(exchange.first, exchange.second) .. ":" .. tostring(current)
    local spoken, _, detail = speak(speaker, topic, commands,
        { callName(speaker, other, { salt = salt }) }, {
            salt = salt,
            specification = pairedSpec(topic, exchange.beat),
            excludedLines = exchange.kind == "intrusive"
                and party.intrusiveRecentSet or nil,
            recentLimit = exchange.kind == "intrusive"
                and U().config("intrusiveRecentLimit") or nil,
        })
    if not spoken then
        releaseExchangePositions(exchange, "conversation_reply_rejected")
        party.exchange = nil
        return false, "conversation_reply_rejected", false
    end
    party.lastFlavorAt = current
    if closing then
        exchange.firstSpokenAt = lastSpokenAt(speaker)
        exchange.firstSpokenTopic = topic
    else
        exchange.secondSpokenAt = lastSpokenAt(speaker)
        exchange.secondSpokenTopic = topic
    end
    if exchange.kind == "intrusive" then
        intrusiveRemember(type(detail) == "table" and detail.lineKey)
    end
    if not closing and exchange.closeTopic then
        exchange.stage = "close"
        exchange.nextAt = math.max(current + U().config("companionConversationReplyMs"),
            tonumber(exchange.firstReadableUntil) or current)
        exchange.expiresAt = exchange.nextAt + 5000
        return true, topic, true
    end
    releaseExchangePositions(exchange, "conversation_finished")
    party.exchange = nil
    return true, topic, false
end

local function greetingPulse(player, records, current)
    if not budgetAllows(current) then return false, "flavor_budget" end
    local radius = U().config("meetingGreetingDistance")
    local playerRadius = U().config("meetingGreetingPlayerDistance")
    local candidates, checkedCommands = {}, {}
    local peekExisting = SC.Commands and SC.Commands.peekExisting
    for _, record in ipairs(records or {}) do
        local commands = type(peekExisting) == "function" and peekExisting(record.actor)
        if type(commands) ~= "table" or commands.recruited ~= true then
            candidates[#candidates + 1] = record
        end
    end
    for _, firstRecord in ipairs(records or {}) do
        local first = firstRecord.actor
        local firstCommands = available(firstRecord, player, current, playerRadius)
        if firstCommands then
            if SC.NicknameLife and type(SC.NicknameLife.maybeCoin) == "function"
                and U().sameFloor(first, player)
                and U().distance(first, player) <= radius then
                local salt = "player:coin:" .. tostring(U().idOf(first))
                    .. ":" .. tostring(current)
                local ok, coined = pcall(SC.NicknameLife.maybeCoin, first, player, salt)
                if ok and coined == true then
                    party.lastFlavorAt = current
                    return true, "nickname_coin_player"
                end
            end
            for _, secondRecord in ipairs(candidates) do
                local second = secondRecord.actor
                local secondCommands = checkedCommands[secondRecord]
                if second ~= first and secondCommands == nil then
                    -- Keep refusals so later speakers do not repeat eligibility checks.
                    secondCommands = freeSurvivor(secondRecord, current) or false
                    checkedCommands[secondRecord] = secondCommands
                end
                if second ~= first and secondCommands and secondCommands.recruited ~= true
                    and U().sameFloor(first, second) and U().distance(first, second) <= radius
                    and U().canSee(first, second)
                    and not (SC.Factions and type(SC.Factions.isHostileBetween) == "function"
                        and SC.Factions.isHostileBetween(first, second, player)) then
                    local key = pairKey(first, second)
                    if party.metPairs[key] == nil then
                        local spoken, topic = beginExchange(first, second,
                            "banter.meeting.hello", "banter.meeting.reply",
                            firstCommands, secondCommands, current, "meeting")
                        if spoken then
                            party.exchange.player = player
                            rememberPair("metPairs", "metPairCount", key, current,
                                math.max(16, math.floor(U().config("meetingGreetingMemoryLimit"))))
                            return true, topic
                        end
                        return false, topic
                    end
                end
            end
        end
    end
    return false, "no_new_survivor_nearby"
end

-- The camp boundary plus the work zones in its reach band (logging, farm,
-- burial ground, pyre). Residents and followers spend camp time there too,
-- and the boundary alone left the logging area silent.
local function atCamp(actor)
    local life = SC.BaseLife
    if not life or type(life.isInside) ~= "function" then return false end
    if life.isInside(actor) == true then return true end
    local reach = type(life.REACH_ZONE_KINDS) == "table" and life.REACH_ZONE_KINDS or {}
    for kind in pairs(reach) do
        if life.isInside(actor, kind) == true then return true end
    end
    return false
end

local function shelteredTogether(first, second)
    local firstSquare = U().squareOf(first)
    local secondSquare = U().squareOf(second)
    local firstRoom = firstSquare and select(1, U().call(firstSquare, "getRoom"))
    local secondRoom = secondSquare and select(1, U().call(secondSquare, "getRoom"))
    if firstRoom == nil or secondRoom == nil then return false end
    local firstBuilding = select(1, U().call(firstRoom, "getBuilding"))
    local secondBuilding = select(1, U().call(secondRoom, "getBuilding"))
    return firstBuilding ~= nil and firstBuilding == secondBuilding
end

local function isTableFurniture(object)
    local sprite = select(1, U().call(object, "getSprite"))
    local properties = sprite and select(1, U().call(sprite, "getProperties"))
    return properties ~= nil
        and select(1, U().call(properties, "has", "IsTable")) == true
end

local function seatedForConversation(actor)
    if select(1, U().call(actor, "isSittingOnFurniture")) ~= true
        or select(1, U().call(actor, "isAsleep")) == true
        or select(1, U().call(actor, "isMoving")) == true then return false end
    local supervisor = SC.ActionSupervisor
    local token = supervisor and type(supervisor.current) == "function"
        and supervisor.current(actor) or nil
    if token and (token.owner ~= "downtime" or token.action ~= "sit") then
        return false
    end
    return not (SC.Positioning
        and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(actor) ~= nil)
end

tableServesPair = function(first, second, object)
    if object == nil or not seatedForConversation(first)
        or not seatedForConversation(second) then return false end
    local firstSquare, secondSquare = U().squareOf(first), U().squareOf(second)
    local tableSquare = U().squareOf(object)
    local room = firstSquare and select(1, U().call(firstSquare, "getRoom"))
    if room == nil or not secondSquare or not tableSquare
        or select(1, U().call(secondSquare, "getRoom")) ~= room
        or select(1, U().call(tableSquare, "getRoom")) ~= room
        or not isTableFurniture(object)
        or (U().distance(first, tableSquare) or math.huge) > 2.25
        or (U().distance(second, tableSquare) or math.huge) > 2.25 then
        return false
    end
    local stillThere = false
    U().squareObjects(tableSquare, function(candidate)
        if candidate == object then stillThere = true return false end
        return true
    end, 48)
    return stillThere
end

local function conversationTable(first, second)
    second = second or first
    if not seatedForConversation(first) or not seatedForConversation(second)
        then return nil end
    local ax, ay, az = U().position(first)
    if ax == nil then return nil end
    for dx = -2, 2 do
        for dy = -2, 2 do
            local square = U().gridSquare(ax + dx, ay + dy, az)
            local found
            U().squareObjects(square, function(object)
                if tableServesPair(first, second, object) then
                    found = object
                    return false
                end
                return true
            end, 24)
            if found then return found end
        end
    end
    return nil
end

local function availableForQuietTalk(record, player, current, radius)
    local commands = available(record, player, current, radius, true)
    if not commands then return nil end
    if commands.order == "guard" or commands.order == "work" then return nil end
    if SC.Positioning and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(record.actor) ~= nil then return nil end
    local supervisor = SC.ActionSupervisor
    local token = supervisor and type(supervisor.current) == "function"
        and supervisor.current(record.actor) or nil
    if token ~= nil and (token.owner ~= "downtime"
        or quietAction[token.action] ~= true) then return nil end
    return commands, token == nil and commands.order ~= "base_duty"
end

sceneHost = function()
    return { quiet = availableForQuietTalk, ready = exchangeParticipantReady,
        calm = function(record) return calm(recordSnapshot(record)) end,
        record = recordForActor, unchanged = speechUnchanged,
        atCamp = atCamp, release = releaseExchangePositions,
        budget = function(current) return Banter.incidentalBudgetAllows(current) end,
        spend = function(current) party.lastFlavorAt = current end,
        face = function(first, second, sceneId)
            return faceConversation(first, second, "scene", "yes", "yes", sceneId)
        end,
        say = function(actor, topic, specification, options)
            options.specification = specification
            return speak(actor, topic, commandState(actor), nil, options)
        end }
end

local function sceneStartPulse(player, records, current, priorityOnly)
    if party.exchange then return false, "scene_busy", true end
    local scene, reason, waiting = SC.Scenes.tryStart(player, records, current, sceneHost(), priorityOnly)
    if scene then
        party.exchange = scene
        party.lastCampConversationAt = current
        for _, role in ipairs(scene.roles) do actorState(role.actor).lastCampTalkAt = current end
        return true, reason, true
    end
    return false, reason, waiting
end

local function campConversationPulse(player, records, current)
    if SC.Scenes then return sceneStartPulse(player, records, current, false) end
    if current - party.lastCampConversationAt
        < scaledChatterGap(U().config("campConversationPartyCooldownMs")) then
        return false, "camp_conversation_cooldown"
    end
    if not Banter.incidentalBudgetAllows(current) then return false, "flavor_budget" end
    local radius = U().config("campConversationDistance")
    local actorCooldown = scaledChatterGap(U().config("campConversationActorCooldownMs"))
    local candidates = {}
    for _, record in ipairs(records or {}) do
        local commands, freeToFace = availableForQuietTalk(record, player, current,
            U().config("meetingGreetingPlayerDistance"))
        local moving, movingOk
        if record.actor then moving, movingOk = U().call(record.actor, "isMoving") end
        if commands and (atCamp(record.actor)
            or select(1, U().call(U().squareOf(record.actor), "getRoom")) ~= nil)
            and movingOk and moving == false
            and current - (actorState(record.actor).lastCampTalkAt or -math.huge)
                >= actorCooldown then
            candidates[#candidates + 1] = {
                record = record, commands = commands, freeToFace = freeToFace,
            }
        end
    end
    for firstIndex = 1, #candidates do
        for secondIndex = firstIndex + 1, #candidates do
            local first, second = candidates[firstIndex], candidates[secondIndex]
            local firstActor, secondActor = first.record.actor, second.record.actor
            local key = pairKey(firstActor, secondActor)
            local prior = tonumber(party.campPairs[key]) or -math.huge
            local campPair = atCamp(firstActor) and atCamp(secondActor)
            if (campPair or shelteredTogether(firstActor, secondActor))
                and U().sameFloor(firstActor, secondActor)
                and U().distance(firstActor, secondActor) <= radius
                and U().canSee(firstActor, secondActor)
                and current - prior >= scaledChatterGap(U().config("campConversationPairCooldownMs")) then
                local tableObject = conversationTable(firstActor, secondActor)
                local openTopic = campPair and "banter.camp.open"
                    or "banter.shelter.open"
                local replyTopic = campPair and "banter.camp.reply"
                    or "banter.shelter.reply"
                -- A carried library book gives a quiet pair something
                -- concrete to discuss. Keep ordinary camp talk in rotation.
                local bookConversation = SC.Downtime
                    and type(SC.Downtime.hasBookToDiscuss) == "function"
                    and (SC.Downtime.hasBookToDiscuss(firstActor)
                        or SC.Downtime.hasBookToDiscuss(secondActor))
                    and U().stableHash(key .. ":books:" .. tostring(math.floor(current / 60000)))
                        % 3 == 0
                if bookConversation then
                    openTopic, replyTopic = "banter.books.open", "banter.books.reply"
                end
                local closeTopic, conversationKind
                if tableObject then
                    local salt = math.abs(tonumber(U().stableHash(key .. ":table:"
                        .. tostring(math.floor(current / 60000)))) or 0)
                    local milliAtTable = first.commands.folk == "milli_tea_and_trouble"
                        or second.commands.folk == "milli_tea_and_trouble"
                    local theme
                    if milliAtTable and salt % 3 == 0 then
                        theme = "tea"
                    else
                        local index = salt % #TABLE_THEME_KEYS + 1
                        if not tableThemeAvailable(TABLE_THEME_KEYS[index]) then
                            index = index % #TABLE_THEME_KEYS + 1
                        end
                        theme = TABLE_THEME_KEYS[index]
                    end
                    local prefix = "banter.table." .. theme
                    openTopic, replyTopic, closeTopic = prefix .. ".open",
                        prefix .. ".reply", prefix .. ".close"
                    conversationKind = "table"
                else
                    conversationKind = campPair and "camp" or "shelter"
                end
                if SC.NicknameLife and type(SC.NicknameLife.maybeCoin) == "function" then
                    local coinSalt = conversationKind .. ":coin:" .. key
                        .. ":" .. tostring(current)
                    local ok, coined = pcall(SC.NicknameLife.maybeCoin,
                        firstActor, secondActor, coinSalt)
                    if ok and coined == true then
                        actorState(firstActor).lastCampTalkAt = current
                        actorState(secondActor).lastCampTalkAt = current
                        rememberPair("campPairs", "campPairCount", key, current, 128)
                        party.lastCampConversationAt = current
                        party.lastFlavorAt = current
                        return true, "nickname_coin"
                    end
                end
                local spoken, topic = beginExchange(firstActor, secondActor,
                    openTopic, replyTopic,
                    first.commands, second.commands, current,
                    conversationKind,
                    not tableObject and first.freeToFace and second.freeToFace)
                if spoken then
                    party.exchange.player = player
                    if tableObject then
                        party.exchange.tableObject = tableObject
                        party.exchange.closeTopic = closeTopic
                        party.exchange.firstCommands = first.commands
                        party.exchange.expiresAt = math.max(current + 18000,
                            party.exchange.firstReadableUntil
                                + U().config("companionConversationReplyMs") + 5000)
                        if SC.Gestures
                            and type(SC.Gestures.seatedConversation) == "function"
                            and roll(U().config("tableConversationGestureChancePercent"),
                                firstActor, current) then
                            local gesturer = U().stableHash(key .. ":gesture:"
                                .. tostring(current)) % 2 == 0
                                and firstActor or secondActor
                            pcall(SC.Gestures.seatedConversation, gesturer, current)
                        end
                    end
                    actorState(firstActor).lastCampTalkAt = current
                    actorState(secondActor).lastCampTalkAt = current
                    rememberPair("campPairs", "campPairCount", key, current, 128)
                    party.lastCampConversationAt = current
                    return true, topic
                end
                return false, topic
            end
        end
    end
    return false, "camp_conversation_no_pair"
end

budgetAllows = function(current)
    return current - party.lastFlavorAt >= U().config("flavorPartySpeechGapMs")
end

-- Optional chatter has a longer party gap at lower levels. The ordinary
-- budget above remains available to combat, interior distress, and replies.
function Banter.incidentalBudgetAllows(current)
    current = tonumber(current) or U().nowMs()
    return current - party.lastFlavorAt >= scaledChatterGap(U().config("flavorPartySpeechGapMs"))
end

local function intrusiveClock()
    if type(getGameTime) ~= "function" then return nil, nil end
    local ok, clock = pcall(getGameTime)
    if not ok or clock == nil then return nil, nil end
    local age = tonumber((U().call(clock, "getWorldAgeHours")))
    local hour = tonumber((U().call(clock, "getHour")))
    return age, hour
end

local function intrusiveRoll(percent, actor, current, tag)
    percent = tonumber(percent) or 0
    if percent <= 0 then return false end
    if percent >= 100 then return true end
    if type(ZombRand) == "function" then
        local ok, value = pcall(ZombRand, 100)
        if ok and tonumber(value) then return tonumber(value) < percent end
    end
    local seed = tostring(U().idOf(actor)) .. ":" .. tostring(tag) .. ":"
        .. tostring(math.floor(current / 1000))
    return math.abs(tonumber(U().stableHash(seed)) or 0) % 100 < percent
end

local function rememberPartyLine(recent, lookup, key, limit)
    if type(key) ~= "string" or key == "" then return end
    if lookup[key] then return end
    recent[#recent + 1], lookup[key] = key, true
    while #recent > limit do lookup[table.remove(recent, 1)] = nil end
end

intrusiveRemember = function(key)
    rememberPartyLine(party.intrusiveRecent, party.intrusiveRecentSet, key,
        math.max(0, math.floor(U().config("intrusiveRecentLimit"))))
end

function Banter.noteKill(actor, current)
    if actor == nil then return false end
    actorState(actor).lastKillAt = tonumber(current) or U().nowMs()
    return true
end

local function intrusiveSafe(actor, records, current)
    if U().config("intrusiveThoughtsEnabled") == false then return false end
    if current - party.lastIntrusiveAt < scaledChatterGap(U().config("intrusivePartyCooldownMs"))
        or current - party.lastRefusalAt < U().config("interiorRefusalPriorityMs")
        or party.exchange ~= nil or not Banter.incidentalBudgetAllows(current) then return false end
    if SC.Tales and type(SC.Tales.isTelling) == "function"
        and SC.Tales.isTelling() == true then return false end
    if SC.Positioning and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(actor) ~= nil then return false end
    local age = intrusiveClock()
    local own = actorState(actor)
    if age and own.lastIntrusiveHour
        and age - own.lastIntrusiveHour
            < scaledChatterGap(U().config("intrusiveActorCooldownGameHours")) then return false end
    for _, record in ipairs(records or {}) do
        if record.actor and U().sameFloor(actor, record.actor)
            and U().distance(actor, record.actor) <= U().config("intrusiveReplyDistance")
            and (not calm(recordSnapshot(record))
                or (SC.Positioning
                    and type(SC.Positioning.activeConversation) == "function"
                    and SC.Positioning.activeConversation(record.actor) ~= nil))
            then return false end
    end
    return true, age
end

local function intrusiveRoomGroup(actor)
    local square = U().squareOf(actor)
    local name = square and U().roomName and U().roomName(square) or nil
    local group = name and ROOM_GROUPS[string.lower(tostring(name))] or nil
    if not group or not POOLS["banter.intrusive.place." .. group] then return nil end
    local building = square and select(1, U().call(square, "getBuilding"))
    if party.placeKeys[tostring(building or name) .. "|" .. group] then return group end
    return nil
end

local function intrusiveHiddenBite(actor)
    local crisis = SC.InfectionCrisis
    if not crisis or type(crisis.peekForSubject) ~= "function" then return false end
    local ok, state = pcall(crisis.peekForSubject, tostring(U().idOf(actor)))
    return ok and type(state) == "table" and state.strategy == "conceal"
        and state.confessed ~= true and state.othersConfirmed ~= true
end

local function intrusiveGrieving(actor)
    if not SC.Community or type(SC.Community.activeGrief) ~= "function" then
        return false
    end
    local ok, grief = pcall(SC.Community.activeGrief, actor)
    return ok and type(grief) == "table"
        and (tonumber(grief.currentIntensity) or 0) > 0
end

local function intrusiveVehicle(actor)
    local vehicle = select(1, U().call(actor, "getVehicle"))
    if not vehicle then return nil end
    local driver = select(1, U().call(vehicle, "getDriver"))
    local speed = tonumber((U().call(vehicle, "getCurrentSpeedKmHour"))) or 0
    return driver ~= actor and math.abs(speed) > 1 and vehicle or nil
end

local function intrusiveNightWatch(actor, current)
    if not SC.BaseLife or type(SC.BaseLife.guardStatus) ~= "function"
        or not atCamp(actor) then return false end
    local ok, guarding = pcall(SC.BaseLife.guardStatus,
        tostring(U().idOf(actor)), current)
    return ok and guarding == true
end

local function intrusiveEating(actor, token)
    if token and (token.action == "eat_food" or token.action == "eat") then
        return true
    end
    if SC.NativeActions and type(SC.NativeActions.needsStatus) == "function" then
        local ok, active, kind = pcall(SC.NativeActions.needsStatus, actor)
        return ok and active == true and (kind == "eat" or kind == "eat_food")
    end
    return false
end

local PRIVATE_INTRUSIVE = {
    ["banter.intrusive.hidden_bite"] = true,
    ["banter.intrusive.grief"] = true,
    ["banter.intrusive.after_kill"] = true,
}

local function intrusiveReply(actor, records, current)
    if not intrusiveRoll(U().config("intrusiveReplyChancePercent"),
        actor, current, "reply") then return end
    local best, bestCommands, bestDistance
    for _, record in ipairs(records or {}) do
        local other = record.actor
        local commands = other ~= actor and freeSurvivor(record, current) or nil
        if commands and commands.recruited == true
            and U().sameFloor(actor, other)
            and select(1, U().call(other, "isMoving")) ~= true then
            local distance = U().distance(actor, other)
            if distance <= U().config("intrusiveReplyDistance")
                and (bestDistance == nil or distance < bestDistance) then
                best, bestCommands, bestDistance = other, commands, distance
            end
        end
    end
    if not best then return end
    party.exchange = {
        first = actor, second = best, replyTopic = "banter.intrusive.reply",
        secondCommands = bestCommands,
        nextAt = current + U().config("companionConversationReplyMs"),
        expiresAt = current + U().config("companionConversationTimeoutMs"),
        kind = "intrusive",
    }
end

local function intrusivePulse(actor, commands, records, current, kind)
    local safe, age = intrusiveSafe(actor, records, current)
    if not safe then return false end
    local own = actorState(actor)
    local recentKill = own.lastKillAt
        and current - own.lastKillAt <= U().config("intrusiveEventWindowMs")
    local chance = recentKill
        and U().config("intrusiveAfterKillChancePercent")
        or U().config("intrusiveChancePercent")
    if not intrusiveRoll(chance, actor, current, "entry") then return false end
    local _, hour = intrusiveClock()
    local night = hour and (hour >= 21 or hour < 5)
    local square = U().squareOf(actor)
    local room = square and select(1, U().call(square, "getRoom"))
    local outdoors = square and room == nil
    local token = SC.ActionSupervisor and type(SC.ActionSupervisor.current) == "function"
        and SC.ActionSupervisor.current(actor) or nil
    local candidates = {}
    local function offer(suffix, eligible, share)
        if eligible and intrusiveRoll(share, actor, current, suffix) then
            candidates[#candidates + 1] = "banter.intrusive." .. suffix
        end
    end
    offer("hidden_bite", intrusiveHiddenBite(actor), 40)
    offer("grief", intrusiveGrieving(actor), 50)
    offer("after_kill", recentKill, 60)
    offer("passenger", kind == "passenger" and intrusiveVehicle(actor) ~= nil, 100)
    local _, _, z = U().position(actor)
    offer("height", z and (z >= 2 or (outdoors and z >= 1)), 50)
    offer("night_watch", night and intrusiveNightWatch(actor, current), 50)
    offer("eating", intrusiveEating(actor, token), 40)
    local group = intrusiveRoomGroup(actor)
    offer("place." .. tostring(group), group ~= nil, 40)
    offer("night", night, 35)
    local raining = false
    if outdoors and type(getClimateManager) == "function" then
        local ok, climate = pcall(getClimateManager)
        raining = ok and climate ~= nil
            and select(1, U().call(climate, "isRaining")) == true
    end
    offer("rain", raining, 35)
    offer("seated", select(1, U().call(actor, "isSittingOnFurniture")) == true, 30)
    local stress, morale = tonumber(commands.stress) or 0,
        tonumber(commands.morale) or 55
    offer("dark", true, (stress >= 65 or morale <= 28)
        and U().config("intrusiveDarkPercent")
        or U().config("intrusiveDarkBasePercent"))
    candidates[#candidates + 1] = kind == "camp"
        and "banter.intrusive.camp" or "banter.intrusive.travel"
    for _, topic in ipairs(candidates) do
        local spoken, _, detail = speak(actor, topic, commands, nil, {
            salt = tostring(current), excludedLines = party.intrusiveRecentSet,
            recentLimit = U().config("intrusiveRecentLimit"),
        })
        if spoken then
            intrusiveRemember(type(detail) == "table" and detail.lineKey)
            party.lastIntrusiveAt = current
            party.lastFlavorAt = current
            own.lastIntrusiveHour = age
            if not PRIVATE_INTRUSIVE[topic] then intrusiveReply(actor, records, current) end
            return true, topic
        end
    end
    return false
end

-- Shared with SCTales: one flavor budget and one notion of a free speaker.
function Banter.budgetAllows(current)
    return budgetAllows(tonumber(current) or U().nowMs())
end

function Banter.spendBudget(current)
    party.lastFlavorAt = tonumber(current) or U().nowMs()
end

-- Functional speech for companion traffic. It has its own short cooldown and
-- does not consume the ambient-story budget: the line explains a real order.
function Banter.crowdYield(actor, blocker, current)
    current = tonumber(current) or U().nowMs()
    local own = actorState(actor)
    local episode = own.crowdYieldEpisode
    if episode and episode.blocker == blocker then
        episode.clearSince, episode.lastClearAt = nil, nil
        if current - (tonumber(episode.spokenAt) or -math.huge)
            < math.max(30000, U().config("crowdYieldSpeechCooldownMs")) then
            return false, "crowd_yield_episode_cooldown"
        end
    end
    if current - (tonumber(own.lastCrowdYieldAt) or -math.huge)
        < U().config("crowdYieldSpeechCooldownMs") then
        return false, "crowd_yield_speech_cooldown"
    end
    local salt = pairKey(actor, blocker) .. ":" .. tostring(current)
    local spoken = speak(actor, "banter.crowd.yield", commandState(actor),
        { callName(actor, blocker, { salt = salt, urgent = true }) }, {
            salt = salt,
        })
    if spoken then
        own.lastCrowdYieldAt = current
        own.crowdYieldEpisode = { blocker = blocker, spokenAt = current }
    end
    return spoken, spoken and "crowd_yield_spoken" or "crowd_yield_speech_rejected"
end

function Banter.crowdYieldClear(actor, current)
    local episode = actorState(actor).crowdYieldEpisode
    if not episode then return end
    current = tonumber(current) or U().nowMs()
    if not episode.lastClearAt or current - episode.lastClearAt > 1000 then
        episode.clearSince = current
    end
    episode.lastClearAt = current
    if current - episode.clearSince >= 3000 then actorState(actor).crowdYieldEpisode = nil end
end

function Banter.availableSpeaker(record, player, current, radius)
    return available(record, player, tonumber(current) or U().nowMs(),
        tonumber(radius) or U().config("ambientDialogueDistance"))
end

function Banter.playerIdleMs(current)
    local idle = party.idle
    if type(idle) ~= "table" then return 0 end
    return math.max(0, (tonumber(current) or U().nowMs()) - (tonumber(idle.since) or 0))
end

-- The persisted flavor bucket (commands.flavor): places a companion has
-- remarked on, stories told, and the day of its last workout. Unknown keys
-- are dropped and both maps stay bounded.
function Banter.normalizeFlavor(value)
    local bucket = { version = 1, placesSeen = {}, storiesTold = {}, lastWorkoutDay = -1 }
    if type(value) ~= "table" then return bucket end
    local count, limit = 0, math.max(0, math.floor(U().config("placesSeenLimit")))
    for key, seen in pairs(type(value.placesSeen) == "table" and value.placesSeen or {}) do
        if type(key) == "string" and key ~= "" and #key <= 48 and seen == true and count < limit then
            bucket.placesSeen[key] = true
            count = count + 1
        end
    end
    count = 0
    for key, day in pairs(type(value.storiesTold) == "table" and value.storiesTold or {}) do
        day = tonumber(day)
        if type(key) == "string" and key ~= "" and #key <= 48 and day ~= nil and day == day
            and day >= 0 and day < 1000000 and count < 32 then
            bucket.storiesTold[key] = math.floor(day)
            count = count + 1
        end
    end
    local workoutDay = tonumber(value.lastWorkoutDay)
    if workoutDay ~= nil and workoutDay == workoutDay and workoutDay >= -1
        and workoutDay < 1000000 then
        bucket.lastWorkoutDay = math.floor(workoutDay)
    end
    return bucket
end

local checkedFlavor = setmetatable({}, { __mode = "k" })

function Banter.flavor(commands)
    if type(commands) ~= "table" then return nil end
    local bucket = commands.flavor
    if type(bucket) == "table" and checkedFlavor[bucket] then return bucket end
    bucket = Banter.normalizeFlavor(bucket)
    commands.flavor = bucket
    checkedFlavor[bucket] = true
    return bucket
end

-- ---------------------------------------------------------------------------
-- Distraction shouts
-- ---------------------------------------------------------------------------

local function isGrabbed(actor)
    return SC.ZombieAttack ~= nil and type(SC.ZombieAttack.isGrabbed) == "function"
        and SC.ZombieAttack.isGrabbed(actor) == true
end

local function grabbedAllyNear(actor, snapshot)
    if type(snapshot) ~= "table" then return nil end
    local radius = U().config("distractionAllyRadius")
    for _, ally in ipairs(snapshot.allies or {}) do
        local other = type(ally) == "table" and ally.actor or nil
        if other ~= nil and other ~= actor and isGrabbed(other)
            and U().distance(actor, other) <= radius then
            return other
        end
    end
    return nil
end

local function healthOf(actor, assessment)
    if type(assessment) == "table" and tonumber(assessment.health) then
        return tonumber(assessment.health)
    end
    return tonumber(U().nativeHealth(actor)) or 100
end

local function tryDistraction(actor, commands, assessment, current, mode)
    local own = actorState(actor)
    if healthOf(actor, assessment) < U().config("distractionMinHealth") then
        return false, "distraction_too_hurt"
    end
    if current < (own.distractionCheckAt or -math.huge) then
        return false, "distraction_check_not_due"
    end
    own.distractionCheckAt = current + U().config("distractionCheckMs")
    if current - (own.distractionAt or -math.huge) < U().config("distractionActorCooldownMs") then
        return false, "distraction_actor_cooldown"
    end
    if current - party.lastDistractionAt < U().config("distractionPartyCooldownMs") then
        return false, "distraction_party_cooldown"
    end
    -- A fresh plea or warning wins; a distraction only fills the gaps.
    local spokenAt = lastSpokenAt(actor)
    if spokenAt and current - spokenAt < U().config("distractionQuietMs") then
        return false, "distraction_recently_spoke"
    end
    local chance = mode == "ally" and U().config("distractionAllyChancePercent")
        or U().config("distractionChancePercent")
    if not roll(chance, actor, current) then return false, "distraction_not_rolled" end
    local topic = mode == "ally" and "banter.distraction.ally" or "banter.distraction.self"
    if not speak(actor, topic, commands) then return false, "distraction_speech_rejected" end
    own.distractionAt = current
    party.lastDistractionAt = current
    if mode == "self" then
        own.verdictAt = current + U().config("distractionVerdictDelayMs")
    end
    return true, topic
end

-- Speech-only explanation for the deterministic overrun decision. Combat calls
-- this once when an autonomous overrun episode begins; the long actor and party
-- cooldowns are deliberately separate from ordinary flavour banter.
function Banter.overrunRefusal(actor, commands, assessment, current, options)
    if not enabled() or actor == nil then return false, "banter_disabled" end
    commands = commandState(actor, commands)
    if commands.recruited ~= true then return false, "banter_not_recruited" end
    if type(assessment) ~= "table" or assessment.overrun ~= true
        or type(assessment.cause) ~= "string" then
        return false, "refusal_cause_missing"
    end
    local topic = "banter.refusal." .. assessment.cause
    if POOLS[topic] == nil then topic = "banter.refusal.risk_score" end
    current = tonumber(current) or U().nowMs()
    options = type(options) == "table" and options or {}
    local reliable = options.reliable == true
    local own = actorState(actor)
    local actorCooldown = reliable
        and U().config("combatRequestedRefusalActorCooldownMs")
        or U().config("combatRefusalActorCooldownMs")
    if current - (own.refusalAt or -math.huge)
        < actorCooldown then
        return false, "refusal_actor_cooldown"
    end
    local partyCooldown = reliable
        and U().config("combatRequestedRefusalPartyCooldownMs")
        or U().config("combatRefusalPartyCooldownMs")
    if current - party.lastRefusalAt
        < partyCooldown then
        return false, "refusal_party_cooldown"
    end
    local spokenAt = lastSpokenAt(actor)
    local quiet = reliable and U().config("combatRequestedRefusalQuietMs")
        or U().config("combatRefusalQuietMs")
    if spokenAt and current - spokenAt < quiet then
        return false, "refusal_recently_spoke"
    end
    local chance = reliable and 100
        or U().config("combatRefusalChancePercent")
    if not roll(chance, actor, current) then return false, "refusal_not_rolled" end
    if not speak(actor, topic, commands, nil, { salt = assessment.cause }) then
        return false, "refusal_speech_rejected"
    end
    own.refusalAt, own.refusalCause = current, assessment.cause
    party.lastRefusalAt = current
    return true, topic
end

-- Called from a companion's decision beat (and for a grabbed companion from
-- the runtime). Speech only.
function Banter.combatPulse(actor, player, snapshot, commands, assessment, current)
    if not enabled() or actor == nil then return false, "banter_disabled" end
    commands = commandState(actor, commands)
    if commands.recruited ~= true then return false, "banter_not_recruited" end
    current = tonumber(current) or U().nowMs()
    local own = actorState(actor)
    local trouble = isGrabbed(actor)
        or (type(snapshot) == "table" and snapshot.encircled == true)
    if own.verdictAt and current >= own.verdictAt then
        own.verdictAt = nil
        if trouble and roll(U().config("distractionVerdictChancePercent"), actor, current) then
            speak(actor, "banter.distraction.verdict", commands)
        end
    end
    if trouble then return tryDistraction(actor, commands, assessment, current, "self") end
    if grabbedAllyNear(actor, snapshot) then
        return tryDistraction(actor, commands, assessment, current, "ally")
    end
    return false, "banter_no_trouble"
end

function Banter.grabbedPulse(actor, player, snapshot, current)
    return Banter.combatPulse(actor, player, snapshot, nil, nil, current)
end

-- ---------------------------------------------------------------------------
-- Interior state narration
-- ---------------------------------------------------------------------------

local function trait(actor, name)
    if actor == nil or CharacterTrait == nil then return false end
    local ok, native = pcall(function() return CharacterTrait[name] end)
    if not ok then return false end
    if native == nil then return false end
    local value, called = U().call(actor, "hasTrait", native)
    return called and value == true
end

local function nativeInteriorSample(actor)
    local stress = SC.Vitals and type(SC.Vitals.environmentalStress) == "function"
        and SC.Vitals.environmentalStress(actor)
        or U().characterStatValue(actor, "STRESS", 0)
    local nicotine = SC.Vitals and type(SC.Vitals.effectiveNicotineStress) == "function"
        and SC.Vitals.effectiveNicotineStress(actor) or nil
    if nicotine == nil then
        nicotine = SC.Vitals and type(SC.Vitals.nicotineWithdrawal) == "function"
            and SC.Vitals.nicotineWithdrawal(actor)
            or U().characterStatValue(actor, "NICOTINE_WITHDRAWAL", 0)
    end
    return {
        stress = tonumber(stress) or 0,
        panic = tonumber(U().moodleLevel(actor, "PANIC", 0)) or 0,
        nicotine = tonumber(nicotine) or 0,
    }
end

local function interiorEligible(actor, player, commands, current)
    if commands.recruited ~= true or not U().isValidActor(actor) or U().isDead(actor) then
        return false, "interior_not_recruited"
    end
    if player == nil or U().isDead(player) or not U().sameFloor(actor, player)
        or U().distance(actor, player) > U().config("interiorSpeechDistance") then
        return false, "interior_player_not_nearby"
    end
    if SC.ActionSupervisor and type(SC.ActionSupervisor.current) == "function"
        and SC.ActionSupervisor.current(actor) ~= nil then
        return false, "interior_actor_busy"
    end
    local spokenAt = lastSpokenAt(actor)
    if spokenAt and current - spokenAt < U().config("banterSpeakerQuietMs") then
        return false, "interior_recently_spoke"
    end
    return true
end

--- Observe engine vitals for speech only. In particular, this never writes
--- commands.stress: relationship stress and environmental STRESS are separate.
function Banter.interiorPulse(actor, player, current, suppliedCommands)
    if not enabled() or actor == nil then return false, "banter_disabled" end
    current = tonumber(current) or U().nowMs()
    local commands = commandState(actor, suppliedCommands)
    local own = actorState(actor)
    local sample = nativeInteriorSample(actor)
    local playerSample = nativeInteriorSample(player)
    sample.playerStress = playerSample.stress
    local prior = own.interiorSample
    own.interiorSample = sample
    if type(prior) ~= "table" then
        own.nicotineArmed = sample.nicotine < U().config("interiorNicotineThreshold")
        return false, "interior_baseline"
    end

    if sample.nicotine <= U().config("interiorNicotineResetThreshold") then
        own.nicotineArmed = true
    end
    local panicThreshold = U().config("interiorPanicThreshold")
    local topic, chance, diaryKind
    if prior.panic < panicThreshold and sample.panic >= panicThreshold then
        topic, chance, diaryKind = "banter.interior.panic_onset",
            U().config("interiorPanicChancePercent"), "panic"
    elseif prior.panic >= panicThreshold and sample.panic < panicThreshold then
        topic, chance, diaryKind = "banter.interior.panic_recovery",
            U().config("interiorPanicChancePercent"), "panic"
    else
        local actorRise = sample.stress - prior.stress
        local playerRise = playerSample.stress - (tonumber(prior.playerStress) or playerSample.stress)
        if not trait(actor, "DEAF")
            and actorRise >= U().config("interiorStressRiseThreshold")
            and playerRise <= U().config("interiorPlayerStressRiseTolerance") then
            topic, chance, diaryKind = "banter.interior.dread",
                U().config("interiorDreadChancePercent"), "dread"
        elseif trait(actor, "SMOKER") and own.nicotineArmed ~= false
            and prior.nicotine < U().config("interiorNicotineThreshold")
            and sample.nicotine >= U().config("interiorNicotineThreshold") then
            topic, chance, diaryKind = "banter.interior.nicotine",
                U().config("interiorNicotineChancePercent"), "nicotine"
            own.nicotineArmed = false
        end
    end
    if topic == nil then return false, "interior_no_transition" end
    if current - party.lastRefusalAt < U().config("interiorRefusalPriorityMs") then
        return false, "interior_refusal_priority"
    end
    if current - (own.interiorSpokenAt or -math.huge)
        < U().config("interiorActorCooldownMs") then
        return false, "interior_actor_cooldown"
    end
    if current - party.lastInteriorAt < U().config("interiorPartyCooldownMs") then
        return false, "interior_party_cooldown"
    end
    if not budgetAllows(current) then return false, "flavor_budget" end
    local eligible, reason = interiorEligible(actor, player, commands, current)
    if not eligible then return false, reason end
    if not roll(chance, actor, current) then return false, "interior_not_rolled" end
    if not speak(actor, topic, commands, nil, { salt = topic .. ":" .. tostring(current) }) then
        return false, "interior_speech_rejected"
    end
    own.interiorSpokenAt = current
    party.lastInteriorAt = current
    party.lastFlavorAt = current
    if SC.Diary and type(SC.Diary.noteInteriorState) == "function" then
        pcall(SC.Diary.noteInteriorState, actor, diaryKind)
    end
    return true, topic
end

local function interiorPartyPulse(player, records, current)
    local count = #(records or {})
    if count == 0 then return false, "interior_no_companions" end
    party.interiorCursor = (tonumber(party.interiorCursor) or 0) % count + 1
    local record = records[party.interiorCursor]
    if type(record) ~= "table" or record.actor == nil then
        return false, "interior_invalid_record"
    end
    return Banter.interiorPulse(record.actor, player, current)
end

-- ---------------------------------------------------------------------------
-- Idle jokes
-- ---------------------------------------------------------------------------

local function playerBusy(player)
    if type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.isPlayerDoingAction) == "function" then
        local ok, busy = pcall(ISTimedActionQueue.isPlayerDoingAction, player)
        if ok and busy == true then return true end
    end
    local asleep, asleepOk = U().call(player, "isAsleep")
    if asleepOk and asleep == true then return true end
    local aiming, aimingOk = U().call(player, "isAiming")
    return aimingOk and aiming == true
end

local function playerVehicle(player)
    local vehicle, ok = U().call(player, "getVehicle")
    if not ok or vehicle == nil then return nil, false end
    local speed, speedOk = U().call(vehicle, "getCurrentSpeedKmHour")
    return vehicle, speedOk and math.abs(tonumber(speed) or 0) > 1
end

-- Restart the idle clock whenever the player moves, works, sleeps, aims or
-- drives. Returns the idle record and whether the player sits in a vehicle.
local function trackIdle(player, current)
    local x, y, z = U().position(player)
    if x == nil then party.idle = nil return nil, false end
    local vehicle, driving = playerVehicle(player)
    local idle = party.idle
    local stepped = idle ~= nil and (math.floor(z or 0) ~= math.floor(idle.z or 0)
        or (x - idle.x) * (x - idle.x) + (y - idle.y) * (y - idle.y) > 0.09)
    -- First sight of the player is not a step; follow chatter needs a real one.
    if stepped then party.lastMovedAt = current end
    if idle == nil or stepped or driving or playerBusy(player) then
        party.idle = { x = x, y = y, z = z, since = current }
        return nil, vehicle ~= nil
    end
    return idle, vehicle ~= nil
end

local function jokePulse(player, records, current, idle, inVehicle)
    if idle == nil then return false, "idle_player_active" end
    local stillFor = current - idle.since
    local tier
    if idle.firstDone and not idle.secondDone
        and stillFor >= scaledChatterGap(U().config("idleJokeSecondMs")) then
        tier = "second"
    elseif not idle.firstDone and stillFor >= scaledChatterGap(U().config("idleJokeFirstMs")) then
        tier = "first"
    end
    if tier == nil then return false, "idle_not_due" end
    if tier == "first" and current - party.lastJokeAt < scaledChatterGap(U().config("idleJokeRearmMs")) then
        return false, "idle_rearming"
    end
    if not Banter.incidentalBudgetAllows(current) then return false, "flavor_budget" end
    local radius = U().config("ambientDialogueDistance")
    local best, bestCommands, bestJoked
    for _, record in ipairs(records or {}) do
        local commands = available(record, player, current, radius)
        if commands then
            local joked = actorState(record.actor).jokedAt or -math.huge
            if best == nil or joked < bestJoked then
                best, bestCommands, bestJoked = record.actor, commands, joked
            end
        end
    end
    if best == nil then return false, "idle_no_speaker" end
    local topic = inVehicle and "banter.idle.vehicle" or ("banter.idle." .. tier)
    -- The ten-minute bit becomes a workout once gestures exist (SCGestures):
    -- "If we're waiting, I'm getting my reps in."
    if tier == "second" and not inVehicle and SC.Gestures
        and type(SC.Gestures.requestIdleWorkout) == "function"
        and SC.Gestures.requestIdleWorkout(best, current) == true then
        topic = "gestures.workout.idle"
    end
    if not speak(best, topic, bestCommands) then return false, "idle_speech_rejected" end
    if tier == "first" then idle.firstDone = true else idle.secondDone = true end
    party.lastJokeAt = current
    party.lastFlavorAt = current
    actorState(best).jokedAt = current
    return true, topic
end

-- ---------------------------------------------------------------------------
-- Place commentary
-- ---------------------------------------------------------------------------

local function buildingOf(square)
    local building, ok = U().call(square, "getBuilding")
    if ok then return building end
    return nil
end

local function rememberPlace(key)
    if party.placeKeys[key] then return end
    if party.placeKeyCount >= U().config("placeCommentMemoryLimit") then
        party.placeKeys, party.placeKeyCount = {}, 0
    end
    party.placeKeys[key] = true
    party.placeKeyCount = party.placeKeyCount + 1
end

-- A companion remembers the kinds of places it has remarked on in its saved
-- flavor bucket, so a save and reload does not repeat them.
local function placeSeen(actor, commands, group)
    if actorState(actor).seenPlaces[group] then return true end
    local flavor = Banter.flavor(commands)
    return type(flavor) == "table" and flavor.placesSeen[group] == true
end

local function rememberSeenPlace(actor, commands, group)
    actorState(actor).seenPlaces[group] = true
    local flavor = Banter.flavor(commands)
    if type(flavor) ~= "table" or flavor.placesSeen[group] then return false end
    local count = 0
    for _ in pairs(flavor.placesSeen) do count = count + 1 end
    if count >= math.max(0, math.floor(U().config("placesSeenLimit"))) then return false end
    flavor.placesSeen[group] = true
    if SC.Commands and type(SC.Commands.persist) == "function" then
        pcall(SC.Commands.persist, actor)
    end
    return true
end

local function placePulse(player, records, current)
    local utility = U()
    local square = utility.squareOf(player)
    local roomName = utility.roomName and utility.roomName(square) or nil
    local group = roomName and ROOM_GROUPS[string.lower(tostring(roomName))] or nil
    if group == nil then return false, "place_not_notable" end
    local building = buildingOf(square)
    local key = tostring(building or roomName) .. "|" .. group
    if party.placeKeys[key] then return false, "place_already_commented" end
    if current - party.lastPlaceAt < scaledChatterGap(U().config("placeCommentPartyCooldownMs")) then
        return false, "place_cooldown"
    end
    if not Banter.incidentalBudgetAllows(current) then return false, "flavor_budget" end
    local radius = U().config("placeCommentRadius")
    local lines = PLACE_LINES[group] or {}
    local best, bestCommands, bestTopic, bestScore
    for _, record in ipairs(records or {}) do
        local commands = available(record, player, current, radius, true)
        if commands and not placeSeen(record.actor, commands, group)
            and (building == nil or buildingOf(utility.squareOf(record.actor)) == building) then
            local profession = professionOf(commands)
            local matched = profession and type(lines.professions) == "table"
                and lines.professions[profession] ~= nil
            local score = (matched and 10 or 0) - utility.distance(record.actor, player) * 0.1
            if bestScore == nil or score > bestScore then
                best, bestCommands, bestScore = record.actor, commands, score
                bestTopic = "banter.place." .. group .. (matched and ("." .. profession) or "")
            end
        end
    end
    if best == nil then return false, "place_no_speaker" end
    if not speak(best, bestTopic, bestCommands) then return false, "place_speech_rejected" end
    if SC.Diary and type(SC.Diary.notePlace) == "function" then
        pcall(SC.Diary.notePlace, best, group, string.find(bestTopic, group .. ".", 1, true) ~= nil)
    end
    rememberSeenPlace(best, bestCommands, group)
    rememberPlace(key)
    party.lastPlaceAt = current
    party.lastFlavorAt = current
    return true, bestTopic
end

-- Ordinary work and downtime used to silence the whole party because their
-- supervisor tokens never released long enough for idle banter. This is only
-- overhead speech: it never touches that activity, facing, path or posture.
local function routinePulse(player, records, current)
    if current - party.lastRoutineAt
        < scaledChatterGap(U().config("routineBanterIntervalMs")) then
        return false, "routine_cooldown"
    end
    if not Banter.incidentalBudgetAllows(current) then return false, "flavor_budget" end
    local supervisor = SC.ActionSupervisor
    if not supervisor or type(supervisor.current) ~= "function" then
        return false, "routine_owner_unavailable"
    end
    local best, bestCommands, oldest
    for _, record in ipairs(records or {}) do
        local actor = record.actor
        local commands = available(record, player, current,
            U().config("ambientDialogueDistance"), true)
        if commands and supervisor.current(actor) ~= nil then
            local prior = actorState(actor).lastRoutineAt or -math.huge
            if best == nil or prior < oldest then
                best, bestCommands, oldest = actor, commands, prior
            end
        end
    end
    if best == nil then return false, "routine_no_speaker" end
    local intrusive, topic = intrusivePulse(best, bestCommands, records, current, "camp")
    if not intrusive then
        local atTeaTable = bestCommands.folk == "milli_tea_and_trouble"
            and conversationTable(best) ~= nil
        local spoken, _, detail = speak(best, "banter.routine", bestCommands, nil, {
            excludedLines = party.routineRecentSet, folkTable = atTeaTable,
        })
        if not spoken then return false, "routine_speech_rejected" end
        -- Rotation is by listener as well as speaker. A different companion
        -- should not repeat a line the same player just heard.
        rememberPartyLine(party.routineRecent, party.routineRecentSet,
            type(detail) == "table" and detail.lineKey, 24)
    end
    party.lastRoutineAt = current
    party.lastFlavorAt = current
    actorState(best).lastRoutineAt = current
    return true, intrusive and topic or "banter.routine"
end

-- A follower walking with the player has no owned task, so routine banter
-- skips it, and the idle jokes wait for a three-minute stop. Without this the
-- party said nothing at all on the move. Overhead speech only: it never
-- touches the formation, route or posture.
local function followPulse(player, records, current, inVehicle)
    if inVehicle then return false, "follow_in_vehicle" end
    if current - party.lastMovedAt >= U().config("followBanterSettledMs") then
        return false, "follow_leader_settled"
    end
    if current - party.lastFollowAt < scaledChatterGap(U().config("followBanterIntervalMs")) then
        return false, "follow_cooldown"
    end
    if not Banter.incidentalBudgetAllows(current) then return false, "flavor_budget" end
    local supervisor = SC.ActionSupervisor
    local best, bestCommands, oldest
    for _, record in ipairs(records or {}) do
        local actor = record.actor
        local commands = available(record, player, current,
            U().config("ambientDialogueDistance"), true)
        if commands and commands.order == "follow"
            and not (supervisor and type(supervisor.current) == "function"
                and supervisor.current(actor) ~= nil) then
            local prior = actorState(actor).lastFollowAt or -math.huge
            if best == nil or prior < oldest then
                best, bestCommands, oldest = actor, commands, prior
            end
        end
    end
    if best == nil then return false, "follow_no_speaker" end
    local intrusive, topic = intrusivePulse(best, bestCommands, records, current, "travel")
    if not intrusive and not speak(best, "banter.follow", bestCommands) then
        return false, "follow_speech_rejected"
    end
    party.lastFollowAt = current
    party.lastFlavorAt = current
    actorState(best).lastFollowAt = current
    return true, intrusive and topic or "banter.follow"
end

local function passengerPulse(player, records, current)
    if current - party.lastPassengerAt < scaledChatterGap(U().config("followBanterIntervalMs"))
        then return false end
    local vehicle, moving = playerVehicle(player)
    if not moving or not Banter.incidentalBudgetAllows(current) then return false end
    for _, record in ipairs(records or {}) do
        local actor = record.actor
        local commands = available(record, player, current,
            U().config("ambientDialogueDistance"), true)
        if commands and select(1, U().call(actor, "getVehicle")) == vehicle
            and intrusiveVehicle(actor) == vehicle then
            party.lastPassengerAt = current
            return intrusivePulse(actor, commands, records, current, "passenger")
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Party pulse
-- ---------------------------------------------------------------------------

-- One party-level pulse from the runtime's background lane: track the idle
-- clock, then try a first-visit place remark, then an idle joke.
function Banter.update(player, records, current)
    if not enabled() then return false, "banter_disabled" end
    if player == nil or U().isDead(player) then return false, "banter_no_player" end
    current = tonumber(current) or U().nowMs()
    if SC.Scenes and not SC.Scenes.tick(current) then return false, "banter_paused" end
    if type(records) ~= "table" then
        records = SC.Registry and type(SC.Registry.records) == "function"
            and SC.Registry.records() or {}
    end
    local exchanged, exchangeReason, exchangeBusy = exchangePulse(records, current)
    if exchanged or exchangeBusy then return exchanged, exchangeReason end
    if SC.AddonScenes and SC.AddonScenes.isRunning() then return false, "banter_paused" end
    if SC.Scenes then
        local spoken, reason, waiting = sceneStartPulse(player, records, current, true)
        if spoken or waiting then return spoken, reason end
    end
    local grieving = SC.Scenes and SC.Scenes.griefAge() < 3
    if not grieving and SC.NicknameLife and type(SC.NicknameLife.pulse) == "function" then
        local spoken, reason = SC.NicknameLife.pulse(current)
        if spoken then return true, reason end
    end
    local greeted, greetingReason = greetingPulse(player, records, current)
    if greeted then return true, greetingReason end
    local interiorSpoken, interiorReason = interiorPartyPulse(player, records, current)
    if interiorSpoken then return true, interiorReason end
    local idle, inVehicle = trackIdle(player, current)
    if not grieving and SC.Tales and type(SC.Tales.update) == "function" then
        local ok, telling, taleReason = pcall(SC.Tales.update, player, records, current)
        if ok and telling then return true, taleReason end
    end
    if grieving then
        local spoken, reason = campConversationPulse(player, records, current)
        return spoken, reason or "grief_quiet"
    end
    local placed, placeReason = placePulse(player, records, current)
    if placed then return true, placeReason end
    local passengerSpoken, passengerTopic = passengerPulse(player, records, current)
    if passengerSpoken then return true, passengerTopic end
    local chatted, chatReason = campConversationPulse(player, records, current)
    if chatted then return true, chatReason end
    local joked, jokeReason = jokePulse(player, records, current, idle, inVehicle)
    if joked then return true, jokeReason end
    local remarked, routineReason = routinePulse(player, records, current)
    if remarked then return true, routineReason end
    local walked, followReason = followPulse(player, records, current, inVehicle)
    if walked then return true, followReason end
    return false, jokeReason or routineReason or followReason
end

function Banter.reset(actor)
    if actor ~= nil then
        actors[actor] = nil
        return true
    end
    party = freshParty()
    actors = setmetatable({}, { __mode = "k" })
    if SC.Scenes then SC.Scenes.reset() end
    return true
end

-- Test seams.
function Banter._poolsForTests()
    return POOLS, PLACE_LINES, ROOM_GROUPS
end

function Banter._socialForTests()
    return greetingPulse, campConversationPulse, exchangePulse
end

function Banter._partyForTests()
    return party
end

function Banter._sceneStartForTests(...) return sceneStartPulse(...) end
function Banter._sceneHostForTests() return sceneHost() end
function Banter._routineForTests(...) return routinePulse(...) end

SC.provideRole("crowdYield", "Banter")
return Banter
