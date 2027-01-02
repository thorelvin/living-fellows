-- SPDX-License-Identifier: MIT
-- Camp conversations for exact Strange Folk profiles.
local lines = { cards = {}, pairs = {} }
LivingFellows.FolkSceneLines = lines

lines.cards["duelist_clem_sutter"] = {
    id = "folk_clem_fair_start",
    open = {
        "I gave a man room and a fair start. Where's the fair start in an argument?",
        "A picture show cowboy gets one speech. I'd like everybody here to have one.",
        "Used to settle things at noon. Now I'd rather settle them before somebody misses supper.",
    },
    replies = {
        agree = { "Let everybody speak once before we hand down a verdict.", "A fair start means the quiet one gets heard." },
        tease = { "Can we settle it without making somebody play sheriff?", "Is there a whistle, or do we start when your hat falls?" },
        pushback = { "A speech won't help somebody who's too angry to hear it.", "You don't owe a fair fight to somebody who came to hurt you." },
        comfort = { "You can still have your say after you cool off.", "You're allowed to want an argument to end without winning." },
        deflect = { "I'd rather eat supper than try this theory out.", "Save that for the next time we've got something worth an argument." },
    },
    follows = {
        agree = { "A whisper can count as a whole speech.", "Then the quiet one draws first. Everybody else keeps their hands still." },
        tease = { "My old sheriff ran a mall. His whistle would've made it worse.", "No sheriff, no whistle. We start when everybody's sat down and nobody's reaching." },
        pushback = { "Then first we leave room to walk away.", "Fair. A fair start's for folks who came to talk. The rest get a door." },
        comfort = { "I wish the pictures had shown a fellow cooling off.", "In the pictures nobody got to walk off without winning. I'd like to try it." },
        deflect = { "Supper first. A fine time to see if the argument keeps.", "Fine by me. An argument that can't wait for supper wasn't worth having." },
    },
    close = { "If we do it well, nobody needs to watch.", "A little room to talk might be enough." },
}

lines.cards["duchess_hollis_burkett"] = {
    id = "folk_hollis_slow_hands",
    open = {
        "A steady hand feels different to a frightened creature. People aren't much different.",
        "I've seen good hands go clumsy when everybody told them to hurry.",
        "Before I went into a pen, I'd give it time to know I was there.",
    },
    replies = {
        agree = { "Same goes for a person who wakes up scared.", "If there's no emergency, there's no hurry to make one." },
        tease = { "You're telling me my hands could stand to learn manners.", "Should I apologize to every chicken I've startled?" },
        pushback = { "Sometimes you're already out of time when you get there.", "Being slow can frighten somebody who needs you to act." },
        comfort = { "Let somebody do the waiting with you, Hollis.", "You can give yourself that same room." },
        deflect = { "My hands have enough work left in them for tonight.", "Let's wait here awhile before anybody needs tending." },
    },
    follows = {
        agree = { "A voice can go in ahead of your hands.", "That's right. Duchess never trusted anybody who came at her in a rush." },
        tease = { "Start with the next chicken. She won't ask about the others.", "Manners for hands is just going slow where they can see you coming." },
        pushback = { "A steady hand can be quick. Takes practice to know when.", "Then be quick and gentle both. The two get along better than folks think." },
        comfort = { "I'd take the company. Waiting gets easier once you say what you're waiting for.", "That's kind. I forget I spook as easy as anything I ever tended." },
        deflect = { "Sitting still's a skill. I used to have to practice it.", "Then let's rest them. Nothing here needs a hand on it just now." },
    },
    close = { "A patient hand can do a whole day's work.", "Give yourself time to do it gently." },
}

lines.cards["forest_soldier_hatcher"] = {
    id = "folk_hatcher_clean_report",
    open = {
        "A report ought to say what somebody saw. The things they guessed can wait.",
        "I'd like to keep a short account of things we'd want the next person to know.",
        "There's a difference between seeing the road clear and seeing all the way down it.",
    },
    replies = {
        agree = { "Write what we saw and leave room for what we missed.", "Somebody should be able to read it in a hurry." },
        tease = { "Is this where we say 'over' to the person beside us?", "Can my report just say 'feet sore, spirits fair'?" },
        pushback = { "A guess could help if we label it.", "Somebody may be too scared to remember exactly." },
        comfort = { "You can hand the notes to somebody else once in a while.", "We can tell you what we saw without waiting to be asked." },
        deflect = { "I'd prefer to put the notes down for one evening.", "If it's important tomorrow, we can write it in the morning." },
    },
    follows = {
        agree = { "Short and plain. Say what's out of view.", "Who, what, where, and when. Anything longer gets skipped by a tired reader." },
        tease = { "Feet sore goes in. The next person can plan a shorter walk.", "We sent shorter than that off the range. Brevity never hurt anybody." },
        pushback = { "Good. Put 'I think' in front of it. Keep the sentence.", "Then write down how sure they were. That's part of what they saw." },
        comfort = { "I'll take what you've got. No need to make it sound official.", "Appreciated. A report reads better when more than one pair of eyes wrote it." },
        deflect = { "All right. Only things that won't wait get said tonight.", "Understood. Morning reports were always better anyhow. Fewer adjectives." },
    },
    close = { "Say what you saw. The rest can be a question.", "A short account can still get somebody home." },
}

lines.cards["milli_tea_and_trouble"] = {
    id = "folk_milli_sit_a_minute",
    open = {
        "Tea at four used to mean there was time to hear a person out.",
        "A cup's an excuse for a quiet minute, dear. It doesn't have to be a good cup.",
        "Somebody ought to be allowed to sit down before we ask how their day went.",
    },
    replies = {
        agree = { "And if they want quiet more than talk, they can have it.", "We could stand to give each other a little time." },
        tease = { "Do you take milk and two minutes of peace?", "I can supply the sitting. The rest may be beyond me." },
        pushback = { "Some people would rather keep their hands busy.", "It's hard to sit still when you're worrying about supper." },
        comfort = { "You get to sit with us, Milli. We can do some of the talking.", "We can save you a little quiet too." },
        deflect = { "I'd drink whatever turned up in my cup and leave it at that.", "A quiet minute before anybody asks a question would suit me." },
    },
    follows = {
        agree = { "Let them sit first, dear. They can tell us what they need after.", "Nobody tells anything well standing up, dear. Give them a chair first." },
        tease = { "Peace first. If the milk comes, we'll be glad of it.", "The sitting's most of it, dear. The tea was only ever an excuse." },
        pushback = { "A busy hand can still be an invitation. Pull up where you've got a little room.", "Then bring the work over here, dear. Hands can be busy near company." },
        comfort = { "All right, dear. You can start by letting me finish my own thought.", "Well. I'm not used to being on that side of the cup." },
        deflect = { "There. The minute's yours. I'm not keeping time.", "That's all a cup ever asked of anybody, dear." },
    },
    close = { "We can sit until somebody feels like talking.", "One quiet minute will do for a start." },
}

lines.cards["morton_buster"] = {
    id = "folk_morton_company",
    open = {
        "Morton: I learned to leave a pause after a joke. Nowadays I leave a few.",
        "Morton: I've stood in a room waiting for a laugh. This sort of company is easier.",
        "Morton: Sometimes someone sits down nearby and I start looking for a first line.",
    },
    replies = {
        agree = { "You can let the silence sit with us awhile.", "You don't have to think of something before you sit down." },
        tease = { "Is that a pause, or did you forget the next part?", "I hope I haven't turned up halfway through the good bit." },
        pushback = { "I'd take a familiar joke over a quiet room some nights.", "Some people need the first line before they can get a word in." },
        comfort = { "I like sitting with you when you've got nothing prepared.", "Company's easy when you can stop trying so hard at it." },
        deflect = { "What's the rule if all I wanted was a seat?", "Could we save the good material for when I'm less tired?" },
    },
    follows = {
        agree = { "Morton: It can have a seat. I've got room.", "Morton: Good. I always did my best work in the pause anyway." },
        tease = { "Morton: I can make it sound like a pause either way.", "Morton: You've caught the whole act. It's mostly pauses now." },
        pushback = { "Morton: Fair. Some days a bad joke holds the door for you.", "Morton: Then I'll keep an old one ready. They travel well." },
        comfort = { "Morton: That's good to hear. I'll practice being quiet about it.", "Morton: Thank you. Nobody ever booked me for that, but I like the work." },
        deflect = { "Morton: A seat is enough. I used to charge for worse.", "Morton: Sit as long as you like. The material keeps." },
    },
    close = { "A bit of company and a seat. We can manage that.", "If a joke comes, it can join us." },
}

lines.cards["doctor_pest"] = {
    id = "folk_pest_small_gaps",
    open = {
        "A room can look respectable while its best entrance is the gap under the door.",
        "An inspection begins with the part everyone thought too small to bother with.",
        "I'd like to know where the trouble could get in without needing to raise its voice.",
    },
    replies = {
        agree = { "Start with places nobody thinks to look.", "A small gap is easier to see if someone holds a light." },
        tease = { "Do the mice get an appeal?", "Can we bill the crack in the wall for this conversation?" },
        pushback = { "We need a way out before we seal a way in.", "The quickest thing inside may be a person needing help." },
        comfort = { "I can make the rounds with you if you're worried.", "I'll look along the other side. You don't have to do it alone." },
        deflect = { "I'd rather sit somewhere we don't have to think about cracks.", "Can we inspect the inside of our eyelids for a while?" },
    },
    follows = {
        agree = { "At last. A person who appreciates the underside of things.", "Precisely. The doctor will take the low places. You take the light." },
        tease = { "The mice can appeal when they learn to pay rent.", "Denied. The defendant has a very small lawyer and no fixed address." },
        pushback = { "Agreed. A proper inspection includes where you mean to leave.", "A fair correction. The doctor seals nothing a person might need to open." },
        comfort = { "Very kind. The doctor can cover fewer walls at once than he suggests.", "Accepted. Two inspectors look far more official than one." },
        deflect = { "Very well. This premises can survive an adjournment.", "Granted. Even a doctor of my standing keeps office hours." },
    },
    close = { "One good look could save us an argument later.", "Leave the door easy to find from both sides." },
}

lines.cards["bluegrass_bolt"] = {
    id = "folk_bolt_ordinary_entrance",
    open = {
        "Justice could use an entrance that lets people keep doing their work.",
        "I used to want a brass band for an arrival. A plain hello has grown on me.",
        "What do you say when you turn up to help and somebody already has a plan?",
    },
    replies = {
        agree = { "Ask where they need you. They'll tell you if they have time.", "A quiet hello gets you farther than a long introduction." },
        tease = { "Can we pretend there's a trumpet at the bad parts?", "Do I still get to gasp when you come through the door?" },
        pushback = { "Sometimes the room needs somebody to ask a hard question.", "A quiet entrance may still be an interruption." },
        comfort = { "You can just stand beside somebody until they ask.", "You don't have to make a good entrance for us." },
        deflect = { "I'd find somewhere for my feet before I rehearsed a speech.", "Can we save the entrance for the next time we leave?" },
    },
    follows = {
        agree = { "Justice reports for whatever you were already doing.", "Justice can say hello and pick up a bucket. Both count." },
        tease = { "A small gasp. We don't want it reaching the road.", "Hum it softly. Justice still appreciates a little accompaniment." },
        pushback = { "Then the first question is whether I've interrupted.", "Then I'll ask before I help. Justice ought to knock first." },
        comfort = { "I can do that. I like the part where I get to stay.", "Standing beside somebody. That's a power I didn't know I had." },
        deflect = { "Excellent. Justice can remain exactly where it is.", "Agreed. Justice is off duty until somebody calls." },
    },
    close = { "There's room for somebody to turn up quietly.", "Help first. Name it when there's time." },
}

lines.cards["loretta_ten_and_two"] = {
    id = "folk_loretta_stop_and_look",
    open = {
        "A road test had a stop before the hard turn. I'd give everybody one of those now.",
        "Used to tell my students to slow down until they could decide. Worked for most of them.",
        "A missed turn is cheaper than the turn you take because you're embarrassed.",
    },
    replies = {
        agree = { "It's easier to turn back before everyone has hurried past.", "We can give each other time to choose." },
        tease = { "Is there a mark off if I put a foot down?", "Can we fail the road for poor visibility?" },
        pushback = { "Somebody chasing us may have an opinion about stopping.", "If we all wait for certainty, we'll never get started." },
        comfort = { "Call for a stop if you need it. I'll listen.", "You don't have to teach the whole road by yourself." },
        deflect = { "We could put off deciding while our feet are still sore.", "Maybe let's stop right here instead of discussing how." },
    },
    follows = {
        agree = { "That's the part I couldn't fit on the little test sheet.", "Exactly, sweetheart. Nobody ever passed a test by being rushed into it." },
        tease = { "The road's failed three times. Nobody's taken away its keys.", "I'll allow it. You kept your eyes up, which is more than most." },
        pushback = { "A choice made early gives you time you won't have later.", "Then decide before you need to. That was always the real lesson." },
        comfort = { "Good. You can take the next student, sweetheart.", "Thank you, sweetheart. Thirty-one years, and nobody ever offered to take the wheel." },
        deflect = { "Now that's how I like a practical lesson.", "Pull over, then. Lesson's done for the day." },
    },
    close = { "We can miss a turn and get there anyway.", "Everybody gets a moment to look." },
}

lines.cards["checkpoint_deputy_rhonda"] = {
    id = "folk_rhonda_same_rule",
    open = {
        "I want a rule everybody can repeat without having to ask who's in charge.",
        "A rule works better when you can say who it'll help. I used to skip that part.",
        "What's a rule worth if people only hear it when they're in trouble?",
    },
    replies = {
        agree = { "Tell everybody before it matters.", "A fair rule ought to make sense in ordinary company." },
        tease = { "So much for my plan to make excuses on a case-by-case basis.", "Can 'everybody gets supper' be our first ordinance?" },
        pushback = { "Sometimes somebody needs to bend one to help.", "It can make sense in the morning and get somebody hurt at night." },
        comfort = { "We can work it out together. You can set the pencil down.", "It's all right if you have to change your mind out loud." },
        deflect = { "Could we keep the first meeting short enough to sit through?", "I'd like an evening without any new rules." },
    },
    follows = {
        agree = { "Then we can hold each other to the same words.", "Good. If it can't be said over supper, it shouldn't be a rule." },
        tease = { "I'd sign that one. No need to wait for a second reading.", "Noted. The excuses office opens right after supper and closes right after that." },
        pushback = { "That's worth writing down where it won't sound like a loophole.", "Then the rule says so out loud. I'd rather that than a wink." },
        comfort = { "I can work with that. I'll start by asking what you think.", "Thanks. The badge never let me look unsure. I'd like to try it here." },
        deflect = { "All right. Consider this an old rule that can wait.", "Fair. Tonight's only rule is that nobody makes another one." },
    },
    close = { "Say it in plain words when we do say it.", "Everybody should know what they're being asked to agree to." },
}

lines.cards["ringmaster_rusty_pell"] = {
    id = "folk_rusty_no_applause",
    open = {
        "A paying audience claps to tell you when you're done. I wonder what the rest of us do.",
        "I could hear one person in four hundred who didn't clap. I might have had the wrong job.",
        "Half the point of a curtain is letting somebody go home without having to explain themselves.",
    },
    replies = {
        agree = { "Let people leave when they've had enough.", "Sitting with you for a while can be enough appreciation." },
        tease = { "I'm doing you a favor by keeping my reviews quiet.", "Would one polite clap and a small retreat count?" },
        pushback = { "Somebody has to say when it's time to finish.", "It's harder to tell people you've heard enough when they want an audience." },
        comfort = { "You can stop when you like, Rusty. We'll still be here.", "I like a story told to two people. You can hear both of them breathe." },
        deflect = { "I came for a seat, if that's still on offer.", "I'd like to find out what a quiet room sounds like for a minute." },
    },
    follows = {
        agree = { "I used to take that personally. I'd like to get better at it.", "In the tent we called that a good house. Folks staying because they want to." },
        tease = { "I'll bill it as a restrained ovation.", "A quiet review is still a review. I'll take it." },
        pushback = { "Give them a chance to say it before you make them mean it.", "Then I'll ring down the curtain before anybody has to ask." },
        comfort = { "That's a very small audience. I think I'd like it.", "Two people and no spotlight. I could get used to the size of it." },
        deflect = { "Take the seat. I'll save the big finish until we need one.", "Then the ring is closed tonight. Sit wherever you like." },
    },
    close = { "We can let the room be quiet without calling the show a failure.", "That's enough for tonight. I mean that kindly." },
}

lines.cards["postman_virgil_toombs"] = {
    id = "folk_virgil_closed_envelope",
    open = {
        "A letter can be useful even if you never send it.",
        "I used to deliver things I didn't know how to say out loud.",
        "Sometimes I'd see who an envelope was for and wonder how long they'd been expecting it.",
    },
    replies = {
        agree = { "Some things sound clearer once you put them down.", "An address can help you figure out who you meant to talk to." },
        tease = { "You ever write yourself a note telling yourself where you left a note?", "I've got a letter to my feet. It says we're staying here." },
        pushback = { "Paper doesn't make it easier to hear back.", "A letter can sit too long when somebody needs an answer today." },
        comfort = { "If you feel like telling me what you'd write, I'll listen.", "It's all right to leave your own letters closed." },
        deflect = { "I'll settle for talking where you can hear me now.", "I'd rather leave the paper for something we'll forget." },
    },
    follows = {
        agree = { "That's right. An envelope gives a thought an end and a beginning.", "Half the mail I carried was somebody figuring out what they meant." },
        tease = { "Work that one out before you put a stamp on it.", "I delivered stranger. A man once wrote to his own dog. Return address and all." },
        pushback = { "Then say it while they're there. I wish I'd learned that sooner.", "True. I saw plenty of letters arrive a week after they'd have helped." },
        comfort = { "Thank you. I'll see if the words come easier later.", "Maybe. Some letters you carry a while before you know the address." },
        deflect = { "That's fair. A person who'll listen is worth the postage.", "Fine by me. Talk's quicker than the mail ever was." },
    },
    close = { "We can leave some things to the people who wrote them.", "If you decide to say it, I'll stay a minute." },
}

lines.cards["party_room12_delbert"] = {
    id = "folk_delbert_quiet_party",
    open = {
        "The best part of a party might be the bit where everybody stops trying to start it.",
        "All the noise in the world doesn't turn an empty room into company.",
        "I used to count a good night by how long I could make it last.",
    },
    replies = {
        agree = { "I'd rather have somebody stay a little than make them stay late.", "A quiet night can still be good company." },
        tease = { "Should I make a little noise so you know I'm having a good time?", "I can put on a respectable five minutes of celebration." },
        pushback = { "Some people like a little noise before they're ready to talk.", "A party can help if nobody has to be the one entertaining." },
        comfort = { "You can stay without putting anything on for us.", "Some nights you're enough company just the way you are." },
        deflect = { "I'd take a seat somewhere with no music for now.", "If this is a party, may I leave shortly after sitting down?" },
    },
    follows = {
        agree = { "I'm learning that. Nobody has to be the last one out.", "Room Twelve never closed. I see now that was the problem." },
        tease = { "A minute and a half would cover my needs tonight.", "Keep it low. The management here is stricter than the motel's." },
        pushback = { "That's true. There ought to be a way to enjoy it without being in charge.", "Fair. A radio in the corner did most of my best hosting." },
        comfort = { "All right. I like how little work that sounds like.", "That's new. Nobody ever told me I could stay without being fun." },
        deflect = { "Sure. It's a quiet party, anyhow. We'd barely notice.", "Go on. Leaving early is the one thing I never learned to do." },
    },
    close = { "Call it a decent evening if that's what it turns into.", "If everybody gets to leave in a good mood, it counts." },
}

lines.cards["ranger_june_whitlock"] = {
    id = "folk_june_names",
    open = {
        "I gave every rabbit a name. It made me look twice instead of counting a blur.",
        "There's more to knowing something's there than counting it.",
        "I used to count names after a long day. It's slower, which is why I liked it.",
    },
    replies = {
        agree = { "A name helps you notice who's missing.", "Count everybody separately and give them a second to answer." },
        tease = { "What if we all answer to Sergeant for practice?", "I'd like a name with fewer syllables at roll call." },
        pushback = { "A count is quicker when you've only got a second.", "You'll keep better track with numbers if a crowd gets too big." },
        comfort = { "We can help make sure everybody gets noticed.", "If you want somebody else to take a turn counting, say so." },
        deflect = { "Does this talk end after I say my own name?", "Could we count an evening off among the things we keep?" },
    },
    follows = {
        agree = { "It also helps you remember who you're counting for.", "That's how I found the lost ones. You call a name, then you listen." },
        tease = { "Sergeant Fluffington managed. I expect you'll get by.", "I've named rabbits worse. You'd be in very good company." },
        pushback = { "Use what gets you through the first second. Then find out who's missing.", "Numbers in a hurry. Names after, when there's time to ask." },
        comfort = { "I'd like that. Somebody should know I'm here without me saying it.", "Thank you. A ranger gets used to being the one nobody's looking for." },
        deflect = { "All right. Consider this the last time I'll count you for a while.", "All right. No roll call tonight. You're all just here." },
    },
    close = { "Everybody gets to be more than part of a total.", "We'll know who we mean when we ask after somebody." },
}

lines.cards["sin_wrath_duane"] = {
    id = "folk_duane_end_of_round",
    open = {
        "Used to think the best part of one round was getting to start. It's getting to stop.",
        "How do you tell somebody to let a thing go without making it worse?",
        "It's hard to tell when you're done being mad if everybody waits for you to say it.",
    },
    replies = {
        agree = { "Tell them you can take a break and come back to it.", "Call it a night while you can still stand each other." },
        tease = { "Can I ring an invisible bell every time you get annoyed?", "We'll put 'go have a walk' right up there with the rules of boxing." },
        pushback = { "Walking away won't settle it on its own.", "Sometimes the other person's waiting for you to apologize." },
        comfort = { "I'll tell you when I need a minute. You can do the same.", "Nobody needs you to get it right the first time." },
        deflect = { "We could just sit awhile without discussing anybody's temper.", "I'd rather get some air before we talk about getting some air." },
    },
    follows = {
        agree = { "A break sounds like something I could say before I say too much.", "A break sounds better than a second round. I've had enough second rounds." },
        tease = { "Depends how much you enjoy looking for the bell afterward.", "Ring it. I'll go to my corner. Probably." },
        pushback = { "It'd help to know whether I'm ready to say I was wrong.", "Then I come back and finish it with words. Takes longer than fists." },
        comfort = { "All right. I'll try to say it before I need it too badly.", "Good. Folks in Muldraugh never gave me many second tries." },
        deflect = { "Fair enough. You don't need my permission to get up.", "Suits me. My temper can sit this one out too." },
    },
    close = { "There's room to stop without calling it a loss.", "We can leave the last word for later." },
}

lines.cards["dewey_prentice_hollowell"] = {
    id = "folk_prentice_remembering_faces",
    open = {
        "I used to give strangers a description of a friend and get it different every time.",
        "Ever try to remember a face and turn up the sound of a laugh instead?",
        "Some things about a person only come back when you quit trying to fetch them.",
    },
    replies = {
        agree = { "I remember voices better than faces most days.", "A little thing can tell you more than a whole description." },
        tease = { "I hope I get remembered by the flattering details.", "If anybody asks, tell them I was taller." },
        pushback = { "What matters can be quick to fade. I'd write down what I can.", "Sometimes it's kinder to remember what you actually know." },
        comfort = { "You can tell me about the laugh if you want.", "It's all right if the details don't come in order." },
        deflect = { "I'd rather remember who's right here for a while.", "A moment without trying to remember might do us good." },
    },
    follows = {
        agree = { "I think a voice changes less, at least the way I hear it.", "Dewey's laugh comes back before his face does. Every time." },
        tease = { "When I try that one, people ask me how much taller.", "I'll do my best. I've already made Dewey taller twice." },
        pushback = { "A piece of paper's never asked me to get it right the first time.", "Fair. I'd rather keep a small true thing than a big guessed one." },
        comfort = { "Maybe. Let me see if I can tell it the way it sounds.", "Thank you. It comes out a little different every time I try." },
        deflect = { "That's a good suggestion. I knew who you meant without asking.", "All right. You're all easier to remember. You're sitting right there." },
    },
    close = { "No need to remember everything at once.", "We could remember who was kind enough to listen." },
}

lines.cards["seer_aunt_velma_crisp"] = {
    id = "folk_velma_real_question",
    open = {
        "When I read cards, the first question was seldom the one anybody wanted answered.",
        "I like to hear the part somebody adds after they think they've finished asking.",
        "Everybody wants to know what comes next. There are smaller questions worth a little time.",
    },
    replies = {
        agree = { "Sometimes asking what we'd do today gets us somewhere.", "You can learn a lot if you give somebody time to ask again." },
        tease = { "If I ask the cards about supper, are they liable to ask me back?", "Does trouble come in a size small enough for my pocket?" },
        pushback = { "A big question can still be the one somebody needs answered.", "People may ask the easy thing first because it feels safer." },
        comfort = { "What would you ask if nobody needed you to have the answer?", "You can have the second question too, Velma." },
        deflect = { "I think I've used up my questions until supper.", "Can we leave tomorrow alone for one evening?" },
    },
    follows = {
        agree = { "That's the one, sugar. Leave enough tomorrow for another question.", "That's the reading, sugar. Today first. The cards can wait their turn." },
        tease = { "Supper can answer for itself when it turns up.", "The cards have opinions, sugar. Mostly they're about who's dealing." },
        pushback = { "Let them ask it, then. It takes courage to get through the easy one.", "Then I'll sit with the big one as long as they need." },
        comfort = { "I'd like to know whether people feel they can sit down around me.", "Oh, sugar. I'd ask who reads for the reader. Nobody ever has." },
        deflect = { "I believe tomorrow can find us without being introduced.", "Then the reading's closed for tonight, sugar. No charge." },
    },
    close = { "We can ask one thing at a time.", "A quiet answer will do when it's the one somebody meant." },
}

lines.cards["fan_corey_biggs"] = {
    id = "folk_corey_quiet_chapter",
    open = {
        "If an ordinary day needs a title, who gets to name it?",
        "I used to look for the exciting part. The quiet parts take more noticing.",
        "What's a good way to tell a story about somebody who hates being watched?",
    },
    replies = {
        agree = { "Ask what mattered to them before you tell it.", "I'd start with whatever made you glad to get home." },
        tease = { "Can I call mine 'Local Person Sits Down at Last'?", "If there's a chapter about my elbows, I want a copy." },
        pushback = { "Some people would rather have the quiet part to themselves.", "A day's story changes depending who got to go home." },
        comfort = { "You can leave yourself in the story, Corey.", "It's all right to say you noticed something kind." },
        deflect = { "I'd like to live a bit longer before you give this a title.", "Let's see how the ordinary day ends first." },
    },
    follows = {
        agree = { "Right. The bit that made a day ordinary might be what saved it.", "I'll put that in the margin. Ask first, then write." },
        tease = { "That's a better title than most of the ones I think up.", "Noted. You'll get a footnote, which is better than most get." },
        pushback = { "I can leave part of it out. It still happened.", "Then I'll write less and listen more. A historian can do that." },
        comfort = { "Maybe just one line about who got to hear the story.", "Maybe a small part. The fellow at the edge, taking notes." },
        deflect = { "Good idea. An ending usually improves what comes before it.", "Fair. I'll leave this chapter untitled until morning." },
    },
    close = { "The quiet days count, whatever we call them.", "We can leave an empty line there for now." },
}

lines.cards["knight_sir_dwight"] = {
    id = "folk_dwight_small_quest",
    open = {
        "I propose a quest small enough to finish before we get tired of calling it one.",
        "Some of the noblest work I can think of would fit in a very short ballad.",
        "I should like to give the ordinary duties a little ceremony. The duties needn't wait for it.",
    },
    replies = {
        agree = { "A small job done well can be worth a good word.", "There's plenty of honor in finishing what you started." },
        tease = { "I hereby appoint this chair a noble place to finish.", "Do I get a verse for carrying my half?" },
        pushback = { "If we spend too long naming it, the work will still be there.", "The person doing it might just want an extra hand." },
        comfort = { "I like that you're willing to give a quiet job a name.", "A small quest sounds like something we could do together." },
        deflect = { "I vote for the brief contemplation before the quest.", "Can the duties wait until I've managed to stand up?" },
    },
    follows = {
        agree = { "Then a very short speech after. A knight can learn restraint.", "Well said. Honor needn't be large to be worth the polishing." },
        tease = { "A verse each. I shall keep mine to one line.", "So recorded. The chair shall be known as the Seat of Modest Labor." },
        pushback = { "Very well. An extra hand can be the entire ceremony.", "Fair. I shall do the work first and name it afterward." },
        comfort = { "Splendid. The best quests have somebody to walk home with.", "You are kind. A quest shared is half a quest, and twice the company." },
        deflect = { "Motion carried. Insofar as anyone feels like moving.", "Agreed. Contemplation is a noble duty, provided one does it seated." },
    },
    close = { "One small job may be enough of a quest.", "We can honor a thing by helping to finish it." },
}

lines.cards["trickster_lucky_royce"] = {
    id = "folk_royce_plain_deal",
    open = {
        "A decent offer ought to sound the same before and after everybody shakes hands.",
        "I used to make a price sound like a favor. I've got a shorter version now.",
        "You learn a lot about a bargain from the part somebody says doesn't matter.",
    },
    replies = {
        agree = { "Say the whole thing once and let people think.", "I like a deal I can repeat to somebody who missed it." },
        tease = { "Do we pay more for the version with fewer words?", "Is this the part where you happen to have a pencil for sale?" },
        pushback = { "An easy price doesn't always mean a fair one.", "Some folks agree quick when they badly need what you've got." },
        comfort = { "We can trust you to catch yourself before you get carried away.", "You're allowed to offer something without asking what it buys you." },
        deflect = { "I haven't got the patience to trade tonight.", "Could we leave the handshake out until we're sure?" },
    },
    follows = {
        agree = { "If I can't say it plainly, ask me why before you take it.", "That's the test. If it changes in the retelling, it was never a deal." },
        tease = { "I'll include the pencil if you'll write down that I said so.", "Old habits. I'll give you the short version free, just this once." },
        pushback = { "Then give them a little while. I used to count on people not taking it.", "You're right. The fast yes was always the one I liked best. Not now." },
        comfort = { "That sounds like a better habit than keeping tally.", "Giving without a price feels strange. Like walking out without my hat." },
        deflect = { "We'll leave it open. Nobody's lost anything for needing to think.", "Sensible. Any offer worth taking will still be good tomorrow." },
    },
    close = { "Good deals make the walk away easy.", "A clear offer can stand there by itself." },
}

lines.cards["tupelo_boys/member-2"] = {
    id = "folk_jerry_when_to_sing",
    open = {
        "Keeping the beat's good company, right up until somebody wants some quiet.",
        "The King could start a room from the first note. These days I'd check who was sleeping.",
        "I miss a tune everybody knows without needing to call out the words.",
    },
    replies = {
        agree = { "A little rhythm can get you through an ordinary job.", "It's nice hearing somebody remember the same bit as you." },
        tease = { "You want us to practice our applause quietly?", "Do I get thrown out if I know only the chorus?" },
        pushback = { "A song can go farther than you want it to out here.", "Some songs mean more to somebody trying not to hear them." },
        comfort = { "You can tell us what you miss about the music.", "I don't mind humming to myself if you want company doing it." },
        deflect = { "Could we leave the singing for when the work's done?", "I'd like five minutes without a beat to keep." },
    },
    follows = {
        agree = { "I never saw anything wrong with knowing the last bit first.", "That's why we sang. Nobody remembers a chore, but they remember the tune." },
        tease = { "Knowing just the chorus keeps you fresh for the encore.", "Quiet applause is still applause. The King never turned any down." },
        pushback = { "Fair. Keep it soft enough to hear the person beside you.", "You're right. I'll keep it in my head where it can't carry." },
        comfort = { "I miss the second when the whole room remembered together.", "Mostly the part where everybody knew when to come in." },
        deflect = { "Then we'll keep the next verse back a while. Thank you. Thank you very much.", "Fair enough. The King's taking five." },
    },
    close = { "A tune can keep till the room wants it.", "We'll know when to come in." },
}

lines.cards["rosewood_auxiliary/member-3"] = {
    id = "folk_opal_room_on_table",
    open = {
        "In a kitchen I always liked to clear a little space before anybody came over.",
        "You don't have to know what somebody needs before you make room at the table.",
        "Some people wait for an invitation so quietly you can mistake it for wanting to leave.",
    },
    replies = {
        agree = { "Make the invitation plain enough to hear.", "A place to put your hands helps when you sit down." },
        tease = { "Does clearing the table include whatever's on my mind?", "I can hold a corner open without knowing who it's for." },
        pushback = { "A busy table's hard to clear without asking people to move.", "Sometimes there's a reason somebody prefers to be by themselves." },
        comfort = { "There's space here for you too, Opal.", "I'll make room if you want to sit instead of watching the doorway." },
        deflect = { "We could sit where we are and call it a table.", "I'd rather leave the place quiet until someone turns up." },
    },
    follows = {
        agree = { "Say it kindly and only once. Then let them decide.", "That's how the Auxiliary did it. A chair pulled out says plenty." },
        tease = { "Start with the nearest corner. Your mind can take its time.", "There's always room for one more plate. Even an odd one." },
        pushback = { "Give them another place to go. Let them keep that choice.", "That's fair. A welcome shouldn't come with a seating chart." },
        comfort = { "Thank you. I won't make more of it than that.", "Oh. I'm usually the one pulling out the chair. Thank you." },
        deflect = { "I don't mind the quiet. I'd like the welcome to be plain.", "That suits me. A table's only ever where people sit down together." },
    },
    close = { "There ought to be room without a fuss.", "A chair's enough of a welcome sometimes." },
}

lines.cards["crabtree_sheep_farm/member-1"] = {
    id = "folk_lyle_first_turn",
    open = {
        "Used to make excuses while somebody else took the first turn at the work.",
        "I've been thinking a fellow can do a chore before he explains why he didn't yesterday.",
        "Handing off a job's easy if you never ask who picks it up.",
    },
    replies = {
        agree = { "Do the small part you can finish now.", "Taking a turn tells people more than talking about it." },
        tease = { "Should I put you down for the 'before the excuse' shift?", "We can pencil in the excuses after supper." },
        pushback = { "I'd rather know if you're out of your depth than watch you struggle through.", "Sometimes there really is a reason it has to wait." },
        comfort = { "Taking one turn is a good place to start, Lyle.", "If you want a hand, ask while there's still room beside you." },
        deflect = { "I can think about chores after I've had some rest.", "If nobody's asking you to start right now, we could leave it a minute." },
    },
    follows = {
        agree = { "A small part done is better than a large one explained.", "All right. I'll do it first and tell you about it after." },
        tease = { "That's fair. I'll see if there's anything left to put down.", "Put me down. I've got the excuses memorized anyhow." },
        pushback = { "I thought an excuse sounded better than asking. It didn't get much done.", "Fair. I'll say so plain when I can't, instead of dressing it up." },
        comfort = { "I'll try to ask before the whole thing turns into someone else's work.", "Thanks. Dewayne would laugh to hear somebody say that to me." },
        deflect = { "All right. I'll sit for a minute and remember whose turn it is.", "A minute, then. I'll be the first one up after." },
    },
    close = { "First turn ought to belong to somebody who's here.", "We can take it one turn at a time." },
}

lines.cards["crabtree_sheep_farm/member-2"] = {
    id = "folk_dewayne_even_chore",
    open = {
        "A chore keeps coming back whether anybody wrote down whose turn it was.",
        "If a job makes the same person tired every day, we ought to learn to do it too.",
        "A gate needs closing when it needs it. After that we can ask whose turn it was.",
    },
    replies = {
        agree = { "Good work shouldn't make you the only one who knows it.", "Teach somebody how before you need them to take over." },
        tease = { "I can be the apprentice in charge of holding the wrong end.", "Will the gate give us a little time to form a committee?" },
        pushback = { "Some jobs go faster with the same hands every day.", "It takes more than telling somebody once to teach them." },
        comfort = { "Tell me the next job you need a turn off from.", "You can let us do it a little differently from you." },
        deflect = { "I can help better if there's a little supper first.", "Let's see who's rested when the next thing needs doing." },
    },
    follows = {
        agree = { "Show them what you look for. Then they can learn the rest.", "Right. The sheep didn't care who fed them, so long as somebody knew how." },
        tease = { "A gate won't mind who's proud of closing it, if it ends up closed.", "Hold whatever end you like. Just hold it till I say." },
        pushback = { "Then let somebody watch while the work gets done.", "Faster, sure. But the same hands get sick some mornings too." },
        comfort = { "That's true. The hinge only needs to go one way.", "All right. I'll try not to stand over you while you do it." },
        deflect = { "Fine. I'll remember we can decide at the time.", "Supper, then. The chores will still know where to find us." },
    },
    close = { "A turn off counts as work we do for each other.", "Somebody else can learn the sound of the gate." },
}

lines.cards["jedediah_cattle_drive"] = {
    id = "folk_jedediah_forward",
    open = {
        "A person can have the wrong year in his head and still know what needs doing next.",
        "On a drive I counted the herd before I looked at the sky. The count felt surer.",
        "I used to say Louisville by Sunday. It gave the end of the road a name.",
    },
    replies = {
        agree = { "Getting everybody there matters more than getting the day right.", "Count what you know and ask about the rest." },
        tease = { "Sunday's keeping a very loose appointment with us.", "Can I be in charge of the part of the drive that stays put?" },
        pushback = { "You can do the right thing and still need to know why you're doing it.", "A name for the end of the road doesn't make it safe." },
        comfort = { "You can stop to find your bearings. Nobody needs a speech.", "I can remind you where we're going if you want me to." },
        deflect = { "I'd rather sit somewhere I can quit thinking about days.", "Could we call this a stop long enough to eat?" },
    },
    follows = {
        agree = { "I reckon that's worth learning whichever year it is.", "That's how a drive works. Nobody counts days. Everybody counts heads." },
        tease = { "The part that stays put still has to make a count.", "Sunday's been patient with me. I expect it'll be patient with you." },
        pushback = { "Fair. I can find a better reason to take the next step.", "True enough. I'll keep the name and look harder at the road." },
        comfort = { "Tell me plain, then. I've heard enough from my own head.", "Obliged. A man's own head makes a poor trail boss." },
        deflect = { "A good stop makes a better drive. That's right for any Sunday.", "Fine by me. Cattle never minded what day they rested." },
    },
    close = { "Count who's here before we count the distance.", "We can name the road once we can see it." },
}

lines.cards["gideon_mister_buttons"] = {
    id = "folk_gideon_slow_signal",
    open = {
        "If you listen long enough, static begins to sound like it's waiting for you to say something.",
        "I tried to turn a hen's cluck into directions. It's hard to know when you're listening too hard.",
        "How do you know when an answer's finished? I mostly wait and see.",
    },
    replies = {
        agree = { "Give the other person room to add something.", "A long silence can just be the part where they're thinking." },
        tease = { "Maybe the stars are waiting for us to quit clearing our throats.", "Have you tried asking the static to speak up?" },
        pushback = { "Silence can't tell you who sent it.", "Waiting for a sign can keep you from hearing somebody nearby." },
        comfort = { "I can wait with you without needing to hear what you heard.", "Tell me what you think it sounded like. There's room for a guess." },
        deflect = { "What if we let the sky alone for the evening?", "I'd like to listen to something that doesn't need interpreting." },
    },
    follows = {
        agree = { "Then I can try listening after I think I know.", "I'll wait a little longer before I decide what I heard." },
        tease = { "I don't clear my throat that loudly. Do I?", "I tried that. The static was very polite about ignoring me." },
        pushback = { "You're right. The people nearby know how to tell me I missed it.", "Fair. Mister Buttons used to tell me the same, in her way." },
        comfort = { "I like that. Waiting's easier when the silence belongs to two people.", "That helps. The quiet sounds friendlier with somebody beside me." },
        deflect = { "We can try listening to the wind and leaving it as wind.", "Agreed. The sky can keep its own counsel tonight." },
    },
    close = { "A quiet minute doesn't have to be a transmission.", "Give the other person time to finish." },
}

lines.cards["sleeping_it_off/darla_jo"] = {
    id = "folk_darla_at_the_door",
    open = {
        "People at the club's door could tell you how the room felt before they'd gone in.",
        "I used to like the breath you took on the way out of a loud room.",
        "You can tell when a crowd needs a little room before anybody has to say it.",
    },
    replies = {
        agree = { "The person by the door usually sees who needs to leave.", "Let people take that breath before you ask how they're doing." },
        tease = { "How loud do I need to sigh to get past the door?", "I promise to enter this room with a very small amount of fanfare." },
        pushback = { "Sometimes quiet at the door means nobody wants to be first in.", "You can't always tell what's happening on the far side." },
        comfort = { "We can give you room when you need it too.", "I'd sit outside with you if the noise got to be too much." },
        deflect = { "I'd like a bit of that quiet without having to go anywhere.", "Could we finish the evening where nobody needs to make an entrance?" },
    },
    follows = {
        agree = { "That's right. You don't need their whole story to hold a door.", "Right. Most trouble starts with somebody who didn't get their breath." },
        tease = { "A very small fanfare is what I can stand tonight.", "Sigh all you like. You'd get in on that sigh alone." },
        pushback = { "Give it a minute. Then ask somebody what they're waiting for.", "Fair. Then somebody goes first and holds it for the rest." },
        comfort = { "Thanks. I'd rather have somebody along than another room to go into.", "That's sweet. I spent years watching for everybody else's breath." },
        deflect = { "Works for me. We'll call it an early night without announcing it.", "Done. No doors and no entrances. Just us, right here." },
    },
    close = { "Leave people somewhere to catch their breath.", "A quiet door doesn't need a sign." },
}

lines.cards["sleeping_it_off/kenny_hoskins"] = {
    id = "folk_kenny_after_the_cue",
    open = {
        "Used to wait for my entrance by counting under my breath. Now I do it before difficult conversations.",
        "A costume could get somebody to look my way. Keeping their attention was the work.",
        "Sometimes the best thing about a curtain is having a minute to get yourself together behind it.",
    },
    replies = {
        agree = { "Give yourself the minute before you try to do the hard part.", "People listen better once they see you mean what you say." },
        tease = { "Can I wait behind a curtain until I feel ready for breakfast?", "If I count out loud do I lose the element of surprise?" },
        pushback = { "We can't all stand backstage while somebody else takes the first turn.", "There are days it helps to go on before you feel ready." },
        comfort = { "You don't need to rehearse with us, Kenny.", "If the words take a minute, I can wait." },
        deflect = { "Could we leave the curtain shut tonight?", "I came for company. No entertainment required." },
    },
    follows = {
        agree = { "That's all it ever bought me. A little room to be ready.", "That's how I got through every set. Count to ten, then go." },
        tease = { "Count quiet if you're trying to surprise your own feet.", "Take your time. The good entrances always looked like accidents." },
        pushback = { "True. Sometimes all you need is somebody to give you the nod.", "You're right. The first step out usually did the rest for me." },
        comfort = { "Thank you. I could do with a room where that still works.", "Thanks. It's easier talking when nobody's waiting for the act." },
        deflect = { "Glad to hear it. I'll keep the entrance small.", "Curtain stays shut. No show tonight, just company." },
    },
    close = { "People can be late to a conversation and still be welcome.", "We'll leave a little room for finding the words." },
}

lines.cards["man_in_the_chair"] = {
    id = "folk_elmer_count_by_name",
    open = {
        "I used to count whoever went past my window. I like being able to put names to people.",
        "Numbers come easier than names. They don't tell you nearly as much.",
        "If you stay in one place awhile, you get to know what changes around it.",
    },
    replies = {
        agree = { "A name's worth remembering if somebody might ask where to find you.", "You learn a place by listening as much as you do by walking." },
        tease = { "If somebody counts my trips to supper, I may have to vary the route.", "I'll wave every other time so you don't get bored." },
        pushback = { "Watching from a window only tells you a little.", "A name doesn't say everything somebody needs to know either." },
        comfort = { "We can tell you who's been out when you want to know.", "You can ask after somebody without making it sound like a count." },
        deflect = { "I'd rather sit somewhere without counting for a minute.", "The numbers can wait until we're ready to talk about them." },
    },
    follows = {
        agree = { "People used to ask what I'd seen. Now I can tell them who.", "That's it. A window taught me who belonged on which road." },
        tease = { "You can wave every time. Gives me something different to write down.", "Vary it all you like. I'll still know your walk." },
        pushback = { "I got used to how little you can see. I'd take what you know too.", "True. That's why I ask. A window never answered back." },
        comfort = { "I appreciate that. Asking gets easier if the answer comes plain.", "Thank you. I'd rather hear it from you than count it myself." },
        deflect = { "All right. Leave the total where it is a while.", "Fine. I'll let the count rest. It knows where I left it." },
    },
    close = { "One name at a time is plenty.", "It's good to know who we're here with." },
}

lines.cards["big_chris_rascal"] = {
    id = "folk_chris_good_find",
    open = {
        "I've seen folks throw out something good because they looked at it from the wrong end.",
        "If you put a price beside it, everybody tries to find something to admire.",
        "A junk pile teaches you what people thought they'd want forever.",
    },
    replies = {
        agree = { "Give it another look before making room by throwing it out.", "Finding a use for something can change what you see." },
        tease = { "Do I need to ask your permission before I throw out an old lid?", "Can you make my bad decisions into a chair?" },
        pushback = { "We only have room for a little of what we find.", "Keeping everything makes the good things harder to see." },
        comfort = { "You don't have to justify every good find to me.", "I'll hold it in the light if you want a better look." },
        deflect = { "Could we look at things without putting a label on them for a while?", "Some junk and a quiet evening would suit me fine." },
    },
    follows = {
        agree = { "That's the good part. A person finds a use nobody could sell them.", "Right. Most of what I've owned, somebody else threw away first." },
        tease = { "If your bad decisions have legs, I can probably do something with them.", "Throw it out. I'll pick it up later when you're not looking." },
        pushback = { "I like a small pile. It means somebody has to say why a thing matters.", "Fair. Rascal kept everything. I'm trying to do better than a raccoon." },
        comfort = { "Much obliged. The best part can be on the underside.", "Good. Most folks squint at a find like it owes them money." },
        deflect = { "Good. The label was always the least interesting piece.", "That's my kind of evening. Nothing to sort, nothing to sell." },
    },
    close = { "We'll look again before we call it rubbish.", "A good find can keep us company without being put to work." },
}

lines.cards["tommy_two_lengths"] = {
    id = "folk_tommy_right_pace",
    open = {
        "On a horse you'd feel when another fellow set a pace you had no business trying to match.",
        "I spent most of my days waiting to go fast. Waiting turned out to be harder.",
        "There used to be a finish in sight. Doesn't make every trip a race, I suppose.",
    },
    replies = {
        agree = { "Pick the pace that gets everybody there.", "It's easier to keep up if nobody's ashamed to ask for a stop." },
        tease = { "Do I get a little ribbon for arriving last but upright?", "I hope nobody's taking bets on my first turn." },
        pushback = { "A little hurry could help when we know where we're going.", "One pace won't do for every bit of road." },
        comfort = { "You can walk as slow as you need to with us, Tommy.", "I can say when I'm tired if it makes it easier to say too." },
        deflect = { "I'd give something for an evening without a finish line.", "Could we call the next bit a rest instead of a leg?" },
    },
    follows = {
        agree = { "That's the right pace, all right. Let everybody hear it.", "Right. The best rides I had, nobody was spent at the wire." },
        tease = { "Upright gets you the better end of any ribbon.", "I'd bet on you to finish. That's more than I'd say for most." },
        pushback = { "Leave some in reserve. A short hurry works when you've got one.", "Fair. Know where the hurry goes before you spend it." },
        comfort = { "Good. I like being able to hear a person say it.", "Thanks. Fourteen years, and nobody ever told me to slow down." },
        deflect = { "We ought to do that. Calling a rest a race made it hard to take one.", "Suits me. No post, no wire, no clock tonight." },
    },
    close = { "We can all finish without making somebody lose.", "Nobody needs to count the lengths this evening." },
}

lines.cards["gordon_pettibone"] = {
    id = "folk_gordon_share_account",
    open = {
        "I'd like a store anyone can find their share in without reporting to me.",
        "A good count ought to be a comfort. I forget that when I'm busy doing it.",
        "I spent a long time counting for one. It's easier to lose track when the number gets bigger.",
    },
    replies = {
        agree = { "Write it down so the next person knows what went out.", "A shelf is for the people who need what's on it." },
        tease = { "Can I sort the beans by my feelings about them?", "Do we alphabetize a person under 'hungry' or under their own name?" },
        pushback = { "Some people need more than their share on a bad day.", "A count can't tell you if the item is going where it's needed." },
        comfort = { "We can take a turn at the sums so you can sit down.", "It's decent of you to make the store easier to use, Gordon." },
        deflect = { "Could the next count wait awhile? I did enough numbers today.", "I'd look at the shelves after eating whatever's meant for tonight." },
    },
    follows = {
        agree = { "A plain mark will do. We can count it together if it changes.", "A shelf nobody can use is just a long way of hoarding." },
        tease = { "Put hungry first. I can read the rest after I've eaten.", "Sort them how you like. I'll count them either way." },
        pushback = { "True. The totals should help us decide where the next thing goes.", "Then we write down why, not just how much." },
        comfort = { "All right. I'll show you the short version when somebody asks for it.", "Thank you. Twenty years planning, and I never planned on company." },
        deflect = { "Supper first. That's a reason to count fewer things, for once.", "Agreed. The count keeps better than we do." },
    },
    close = { "People come first even when the cans are easier to count.", "Leave enough order for somebody else to take a turn." },
}

lines.cards["mien_ward"] = {
    id = "folk_mien_keep_the_beat",
    open = {
        { "A room can have a good beat without a damn thing plugged in.", clean = "A room can have a good beat without a thing plugged in." },
        "We'd have said a long silence was rehearsal if someone was counting through it.",
        "What do you do with a song when you remember the part the people used to shout together?",
    },
    replies = {
        agree = { "Keep the part you remember. Somebody might know the next bit.", "We can have a rhythm even if nobody starts a song." },
        tease = { "Can my part just be the one nobody hears?", "Am I supposed to nod in time to this conversation?" },
        pushback = { "A song can get under somebody's skin when they want quiet.", "Some rooms don't want a beat. They want a door they can close." },
        comfort = { "You can tell us what the loud bit was like.", "I'll keep the time with you if you remember it." },
        deflect = { "I don't think my head can hold a tune right now.", "Could we wait till somebody asks for music?" },
    },
    follows = {
        agree = { "Somebody else knowing the next bit was always the good part.", "That's how a crowd learns a song. One person shouts, the next joins." },
        tease = { "Only if you think it'll make the conversation go faster.", "Nod if you want. Bassists have been doing it for years." },
        pushback = { "That's right. A decent band knows when to quit rehearsing.", "Fair. I'll keep the volume in my head where it belongs." },
        comfort = { "Come in whenever it sounds like there's room.", "Loud enough to forget everything. Which was the point, mostly." },
        deflect = { "Fair enough. Waiting's a part of the song people leave out.", "No song, then. A rest is still part of the score." },
    },
    close = { "A song can wait without being lost.", "We can keep time without making a racket." },
}

lines.cards["grinder_berg"] = {
    id = "folk_grinder_label_both_ends",
    open = {
        "I'd put a label on either end of a thing if somebody else might have to trace it.",
        "A good mark tells you what you can touch without waiting for the person who put it there.",
        "I spent half my shift looking for the wire that ought to have had a label.",
    },
    replies = {
        agree = { "Label it for the person seeing it cold.", "A plain word can save the next worker a lot of time." },
        tease = { "Can I put 'do not ask me about this' on my bit?", "Would this go faster if we labeled you 'person who knows'?" },
        pushback = { "Labels can fall off when the work changes.", "Somebody should still know how to check for themselves." },
        comfort = { "Show me what you look for and I'll learn it.", "You don't need to check every end on your own." },
        deflect = { "I'd rather not learn where everything goes tonight.", "Could we save a couple of labels for the next job?" },
    },
    follows = {
        agree = { "Give them the name they'd ask for. Leave your own shorthand off it.", "Exactly. Write it for a stranger at two in the morning." },
        tease = { "A label like that means the wrong person will get asked.", "We had a fellow labeled like that. He never got a day off." },
        pushback = { "Good. Leave the next person enough to tell when it's changed.", "Right. A label's a start. Checking it is still your job." },
        comfort = { "I can show you the boring part. That's the part worth knowing.", "All right. First lesson: assume the last fellow was in a hurry." },
        deflect = { "Save them where the next person can find them when they want one.", "Fine. Everything stays where it is, labeled or not." },
    },
    close = { "Leave a mark somebody else can follow.", "A useful label still lets you ask how it got there." },
}

lines.cards["pyromaniac_earl_kessler"] = {
    id = "folk_earl_step_back",
    open = {
        "When I get stuck thinking about something, I need a quieter job for my hands.",
        "A person can step away before the thing he's looking at gets bigger in his head.",
        "Sometimes I need somebody to tell me there's other work to do.",
    },
    replies = {
        agree = { "A small job can give you somewhere else to put your attention.", "You can ask us for a change of company." },
        tease = { "I can always find a job nobody sensible wants.", "If you need a boring job, I'm willing to make it sound even duller." },
        pushback = { "Stepping away doesn't give somebody else the responsibility.", "It's worth saying what you need before you leave the room." },
        comfort = { "If you say you need a minute, I'll make room.", "You can ask me to come with you, Earl." },
        deflect = { "I'd rather sit awhile than look for more work.", "Maybe we can talk about something small first." },
    },
    follows = {
        agree = { "Something I can finish sounds good when I can't finish thinking.", "Yeah. Peeling or sorting. Something with an end I can see." },
        tease = { "I could use something that comes with a simple end.", "The duller the better. Dull keeps my head out of trouble." },
        pushback = { "Right. I'll say it plain so nobody has to guess where I went.", "Fair. I'll say where I'm going and what I'm leaving." },
        comfort = { "Thank you. I think I'd ask sooner if I remembered I could.", "That means a lot. Most folks used to just watch me closer." },
        deflect = { "That works too. A small subject's somewhere to start.", "Small's good. Tell me something nobody would bother to remember." },
    },
    close = { "It's fair to ask for something else to do.", "We'll leave room for somebody to step out and come back." },
}

lines.cards["fenced_rescue_otto_bryant"] = {
    id = "folk_otto_latch_from_inside",
    open = {
        "A gate ought to open from the side a person actually needs to get out of.",
        "I used to oil the hinges first. These days I give the latch a better look.",
        "Good fence work means knowing when a gate needs to be the easy part.",
    },
    replies = {
        agree = { "I'd check it from both sides before counting it safe.", "We can have a fence that gives us a choice about going through." },
        tease = { "Might be time for the gate to pass a road test.", "If I rattle it twice, do I get to call myself county crew?" },
        pushback = { "An easy way out can also be an easy way in.", "You want a way out that works when the usual gate won't." },
        comfort = { "Show me where to put a hand on it and I'll take a turn.", "You can ask me to make sure after you've done it, Otto." },
        deflect = { "Could we give the gate a rest this evening?", "I'd rather hear about something that doesn't need a latch." },
    },
    follows = {
        agree = { "Check in the direction you'd be going in a hurry.", "That's county work. Check it twice and write down that you did." },
        tease = { "Once to check, once to remind yourself you did.", "The gate passes. You'd make county crew easier than I did." },
        pushback = { "That's the next check after making sure it doesn't keep us in.", "Right. Every fence wants two gates. One of them nobody brags about." },
        comfort = { "I would. Last thing I want is to count one look as two.", "Good. A second look from somebody else is worth two of mine." },
        deflect = { "Fine. A good latch should let us go an evening without talking about it.", "Fair enough. A gate doesn't need company to stay shut." },
    },
    close = { "Find the way out while you've got time to find it.", "Good work should help from either side." },
}

lines.cards["garage_rescue_eli_rourke"] = {
    id = "folk_eli_second_noise",
    open = {
        "I listen for the second noise. Usually it's the one that tells you whether to stop.",
        "You can get in trouble doing one more turn because you've already done the others.",
        "A job sounds different once wonder turns into a bad feeling. I try to hear that part.",
    },
    replies = {
        agree = { "A pause is cheaper than doing the whole job over.", "Tell somebody what you heard before you ignore it." },
        tease = { "Is the first noise the sound I make when somebody calls me to help?", "Can we charge the noise for the second look?" },
        pushback = { "Some jobs won't give you a warning you can hear.", "Sometimes you need to look rather than wait for a sound." },
        comfort = { "Put it down and ask for me if you're unsure.", "You can give yourself the same advice you'd give someone else." },
        deflect = { "Could the job stay where it is till we're done sitting?", "I think the sound I need to hear is anybody saying that's enough." },
    },
    follows = {
        agree = { "More than one set of ears can catch the bit you missed.", "Right. Half my repairs started with somebody ignoring a small rattle." },
        tease = { "If you come over, I'll try to point out which noise I meant.", "Fair. I'll write you down as a known rattle." },
        pushback = { "Good. A pause buys you time to use your eyes.", "True. Hands and eyes first. Ears are just the early warning." },
        comfort = { "I could do that sooner. Wouldn't cost any more to ask.", "Fair. I tell everybody else to stop. I could stand to listen." },
        deflect = { "That's fair. Next sound can be us getting up when we're ready.", "That's enough, then. The job'll keep. It always did." },
    },
    close = { "Leave time to stop while you've still got a choice.", "A second look belongs in any job that can wait." },
}

lines.cards["survivalist05_mid_storyteller"] = {
    id = "folk_walt_leave_room",
    open = {
        "A story ought to have room for somebody else to ask what happened next.",
        "I like when a person telling a story lets you hear the part they had to think about.",
        "A little quiet can give people time to decide they want a story.",
    },
    replies = {
        agree = { "A pause makes it easier to picture what happened.", "People hear more when they feel free to ask." },
        tease = { "Is this where I do my very respectful impression of an audience?", "Leave a pause long enough for my knees to settle." },
        pushback = { "Some stories are hard to tell if people keep asking questions.", "A quiet listener can be better company than a helpful one." },
        comfort = { "You can stop in the middle if you need to, Walt.", "If you forget a bit, I'll remember what you said before it." },
        deflect = { "I'd rather wait until somebody feels like telling one.", "A quiet seat is all the story I need right now." },
    },
    follows = {
        agree = { "I used to fill every pause. Didn't make the story any better.", "That's the trick. Let them walk around in it a minute." },
        tease = { "We're all allowed to get comfortable before the beginning.", "Best audience I've had in a while. You haven't once asked for the ending." },
        pushback = { "Fair. A good listener can give a story room without saying a word.", "Fair. Some stories want telling straight through, no stopping." },
        comfort = { "That's decent of you. I might tell the rest another evening.", "Good. Some of mine I've never managed to finish." },
        deflect = { "Then we'll let whoever has something to say find their own start.", "All right. The fish never asked me for a story either." },
    },
    close = { "We can hear the rest when somebody wants to tell it.", "A little listening is good company by itself." },
}

lines.cards["jogger_denny_ruckle"] = {
    id = "folk_denny_slow_down",
    open = {
        "Does anybody else feel worse when they sit down? I feel fine until I sit down.",
        "My legs are still going. You can't see it, but they are.",
        "I used to run so I'd have an hour without thinking. Now I've got all day, and it isn't helping.",
    },
    replies = {
        agree = { "Sitting still is when it all catches up with you.", "I keep busy for the same reason. I just sweat less." },
        tease = { "You've been sitting for nine seconds, Denny. That's a record.", "If you jog in place by the fire, you're doing the dishes too." },
        pushback = { "You can't outrun a thing that's in your own head.", "Some of us need you rested more than we need you fast." },
        comfort = { "Sit here. If anything comes, we'll all get up together.", "You don't have to think about it tonight. You only have to sit." },
        deflect = { "My feet hurt just listening to this.", "Let's talk about it when I've had something to eat." },
    },
    follows = {
        agree = { "So it isn't just me. That's oddly nice to hear.", "Right? It waits for you to get comfortable. Very rude." },
        tease = { "Nine? I'd have said at least twelve.", "I'm good at dishes. You stand up for dishes." },
        pushback = { "I know. I've got about five hundred miles that say you're right.", "Rested. Okay. I'll put it on the schedule." },
        comfort = { "All of us getting up together. I hadn't thought of it that way.", "Just sit. Okay. I can probably do that for a minute." },
        deflect = { "Toughen them up in salt water. I can talk about feet all night.", "Food's good. Food I can sit still for." },
    },
    close = { "Okay. I sat. Somebody write down the time.", "That wasn't so bad. Same time tomorrow, maybe." },
}

lines.cards["radio_rescue_nate_duvall"] = {
    id = "folk_nate_leave_word",
    open = {
        "If you find out a tap's dry, it'd be a favor to tell the next person.",
        "A short mark that says 'checked' can save somebody a long trip.",
        "I used to take the return walk for granted. You go out thinking about what's ahead.",
    },
    replies = {
        agree = { "Tell somebody where you looked and when.", "A note's a start even if you can't remember every detail." },
        tease = { "Should I keep you on the payroll for checking the taps?", "I'll call that a service report if it comes with good news." },
        pushback = { "A mark can be wrong by the time the next person gets there.", "Sometimes a person needs a warning and a place to try instead." },
        comfort = { "We'll check with you if we want to know what you meant.", "Tell me what you found and let me write it down." },
        deflect = { "I'd like to sit awhile before we figure out another walk.", "Can somebody else think about the next stop for now?" },
    },
    follows = {
        agree = { "Put it where somebody will see it before they take the long road.", "That's how the meter route ran. Every house got a date beside it." },
        tease = { "The report expects less than the old bill did.", "The county still owes me two weeks. I'll add it to the bill." },
        pushback = { "Put down the time and leave room for whatever comes next.", "Fair. A note should say where to look next, not just where not to." },
        comfort = { "I'd appreciate that. A little help getting the message there goes a ways.", "Thanks. I'm better with meters than with explaining myself." },
        deflect = { "Let the trip wait. We can tell each other the part we know.", "Fine. The next stop isn't going anywhere." },
    },
    close = { "Leave word for somebody who hasn't had time to look.", "The next person ought to hear what you learned." },
}

lines.cards["window_smoker_mara_voss"] = {
    id = "folk_mara_better_question",
    open = {
        "What do you owe a stranger if all you know is that they're asking?",
        "I used to ask for a good answer. It took me time to value a better question.",
        "Doing the right thing would be easier if we agreed on what we knew first.",
    },
    replies = {
        agree = { "Ask what they need before deciding what you can give.", "Say what's missing from the story before you draw a conclusion." },
        tease = { "Does this question come with an essay deadline?", "I can offer one honest objection and very poor penmanship." },
        pushback = { "You may have to choose before anybody can explain.", "A question won't feed somebody who needed an answer five minutes ago." },
        comfort = { "We can be unsure together without making you settle it.", "You can change your answer when you hear the rest." },
        deflect = { "I'd save the hard question until I can listen to the answer.", "I can be decent for one evening without thinking up an example." },
    },
    follows = {
        agree = { "That leaves us both something to tell the truth about.", "Good. You'd have passed my ethics course on that answer alone." },
        tease = { "I'll settle for an objection if you can tell me why you made it.", "No deadline. Late papers were my only real form of mercy." },
        pushback = { "You're right. Asking should leave us time to act.", "Agreed. Act first when you must. Think about it again afterward." },
        comfort = { "Good. I used to hate changing my mind where anybody could see.", "Thank you. Uncertainty was easier at a lectern than it is here." },
        deflect = { "That's acceptable. We can talk about it later if it stops working.", "Fine. Decency without a lecture. I could stand to practice that." },
    },
    close = { "We can learn enough to start and still listen afterward.", "Leave room for somebody to tell you what you missed." },
}

lines.cards["radio_preacher_dwayne"] = {
    id = "folk_dwayne_read_slow",
    open = {
        "I learned to leave a pause after a hard sentence. People need air even if a radio doesn't.",
        "I used to read till the sign-off. Some people wanted a voice more than a sermon.",
        "If somebody asks you to read something, ask how slowly. They may not know to ask.",
    },
    replies = {
        agree = { "The pause can be the bit people need.", "Read to whoever's there. It doesn't have to sound official." },
        tease = { "Can I ask for the part that sounds like supper's ready?", "Do we need a station break before we say good night?" },
        pushback = { "Sometimes a person wants the words without a performance.", "Nobody should have to sit through a reading to have company." },
        comfort = { "You can listen this time if you'd like, Dwayne.", "We can stay after the words run out." },
        deflect = { "I'd like quiet now. I don't mind who reads next time.", "Could we leave the next reading till somebody asks?" },
    },
    follows = {
        agree = { "A breath means somebody can come in with a question.", "That's right. On the board I learned the quiet carries as far as the words." },
        tease = { "You don't have to wait for me to find the right last sentence.", "We'll call it a station break. Back after supper, Lord willing." },
        pushback = { "Fair. Give them a voice only if that's what they want.", "Amen to that. Company first. Words only if they're wanted." },
        comfort = { "Thank you. I used to think silence meant I'd missed my cue.", "That's kind. I spent years on the other side of the glass." },
        deflect = { "Of course. A voice is better some evenings for being asked.", "Gladly. Off the air till somebody asks." },
    },
    close = { "Read slowly enough for somebody to hear where you are.", "Leave room for a voice to stop and the company to stay." },
}

lines.cards["gunshop_bob_kenley"] = {
    id = "folk_bob_hearing_the_latch",
    open = {
        "My old counter had one side for the person asking and one for the person listening.",
        "I used to look at the latch before I looked at who was knocking.",
        "A decent door lets you hear a person before you decide what to do about them.",
    },
    replies = {
        agree = { "Give somebody space to stand while you ask what they need.", "You can keep yourself safe and still hear a person out." },
        tease = { "A latch ever tell you the customer's always right?", "Do we take a number and wait for service at the door?" },
        pushback = { "A familiar voice can still bring trouble with it.", "We shouldn't leave one person to figure out what a knock means." },
        comfort = { "I'll stand nearby if you'd like somebody else to listen.", "We can take a turn at the door so you get to sit." },
        deflect = { "I'd rather not hear another door tonight if I can help it.", "Can we put off counting all the people we might have to meet?" },
    },
    follows = {
        agree = { "That's right. Don't make them stand closer just to hear you.", "That's the counter in a nutshell. Distance first, then talk." },
        tease = { "A latch only told me to put it right when it didn't catch.", "The customer was right about half the time. The latch, every time." },
        pushback = { "Make sure somebody else knows you've gone to see who's there.", "Agreed. Two people at the door hear twice as much." },
        comfort = { "I'd take the help. A quiet night used to be harder to hand over.", "Thanks. I minded the door alone a long time. Company's better." },
        deflect = { "Sure. A closed shop gets to have a name for that hour too.", "Fair. The shop's closed. Come back tomorrow." },
    },
    close = { "We can take a knock seriously without raising our voices.", "Listen while you've still got room to decide." },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_old_business",
    roles = { "bluegrass_bolt", "doctor_pest" },
    needs = { [1] = { "rival_joined" }, [2] = { "rival_joined" } },
    beats = {
        { role = 1, text = "What does justice do on a night off?" },
        { role = 2, text = "With luck, justice leaves off making speeches near the door." },
        { role = 1, text = "Justice can rest its voice. Briefly. Heroically." },
        { role = 2, text = "The very thought makes this place sound quieter." },
        { role = 1, text = "Truce for tonight?" },
        { role = 2, text = "Tonight, sure. Leave room for my boots." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_battle_of_the_bands",
    roles = { "mien_ward", "tupelo_boys/member-2" },
    beats = {
        { role = 1, text = "You can keep the King. I'd still like one loud evening for metal." },
        { role = 2, text = "Son, you think the King had to ask for a loud evening?" },
        { role = 1, text = "Dethroned God used to call that a sound check." },
        { role = 2, text = "Sounds like both of us could stand to settle down awhile." },
        { role = 1, text = "A bit. Then I'll try to teach you one chorus." },
        { role = 2, text = "Thank you. Thank you very much." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_orders",
    roles = { "checkpoint_deputy_rhonda", "forest_soldier_hatcher" },
    beats = {
        { role = 1, text = "You walked away from an order, Sergeant." },
        { role = 2, text = "I did. I knew what they'd asked me to do." },
        { role = 1, text = "I held people at a checkpoint and called it custody. That word made it easy to say." },
        { role = 2, text = "Orders used to sound ordinary to me too." },
        { role = 1, text = "Next time I'd like us to ask what it means before we say yes." },
        { role = 2, text = "Ask. I'll wait for the answer." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_half_life",
    roles = { "gordon_pettibone", "grinder_berg" },
    beats = {
        { role = 1, text = "Twenty years I prepped for fallout. I had a whole shelf for the day after." },
        { role = 2, text = "Did anybody else know how to read the labels?" },
        { role = 1, text = "Hadn't planned to let anybody else in." },
        { role = 2, text = "Good thing labels can be changed. Harder to wire around a door nobody's allowed to open." },
        { role = 1, text = "Fine. We can write some together. I'm keeping alphabetical order." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_two_sows",
    roles = { "duchess_hollis_burkett", "party_room12_delbert" },
    needs = { [1] = { "duchess_alive" } },
    beats = {
        { role = 1, text = "Duchess took three blue ribbons. Did Sweet Pea ever have a run at the fair?" },
        { role = 2, text = "She had a run at Room Twelve. Different kind of ribbon." },
        { role = 1, text = "A sow can tell who's likely to bring her something good." },
        { role = 2, text = "Sweet Pea could tell before I was done opening the door." },
        { role = 1, text = "That's the sort of thing that deserved a ribbon too." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_ewe_named_june",
    roles = { { "crabtree_sheep_farm/member-1", "crabtree_sheep_farm/member-2" }, "ranger_june_whitlock" },
    beats = {
        { role = 1, text = "We had a ewe at the farm named June. Stubborn girl." },
        { role = 2, text = "A sheep named after me?" },
        { role = 1, text = "She got the name before I met you, ma'am." },
        { role = 2, text = "Then she named me. Fine. What else should I know about her?" },
        { role = 1, text = "She could find the good way through a gate faster than I could." },
        { role = 2, text = "That's all right. I like her already." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_raccoon_summit",
    roles = { "milli_tea_and_trouble", "big_chris_rascal" },
    needs = { [1] = { "bandit_alive" } },
    beats = {
        { role = 1, text = "Bandit's a raccoon, dear. I could never get him to say excuse me." },
        { role = 2, text = "Rascal was always particular. Just not about the business you'd call manners." },
        { role = 1, text = "I suppose Bandit has his own ideas about a saucer." },
        { role = 2, text = "I saw what Rascal could do with a perfectly good bin." },
        { role = 1, text = "We could talk it over at tea sometime. Just the two of us, dear." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_not_the_derby",
    roles = { "tommy_two_lengths", "loretta_ten_and_two" },
    beats = {
        { role = 1, text = "And down the stretch comes Bourbon Belle. I liked saying that just for practice." },
        { role = 2, text = "What did you say when you needed her to slow down?" },
        { role = 1, text = "Ma'am, the slowing down was never the bit anybody paid to see." },
        { role = 2, text = "It was the bit I looked for on a driving test. Ten and two, sweetheart." },
        { role = 1, text = "Yes, ma'am. I suppose there's something to knowing when a race is over." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_real_iron",
    roles = { "duelist_clem_sutter", "gunshop_bob_kenley" },
    beats = {
        { role = 1, text = "Used to practice my draw in a shoe-store mirror. You have much call for that at the counter?" },
        { role = 2, text = "Plenty came in wanting to look quick. I liked the ones who could stand still." },
        { role = 1, text = "Standing still never got a man much applause." },
        { role = 2, text = "Didn't sell the things for the applause, son." },
        { role = 1, text = "Fair enough. You can count me among the slow customers now." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_signs",
    roles = { "seer_aunt_velma_crisp", "gideon_mister_buttons" },
    beats = {
        { role = 1, text = "The Star can mean help from far away. It doesn't say how far, sugar." },
        { role = 2, text = "That's what I kept wanting to know from Mister Buttons." },
        { role = 1, text = "And the answer?" },
        { role = 2, text = "Mostly that she preferred breakfast to the question." },
        { role = 1, text = "You can build a fair life on an answer that plain." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_small_fire",
    roles = { "survivalist05_mid_storyteller", "pyromaniac_earl_kessler" },
    beats = {
        { role = 1, text = "I used to keep a small fire. It helps to give yourself a reason to stop feeding it." },
        { role = 2, text = "I know what it's like when a person doesn't stop." },
        { role = 1, text = "You can leave that story where it is if you want to." },
        { role = 2, text = "I'd like to sit with a quieter one for a little while." },
        { role = 1, text = "There's room over here for that." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_the_question",
    roles = { "window_smoker_mara_voss", "radio_preacher_dwayne" },
    beats = {
        { role = 1, text = "Do you still believe somebody's listening, Dwayne? After all this?" },
        { role = 2, text = "I believe it's good to speak as if somebody might be." },
        { role = 1, text = "That sounds like radio more than God." },
        { role = 2, text = "I ran the board. I can only tell you how it sounds from there." },
        { role = 1, text = "The board was a fair place to ask the question from." },
        { role = 2, text = "You can keep asking it. I'll leave you a little air." },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_taking_notes",
    roles = { "fan_corey_biggs", "survivalist05_mid_storyteller" },
    beats = {
        { role = 1, text = "Walt, would you mind somebody writing down your stories someday?" },
        { role = 2, text = "Depends whether they get to listen first." },
        { role = 1, text = "I'd have to listen to get the words right." },
        { role = 2, text = "Wait till you've heard what the person saying them thought was worth a pause." },
        { role = 1, text = "I'll listen for the part where you stop. Can I put that down too?" },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_tough_room",
    roles = { "morton_buster", "big_chris_rascal" },
    needs = { [1] = { "buster_held" } },
    beats = {
        { role = 1, text = "What would a raccoon call art? Asking for a man made out of wood.", speaker = "Buster" },
        { role = 2, text = "Rascal looked under the lid before he decided anything." },
        { role = 1, text = "See, that's a critic who understands staging.", speaker = "Morton" },
        { role = 2, text = "He understood lunch. The staging was for whoever got there second." },
        { role = 1, text = "They never put that part on the gallery wall.", speaker = "Buster" },
    },
}

lines.pairs[#lines.pairs + 1] = {
    id = "folk_pair_fine_heifer",
    roles = { "jedediah_cattle_drive", "tommy_two_lengths" },
    beats = {
        { role = 1, text = "You called the cow Bourbon Belle. Sounds like you meant to take her on the drive." },
        { role = 2, text = "I meant to run a Derby. She had other interests." },
        { role = 1, text = "A cow'll let you know the minute you've told her more than she cares to hear." },
        { role = 2, text = "Then she'd have kept you good company on the road to Louisville." },
        { role = 1, text = "I reckon I'd have listened to her about Sunday." },
    },
}

lines.duet = {
    id = "folk_duet_morton_buster",
    roles = { "morton_buster" },
    needs = { [1] = { "buster_held" } },
    beats = {
        { role = 1, text = "We can be quiet for a minute.", speaker = "Morton" },
        { role = 1, text = "Fine. I'll do the applause in my head.", speaker = "Buster" },
    },
}

return lines
