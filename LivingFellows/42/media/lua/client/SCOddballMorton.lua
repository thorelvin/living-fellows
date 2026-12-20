-- SPDX-License-Identifier: MIT
-- One native actor, two voices, one real doll and a permanent fork.
local SC = LivingFellows
SC.OddballMorton = SC.OddballMorton or {}
local Morton = SC.OddballMorton
local ID = "morton_buster"
local function U() return SC.GameplayUtil end
local function story(g)
    local v = g and g.oddball
    if type(v) ~= "table" or v.id ~= ID then return nil end
    if v.stage == nil or v.stage == "unmet" then v.stage = "performing" end
    return v
end
local function actorFor(group) return SC.OddballKit.actor(group) end
local function near(group, player) return SC.OddballKit.seenWithin(actorFor(group), player, 8) end
local function doll(a)
    local inv=a and U().inventory(a)
    for _,item in ipairs(inv and U().inventoryItemsDeep(inv,120,8) or {}) do
        if U().itemType(item)=="Base.Doll" then return item end
    end
end
local function chair(v)
    local p=v.site and v.site.chair
    local sq=p and U().gridSquare(p.x,p.y,p.z or 0)
    local objects=sq and select(1,U().call(sq,"getObjects"))
    return objects and SC.NativeList and SC.NativeList.get(objects,p.objectIndex)
end
local function sayBuster(actor, beat, raw, edited)
    SC.Oddballs.say(actor, {
        "Buster: " .. raw,
        clean = "Buster: " .. (edited or raw),
    }, { id = ID, beat = beat })
end
local function bloodOnPlayer(player)
    local visual=player and select(1,U().call(player,"getHumanVisual"))
    if not visual or BloodBodyPartType==nil then return false end
    for index=0,16 do
        local part=BloodBodyPartType.FromIndex(index)
        if part then
            local blood=select(1,U().call(visual,"getBlood",part))
            if (tonumber(blood) or 0)>0.18 then return true end
        end
    end
    return false
end
local function raccoonNear(actor)
    for _,other in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        if other.oddball and other.oddball.id=="big_chris_rascal"
            and SC.OddballAnimals then
            local animal=SC.OddballAnimals.find(other,1)
            if animal and U().distance(actor,animal)<=7 then return true end
        end
    end
    return false
end
local function costumeNear(actor)
    local costumeItems = {
        ["Base.BunnySuitBlack"] = true,
        ["Base.BunnySuitPink"] = true,
        ["Base.Hat_BunnyEarsBlack"] = true,
        ["Base.Hat_BunnyEarsWhite"] = true,
        ["Base.Hat_Fireman"] = true,
        ["Base.Trousers_Fireman"] = true,
        ["Base.Hat_CrashHelmet_Police"] = true,
        ["Base.Jacket_Police"] = true,
        ["Base.Trousers_Police"] = true,
    }
    for _,other in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        if other.oddball and other.oddball.id=="sleeping_it_off" then
            local m=other.members and other.members[1]
            local r=m and m.actorId and SC.Registry.byId(m.actorId)
            if r and r.actor and U().distance(actor,r.actor)<=7 then
                local worn=select(1,U().call(r.actor,"getWornItems"))
                local count=worn and SC.NativeList and SC.NativeList.size(worn)
                    or 0
                for index=0,math.min(63,count-1) do
                    local entry=SC.NativeList.get(worn,index)
                    local item=entry and select(1,U().call(entry,"getItem"))
                    if costumeItems[U().itemType(item)] then return true end
                end
            end
        end
    end
    return false
end
local BUSTER_SCAN_BUDGET = 128
local busterScans = setmetatable({}, { __mode = "k" })
local heldBusters = setmetatable({}, { __mode = "k" })

local function itemList(container)
    local items, ok = U().call(container, "getItems")
    if not ok and type(container) == "table" then items = container.items or container end
    return items
end

local function inventoryRevision(actor)
    return SC.InventoryIndex and SC.InventoryIndex.version and SC.InventoryIndex.version(actor) or 0
end

local function containerRevision(container)
    return SC.Medical and SC.Medical.inventoryVersion and SC.Medical.inventoryVersion(container)
end

local function openFrame(scan, container, parent, holder, slot)
    local items = itemList(container)
    if not items then return false end
    local frame = {
        container = container, items = items, count = U().listSize(items), next = 0,
        revision = containerRevision(container),
        parent = parent, holder = holder, slot = slot,
    }
    scan.frames[#scan.frames + 1] = frame
    scan.seen[container] = true
    scan.frame = frame
    return true
end

local function holderAtSlot(frame)
    return not frame.parent or (
        U().listGet(itemList(frame.parent.container), frame.slot) == frame.holder
        and select(1, U().call(frame.holder, "getInventory")) == frame.container
    )
end

local function sameFrame(frame)
    local items = itemList(frame.container)
    return items == frame.items and U().listSize(items) == frame.count
        and containerRevision(frame.container) == frame.revision and holderAtSlot(frame)
        and (frame.next == 0 or (U().listGet(items, 0) == frame.first
            and U().listGet(items, frame.next - 1) == frame.last))
end

local function matchesBuster(item, token)
    if U().itemType(item) ~= "Base.Doll" then return false end
    if token then return U().itemStableId(item, false) == token end
    return select(1, U().call(item, "getName")) == "Buster"
end

local function candidateAtSlot(candidate, token)
    local item, frame = candidate.item, candidate.frame
    return U().listGet(itemList(frame.container), candidate.slot) == item and matchesBuster(item, token)
end

-- A known exact doll can keep proving itself between dialogue beats. Check the
-- doll's slot and each containing bag, as a referenced item can outlive a move.
local function stillHeld(candidate, inventory, token)
    if not candidate or candidate.inventory ~= inventory or candidate.token ~= token
        or not candidateAtSlot(candidate, token) then return false end
    local outermost, readable = U().call(candidate.item, "getOutermostContainer")
    if readable then return outermost == inventory end
    local frame = candidate.frame
    for _ = 1, BUSTER_SCAN_BUDGET do
        if not frame.parent then return frame.container == inventory end
        if not holderAtSlot(frame) then return false end
        frame = frame.parent
    end
    return false
end

-- Advance indexed frames rather than spending time finding the old position.
-- An exact token can finish as soon as its ownership is proven. Legacy saves
-- from before 0.27.141 need the whole inventory to prove there is only one
-- named doll. Resumed scans also verify their already-closed container frames.
local function advanceBusterScan(scan, token)
    local inspected = 0
    while scan.frame do
        local frame = scan.frame
        if frame.next == frame.count then
            scan.frame = frame.parent
        elseif inspected == BUSTER_SCAN_BUDGET then
            return "pending"
        else
            local slot = frame.next
            local item = U().listGet(frame.items, slot)
            if not item then return "changed" end
            frame.next, frame.last = slot + 1, item
            if slot == 0 then frame.first = item end
            inspected = inspected + 1
            if matchesBuster(item, token) then
                if scan.candidate then return "ambiguous" end
                scan.candidate = {
                    item = item, frame = frame, slot = slot,
                    inventory = scan.inventory, token = token,
                }
                if token and stillHeld(scan.candidate, scan.inventory, token) then return "complete" end
            end
            local nested = select(1, U().call(item, "getInventory"))
            if nested and not scan.seen[nested] and not openFrame(scan, nested, frame, item, slot) then
                return "changed"
            end
        end
    end
    if not scan.resumed then return "complete" end
    local last = math.min(#scan.frames, scan.checked + BUSTER_SCAN_BUDGET)
    for index = scan.checked + 1, last do
        if not sameFrame(scan.frames[index]) then return "changed" end
    end
    scan.checked = last
    return last == #scan.frames and "complete" or "pending"
end

-- The original doll's mod-owned token follows the exact item through cold
-- restoration, unlike a native inventory ID or the replaceable item name.
function Morton.busterVoiceStatus(group, actor)
    local value = group and group.oddball
    local inventory = actor and U().inventory(actor)
    if type(value) ~= "table" or not inventory or not U().itemStableId then return nil end
    local token = value.busterToken
    if type(token) ~= "string" or token == "" then
        token = nil
        if value.dollSeeded ~= true or value.stage == "silent" then
            busterScans[value], heldBusters[value] = nil, nil
            return nil
        end
    end
    if token and stillHeld(heldBusters[value], inventory, token) then return true end
    heldBusters[value] = nil

    local revision = inventoryRevision(actor)
    local scan = busterScans[value]
    busterScans[value] = nil
    if not scan or scan.inventory ~= inventory or scan.token ~= token or scan.revision ~= revision
        or not sameFrame(scan.frames[1]) or (scan.frame and not sameFrame(scan.frame))
        or (scan.candidate and not stillHeld(scan.candidate, inventory, token)) then
        scan = { inventory = inventory, token = token, revision = revision, frames = {}, seen = {}, checked = 0 }
        if not openFrame(scan, inventory) then return nil end
    else
        scan.resumed = true
    end

    local status = advanceBusterScan(scan, token)
    if status == "pending" then busterScans[value] = scan end
    if status ~= "complete" then return nil end
    local candidate = scan.candidate
    if not candidate then
        if token then return false end
        return nil
    end
    if not stillHeld(candidate, inventory, token) then return nil end
    if not token then
        token = U().itemStableId(candidate.item, true)
        if type(token) ~= "string" or token == "" then return nil end
        value.busterToken = token
        candidate.token = token
    end
    heldBusters[value] = candidate
    return true
end

function Morton.onSpawn(g,a)
    local v=story(g)
    if not v or not a then return false,"performer_unavailable" end
    if v.dollSeeded then return true,"buster_present" end
    local puppet=doll(a) or U().addItem(U().inventory(a),"Base.Doll")
    if not puppet then return false,"buster_doll_unavailable" end
    U().call(puppet,"setName","Buster")
    U().call(puppet,"setCustomName",true)
    v.busterToken = U().itemStableId and U().itemStableId(puppet, true) or nil
    U().call(a,"setPrimaryHandItem",puppet)
    v.dollSeeded=true
    return true,"buster_in_hand"
end
function Morton.pulse(g,p,current)
    local v=story(g)
    if not v then return false,"wrong_oddball" end
    local a=actorFor(g)
    if not a then return false,"performer_unloaded" end
    if near(g,p) then
        SC.Oddballs.markMet(g, "direct")
        if not v.greeted then
            v.greeted=true
            sayBuster(a, "buster_greet", "Well, look what the dead dragged in. Two of 'em.")
            SC.Oddballs.say(a, "Morton: Buster! Manners! I'm so sorry. He's been cooped up.",
                { id = ID, beat = "morton_greet" })
            v.nextLineAt=current+9000
        elseif v.stage=="performing"
            and current>=(tonumber(v.nextLineAt) or math.huge) then
            local cycle=((tonumber(v.line) or 0)%4)+1
            v.line=cycle
            if cycle==1 then
                sayBuster(a, "buster_cooped_up", "Cooped up with YOU, dipshit. Thirty days. Somebody kill me.",
                    "Cooped up with YOU, genius. Thirty days. Somebody save me.")
            elseif cycle==2 then
                SC.Oddballs.say(a, "Morton: We did birthday parties. And weddings. And one very sad funeral.",
                    { id = ID, beat = "morton_funeral" })
            elseif cycle==3 then
                sayBuster(a, "buster_funeral", "Hell of a funeral. Best crowd we ever had. Nobody heckled.",
                    "Heck of a funeral. Best crowd we ever had. Nobody heckled.")
            else
                sayBuster(a, "buster_talent", "Don't look at his lips. Look at me. I'm the talent here.")
            end
            v.nextLineAt=current+18000
        end
    end
    return true,v.stage
end
function Morton.intentFor(a,p,s,g)
    local v=story(g)
    if not v then return nil end
    if g.standing=="Hostile" then return {mode="hostile",priority=110} end
    local threats=s and (tonumber(s.threatCount) or #(s.threats or {})) or 0
    if threats>0 then
        if SC.NativeActions then SC.NativeActions.leaveSeating(a) end
        return {mode="zombie_defense",priority=18}
    end
    return {mode="morton_sit",priority=38}
end
function Morton.update(a,p,r,intent,g)
    if not intent or intent.mode~="morton_sit" then return false,"not_seating" end
    local object=chair(story(g))
    if not object then return false,"stage_chair_unavailable" end
    if select(1,U().call(a,"isSittingOnFurniture"))==true then
        return true,"morton_seated" end
    local arrived,targets=U().directInteractionAccess(a,object)
    if not arrived then
        if not SC.Navigation or not SC.Navigation.requestAny or #targets==0 then
            return false,"stage_chair_blocked" end
        return SC.Navigation.requestAny(a,targets,"walk",{
            action="morton_approach_chair",object=object,
            targetSquare=U().squareOf(object),requireSameSquare=true,
            continuousApproach=true })
    end
    return U().move(a,"walk",{action="sit",object=object,
        targetSquare=U().squareOf(object)})
end
function Morton.canRecruit(g)
    local v=story(g)
    return v and v.stage=="together" and g.standing=="Trusted" or false,
        "refuse_to_split_the_pair"
end
function Morton.menuOptions(g,p)
    local v=story(g)
    if not v or not near(g,p) then return {} end
    local options={}
    if v.stage=="performing" then
        options[#options+1]={id="visit",label="Stay for another show",
            enabled=true}
        if bloodOnPlayer(p) or raccoonNear(actorFor(g))
            or costumeNear(actorFor(g)) then
            options[#options+1]={id="roast",label="Ask Buster what he sees",
                enabled=true}
        end
    elseif v.stage=="choice" then
        options[#options+1]={id="take_buster",label="Take Buster away",
            enabled=doll(actorFor(g))~=nil}
        options[#options+1]={id="refuse",label="Keep Morton and Buster together",
            enabled=true}
    elseif v.stage=="together" then
        options[#options+1]={id="recruit",label="Invite both voices",
            enabled=Morton.canRecruit(g)==true}
    end
    return options
end
function Morton.action(g,action,p)
    local v=story(g)
    if not v then return false,"wrong_oddball" end
    if action=="hurt" then return SC.Factions.forceStanding(g.id,"Hostile") end
    if not near(g,p) then return false,"stage_too_far" end
    local a=actorFor(g)
    if action=="visit" and v.stage=="performing" then
        local clock=type(getGameTime)=="function" and getGameTime()
        local hours=clock and select(1,U().call(clock,"getWorldAgeHours"))
        local day=hours and math.floor(hours/24)
        if not day or v.lastVisitDay==day then
            return false,"come_back_tomorrow" end
        v.lastVisitDay=day
        v.visits=(tonumber(v.visits) or 0)+1
        if v.visits>=3 then
            v.stage="choice"
            sayBuster(a, "buster_leave_morton", "Take me with you. Leave him here. He won't even notice.")
            SC.Oddballs.say(a, "Morton: He doesn't mean it. He never means it. Do you, Buster?",
                { id = ID, beat = "morton_reassure" })
        else
            SC.Oddballs.say(a, "Morton: Come back tomorrow. I'll have a new act.",
                { id = ID, beat = "morton_next_act" })
        end
        return true,"real_visit_recorded"
    end
    if action=="roast" and v.stage=="performing" then
        if bloodOnPlayer(p) then
            sayBuster(a, "buster_red_shirt", "Nice shirt. Was it red when you bought it?")
        elseif costumeNear(a) then
            sayBuster(a, "buster_costume", "Love the costume. Dressing for the job you want? Corpse?")
        elseif raccoonNear(a) then
            sayBuster(a, "buster_raccoon", "Is that a raccoon, or did somebody's hat come to life?")
        else return false,"nothing_to_roast" end
        return true,"visible_roast"
    end
    if action=="take_buster" and v.stage=="choice" then
        local puppet=doll(a)
        local source=puppet and select(1,U().call(puppet,"getContainer"))
        U().call(a,"setPrimaryHandItem",nil)
        if not source or not U().transferItemVerified(source,U().inventory(p),puppet)
            then
            if puppet then U().call(a,"setPrimaryHandItem",puppet) end
            return false,"buster_transfer_failed" end
        v.stage="silent"
        SC.Oddballs.say(a, "Morton: Buster? Buster, say something. ...Please say something.",
            { id = ID, beat = "morton_mourn" })
        return true,"buster_really_taken"
    end
    if action=="refuse" and v.stage=="choice" then
        v.stage="together"
        SC.Factions.forceStanding(g.id,"Trusted")
        sayBuster(a, "buster_like_player", "You stayed. Morton, I like this one.")
        return true,"pair_kept_together"
    end
    if action=="recruit" and Morton.canRecruit(g)==true
        and SC.FactionRecruitment then
        local asked,reason=SC.FactionRecruitment.ask(g.id,p,false)
        if not asked then return false,reason end
        sayBuster(a, "buster_recruit", "Fine, we'll come. But I ride up front, and he carries me.")
        return SC.FactionRecruitment.startTrial(g.id,p,false)
    end
    return false,"stage_choice_unavailable"
end
function Morton.configureResident(context, tools)
    local site, house = context.site, context.house
    local name = context.name
    -- The stage changes only if Rusty already owns a theatre.
    local rustySeeded = tools.isSeeded(context.definition.residentSetup.alternateWhenSeeded)
    if rustySeeded and name ~= "bar"
        or not rustySeeded and name ~= "theatre"
            and name ~= "theater" then return nil end
    for _, position in ipairs(house.interior or {}) do
        local tile = U().gridSquare(position.x, position.y,
            position.z or 0)
        if tools.roomName(tile) == name then
            U().squareObjects(tile, function(object, index)
                local label = string.lower(tostring(select(1,
                    U().call(object, "getName")) or ""))
                local sprite = select(1, U().call(object, "getSprite"))
                local texture = string.lower(tostring(sprite and select(1,
                    U().call(sprite, "getName")) or ""))
                if string.find(label, "chair", 1, true)
                    or string.find(texture, "seating", 1, true) then
                    site.chair = { x = position.x, y = position.y,
                        z = position.z or 0, objectIndex = index }
                    return false
                end
            end, 64)
        end
        if site.chair then break end
    end
    if not site.chair then return nil end
    return site
end

return Morton
