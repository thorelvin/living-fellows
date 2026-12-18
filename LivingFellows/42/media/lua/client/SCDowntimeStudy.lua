-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows

local function U() return SC.GameplayUtil end

-- ---------------------------------------------------------------------------
-- Studying the dead
-- ---------------------------------------------------------------------------
-- A rare, low-priority moment. Once a spot has been quiet for a while, a
-- companion may crouch over a nearby zombie corpse and talk through what it
-- sees: the clothes, what the infection did to the person, and what Knox
-- Knews and LBMW radio said back in July 1993, in its own voice. Temperament
-- and profession decide how curious it is and how it signs off. Each body is
-- studied once; per-companion and party cooldowns keep it rare. Lines stay
-- ASCII so every font renders them unchanged.

local Study = { lastPartyAt = -math.huge, MARKER = "LF_Studied", REACH = 1.6 }
SC.DowntimeStudy = Study

local sameBuilding, RESPECT_MARKER

function Study.setBodyContext(inSameBuilding, respectMarker)
    sameBuilding, RESPECT_MARKER = inSameBuilding, respectMarker
    -- The controller loads Background before providing the shared body context.
    Study.HOMES = SC.Background and SC.Background.HOMES or {}
end

local STUDY_POOLS = {
    ["study.open"] = {
        common = {
            "Hold on. Let me look at this one.",
            "Let's see who you were.",
            "Everybody's got a story. Let's see yours.",
            "Just looking. Nobody panic.",
            "Don't mind me. Checking on the neighbors.",
            "Easy. It's down. I just want a closer look.",
            "Huh. Come here a second. No, actually, don't.",
        },
        brave = { "Let's see what beat you. Wasn't the fence, that's for sure." },
        cautious = { "Checking it's really down before I get close. Okay. Okay." },
        caring = { "Hey there. I'm not going to hurt you. Not that anything can now." },
        practical = { "Quick look. Could tell us something useful." },
        stressed = { "I shouldn't. I'm going to. Why am I like this?" },
        low = { "Another one. Let's see which kind of unlucky you were." },
        hopeful = { "Maybe you left us a clue. Somebody always leaves a clue." },
    },
    ["study.crawler"] = {
        common = {
            "No legs. Still dragged itself after us. That's commitment.",
            "Crawler. Lost the lower half somewhere and kept going. Kentucky stubborn.",
            "Look at those elbows. Worn to the bone from crawling. It never stopped wanting.",
            "Couldn't walk anymore, so it crawled. The hunger doesn't take a day off.",
        },
        cautious = { "Crawlers are the ones you don't see coming. Remember that." },
    },
    ["study.skeleton"] = {
        common = {
            "Just bones in a jacket. Been out here longer than we have.",
            "Picked clean. The crows ate better than we did this week.",
            "Bones. Whoever you were, the summer took the rest.",
        },
    },
    ["study.fresh"] = {
        common = {
            "Fresh. Blood's barely dark. Somebody put this one down today.",
            "Still warm-ish. I don't love that.",
            "Recent. Which means whatever's walking around here is recent too.",
        },
    },
    ["study.old"] = {
        common = {
            "This one's been baking in the sun for days. The smell is its own enemy.",
            "Old. Skin like wet paper. Nature's trying to finish the job.",
            "Been lying here a while. The flies have filed a claim.",
        },
    },
    ["study.ours.self"] = {
        common = {
            "That's my work. Clean. I don't feel good about it. I don't feel bad either.",
            "I remember this one. Came at me by the fence. Didn't get far.",
            "Mine. Sorry, friend. You were in the way of the rest of us.",
        },
    },
    ["study.ours.team"] = {
        common = {
            "One of ours put this one down. Good hit.",
            "Right between the ears. Somebody on this team has been practicing.",
            "That's our work. Team effort. Well, one very determined team member.",
        },
    },
    ["study.symptoms"] = {
        common = {
            "Look at the collar. Sweat stains. The fever came first, just like the paper said.",
            "Knuckles split to the bone. Pounded on some door until there was nothing left.",
            "Eyes gone milky. Whatever was in there left before the body did.",
            "Skin's grey, veins gone dark. Like the blood gave up and turned to ink.",
            "Vomit down the front of the shirt. Fevers and vomiting. First-week symptoms.",
            "Fingernails torn off. Clawed at something. Or someone.",
            "Bite on the forearm. Tried to fend it off. It always starts with a bite.",
            "Teeth broken. Chewed on something harder than people. A car door, maybe.",
            "Wedding ring sunk into a swollen finger. Nobody was taking that off. Nobody tried.",
            "Weighs nothing. It kept walking long after there was anything left to burn.",
            "Glass in the palms. Never flinched. It doesn't feel a thing. That's the part that scares me.",
            "Flu-like at first, they said. Then panic and confusion. Then this.",
        },
        caring = { "Look at the hands. Somebody held these once." },
        practical = { "The legs rot slower than the rest. Good to know when you're running." },
        stressed = { "The eyes. Why did I look at the eyes?" },
    },
    ["study.lore"] = {
        common = {
            "Knox Knews called it an 'unusual illness'. Unusual. That's one word for it.",
            "The paper said fevers and vomiting in Muldraugh. March Ridge opened its military hospital. Look how that turned out.",
            "Radio said flu-like, then panic and confusion. They left out the part where confusion bites.",
            "LBMW kept saying there was NO evidence of fatalities. I'd like to show them some evidence.",
            "Keep safe, Kentucky, the radio lady said every night. Tried, Jackie. Tried real hard.",
            "Phones in Knox went dead days before anybody got sick. Knox Telecom said sorry. Funny timing.",
            "Army truck rolled over near March Ridge on the Fourth. 'No danger to the public.' Sure, Colonel.",
            "They said it didn't spread person to person. This one would like a word.",
            "The Exclusion Zone. Fancy government words for a fence around a graveyard.",
            "Took them weeks to admit it was 'degenerative'. Big word for 'they rot and keep walking'.",
            "The man on TV said it was contained. Contained where?",
            "Paper was still printing ballgame scores the week it started. Rangers won in West Point. Then nobody won.",
            "Fourth of July. Parade, fireworks, barbecue. Two days later the paper was talking about a mystery illness.",
            "The second wave got the folks who thought they'd dodged the first. Don't get comfortable.",
            "The CDC was 'on the way', the paper said. Must have taken the scenic route.",
            "The Governor was fretting over tornado money for Brandenburg that week. Bet he misses those problems.",
        },
        cautious = { "Everything the radio said was wrong. So I assume everything is worse than it looks." },
        practical = { "Nobody outside the zone knows what we know. So we'd better remember it." },
        hopeful = { "Says here to stay tuned for further updates. I'm all ears.",
            "'Temporary inconvenience.' Somebody typed that. Somebody approved it." },
    },
    ["study.psa"] = {
        common = {
            "Remember, citizens: the dead are not your neighbors anymore. Please adjust your casseroles accordingly.",
            "This has been a Knox County Civil Defense reminder: stay indoors, stay quiet, stay you.",
            "Feeling feverish? Confused? Hungry for the mailman? Please report to your nearest checkpoint. Or don't. It's closed.",
            "The Kentucky Board of Health reminds you: wash your hands, cover your cough, and never, ever get bitten.",
            "Safety tip from your friendly neighborhood survivor: if they're lying still, assume they're lying.",
            "Duck, cover, and aim for the head.",
            "A tidy town is a safe town! Please dispose of your deceased neighbors promptly.",
            "Keep calm and carry a crowbar. Brought to you by the good folks still breathing.",
            "Remember: it's only the flu until it isn't!",
            "Did you know? Nine out of ten doctors are now patients.",
            "Official instructions were to stay home and wait for instructions. Still waiting, Frank.",
            "Tonight's forecast: warm, humid, and a ninety percent chance of neighbors.",
            "Ask your doctor if not turning into one of these is right for you.",
            "The Kentucky Department of Tourism invites you: come for the bourbon, stay forever.",
        },
        brave = { "Civil Defense says lock your doors. I say lock and load." },
        cautious = { "Public service announcement: nobody touches anything. That's the whole announcement." },
        stressed = { "This is fine. This is a normal Tuesday. Please remain calm. I am remaining calm." },
        hopeful = { "Someone laminated this. Laminated it. That's faith, that is.",
            "'Report to your nearest shelter.' I'd love to. Which one's nearest?" },
    },
    ["study.kentucky"] = {
        common = {
            "Kentucky kept its gold at Fort Knox. Should have guarded the other Knox instead.",
            "Derby silks, bourbon barrels, bluegrass. And now this. Kentucky never did anything halfway.",
            "The tobacco barns are still standing out there. The farmers aren't.",
            "Somewhere a bourbon's been aging twelve years for a party that'll never happen. Honestly, the worst part.",
            "The Ohio's right there. The river doesn't care what floats in it anymore.",
            "Mama always said Kentucky folks never really leave. Didn't mean it like this.",
            "Burgoo, hot browns, sweet tea on the porch. I'd kill for a hot brown. Poor choice of words.",
            "A Kentucky colonel would be ashamed. Our finest, shuffling around like they own the place.",
            "Y'all wanted the quiet country life. Well. It's real quiet now.",
            "Horse country. The horses are fine, you know. It's just us.",
        },
        hopeful = { "Kentucky came through floods, fires and tornadoes. It'll still be Kentucky after this.",
            "Leaflet says our county is prepared for any emergency. This may be an addendum.",
            "'Your County Cares.' I think somebody meant it when they printed that." },
    },
    ["study.close"] = {
        common = {
            "Alright. Seen enough.",
            "Rest easy. Or just rest.",
            "Whoever you were, you're done carrying it.",
            "Okay. Back to it.",
        },
        brave = { "You lost. We didn't. That's the whole lesson.",
            "Stay down. That's the only order I have for you." },
        cautious = { "Checked the neck twice. Not getting up. Probably. Stepping back now.",
            "Nobody touch it. I mean it. Nobody." },
        caring = { "Somebody's kid. Somebody's everything.",
            "I hope whoever you were waiting for got out.",
            "Sleep now. Nobody needs anything from you anymore." },
        practical = { "Noted. Moving on.", "Clothes, wounds, smell. Filed. Back to work." },
        stressed = { "I shouldn't have looked. Why do I always look?",
            "Okay. Okay. That's going in the nightmare pile." },
        low = { "Could be any of us next week. Could be me.",
            "One more face I'll see when I close my eyes." },
        hopeful = { "One day somebody will write all of this down. Maybe us.",
            "We're still here. That counts for something." },
    },
    -- %1 is the companion's home town from its background.
    ["study.home"] = {
        common = {
            "Could have been my neighbor back in %1. Might have been.",
            "Folks like this used to wave from the porch back in %1.",
            "I keep checking faces for somebody from %1. Not this one. Thank God. Or not.",
        },
    },
    ["study.profession.doctor"] = {
        common = {
            "Pupils fixed and clouded. Mottling like late sepsis. Except sepsis has the decency to stop.",
            "I'd write a cause of death, but I'd need a longer form.",
            "The joints move wrong. Like the tendons forgot who they belonged to.",
            "Medical school promised me the dead don't bite. I want a refund.",
            "Rigor's wrong. Starts, stops, starts. Like the body can't decide.",
            "I'd sign the certificate if I knew what to write.",
            "I used to know what every sign meant. I miss that.",
            "Death certificates were simpler when death stayed finished.",
        },
    },
    ["study.profession.nurse"] = {
        common = {
            "I charted fevers like this. We sent them home with fluids and told them to rest.",
            "Hospital bracelet. Somebody triaged this one and sent them back out. Could have been me.",
            "Bedside manner's wasted on this one. Old habits.",
            "Pulse points cold. I still check. Habit.",
            "We'd have bagged them by now. With tags. A little ceremony, even.",
            "I keep expecting somebody to ask for a clean sheet.",
            "Cold hands. I'd have brought a blanket once.",
            "You learn not to look away. Doesn't mean it gets easy.",
        },
    },
    ["study.profession.policeofficer"] = {
        common = {
            "No wallet, no ID. John Doe number... I stopped counting.",
            "Defensive wounds on the forearms. Fought whoever bit them. Lost.",
            "Back on the job I'd tape this off and call it in. Now I just step over.",
            "No defensive wounds. They knew whoever bit them, I'd say.",
            "I've seen worse at roadside wrecks. Not by much.",
            "I'd have called this in. Waited for someone with a bag.",
            "Nobody's writing a report. Feels wrong, leaving it at that.",
            "My old training assumed the victim would stay where we put them.",
        },
    },
    ["study.profession.veteran"] = {
        common = {
            "Seen bodies before. Never seen them get back up. Different war.",
            "The Army said that crash was nothing. The Army says a lot of things.",
            "Check the pockets. Old habit. Keeps you alive.",
            "Thousand-yard stare. Seen it on living men too.",
            "Somebody gave the order to fence us in. I'd like a word.",
            "Seen bodies left like this. Always told myself it was somewhere else.",
            "You look for what killed them. Then what might kill you.",
            "I learned to count the living first.",
        },
    },
    ["study.profession.parkranger"] = {
        common = {
            "Tracks, scat, bodies. Same job, meaner animal.",
            "Walked a long way on those shoes. Soles are gone. Came in from the east road, I'd say.",
            "Nature takes everything back. Usually it has the courtesy to wait.",
            "Tick on the neck. Ticks don't care either.",
            "Burrs on the pants. Came through the woods, trying to stay hidden.",
            "Wildlife usually knows when to leave a carcass alone.",
            "I used to report sick animals. Who do you call for this?",
            "Not a trail I want anybody following.",
        },
    },
    ["study.profession.fireofficer"] = {
        common = {
            "We used to carry people out. Now we make sure they stay down.",
            "Smoke on the jacket. Got out of one fire and walked into this.",
            "Soot under the collar. They went in after somebody. I hope they got them out.",
            "Smoke didn't get them. Something worse did.",
            "We trained for burns and falls. Not for this.",
            "I'd have checked for breathing before anything else. Still want to.",
            "We had procedures for bringing people out. None for bringing this back.",
            "Worst part used to be telling the family. Can't even find them now.",
        },
    },
    ["study.profession.chef"] = {
        common = {
            "Grey meat. I wouldn't serve it to a raccoon.",
            "Smells like a walk-in cooler three weeks after the power died.",
            "Used to judge dinner by the smell. This tells me enough.",
            "Cut on the thumb. Kitchen knife. Before or after, can't tell.",
            "Smells like a dumpster in August. July's getting ambitious.",
            "I know when something's spoiled. This goes beyond spoiled.",
            "I'd wash my hands twice after this. Three times, if there's water.",
            "I used to complain about meat deliveries. That was a good life.",
        },
    },
    ["study.profession.farmer"] = {
        common = {
            "Seen livestock go down sick. Never seen a cow get up afterwards.",
            "Put down a lame horse once. Cried all night. This one I'd do again.",
            "Fields taught me every season ends. Didn't teach me this one.",
            "Bitten like a dog got them. Worse than a dog.",
            "Seen a calf born dead. This is backwards.",
            "Animals tell you when something's wrong. We should have listened.",
            "Never seen rot refuse to settle down like this.",
            "I've buried livestock with more ceremony. We'll do better when we can.",
        },
    },
    ["study.profession.mechanics"] = {
        common = {
            "Engine runs, nobody driving. Bad wiring all the way down.",
            "Everything's still hooked up and nothing runs right. Won't stop turning over, though.",
            "I'd reach for a wrench. There isn't a bolt loose enough to fix this.",
            "Grease under the nails. Worked with their hands to the end.",
            "Every joint seized. Like an engine run dry.",
            "Nothing should keep going with that much damage.",
            "I'd call it beyond repair. Apparently nobody asked me.",
            "I can fix a seized bearing. These joints are somebody else's problem.",
        },
    },
    ["study.profession.burglar"] = {
        common = {
            "Pockets already turned out. Somebody got here first. Professional courtesy.",
            "Keys on the belt. Some house out there is still locked and waiting. Tempting.",
            "Locks kept people out. Never did much for keeping death away.",
            "Wallet's still on them. Nobody's robbing the dead yet. Give it time.",
            "I'd case this one's house. Old habits.",
            "I keep checking the hands first. Old professional concern.",
            "They won't mind a quiet look. First cooperative customer all week.",
            "Spent years trying not to leave a trace. Look at this mess.",
        },
    },
    ["study.profession.securityguard"] = {
        common = {
            "Night shift, I'd bet. Walked the same loop forever. Still doing it, in a way.",
            "I checked doors for a living. Nobody checked this one's way out.",
            "Used to log every visitor. Now I count who didn't leave.",
            "Flashlight on the belt. Batteries dead too.",
            "Clocked in. Never clocked out.",
            "I'd have walked them off the property. Simpler job back then.",
            "They got past somebody's fence. I keep wondering whose.",
            "I used to get paid to stand around looking worried.",
        },
    },
    ["study.outfit.law"] = {
        common = {
            "Badge still pinned on. Served and protected right up to the end.",
            "Sheriff's star. Wonder if they ever got the order to evacuate.",
            "Cuffs on the belt. Never got to use them on the right suspect.",
            "Security uniform. Minimum wage to guard somebody else's stuff. Guarded it to the last.",
            "Holster's empty. They used it all, I hope.",
            "Ticket book in the pocket. The last one's half written.",
            "Badge is still pinned straight. Habit outlives the wearer.",
            "Somebody expected that uniform to mean safety.",
        },
        caring = {
            "Kept people safe for a living. Nobody kept them safe.",
        },
        cautious = {
            "Cuffs and a radio. Radio's dead. So are they.",
        },
    },
    ["study.outfit.medic"] = {
        common = {
            "Scrubs. They were the first to catch it. They were the first to try.",
            "Doctor's coat, stethoscope still on. Diagnosis: everything.",
            "Paramedic. Answered the call. The call answered back.",
            "Gloves still on. They did everything right.",
            "Nurse's watch, pinned upside down. Stopped at the wrong hour.",
            "Medical whites. They must have seen the first of it.",
            "Scrubs and dried blood. Could belong to anybody now.",
            "I'd have followed them into a hospital once.",
        },
        caring = {
            "They held a lot of hands. Somebody should have held theirs.",
        },
    },
    ["study.outfit.patient"] = {
        common = {
            "Hospital gown. Walked out of March Ridge in slippers.",
            "Hospital bracelet. Already sick when they checked in. They treated the flu. It wasn't the flu.",
            "They came for care and found a hallway full of worse.",
            "IV tape still on the arm. Walked out mid-treatment.",
            "Hospital socks. The grippy kind. Didn't help.",
            "Gown ties in the back. Not much dignity left to lose.",
            "They left without their own clothes. Must have been a hurry.",
            "No shoes fit for running. Somebody forgot that part of evacuation.",
        },
        practical = {
            "Wristband says admitted July ninth. Discharged themselves.",
        },
    },
    ["study.outfit.military"] = {
        common = {
            "Army fatigues. Sent here to hold the line. The line held them.",
            "Soldier. They put kids on that fence with orders nobody explained.",
            "Dog tags. Somebody's going to wait for a letter that never gets sent.",
            "Rank on the sleeve. Lot of good it did.",
            "Rifle's gone. Somebody took it. Hope it was one of us.",
            "Boots polished under the dirt. Somebody inspected those once.",
            "All that training, and here we are.",
            "Uniform doesn't tell me whose orders they were following.",
        },
        brave = {
            "Went down fighting, by the look of the knuckles.",
        },
    },
    ["study.outfit.fire"] = {
        common = {
            "Firefighter. Ran toward this. Of course they did.",
            "Turnout gear. Built for heat. Not for teeth.",
            "Heavy coat, no air left to breathe. Brave wasn't enough.",
            "Axe marks on the coat. Fought their way through something.",
            "Reflective strips still shine. Nothing left to see by.",
            "Heavy coat for July. Wouldn't have helped them run.",
            "Soot on the cuffs. They had another emergency first.",
            "Those boots used to come through doors to help.",
        },
        caring = {
            "Carried people out of fires. Nobody carried them.",
        },
    },
    ["study.outfit.hazmat"] = {
        common = {
            "Hazmat suit. Didn't help. Nothing helped.",
            "Sealed suit, torn at the glove. One tear was all it took.",
            "They knew something. You don't dress like this for the flu.",
            "Respirator still on. Breathed clean air right to the end.",
            "Government contractor. Knew more than we did. Didn't help.",
            "All those seals. One bad moment is all it takes.",
            "I'd like to ask what they knew. Bad time for questions.",
            "They dressed for something awful. Still weren't dressed for enough.",
        },
        cautious = {
            "If the suit didn't stop it, a scarf won't. Keep your distance.",
        },
    },
    ["study.outfit.food"] = {
        common = {
            "Name tag from the burger place. Still smells a little like fryer oil. And worse.",
            "Spiffo's uniform. The raccoon on the shirt's still smiling. Somebody should.",
            "Apron and a hairnet. Health code violations: all of them.",
            "Burns on the forearms. Grill cook. Hard job, harder ending.",
            "Still smells like fries. I'm hungry, and I hate that.",
            "Apron strings still tied. Must have left in a hurry.",
            "Somebody's order never made it out of the kitchen.",
            "I miss food that arrived with a check.",
        },
        low = {
            "Somebody's first job. Probably their last.",
        },
    },
    ["study.outfit.farm"] = {
        common = {
            "Overalls, boots, dirt under the nails. Kentucky farmer. The corn will go to seed now.",
            "Hunting vest. Spent a life stalking deer. Ended up the one doing the stalking.",
            "Mud on the cuffs. The field kept growing after they stopped.",
            "Calluses like tree bark. Worked every day of their life.",
            "Seed cap from the feed store. Kentucky through and through.",
            "Dirt in every seam. That part probably isn't new.",
            "Hands like my grandfather's. I wish I hadn't looked.",
            "Growing things all their life. Then this.",
        },
        practical = {
            "Pocketknife and twine. Farmers carry the right things.",
        },
    },
    ["study.outfit.office"] = {
        common = {
            "Tie still knotted. Stuck on Monday morning forever.",
            "Office clothes. Probably died wondering about a deadline.",
            "Company badge from some office in Louisville. Came in for one meeting. Stayed.",
            "Coffee stain on the shirt. The last good cup in Kentucky.",
            "Pen in the pocket. Still clicks.",
            "Shirt tucked in. Last normal morning, maybe.",
            "Dress shoes. Not much use on these roads.",
            "Somebody still has their paperwork waiting on a desk.",
        },
        low = {
            "Paid off a mortgage, maybe. On a house full of the dead.",
        },
    },
    ["study.outfit.student"] = {
        common = {
            "Just a kid. Summer vacation, 1993. Should have been the best one.",
            "School jacket. Somebody's honor roll.",
            "School clothes. They should have been worried about homework.",
            "Class ring. Class of '94. They didn't make it to graduation.",
            "Backpack full of summer reading. Unread.",
            "School clothes in July. Summer never really started for them.",
            "Young face. I don't need to study that any longer.",
            "All those years ahead. Gone in a morning.",
        },
        caring = {
            "Somebody's kid. Somebody's still waiting by a phone.",
        },
    },
    ["study.outfit.sports"] = {
        common = {
            "Baseball cap. Louisville fan. Season's over, champ.",
            "Team jersey. Went to the game, came home a monster. Well, some fans always did.",
            "Running shoes. A jogger. Outran nothing in the end.",
            "Knee brace. Played hurt. Still does, I guess.",
            "Wildcats shirt. Somebody's going to miss basketball season.",
            "Team colors. Everybody's playing away now.",
            "Running shoes survived better than the runner.",
            "They kept the shirt. Must have loved that team.",
        },
        brave = {
            "Athlete. Good legs. Glad I'm faster.",
        },
    },
    ["study.outfit.jockey"] = {
        common = {
            "Jockey silks. Derby dreams, Knox County nightmare.",
            "A jockey. Small, quick, light. Still wasn't fast enough.",
            "Silks still bright. The track will never know who missed the start.",
            "Whip still in the belt. Kentucky never lets go of its horses.",
            "Light as a feather. Easy carry, hard look.",
            "Silks bright enough to see across a field.",
            "Never thought racing clothes would look so still.",
            "Somebody at a stable's wondering where they went.",
        },
        practical = {
            "Stable silks from outside Lexington, I'd guess.",
        },
    },
    ["study.outfit.wedding"] = {
        common = {
            "Wedding clothes. 'Til death do us part. Death did its part. Then kept going.",
            "Somebody was getting married that week. Somebody's still waiting at the altar.",
            "Someone pressed this outfit for a day they never reached.",
            "Ring's still on. Whoever they married, I hope it was quick for both.",
            "Rice in the hair. They made it to the wedding, at least.",
            "Good shoes, good clothes. Should have been a better day.",
            "I'd rather not think about who was waiting at the church.",
            "Everybody in those photographs was smiling. Probably.",
        },
        caring = {
            "Somebody cried happy tears in that outfit once.",
        },
    },
    ["study.outfit.inmate"] = {
        common = {
            "Prison orange. Got out in the end. Not how anybody planned it.",
            "Inmate. Served the sentence and then some.",
            "Number on the shirt. I wonder whether anyone remembers the name.",
            "Fresh prison ink. Traded one cage for another.",
            "Shackle marks on the ankles. Somebody let them out. Too late or too early.",
            "That uniform never gave them much privacy alive, either.",
            "Wonder who had the keys when the shouting started.",
            "Don't know their sentence. This wasn't in it.",
        },
        cautious = {
            "Orange shirt. Doesn't mean they were dangerous. Doesn't mean they weren't.",
        },
    },
    ["study.outfit.clergy"] = {
        common = {
            "Priest's collar. I hope they found the answers they preached.",
            "A preacher. The end times came and nobody got raptured. Just this.",
            "They might have blessed half the county. Nobody could bless them out of this.",
            "Bible in the jacket. Dog-eared at Revelation, of course.",
            "Collar's crooked. Even preachers run.",
            "Sunday clothes. Kentucky kept plenty of those ready.",
            "I hope they believed in somewhere better than here.",
            "Congregation must have needed them. Right to the end.",
        },
        low = {
            "Preached about the dead rising. Got that one right.",
        },
    },
    ["study.outfit.home"] = {
        common = {
            "Bathrobe and slippers. It came for them at home, on an ordinary morning.",
            "Pajamas. Went to bed with a fever. Never really woke up.",
            "Still dressed for breakfast. The dead never wait for a better hour.",
            "One slipper. Lost the other running.",
            "Curlers still in. Some mornings you don't get to finish.",
            "House clothes. Nobody told them the day was going to change.",
            "Dressed for a quiet morning. Had the wrong morning.",
            "I keep thinking about the front door they left open.",
        },
        caring = {
            "Cozy clothes. They were safe at home. Until they weren't.",
        },
    },
    ["study.outfit.worker"] = {
        common = {
            "Coveralls with a name stitched on. Somebody's mechanic. Somebody's dad, maybe.",
            "Mail carrier. Neither rain, nor sleet, nor this.",
            "Hard hat still on. Safety first. It helped with falling bricks. Not with this.",
            "Gas station shirt. Somebody still owes them for a fill-up.",
            "Name tag says Earl. Hi, Earl.",
            "Steel toes. Didn't help the rest of them.",
            "Work clothes, worn thin. Didn't get much time off.",
            "Somebody will still have their lunch waiting in a locker.",
        },
        practical = {
            "Tool belt's still on. Somebody grab that screwdriver.",
        },
    },
    ["study.outfit.party"] = {
        common = {
            "Party clothes. Last good night out in Kentucky.",
            "Dressed as a monster for fun. Irony has a mean streak.",
            "Dressed to be seen. Now nobody wants to look.",
            "Glitter on the face. Must have been a good night.",
            "Party hat. Somebody's birthday. Not a happy one.",
            "Clothes for being seen. Hard to look at now.",
            "Dressed better than any of us. Bad prize to win.",
            "I wonder what the last song was.",
        },
        low = {
            "Last thing they did was dance. Could be worse.",
        },
    },
    ["study.outfit.santa"] = {
        common = {
            "A Santa suit in July. There's a story here I'll never hear.",
            "That red suit had one job: make children feel safe.",
            "Someone wore this to make people smile. I hope it worked.",
            "Fake beard's real enough now. Matted with God knows what.",
            "Ho, ho, no.",
            "That suit must have been unbearable in this heat.",
            "Somebody thought they'd make people smile today.",
            "I'd prefer a lump of coal. Much prefer it.",
        },
        caring = {
            "Santa in July. Must have been a charity thing.",
        },
    },
    ["study.outfit.reporter"] = {
        common = {
            "Press badge. LBMW. Told us all to keep calm right up to the end.",
            "A reporter. Stayed on the story too long. The good ones always do.",
            "I wish somebody saved their notes. We could use an honest account.",
            "Microphone cord still around the wrist.",
            "Notepad. The last line says 'Army denies'. Of course it does.",
            "Press clothes. They went toward the trouble on purpose.",
            "Wanted a story. I hope somebody heard it.",
            "Somebody at the station kept waiting for their call.",
        },
        practical = {
            "Camera's broken. The film might not be.",
        },
    },
    ["study.outfit.traveler"] = {
        common = {
            "Tourist. Came to see Kentucky. Saw too much of it.",
            "Backpack still on. Was trying to leave. Almost made it.",
            "Evacuee. They told them where to go. Nobody said what would be waiting.",
            "Road map of Kentucky, folded wrong. Tourist for sure.",
            "Suitcase tag from Indianapolis. Never made it home.",
            "Clothes for a trip. This wasn't the destination.",
            "I wonder how far they got before the roads closed.",
            "They had somewhere to be. Everybody did.",
        },
        cautious = {
            "Was heading north. Smart. Not smart enough.",
        },
    },
    ["study.outfit.raider"] = {
        common = {
            "Bandit gear. Lived by taking. Died the same as everybody.",
            "Mask and a mean streak. Doesn't matter now.",
            "Armor made from scraps. Whoever wore it expected a fight.",
            "Raider tattoos. Mean to the end, I bet.",
            "Stolen jewelry on every finger.",
            "Those clothes were meant to frighten somebody.",
            "They made it through the first days. Then picked the wrong fight.",
            "Hard to tell what they stole from what they started with.",
        },
        brave = {
            "Raider. One less of those, at least.",
        },
    },
    ["study.outfit.survivor"] = {
        common = {
            "Survivor gear. One of us, once. Didn't make it.",
            "Good boots, full pack, homemade armor. Did everything right. Still ended up here.",
            "Extra pockets, careful stitching. They meant to stay out here a long time.",
            "Map with circles on it. Marked a safe house. Never got there.",
            "Notebook in the pocket. The last page says 'go west'.",
            "Dressed for the end of the world. So are we.",
            "They held out a while. That has to count for something.",
            "I keep looking for what they did wrong. That's why I look.",
        },
        caring = {
            "One of us. Should have found us.",
        },
    },
    ["study.ritual.spiffo_salute"] = { common = {
        "*salutes* Colonel Spiffo, one more for the lost and found.",
        "Colonel, this one had a name before the uniform became a shroud.",
        "Spiffo, keep your bright eyes on the road they took alone.",
        "A salute for a stranger. Still counts as one of us.",
    } },
    ["study.ritual.bourbon_blessing"] = { common = {
        "By the barrel and the bluegrass, rest easy. I'd pour one out, but we're rationing.",
        "Kentucky bourbon could warm a hand. It cannot help this one now.",
        "I would toast your memory if I knew your name. Rest anyway.",
        "Barrel's closed today. This stranger gets a blessing, not a drink.",
    } },
    ["study.ritual.mannequin_apology"] = { common = {
        "Sorry. You're real, aren't you? I thought you were a mannequin. I'm so sorry.",
        "I keep seeing cloth first and a person second. Forgive me.",
        "Nobody put you on display. The world just stopped looking.",
        "Sorry, stranger. You deserved more than a second glance.",
    } },
    ["study.ritual.gnome_commander"] = { common = {
        "Gnome Command, be advised: one more hostile neutralized. Requesting tiny medals.",
        "Gnome Command, stranger down. Send someone who remembers their name.",
        "No medal for this one. Just a moment where we stop walking.",
        "Report says unknown. I say somebody missed them.",
    } },
    ["study.ritual.sports_pep_talk"] = { common = {
        "Hey. You played the whole game. Final whistle, champ.",
        "Lost the final round, stranger. You still made it this far.",
        "Coach used to say get up. I wish that worked here.",
        "One whistle for you. Then I get back to the living.",
    } },
    ["study.ritual.rubber_duck_oracle"] = { common = {
        "The Duck sees all. The Duck says this one is done. Squeak.",
        "The Duck has no answer for why you ended here.",
        "Squeak once for the living. Stay quiet for the dead.",
        "Even the Duck knows when to stop joking. Rest now.",
    } },
    ["study.again"] = {
        common = {
            "Another one %1. The whole shift must have turned.",
            "Another one %1 today. They came in groups.",
            "Another one %1. Starting to feel like a reunion.",
            "Same clothes as the last one. Same ending.",
            "Another one %1. I recognize the clothes before the face now.",
            "More %1. Must have emptied the whole building.",
            "Another %1. Same morning, same bad luck.",
            "Seen those clothes already today. Wish I knew the names.",
        },
        practical = {
            "Another one %1. Mark the area. There may be more.",
        },
        low = {
            "Another one %1. I'm tired of meeting them like this.",
        },
    },
    ["study.night"] = {
        common = {
            "Hard to see in this light. Maybe that's a mercy.",
            "Hold the light steady. Actually, don't.",
            "Faces look worse by flashlight. I didn't think that was possible.",
            "I used to worry about waking the neighbors. Funny what changes.",
            "Keep the light low. We're not the only ones looking.",
            "Everything beyond the light's gone quiet. I don't trust quiet.",
            "Not much to see, and too much all the same.",
            "I'll be quick. I don't like turning my back on that dark.",
        },
        cautious = {
            "Quick look. The dark's when the rest of them move.",
        },
    },
    ["study.rain"] = {
        common = {
            "Rain's washing the blood off. Makes it worse, somehow.",
            "Soaked through. Them and me both.",
            "Rain or not, they don't care.",
            "Can't tell where the rain ends and the rest starts.",
            "Water running off the clothes. Looks almost ordinary.",
            "Rain won't wash this part of the county clean.",
            "Let's finish before my notes turn into soup.",
            "Even soaked through, the smell gets through.",
        },
    },
}

-- Vanilla outfit names, checked in order. A token starting with "=" must
-- match exactly; any other token is a plain substring of the outfit name.
Study.OUTFITS = {
    { "party", { "Stripper", "Costume", "=Party", "ClubGoer", "=Gaudy" } },
    { "santa", { "Santa" } },
    { "reporter", { "Frank_Hemingway", "Jackie_Jaye" } },
    { "patient", { "HospitalPatient" } },
    { "medic", { "Doctor", "Nurse", "Pharmacist", "AmbulanceDriver" } },
    { "hazmat", { "HazardSuit", "Exterminator" } },
    { "fire", { "Fireman" } },
    { "military", { "Army", "=Veteran", "Ghillie" } },
    { "law", { "Police", "Sheriff", "PrisonGuard", "Security", "Detective", "=Agent", "=Ranger" } },
    { "inmate", { "Inmate" } },
    { "jockey", { "Jockey" } },
    { "sports", { "Baseball", "Football", "IceHockey", "HockeyPsycho", "Golfer", "SportsFan",
        "FitnessInstructor", "Cyclist", "Bowling", "Swimmer", "=Ski", "StreetSports", "Boxing",
        "Varsity" } },
    { "food", { "Chef", "Cook_", "Waiter_", "=Spiffo", "Meat_Master", "GigaMart" } },
    { "farm", { "Farmer", "Woodcut", "=Hunter", "Fisherman", "Redneck" } },
    { "wedding", { "Groom", "WeddingDress", "NakedVeil" } },
    { "clergy", { "Priest", "Rev_" } },
    { "home", { "Bathrobe", "Bedroom", "=Naked" } },
    { "office", { "OfficeWorker", "=IT", "Teacher", "=Classy", "=Dean", "Judge", "Mayor" } },
    { "student", { "Student", "=Young" } },
    { "worker", { "Mechanic", "ConstructionWorker", "Foreman", "MetalWorker", "Trucker",
        "Sanitation", "Postal", "Fossoil", "Gas2Go", "ThunderGas", "McCoys", "AirportWorker",
        "AirCrew", "RiverboatCaptain" } },
    { "raider", { "Bandit", "Raider", "=Thug", "BankRobber", "PrivateMilitia", "=Mob" } },
    { "survivor", { "Survivalist" } },
    { "traveler", { "Tourist", "Camper", "Backpacker", "Evacuee", "Hobbo", "Retiree" } },
}
Study.PROFESSION_ALIASES = {
    burgerflipper = "chef", rancher = "farmer", engineer = "mechanics",
    electrician = "mechanics", repairman = "mechanics",
}
-- How each temperament likes to sign off: a closing thought, a civil-defense
-- joke or a word about Kentucky.
Study.CLOSER_WEIGHTS = {
    brave = { psa = 3, kentucky = 2, close = 2 },
    cautious = { psa = 2, kentucky = 1, close = 3 },
    caring = { psa = 1, kentucky = 2, close = 4 },
    practical = { psa = 3, kentucky = 2, close = 2 },
}

function Study.register()
    if not SC.Dialogue or type(SC.Dialogue.register) ~= "function" then return false end
    if type(SC.Dialogue.has) == "function" and SC.Dialogue.has("study.open") then return true end
    for topic, pool in pairs(STUDY_POOLS) do SC.Dialogue.register(topic, pool) end
    return true
end

function Study.outfitGroup(name)
    if type(name) ~= "string" or name == "" then return nil end
    for _, row in ipairs(Study.OUTFITS) do
        for _, token in ipairs(row[2]) do
            if string.sub(token, 1, 1) == "=" then
                if name == string.sub(token, 2) then return row[1] end
            elseif string.find(name, token, 1, true) then
                return row[1]
            end
        end
    end
    return nil
end

Study.OUTFIT_PHRASES = {
    law = "with a badge", medic = "in scrubs", patient = "in a hospital gown",
    military = "in fatigues", fire = "in turnout gear", hazmat = "in a hazmat suit",
    food = "in a work apron", farm = "in overalls", office = "in a tie",
    student = "in school clothes", sports = "in a team shirt", jockey = "in silks",
    wedding = "in wedding clothes", inmate = "in prison orange", clergy = "in a collar",
    home = "in pajamas", worker = "in coveralls", party = "in party clothes",
    santa = "in a Santa suit", reporter = "with a press badge", traveler = "with a backpack",
    raider = "in raider gear", survivor = "in survivor gear",
}

-- A zombie corpse that stays down: never one that is faking, due to
-- reanimate, or already studied or given its moment.
function Study.eligible(body)
    local utility = U()
    if not utility.instanceOf(body, "IsoDeadBody") then return false end
    if utility.call(body, "isZombie") ~= true then return false end
    if utility.call(body, "isFakeDead") == true then return false end
    if (tonumber((utility.call(body, "getReanimateTime"))) or 0) > 0 then return false end
    local data = utility.modData(body)
    return not (type(data) == "table"
        and (data[Study.MARKER] ~= nil or data[RESPECT_MARKER] ~= nil))
end

-- Nearest eligible body on this side of the walls: indoors only within the
-- companion's own building, outdoors only outdoors.
function Study.nearbyBody(actor)
    local utility = U()
    local x, y, z = utility.position(actor)
    if not x then return nil end
    local actorSquare = utility.squareOf(actor)
    local room = utility.call(actorSquare, "getRoom")
    local indoors = room ~= nil
    local radius = math.max(1, math.min(10, math.floor(utility.config("downtimeStudyRadius"))))
    for distance = 0, radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    local square = utility.gridSquare(x + dx, y + dy, z)
                    local squareIndoors = square ~= nil and utility.call(square, "getRoom") ~= nil
                    if square and squareIndoors == indoors
                        and (not indoors or sameBuilding(actorSquare, square)) then
                        local found
                        utility.squareStaticMovingObjects(square, function(object)
                            if Study.eligible(object) then found = object return false end
                        end, 8)
                        if found then return found, square end
                    end
                end
            end
        end
    end
    return nil
end

function Study.trait(profile, name)
    local value = tonumber(type(profile) == "table" and profile[name] or nil) or 50
    return (math.max(0, math.min(100, value)) - 50) / 50
end

-- Chance per roll window. Practical minds and people who handled the dead
-- for a living lean in; cautious ones keep their distance; a frayed nerve
-- never goes looking.
function Study.chance(commands)
    local utility = U()
    commands = type(commands) == "table" and commands or {}
    if (tonumber(commands.stress) or 0) >= 65 then return 0 end
    local profile = type(commands.personalityProfile) == "table" and commands.personalityProfile or {}
    local chance = (utility.config("downtimeStudyChancePercent"))
        + Study.trait(profile, "practicality") * 10 - Study.trait(profile, "caution") * 8
        + Study.trait(profile, "courage") * 4
    if SC.Background and type(SC.Background.downtimeModifier) == "function" then
        chance = chance + (tonumber(SC.Background.downtimeModifier(profile, "study_corpse")) or 0) * 4
    end
    return math.max(0, math.min(100, chance))
end

function Study.hash(text)
    return math.abs(tonumber(U().stableHash(text)) or 0)
end

function Study.activity(actor, commands, state, current)
    local utility = U()
    if current - (state.safeSince or current) < (utility.config("downtimeStudySafeMs")) then
        return nil
    end
    if current - (tonumber(state.studiedAt) or -math.huge)
            < (utility.config("downtimeStudyActorCooldownMs"))
        or current - Study.lastPartyAt < (utility.config("downtimeStudyPartyCooldownMs")) then
        return nil
    end
    local window = math.max(10000, utility.config("downtimeStudyRollWindowMs"))
    local roll = Study.hash(tostring(utility.idOf(actor)) .. ":study:"
        .. tostring(math.floor(current / window))) % 100
    if roll >= Study.chance(commands) then return nil end
    local body, square = Study.nearbyBody(actor)
    if not body then return nil end
    return {
        kind = "study_corpse", score = 22, object = body, square = square,
        fact = { activity = "study_corpse",
            outfit = Study.outfitGroup(utility.call(body, "getOutfitName")) or "unknown" },
    }
end

function Study.isPlayer(character)
    if character == nil or type(getPlayer) ~= "function" then return false end
    local ok, player = pcall(getPlayer)
    return ok and player ~= nil and player == character
end

function Study.ageHours(body)
    local died = tonumber((U().call(body, "getDeathTime")))
    if not died or died <= 0 or type(getGameTime) ~= "function" then return nil end
    local ok, gameTime = pcall(getGameTime)
    if not ok or not gameTime then return nil end
    local nowHours = tonumber((U().call(gameTime, "getWorldAgeHours")))
    if not nowHours or nowHours < died then return nil end
    return nowHours - died
end

function Study.pick(options, seed)
    local total = 0
    for _, option in ipairs(options) do total = total + math.max(0, option.weight or 0) end
    if total <= 0 then return nil end
    local roll = seed % total
    for _, option in ipairs(options) do
        local weight = math.max(0, option.weight or 0)
        if roll < weight then return option end
        roll = roll - weight
    end
    return options[#options]
end

-- Two or three lines: what it sees first, what that means (its own trade,
-- the body's age, who put it down, the symptoms or the news), and, by
-- temperament, a closing thought, a civil-defense joke or a word about
-- Kentucky. A companion with a ritual quirk may close with its ritual.
function Study.lines(actor, commands, body, current)
    local utility = U()
    Study.register()
    local function has(topic)
        return SC.Dialogue and type(SC.Dialogue.has) == "function" and SC.Dialogue.has(topic)
    end
    local profile = type(commands.personalityProfile) == "table" and commands.personalityProfile or {}
    local seed = tostring(utility.idOf(actor)) .. ":" .. tostring(body) .. ":" .. tostring(current)
    local group = Study.outfitGroup(utility.call(body, "getOutfitName"))
    local hour, day, rain
    if SC.Dialogue and SC.Dialogue.worldState then hour, day, rain = SC.Dialogue.worldState() end
    local skeleton = utility.call(body, "isSkeleton") == true
    local lines, outfitGroup = {}, nil
    if skeleton then
        lines[1] = { topic = "study.skeleton" }
    elseif utility.call(body, "isCrawling") == true and Study.hash(seed .. ":crawl") % 2 == 0 then
        lines[1] = { topic = "study.crawler" }
    elseif group and has("study.outfit." .. group) then
        local context = SC.BaseLife and SC.BaseLife.voiceDay and SC.BaseLife.voiceDay(day)
        if context and context.groups[group] == day and has("study.again") then
            lines[1] = { topic = "study.again", arguments = { Study.OUTFIT_PHRASES[group] } }
        else
            lines[1] = { topic = "study.outfit." .. group }
        end
        outfitGroup = group
    else
        lines[1] = { topic = "study.open" }
    end
    local middle = {}
    if type(hour) == "number" and (hour >= 20 or hour < 5) and has("study.night") then
        middle[#middle + 1] = { topic = "study.night", weight = 2 }
    end
    if (tonumber(rain) or 0) >= 0.3 and has("study.rain") then
        middle[#middle + 1] = { topic = "study.rain", weight = 2 }
    end
    local killer = utility.call(body, "getKilledBy")
    if killer ~= nil and killer == actor then
        middle[#middle + 1] = { topic = "study.ours.self", weight = 5 }
    elseif killer ~= nil and (utility.isCompanion(killer) or Study.isPlayer(killer)) then
        middle[#middle + 1] = { topic = "study.ours.team", weight = 3 }
    end
    local age = not skeleton and Study.ageHours(body) or nil
    if age and age < (utility.config("downtimeStudyFreshHours")) then
        middle[#middle + 1] = { topic = "study.fresh", weight = 2 }
    elseif age and age > (utility.config("downtimeStudyOldHours")) then
        middle[#middle + 1] = { topic = "study.old", weight = 2 }
    end
    local profession = Study.PROFESSION_ALIASES[profile.profession] or profile.profession
    if type(profession) == "string" and has("study.profession." .. profession) then
        middle[#middle + 1] = { topic = "study.profession." .. profession, weight = 4 }
    end
    local background = type(profile.background) == "table" and profile.background or {}
    local home = Study.HOMES[background.home]
    if home then middle[#middle + 1] = { topic = "study.home", weight = 1, arguments = { home } } end
    middle[#middle + 1] = { topic = "study.symptoms", weight = 4 }
    middle[#middle + 1] = { topic = "study.lore", weight = 4 }
    local second = Study.pick(middle, Study.hash(seed .. ":middle"))
    if second then lines[#lines + 1] = { topic = second.topic, arguments = second.arguments } end
    local voice = SC.Personality and type(SC.Personality.voice) == "function"
        and SC.Personality.voice(profile) or "practical"
    local weights = Study.CLOSER_WEIGHTS[voice] or Study.CLOSER_WEIGHTS.practical
    local closers = {
        { topic = "study.psa", weight = weights.psa },
        { topic = "study.kentucky", weight = weights.kentucky },
        { topic = "study.close", weight = weights.close },
    }
    local ritual = SC.Quirks and type(SC.Quirks.normalize) == "function"
        and SC.Quirks.normalize(commands.ritual) or nil
    if type(ritual) == "table" and ritual.id and has("study.ritual." .. tostring(ritual.id)) then
        closers[#closers + 1] = { topic = "study.ritual." .. tostring(ritual.id), weight = 3 }
    end
    if Study.hash(seed .. ":closer") % 100 < (utility.config("downtimeStudyCloserPercent")) then
        local closer = Study.pick(closers, Study.hash(seed .. ":closerPick"))
        if closer then lines[#lines + 1] = { topic = closer.topic } end
    end
    return lines, outfitGroup
end

function Study.duration(kind)
    local utility = U()
    if kind == "study_corpse" then return utility.config("downtimeStudyMs") end
    if kind == "pay_respects" then return utility.config("downtimeRespectMs") end
    return utility.config("downtimeActivityMs")
end

-- The start claims the companion and party cooldowns, so an interrupted or
-- unreachable look is not retried at once.
function Study.prepare(actor, activity, commands, state, now)
    activity.lines, activity.studyOutfitGroup = Study.lines(actor, commands, activity.object, now)
    activity.nextLineAt = 0
    state.studiedAt = now
    Study.lastPartyAt = now
end

function Study.speakNext(actor, activity, now)
    local queue = activity and activity.lines
    if type(queue) ~= "table" or #queue == 0 or now < (activity.nextLineAt or 0) then return false end
    local line = table.remove(queue, 1)
    activity.nextLineAt = now + (U().config("downtimeStudyLineGapMs"))
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return false end
    local spoken = SC.Dialogue.say(actor, line.topic, nil, line.arguments, {
        recentLimit = 6, salt = line.topic .. ":" .. tostring(now),
    })
    return spoken == true
end

function Study.stillThere(activity)
    local present = false
    U().squareStaticMovingObjects(activity.square, function(object)
        if object == activity.object then present = true return false end
    end, 16)
    return present
end

-- A finished look marks the body for good and never cuts off the last thought.
function Study.finish(actor, activity, now)
    local data = U().modData(activity.object)
    if type(data) == "table" then data[Study.MARKER] = true end
    -- A failed approach or interrupted look never becomes a remembered study.
    local group = activity.studyOutfitGroup
    activity.studyOutfitGroup = nil
    if group then
        local day
        if SC.Dialogue and type(SC.Dialogue.worldState) == "function" then
            local _
            _, day = SC.Dialogue.worldState()
        end
        local context = SC.BaseLife and SC.BaseLife.voiceDay and SC.BaseLife.voiceDay(day)
        if context then context.groups[group] = day end
    end
    if type(activity.lines) == "table" and #activity.lines > 0 then
        activity.nextLineAt = 0
        Study.speakNext(actor, activity, now)
    end
end

return Study
