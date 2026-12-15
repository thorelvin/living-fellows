-- SPDX-License-Identifier: MIT
-- One speech-only scene lives in Banter.party.exchange. Bounded registry and
-- ledger views are supplied by Banter; this module never searches the world.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local S = {} SC.Scenes = S
local requests = {}
local clock = { active = 0 }
local nextInspect, pending, pendingCalm = 0, {}, {}
local lastSceneGame, lastSceneActive = -math.huge, -math.huge
local serial, cursor, selection = 0, 0, 0
local folkCards = setmetatable({}, { __mode = "k" })
local allTags = { agree=true, tease=true, pushback=true, comfort=true, deflect=true }
local function U() return SC.GameplayUtil end
local function gameMs() return SC.LifeEvents.now() end
local function state(actor) return SC.Commands.peek(actor) end
local function id(actor) return U().idOf(actor) end
local function hash(value) return math.abs(tonumber(U().stableHash(value)) or 0) end
local function contains(list, value)
    for _, item in ipairs(list or {}) do if item==value then return true end end
    return false
end
function S.tick(current)
    local game = gameMs()
    local paused = type(isGamePaused)=="function" and isGamePaused()==true
    if clock.wall and not paused and not clock.paused and game>clock.game then
        local gt=type(getGameTime)=="function" and getGameTime() or nil
        local dayMinutes=tonumber((U().call(gt,"getMinutesPerDay"))) or 60
        local normalRate=1440/math.max(1,dayMinutes)
        local elapsed=current-clock.wall
        -- Pausing may stop tick callbacks entirely. Game progress bounds the
        -- wall credit even then; a long suspended callback earns none.
        if elapsed<=10000 then
            clock.active=clock.active+math.max(0,math.min(elapsed,(game-clock.game)/normalRate))
        end
    end
    clock.wall,clock.game,clock.paused=current,game,paused
    return not paused
end
function S.clock() return clock.active, gameMs() end

local families={companion_died="death",companion_death="death",shared_escape="close_call",
    rescued_player="close_call",player_rescued="close_call",player_close_call="close_call",
    expedition_homecoming="homecoming",supply_run_completed="homecoming",alarm_fought_off="alarm"}
local function eventKey(row)
    if families[row.kind]=="death" then return "death:"..tostring(row.targetId or row.sourceId) end
    return row.id
end
local function inspectEvents(current)
    if current<nextInspect then return end
    nextInspect=current+10000
    local rows, seen={},{}
    for _,row in ipairs(SC.Community.historyRows()) do
        local key=eventKey(row)
        if families[row.kind] and not row.aftermathDone and not seen[key] then
            seen[key]=true rows[#rows+1]=row
        end
    end
    table.sort(rows,function(a,b)
        local ap,bp=families[a.kind]=="death",families[b.kind]=="death"
        if ap~=bp then return ap end
        if a.at==b.at then return a.id<b.id end
        return a.at<b.at
    end)
    pending=rows
    local kept={}
    for _,row in ipairs(rows) do kept[eventKey(row)]=pendingCalm[eventKey(row)] end
    pendingCalm=kept
end

function S.griefAge()
    local newest
    for _,row in ipairs(SC.Community.recentDeaths(32)) do
        local at=tonumber(row.startedAt)
        if at and (not newest or at>newest) then newest=at end
    end
    return newest and math.max(0,(gameMs()-newest)/86400000) or math.huge
end

function S.branch(first, second, card, grief)
    local pair=SC.Community.relation(id(first),id(second),false) or {}
    local commands=state(second)
    local profile=commands.personalityProfile or {}
    local personality=commands.personality
    local tag
    if (tonumber(pair.tension) or 0)>=55 or (tonumber(pair.opinion) or 0)<-15 then tag="pushback"
    elseif personality=="caring" then tag="comfort"
    elseif personality=="cautious" then tag="pushback"
    elseif personality=="brave" and not grief and (tonumber(pair.familiarity) or 0)>=20 then tag="tease"
    elseif personality=="practical" then tag="agree"
    elseif (tonumber(profile.compassion) or 0)>=70 then tag="comfort"
    else tag="deflect" end
    if not card["reply_"..tag] then tag=card.reply_comfort and "comfort" or "agree" end
    return tag
end

local reasons={supply_run_rough="last_run",supply_run_completed="last_run",
    hidden_bite_revealed="hidden_bite",fled_fight="fled_fight",food_eaten="food_eaten",door_left_open="door_open"}
local reasonNames={last_run="the supply run",hidden_bite="the concealed bite",
    fled_fight="leaving the fight",food_eaten="the shared food",door_open="the open door"}
function S.argumentReason(first,second)
    local pair=SC.Community.relation(id(first),id(second),false)
    for n=#(pair and pair.memories or {}),1,-1 do
        local memory=pair.memories[n]
        local reason=reasons[memory.kind]
        if reason then
            local row=memory.eventId and SC.Community.historyRow(memory.eventId)
            -- Disclosure/food/flight/door accusations require actual shared
            -- evidence. A memory label alone cannot expose a concealed bite.
            if reason=="last_run" or row and row.sourceId==id(second)
                and (reason~="food_eaten" or row.outcome=="shared_reserve")
                and SC.Community.knowsEvent(first,row)
                and SC.Community.knowsEvent(second,row) then return reason,row or memory end
        end
    end
end
function S.requestArgument(first,second)
    local reason,row=S.argumentReason(first,second)
    if not reason then return nil,"no_shared_argument_reason" end
    for _,request in ipairs(requests) do
        if request.first==first and (request.status=="pending" or request.status=="running") then return request end
    end
    if #requests>=4 then return nil,"scene_requests_full" end
    local ticket={first=first,second=second,reason=reason,row=row,status="pending",at=clock.active}
    requests[#requests+1]=ticket
    return ticket
end
function S.cancel(ticket)
    if ticket and (ticket.status=="pending" or ticket.status=="running") then ticket.status="cancelled" end
end

local function eventContext(row,family,first,player)
    local evidence={known=true}
    evidence[family]=true
    local name=row.targetName or row.subjectName or row.sourceName
    if row.targetId=="player:local" or row.sourceId=="player:local" then name=U().nameOf(player) end
    local tokens={name=name,place=row.place}
    evidence.has_name=SC.DiaryText.validToken(name)
    evidence.has_place=SC.DiaryText.validToken(row.place)
    evidence.crew_returned=contains(row.participants,id(first))
        and (row.kind=="supply_run_completed" or row.outcome=="crew_returned" or row.outcome=="returned_with_losses")
    evidence.all_clear=row.kind=="alarm_fought_off" and row.outcome=="all_clear"
    return {evidence=evidence,tokens=tokens}
end
local function matchesFolk(expected, actual)
    return expected == actual or type(expected) == "table" and contains(expected, actual)
end

-- Slot names distinguish evidence from each person when both use the same fact.
local function folkContext(data, first, second)
    local actors = { first, second }
    local evidence = {}
    for slot, expected in ipairs(data.roles) do
        local actor = actors[slot]
        local commands = actor and state(actor)
        if not commands or not matchesFolk(expected, commands.folk) then return nil end
        local needed = data.needs and data.needs[slot]
        if needed then
            local facts = SC.FolkIdentity and SC.FolkIdentity.evidence(actor, commands) or {}
            for _, fact in ipairs(needed) do
                if facts[fact] ~= true then return nil end
                evidence["role" .. slot .. "_" .. fact] = true
            end
        end
    end
    return { evidence = evidence, tokens = {} }
end

local function rolesReady(scene,records,host)
    if scene.ticket and scene.ticket.status=="cancelled" then return false,"request_cancelled" end
    if scene.event and not SC.Community.historyRow(scene.event.id) then return false,"event_unavailable" end
    for n,role in ipairs(scene.roles) do
        local other=n==2 and scene.first or scene.second
        local record=host.record(records,role.actor)
        local view=scene
        if n==3 then view={id=scene.id,kind="scene",faceToFace=false} end
        local commands=state(role.actor)
        if not commands or (tonumber(commands.commandSerial) or 0)~=role.commandSerial then return false,"new_order" end
        if not host.unchanged(role.actor,role.spokenAt,role.topic) then return false,"other_speech:"..tostring(SC.Dialogue.lastSpokenTopic(role.actor)) end
        if scene.folk and (not host.atCamp(role.actor)
            or select(1,U().call(role.actor,"isMoving"))==true) then return false,"folk_left_camp_or_moving" end
        if not host.ready(record,role.actor,other,view,true) then
            local token=SC.ActionSupervisor and SC.ActionSupervisor.current(role.actor)
            return false,token and "owned_action:"..tostring(token.owner)..":"..tostring(token.action) or "participant_not_ready"
        end
        if commands.order=="guard" or commands.order=="work"
            or not U().sameFloor(scene.first,role.actor)
            or U().distance(scene.first,role.actor)>10
            or n>1 and not (U().canSee(scene.first,role.actor) or U().canSee(role.actor,scene.first))
            or SC.Factions and SC.Factions.isHostileBetween
                and SC.Factions.isHostileBetween(scene.first,role.actor,scene.player) then return false,"separation_or_duty" end
    end
    if scene.folk then
        local context=folkContext(scene.folk,scene.first,scene.second)
        if not context then return false,"scene_evidence_missing" end
        return true,nil,context
    end
    return true
end
local function beat(scene,number)
    if scene.beats then
        local row=scene.beats[number]
        return scene.roles[row.role],scene.card[row.phase],row.tag,row.accepts
    end
    if number==1 then return scene.roles[1],scene.card.open,"deflect",allTags end
    if number==2 then return scene.roles[2],scene.card["reply_"..scene.branch],scene.branch,allTags end
    if number==3 then return scene.roles[1],scene.card["follow_"..scene.branch],"agree",{[scene.branch]=true} end
    return scene.roles[3] or scene.roles[2],scene.card.close,"agree",allTags
end
local function speakBeat(scene,current,host,folkProof)
    local role,pool,tag,accepts=beat(scene,scene.step)
    if not pool or scene.lastTag and not accepts[scene.lastTag] then return false,"scene_tag_mismatch" end
    local context=folkProof or scene.context or {evidence={},tokens={}}
    if scene.card.kind=="shared_story" and pool.topic:find("^recall%.") and SC.Recall then
        context=SC.Recall.context(role.actor,scene.event)
        if not context then return false,"scene_evidence_missing" end
    end
    if scene.event then
        local known,heardFrom=SC.Community.knowsEvent(role.actor,scene.event)
        context.evidence.known=known==true
        if scene.step==1 and scene.family=="death" and SC.FolkFarewells
            and host.atCamp(role.actor) and host.atCamp(scene.second) then
            context.evidence.direct=known==true and not heardFrom
            pool=SC.FolkFarewells.memorialPool(scene.event,context,role.actor) or pool
        end
    end
    local lines,proofs=SC.DiaryText.spokenCandidates(context,pool.packets)
    if #lines==0 then return false,"scene_evidence_missing" end
    local options={state=state(role.actor),sceneId=scene.id,sceneKind=scene.sceneKind,
        sceneBeat=scene.step,sceneBeats=#scene.beats,sceneActive=clock.active,sceneGame=gameMs(),
        tag=tag,accepts=accepts,eventId=scene.event and scene.event.id,
        tone=scene.card.kind=="joke" and "light" or "serious",aboutDead=scene.family=="death",
        packetReceipts=proofs,
        displayMillis=scene.sceneKind=="folk_duet" and scene.step==1 and 3000 or nil,
        salt=scene.id..":"..scene.step}
    if scene.event and (scene.step==1 or pool.topic:find("^recall%.")) then
        options.recall=true options.evidence={known=context.evidence.known,eventId=scene.event.id,
            heardFrom=context.heardFrom}
    end
    local spoken,line,detail=host.say(role.actor,pool.topic,{common=lines},options)
    options.packetReceipts=nil
    if not spoken then return false,line or "scene_speech_rejected" end
    if not proofs[line] then return false,"scene_packet_receipt_missing" end
    role.spokenAt,role.topic=SC.Dialogue.lastSpokenAt(role.actor),pool.topic
    role.displayUntil=SC.Dialogue.lastDisplayUntil(role.actor)
    scene.lastTag=tag scene.step=scene.step+1
    scene.nextAt=clock.active+(scene.sceneKind=="folk_duet" and 3000 or 2800)
    host.spend(current)
    if scene.step==2 and scene.backgroundReceipt and SC.DeepBackground then SC.DeepBackground.commit(role.actor,scene.backgroundReceipt) end
    -- A spoken first-hand account teaches only those actually in this scene.
    if scene.event then
        local mask=SC.Recall and SC.Recall.toldFacts(proofs[line],context) or ""
        for _,listener in ipairs(scene.roles) do
            if listener.actor~=role.actor then SC.Community.tellEvent(id(role.actor),id(listener.actor),scene.event.id,true,mask) end
        end
        if scene.step==2 and SC.Recall then SC.Recall.note(role.actor,{known=true,eventId=scene.event.id,anniversaryKey=scene.anniversaryKey,
            placeKey=scene.placeKey,similarKey=scene.similarKey}) end
    end
    return true,pool.topic
end
local function life(kind,first,second,fields)
    fields=fields or {}
    fields.participants={id(first),id(second)} fields.targetId=id(second) fields.targetName=U().nameOf(second)
    return SC.LifeEvents.observed(kind,first,fields)
end
local function complete(scene)
    if scene.event and scene.sceneKind=="aftermath" then SC.Community.completeAftermath(scene.event) nextInspect=0 end
    if scene.sceneKind=="argument" then
        local first,second=scene.first,scene.second
        life("argument",first,second,{reason=scene.reason,eventId=scene.event and scene.event.id})
        local resolved=scene.branch=="agree" or scene.branch=="comfort"
        local pair=SC.Community.relation(id(first),id(second),true)
        local compassion=tonumber((state(first).personalityProfile or {}).compassion) or 50
        local shove=not resolved and pair.tension>=75 and compassion<70
            and U().distance(first,second)<=2.25 and hash(scene.id..":shove")%100<5
        if resolved then
            SC.Community.clearGrudge(first,second) life("reconciled",first,second)
        else
            SC.Community.setGrudge(first,second,scene.reason,scene.reasonEventId,gameMs()+72*3600000)
        end
        if scene.ticket then scene.ticket.outcome=shove and "shove" or resolved and "resolved" or "walk_away" end
    elseif scene.sceneKind=="makeup" then
        SC.Community.clearGrudge(scene.first,scene.second)
        life("reconciled",scene.first,scene.second)
    elseif scene.sceneKind=="comfort" then
        SC.Community.addThought(scene.first,{key="companion_comfort:"..scene.id,kind="received_support",
            text="Someone sat with me while I steadied myself.",stress=-4,morale=2,
            at=gameMs(),expiresAt=gameMs()+6*3600000})
    end
    if scene.ticket then scene.ticket.status="finished" end
end

function S.advance(scene,records,current,host)
    local ready,why,folkProof=rolesReady(scene,records,host)
    if not ready or clock.active>=scene.expiresActive then
        scene.status="interrupted"
        scene.abortReason=why or "timeout"
        if scene.ticket then scene.ticket.status="cancelled" end
        host.release(scene,"scene_interrupted")
        return false,"scene_interrupted",false
    end
    if clock.active<scene.nextAt then return false,"scene_waiting",true end
    local role=beat(scene,scene.step)
    if current<(role.displayUntil or 0) then return false,"scene_reading",true end
    local spoken,reason=speakBeat(scene,current,host,folkProof)
    if not spoken then
        scene.status="interrupted"
        scene.abortReason=reason
        if scene.ticket then scene.ticket.status="cancelled" end
        host.release(scene,reason) return false,reason,false
    end
    if scene.step>#scene.beats then
        scene.status="finished"
        complete(scene) host.release(scene,"scene_finished") return true,reason,false
    end
    return true,reason,true
end

local function start(first,second,third,card,player,current,host,settings)
    settings=settings or {}
    serial=serial+1
    local scene={id="scene:"..gameMs()..":"..serial,kind="scene",generalized=true,
        sceneKind=settings.kind or card.kind,card=card,first=first.actor,second=second and second.actor,
        roles={},player=player,step=1,nextAt=clock.active,expiresActive=clock.active+75000,
        faceToFace=false,context=settings.context,event=settings.event,family=settings.family,
        reason=settings.reason,reasonEventId=settings.reasonEventId,ticket=settings.ticket,
        anniversaryKey=settings.anniversaryKey,recallTrigger=settings.recallTrigger,
        placeKey=settings.placeKey,similarKey=settings.similarKey,
        backgroundReceipt=settings.backgroundReceipt,folk=settings.folk}
    if not settings.beats then
        local grief=S.griefAge()<3 or settings.family=="death"
        scene.branch=S.branch(scene.first,scene.second,card,grief)
    end
    for _,candidate in ipairs({first,second,third}) do
        scene.roles[#scene.roles+1]={actor=candidate.actor,
            commandSerial=tonumber(state(candidate.actor).commandSerial) or 0,
            spokenAt=SC.Dialogue.lastSpokenAt(candidate.actor) or -math.huge,topic=SC.Dialogue.lastSpokenTopic(candidate.actor)}
    end
    scene.beats=settings.beats or {
        {role=1,phase="open",tag="deflect",accepts=allTags},
        {role=2,phase="reply_"..scene.branch,tag=scene.branch,accepts=allTags},
        {role=1,phase="follow_"..scene.branch,tag="agree",accepts={[scene.branch]=true}},
        {role=scene.roles[3] and 3 or 2,phase="close",tag="agree",accepts=allTags},
    }
    local minimum,maximum=3,6
    if scene.sceneKind=="folk_duet" then minimum,maximum=2,2 end
    if #scene.beats<minimum or #scene.beats>maximum then return nil,"scene_beat_limit" end
    for _,entry in ipairs(scene.beats) do
        if not scene.roles[entry.role] or not card[entry.phase] or not allTags[entry.tag]
            or type(entry.accepts)~="table" then return nil,"scene_invalid_beat" end
    end
    if first.freeToFace and second and second.freeToFace and host.face then
        scene.faceToFace=host.face(scene.first,scene.second,scene.id)==true
        if not scene.faceToFace then return nil,"scene_pose_unavailable" end
    end
    local ready,why,folkProof=rolesReady(scene,host.records,host)
    if not ready then
        host.release(scene,"scene_not_ready")
        return nil,scene.folk and why or "scene_not_ready"
    end
    local spoken,reason=speakBeat(scene,current,host,folkProof)
    if not spoken then host.release(scene,reason) return nil,reason end
    scene.status="running"
    if settings.ticket then settings.ticket.status="running" end
    lastSceneGame,lastSceneActive=gameMs(),clock.active
    SC.Community.voiceSceneTime(lastSceneGame)
    if SC.VoiceMemory then SC.VoiceMemory.noteKey(scene.first,"card:"..card.id) end
    selection=selection+1
    return scene,reason
end

local function candidates(player,records,current,host)
    local rows={}
    for n=1,math.min(64,#records) do
        local record=records[n]
        local commands,free=host.quiet(record,player,current,14)
        if commands and select(1,U().call(record.actor,"isMoving"))~=true then
            if SC.Recall then SC.Recall.observePlace(record.actor) end
            rows[#rows+1]={actor=record.actor,commands=commands,freeToFace=free,
                atCamp=host.atCamp(record.actor)}
        end
    end
    return rows
end
local function together(a,b)
    return a~=b and U().sameFloor(a.actor,b.actor) and U().distance(a.actor,b.actor)<=10
        and (U().canSee(a.actor,b.actor) or U().canSee(b.actor,a.actor))
        and not (SC.Factions and SC.Factions.isHostileBetween
            and SC.Factions.isHostileBetween(a.actor,b.actor))
end
local function folkPool(card, phase, lines, requires, speaker)
    local topic = "scene.folk." .. card.id .. "." .. phase
    local variants = {}
    local prefix = speaker and speaker .. ": " or ""
    for n, line in ipairs(lines or {}) do
        local authored = type(line) == "table"
        local wording = authored and line[1] or line
        local clean = authored and line.clean or wording
        variants[#variants + 1] = { id = tostring(n), text = prefix .. wording, clean = prefix .. clean }
    end
    card[phase] = { topic = topic, packets = {{
        id = topic, scene = topic, ideaId = topic, shape = phase,
        voiceWeights = { common = 1 }, requires = requires, asserts = requires, variants = variants,
    }} }
end

local function compileFolk(source, kind, owner)
    local compiled = folkCards[source]
    if compiled then return compiled.card, compiled.settings end
    local roles = source.roles or { owner }
    local requirements = {}
    for slot = 1, #roles do
        for _, fact in ipairs(source.needs and source.needs[slot] or {}) do
            requirements[#requirements + 1] = "role" .. slot .. "_" .. fact
        end
    end
    local card = { id = source.id, kind = kind }
    local settings = { kind = kind, folk = { roles = roles, needs = source.needs } }
    if source.beats then
        settings.beats = {}
        for n, row in ipairs(source.beats) do
            local phase = "turn_" .. n
            folkPool(card, phase, {{ row.text, clean = row.clean }}, requirements, row.speaker)
            settings.beats[n] = { role = row.role, phase = phase, tag = "agree", accepts = allTags }
        end
    else
        folkPool(card, "open", source.open, requirements)
        for tag in pairs(allTags) do
            folkPool(card, "reply_" .. tag, source.replies[tag], requirements)
            folkPool(card, "follow_" .. tag, source.follows[tag], requirements)
        end
        folkPool(card, "close", source.close, requirements)
    end
    folkCards[source] = { card = card, settings = settings }
    return card, settings
end

-- Each authored card belongs to a different speaker's persisted voice memory.
local function leastHeard(options)
    return SC.VoiceMemory and SC.VoiceMemory.chooseKey(nil, options, "folk:" .. selection) or options[1]
end

local function heardToday(actor, source)
    return SC.VoiceMemory and SC.VoiceMemory.recentKey(actor, "card:" .. source.id, 1440)
end

local function duetOption(duet, first)
    if not duet or not first.atCamp or not matchesFolk(duet.roles[1], first.commands.folk)
        or heardToday(first.actor, duet) or not folkContext(duet, first.actor) then return nil end
    return { id = duet.id, memoryActor = first.actor, source = duet, first = first, kind = "folk_duet" }
end

local function startFolk(choice, player, current, host)
    local card, settings = compileFolk(choice.source, choice.kind, choice.first.commands.folk)
    return start(choice.first, choice.second, nil, card, player, current, host, settings)
end

local function trySoloDuet(player, rows, current, host)
    local duet = SC.FolkSceneLines and SC.FolkSceneLines.duet
    if not duet then return nil end
    for _, row in ipairs(rows) do
        local choice = duetOption(duet, row)
        if choice and S.griefAge() >= 3 then return startFolk(choice, player, current, host) end
    end
end

local function tryFolk(player, rows, current, host)
    local data = SC.FolkSceneLines
    if not data then return nil end
    local camp, byFolk, hasFolk = {}, {}, false
    for _, row in ipairs(rows) do
        if row.atCamp then
            camp[#camp + 1] = row
            local folk = row.commands.folk
            if folk and not byFolk[folk] then byFolk[folk], hasFolk = row, true end
        end
    end
    if not hasFolk or S.griefAge() < 3 then return nil end

    local function find(expected)
        if type(expected) ~= "table" then return byFolk[expected] end
        for _, folk in ipairs(expected) do if byFolk[folk] then return byFolk[folk] end end
    end
    local paired = {}
    for _, source in ipairs(data.pairs or {}) do
        local first, second = find(source.roles[1]), find(source.roles[2])
        if first and second and together(first, second)
            and not heardToday(first.actor, source)
            and folkContext(source, first.actor, second.actor) then
            paired[#paired + 1] = {
                id = source.id, memoryActor = first.actor, source = source,
                first = first, second = second, kind = "folk_pair",
            }
        end
    end
    local pair = leastHeard(paired)
    if pair then
        local scene, reason = startFolk(pair, player, current, host)
        if scene then return scene, reason end
    end

    if selection % 3 ~= 1 and #rows > 1 then return nil end
    local personal = {}
    for _, first in ipairs(camp) do
        local folk = first.commands.folk
        local source = data.cards and data.cards[folk]
        -- Like the pairs, a person's own card waits a day, so its handful
        -- of lines does not come round every evening.
        if source and not heardToday(first.actor, source) then
            for _, second in ipairs(camp) do
                if together(first, second) then
                    personal[#personal + 1] = {
                        id = source.id, memoryActor = first.actor, source = source,
                        first = first, second = second, kind = "folk_personal",
                    }
                    break
                end
            end
        end
        local choice = duetOption(data.duet, first)
        if choice then personal[#personal + 1] = choice end
    end
    local choice = leastHeard(personal)
    if choice then
        local scene, reason = startFolk(choice, player, current, host)
        return scene, reason, choice.kind == "folk_duet"
    end
end

local function byActor(rows,actor)
    for _,row in ipairs(rows) do if row.actor==actor then return row end end
end
local function thirdFor(rows,first,second)
    for _,row in ipairs(rows) do if row~=first and row~=second and together(first,row) and together(second,row) then return row end end
end
local function escapedSince(pair,at)
    for _,memory in ipairs(pair.memories or {}) do
        if memory.kind=="shared_escape" and (tonumber(memory.at) or 0)>=at then return true end
    end
    return false
end
local function affected(rows,event,family)
    local best,score
    for _,row in ipairs(rows) do if SC.Community.knowsEvent(row.actor,event) then
        local value=0
        if family=="death" then
            local pair=SC.Community.relation(id(row.actor),event.targetId or event.sourceId,false) or {}
            value=(pair.opinion or 0)+(pair.trust or 0)+(pair.familiarity or 0)*.5
        elseif id(row.actor)==event.sourceId or id(row.actor)==event.targetId then value=1000
        elseif contains(event.participants,id(row.actor)) then value=100 end
        if family~="homecoming" or contains(event.participants,id(row.actor)) then
            if not best or value>score then best,score=row,value end
        end
    end end
    return best
end

local function tryDeepBackground(player, rows, current, host)
    if selection % 6 ~= 0 or #rows < 2 or not SC.DeepBackground then return nil end
    local attempts = 0
    for _, first in ipairs(rows) do
        if first.atCamp then
            local story, settings = SC.DeepBackground.scene(first.actor, first.commands)
            if story then
                for _, second in ipairs(rows) do
                    if second.atCamp and together(first, second) then
                        attempts = attempts + 1
                        local scene, reason = start(first, second, thirdFor(rows, first, second),
                            story, player, current, host, settings)
                        if scene then return scene, reason end
                        -- A failed pose can take more than one participant's
                        -- action state. Keep retries bounded on a normal tick.
                        if attempts == 2 then return nil end
                    end
                end
            end
        end
    end
end

local function tryOrdinary(player, rows, current, host)
    if #rows < 2 then return nil, "scene_no_pair" end
    local pairRows = rows
    if hash(tostring(math.floor(gameMs() / 3600000))) % 3 ~= 0 then
        pairRows = {}
        for _, row in ipairs(rows) do
            if row.atCamp then pairRows[#pairRows + 1] = row end
        end
    end
    -- These are companion pairs, so together cannot reach player conflict handling.
    for firstIndex = 1, #pairRows do
        local first = pairRows[firstIndex]
        for secondIndex = firstIndex + 1, #pairRows do
            local second = pairRows[secondIndex]
            if together(first,second) then
                local pair=SC.Community.relation(id(first.actor),id(second.actor),false) or {}
                local camp=first.atCamp and second.atCamp
                local stressed=(tonumber(first.commands.stress) or 0)>=45 or SC.Community.activeGrief(first.actor)~=nil
                local helpful=second.commands.personality=="caring" or (pair.opinion or 0)>=35

                if camp and SC.Recall and selection%4~=3 and not (stressed and helpful) then
                    local third=thirdFor(rows,first,second)
                    local story,settings=SC.Recall.scene(first.actor,{salt=selection,listener=second.actor,
                        closer=third and third.actor or second.actor,addDetail=selection%4==0})
                    if story then return start(first,second,third,story,player,current,host,settings) end
                end
                local choices={}
                for _,card in ipairs(SC.SceneLines.cards) do
                    if card.kind=="plans" or card.kind=="comfort" and stressed and helpful
                        or card.kind=="joke" and not stressed and S.griefAge()>=3 and (pair.familiarity or 0)>=20 then
                        choices[#choices+1]=card
                    end
                end
                local card
                if stressed and helpful then
                    local comfort={} for _,entry in ipairs(choices) do if entry.kind=="comfort" then comfort[#comfort+1]=entry end end
                    if #comfort>0 then card=comfort[hash(id(first.actor)..gameMs())%#comfort+1] end
                end
                card=card or (SC.VoiceMemory and SC.VoiceMemory.chooseKey(first.actor,choices,
                    id(first.actor)..":"..gameMs()..":"..selection))
                    or choices[hash(id(first.actor)..":"..gameMs()..":"..selection)%#choices+1]
                return start(first,second,thirdFor(rows,first,second),card,player,current,host)
            end
        end
    end
    return nil,"scene_no_pair"
end

function S.tryStart(player,records,current,host,priorityOnly)
    inspectEvents(current)
    for n=1,math.min(64,#records) do
        if host.calm and not host.calm(records[n]) then pendingCalm={} return nil,"scene_danger" end
    end
    local rows=candidates(player,records,current,host)
    local duet=SC.FolkSceneLines and SC.FolkSceneLines.duet
    local solo=#rows==1 and duet and rows[1].atCamp and matchesFolk(duet.roles[1],rows[1].commands.folk)
    if #rows<2 and not solo then
        pendingCalm={} return nil,"scene_no_pair"
    end
    if not host.budget(current) then return nil,"scene_budget" end
    host.records=records
    if #rows>1 then
        local rotated={}
        for n=1,#rows do rotated[n]=rows[(n-1+selection)%#rows+1] end
        rows=rotated
    end
    -- One pending event is considered per pulse, round-robin when its people
    -- are absent. Candidate and history caps are independent of world size.
    if #pending>0 then
        cursor=cursor%#pending+1
        local row=pending[cursor]
        local family=families[row.kind]
        local first=affected(rows,row,family)
        local second
        if first then for _,candidate in ipairs(rows) do
            if together(first,candidate) and (family~="homecoming"
                or not contains(row.participants,id(candidate.actor))) then second=candidate break end
        end end
        local key=eventKey(row)
        local context=first and eventContext(row,family,first.actor,player)
        if first and second and #SC.DiaryText.spokenCandidates(context,SC.SceneLines.aftermath[family].open.packets)==0 then
            first,second=nil,nil
        end
        if first and second then
            pendingCalm[key]=pendingCalm[key] or clock.active
            if clock.active-pendingCalm[key]>=30000 then
                local scene,reason=start(first,second,thirdFor(rows,first,second),SC.SceneLines.aftermath[family],
                    player,current,host,{kind="aftermath",event=row,family=family,context=context})
                if scene then return scene,reason end
            end
        else pendingCalm[key]=nil end
        -- Eligible aftermaths have the next slot, ahead of optional chatter.
        if first and second then return nil,"aftermath_settling",true end
    end
    for n=#requests,1,-1 do
        local ticket=requests[n]
        if ticket.status~="pending" or clock.active-ticket.at>30000 then
            if ticket.status=="pending" then ticket.status="cancelled" end
            table.remove(requests,n)
        else
            local first,second=byActor(rows,ticket.first),byActor(rows,ticket.second)
            if first and second and together(first,second) then
                return start(first,second,nil,SC.SceneLines.arguments[ticket.reason],player,current,host,
                    {kind="argument",reason=ticket.reason,reasonEventId=ticket.row.id,ticket=ticket})
            end
        end
    end
    if priorityOnly then return nil,"no_priority_scene" end
    local multiplier=SC.Banter.chatterMultiplier()
    local priorGame=math.max(lastSceneGame,SC.Community.voiceSceneTime())
    if gameMs()-priorGame<2*3600000*multiplier or clock.active-lastSceneActive<180000*multiplier then
        return nil,"scene_cooldown"
    end
    -- Reconciliation has priority over choosing any unrelated quiet pair.
    for a=1,#rows do for b=a+1,#rows do
        local first,second=rows[a],rows[b]
        local pair=SC.Community.relation(id(first.actor),id(second.actor),false)
        local grudge=pair and pair.grudge
        if grudge and together(first,second) then
            if gameMs()>=grudge.untilAt or escapedSince(pair,grudge.startedAt) then
                return start(first,second,thirdFor(rows,first,second),SC.SceneLines.makeup,player,current,host,
                    {kind="makeup",context={evidence={has_reason=true},tokens={reason=reasonNames[grudge.reason]}}})
            end
        end
    end end
    -- The sixth slot is reserved only when an available deep story can start.
    local deep, deepReason = tryDeepBackground(player, rows, current, host)
    if deep then return deep, deepReason end
    local folk, folkReason, triedDuet = tryFolk(player, rows, current, host)
    if folk then return folk, folkReason end
    local ordinary, ordinaryReason = tryOrdinary(player, rows, current, host)
    if ordinary then return ordinary, ordinaryReason end
    -- A missed paired slot still leaves room for a valid one-actor duet.
    if not triedDuet then
        local solo, soloReason = trySoloDuet(player, rows, current, host)
        if solo or soloReason then return solo, soloReason end
    end
    return nil, ordinaryReason
end

function S.reset()
    requests={} clock={active=0} nextInspect=0 pending={} pendingCalm={}
    lastSceneGame,lastSceneActive=-math.huge,-math.huge serial=0 cursor=0 selection=0
    if SC.Recall then SC.Recall.reset() end
end
function S._startForTests(...) return start(...) end
return S
