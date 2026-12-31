-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if type(require) == "function" then pcall(require, "SCCleaningSupplies") end
if type(require) == "function" then require "SCHygieneClothing" end

SC.Needs = SC.Needs or {}
local Needs = SC.Needs
local states = setmetatable({}, { __mode = "k" })
local runtimes = setmetatable({}, { __mode = "k" })
local stoppedLeaders = setmetatable({}, { __mode = "k" })
local Tins = {}

local function U()
    return SC.GameplayUtil
end

local function needsCommands(actor, options)
    if options and type(options.commands)=="table" then return options.commands end
    local reader=SC.Commands and (SC.Commands.effective or SC.Commands.peek)
    if type(reader)=="function" then
        local okay,value=pcall(reader,actor)
        if okay and type(value)=="table" then return value end
    end
    return {}
end

-- Follow needs use a longer pause than ordinary idle/formation behaviour.
-- Anchor displacement accumulates, so slow walking and several followers
-- sampling the same leader cannot accidentally look like standing still.
function Needs.routineAllowed(actor,player,commands,current)
    commands=type(commands)=="table" and commands or needsCommands(actor)
    if commands.expeditionMoving then return false end
    -- A stopped mission uses its own crew's supplies, not the remote player's
    -- position or pause clock. Moving missions still defer routine needs above.
    if commands.expeditionMember then return true end
    if not commands.recruited or (commands.order~="follow" and commands.order~="regroup") then return true end
    if not player then return false end
    local moving=select(1,U().call(player,"isMoving"))==true
    local inVehicle=select(1,U().call(player,"getVehicle"))~=nil
    local x,y,z=U().position(player)
    if x==nil or y==nil or moving or inVehicle then stoppedLeaders[player]=nil;return false end
    current=tonumber(current) or U().nowMs()
    local record=stoppedLeaders[player]
    if not record or current<record.since or math.floor(z or 0)~=math.floor(record.z)
        or (x-record.x)^2+(y-record.y)^2>0.01 then
        record={x=x,y=y,z=z or 0,since=current};stoppedLeaders[player]=record
    end
    -- A seated follower cannot eat here, but it must not reset the shared
    -- leader clock for every other companion on foot.
    if select(1,U().call(actor,"getVehicle"))~=nil then return false end
    local radius=math.max(3,(tonumber(commands.followDistance) or 3)+2)
    local own=states[actor]
    if own and own.routineWork then
        -- Finish an admitted errand anywhere in the source radius, including
        -- an adjacent interaction square; movement by the leader still cancels.
        radius=math.max(radius,(U().config("needsFollowSourceRadius"))+2)
    end
    return current-record.since>=(U().config("needsFollowPauseMs"))
        and U().sameFloor(actor,player)
        and U().distance(actor,player)<=radius
end

local function routineContext(actor,player,options)
    local commands=needsCommands(actor,options)
    local allowed=Needs.routineAllowed(actor,player,commands,U().nowMs())
    if options and options.expeditionTravel then allowed=false end
    local following=not commands.expeditionMember and not (options and options.expeditionMember)
        and commands.recruited and (commands.order=="follow" or commands.order=="regroup")
    local scope=following and player and {origin=player,
        radius=U().config("needsFollowSourceRadius")} or nil
    return allowed,scope,commands
end

local function insideScope(object,scope)
    return not scope or U().sameFloor(scope.origin,object)
        and U().distance(scope.origin,object)<=scope.radius
end

local function worldHour()
    if type(getGameTime) ~= "function" then return nil end
    local ok, clock = pcall(getGameTime)
    if not ok or clock == nil then return nil end
    local hour, read = U().call(clock, "getWorldAgeHours")
    hour = read and tonumber(hour) or nil
    return hour and hour >= 0 and hour == hour and hour or nil
end

local function hygieneRecord(actor)
    local registry = SC.Registry
    local record = registry and type(registry.byId) == "function"
        and registry.byId(U().idOf(actor)) or nil
    if not record then return nil end
    record.state = record.state or {}
    record.state.downtime = record.state.downtime or {}
    return record.state.downtime
end

local function nextPeeInterval(actor, hour)
    local seed = tostring(U().idOf(actor) or actor) .. ":pee:"
        .. tostring(math.floor(hour or 0))
    return 6 + math.abs(tonumber(U().stableHash(seed)) or 0) % 5
end

local function peeSchedule(actor, hour)
    local record = hygieneRecord(actor)
    if not record or not hour then return nil end
    if type(record.nextPeeHour) ~= "number" then
        record.nextPeeHour = hour + nextPeeInterval(actor, hour)
    end
    return record.nextPeeHour, record
end

local function customName(object)
    local sprite = select(1, U().call(object, "getSprite"))
    local properties = select(1, U().call(sprite, "getProperties"))
    local value = select(1, U().call(properties, "get", "CustomName"))
    return type(value) == "string" and string.lower(value) or ""
end

local function toiletTarget(actor, standing)
    local x, y, z = U().position(actor)
    if not x then return nil end
    for radius = 0, 8 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = U().gridSquare(x + dx, y + dy, z)
                    local found
                    U().squareObjects(square, function(object)
                        if customName(object) == "toilet" then
                            local targets = SC.Navigation and SC.Navigation.interactionTargets
                                and SC.Navigation.interactionTargets(actor, object,
                                    { requireDirectAccess = true })
                            if standing and type(targets) == "table" then
                                -- A standing actor must approach the bowl from its
                                -- front. A valid tile beside or behind the toilet
                                -- is not an acceptable standing position.
                                local facing = select(1, U().call(object, "getFacing"))
                                local direction = string.upper(tostring(facing or ""))
                                    :match("([NESW])$")
                                local offsets = {
                                    N = { 0, -1 }, E = { 1, 0 },
                                    S = { 0, 1 }, W = { -1, 0 },
                                }
                                local offset = offsets[direction]
                                local ox, oy = U().position(square)
                                local front = offset and U().gridSquare(ox + offset[1],
                                    oy + offset[2], z) or nil
                                local aligned = {}
                                for _, target in ipairs(targets) do
                                    if front and U().sameSquare(target, front) then
                                        aligned[1] = target
                                        break
                                    end
                                end
                                targets = aligned
                            end
                            if type(targets) == "table" and #targets > 0 then
                                found = { object = object, targets = targets }
                                return false
                            end
                        end
                    end, 48)
                    if found then return found end
                end
            end
        end
    end
end

local function personality(actor)
    local record = SC.Registry and type(SC.Registry.byId) == "function"
        and SC.Registry.byId(U().idOf(actor)) or nil
    local state = record and record.state
    return state and state.personality and state.personality.profile or {}
end

local function peeStyle(actor, hour)
    local profile = personality(actor)
    local archetype = profile.archetype or "practical"
    local identity = tostring(U().idOf(actor) or actor)
    local preference = math.abs(tonumber(U().stableHash(identity .. ":toilet_style")) or 0) % 100
    local seatChance = ({ cautious = 62, caring = 38, practical = 22, brave = 12 })[archetype] or 28
    local sits = select(1, U().call(actor, "isFemale")) == true
        or preference < seatChance
    local roll = math.abs(tonumber(U().stableHash(identity .. ":pee_pose:"
        .. tostring(math.floor(hour or 0)))) or 0) % 100
    local style
    if archetype == "cautious" then
        style = roll < 70 and "pee_stand" or "pee_hip"
    elseif archetype == "brave" then
        style = roll < 7 and "pee_free" or roll < 72 and "pee_hip" or "pee_stand"
    else
        style = roll < 52 and "pee_stand" or "pee_hip"
    end
    return sits, style
end

local function outdoorTarget(actor, player, overdue)
    local x, y, z = U().position(actor)
    if not x then return nil end
    local currentSquare = U().squareOf(actor)
    local room = currentSquare and select(1, U().call(currentSquare, "getRoom"))
    local playerDistance = player and U().distance(player, actor) or 6
    local alone = true
    U().squareMovingObjects(currentSquare, function(other)
        if other ~= actor then alone = false return false end
    end, 12)
    -- A companion already alone outdoors and a few steps from the group has
    -- found a safe enough break spot. Avoid an artificial detour for privacy.
    if currentSquare and room == nil and alone
        and (tonumber(playerDistance) or 0) >= 3 then return currentSquare end
    local best, bestScore
    for dx = -4, 4 do
        for dy = -4, 4 do
            local distance = math.max(math.abs(dx), math.abs(dy))
            if distance >= 2 or overdue then
                local square = U().gridSquare(x + dx, y + dy, z)
                local room = square and select(1, U().call(square, "getRoom"))
                local objects = square and select(1, U().call(square, "getMovingObjects"))
                local occupied = objects and select(1, U().call(objects, "size")) or 0
                if square and room == nil and U().isSquareFree(square)
                    and (tonumber(occupied) or 0) == 0 then
                    local playerDistance = player and U().distance(player, square) or 6
                    local hidden = player and not U().canSee(player, square)
                    local score = (hidden and 12 or 0)
                        + math.min(6, tonumber(playerDistance) or 0)
                        - distance * 2
                    if not bestScore or score > bestScore then
                        best, bestScore = square, score
                    end
                end
            end
        end
    end
    return best
end

local function sayPee(actor, topic)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, topic)
    end
end

local function peeAction(actor, task)
    local female = select(1, U().call(actor, "isFemale")) == true
    return female and "pee_squat" or task.style or "pee_stand"
end

-- Audio handles belong to this session, never to a saved companion record.
local peeSoundHandles = setmetatable({}, { __mode = "k" })

local function startPeeSound(actor)
    if peeSoundHandles[actor] ~= nil then return end
    local handle, played = U().call(actor, "playSound", "LFUrinate")
    if played and handle ~= nil and handle ~= 0 then
        peeSoundHandles[actor] = handle
    end
end

local function stopPeeSound(actor)
    local handle = peeSoundHandles[actor]
    if handle == nil then return end
    peeSoundHandles[actor] = nil
    U().call(actor, "stopOrTriggerSound", handle)
end

local function peeStartTopic(actor, task, hour)
    if task.toilet then return "hygiene.pee_toilet" end
    local square = task.square
    local context
    for dx = -1, 1 do
        for dy = -1, 1 do
            local x, y, z = U().position(square)
            local near = x and U().gridSquare(x + dx, y + dy, z) or nil
            U().squareObjects(near, function(object)
                local name = customName(object)
                if string.find(name, "gnome", 1, true) then context = "gnome" end
                if string.find(name, "hydrant", 1, true) then context = "hydrant" end
            end, 32)
            local bodies = near and select(1, U().call(near, "getDeadBodys"))
            local count = bodies and select(1, U().call(bodies, "size"))
            if (tonumber(count) or 0) > 0 then context = "corpse" end
        end
    end
    local seed = tostring(U().idOf(actor) or actor) .. ":pee_context:"
        .. tostring(math.floor(hour or 0))
    local roll = math.abs(tonumber(U().stableHash(seed)) or 0)
    if roll % 12 == 0 and select(1, U().call(actor, "isFemale")) ~= true then
        return "hygiene.pee_dirty"
    end
    if context and roll % 8 == 0 then
        local topics = {
            gnome = "hygiene.pee_gnome",
            hydrant = "hygiene.pee_hydrant",
            corpse = "hygiene.pee_corpse",
        }
        return topics[context]
    end
    return roll % 3 == 0 and "hygiene.pee_start" or "hygiene.pee_outdoor"
end

local function maybePeeReaction(actor, hour)
    if not SC.Registry or type(SC.Registry.records) ~= "function" then return end
    local seed = tostring(U().idOf(actor) or actor) .. ":pee_reaction:"
        .. tostring(math.floor(hour or 0))
    if math.abs(tonumber(U().stableHash(seed)) or 0) % 4 ~= 0 then return end
    for _, record in ipairs(SC.Registry.records()) do
        local other = record.actor
        if other and other ~= actor and U().isValidActor(other)
            and U().sameFloor(other, actor) and U().distance(other, actor) <= 5 then
            local name = tostring(U().nameOf(actor) or "friend")
            name = string.match(name, "^(%S+)") or "friend"
            local topic = select(1, U().call(actor, "isFemale")) ~= true
                and math.abs(tonumber(U().stableHash(seed .. ":tease")) or 0)
                    % 5 == 0 and "hygiene.pee_reaction_dirty"
                or "hygiene.pee_reaction"
            if SC.Dialogue and type(SC.Dialogue.say) == "function" then
                pcall(SC.Dialogue.say, other, topic, nil, { name })
            end
            return
        end
    end
end

local function finishPee(actor, state, hour)
    local record=hygieneRecord(actor)
    if record then record.nextPeeHour=hour+nextPeeInterval(actor,hour) end
    state.pee=nil
    sayPee(actor,"hygiene.pee_done")
    return true,"bathroom_break_finished"
end

local function toiletClothes(actor, state, task)
    return SC.HygieneClothing.undressLower(actor,task,
        function() return states[actor]==state and state.pee==task end,
        function()
            local commands=SC.Commands and SC.Commands.peek(actor) or {}
            return (commands.commandSerial or 0)==task.commandSerial
                and U().sameSquare(actor,task.clothingSquare)
        end)
end

local function updatePee(actor, player, state, hour, due)
    local current = U().nowMs()
    local task = state.pee
    if task and task.phase=="undressing" then
        local ready,why=toiletClothes(actor,state,task)
        if ready==false then
            state.nextPeeRetryAt=current+30000
            Needs.cancel(actor,why); return true,why
        end
        if ready==nil then return true,"removing_lower_clothing" end
        task.phase,task.clothesReady=nil,true
        task.startedAt,task.lastProgressAt=current,current
    elseif task and task.phase=="dressing" then
        local ready,why=SC.HygieneClothing.restore(actor,task,false)
        if ready==false then
            state.nextPeeRetryAt=current+30000
            Needs.cancel(actor,why); return true,why
        end
        if ready==nil then return true,"getting_dressed" end
        return finishPee(actor,state,hour)
    end
    if task and task.phase == "seating" then
        local status = SC.NativeActions and SC.NativeActions.furnitureStatus(actor) or "none"
        local seated = select(1, U().call(actor, "isSittingOnFurniture")) == true
        if status == "entered" and seated then
            task.phase, task.seatedAt = "seated", current
            startPeeSound(actor)
            return true, "bathroom_break_seated"
        end
        if status == "failed" or status == "none"
            or current - (task.seatingAt or current) > 12000 then
            Needs.cancel(actor, "toilet_seat_failed")
            state.nextPeeRetryAt = current + 30000
            return false, "toilet_seat_failed"
        end
        return true, "taking_toilet_seat"
    end
    if task and task.phase == "seated" then
        if select(1, U().call(actor, "isSittingOnFurniture")) ~= true then
            Needs.cancel(actor, "toilet_seat_lost")
            return false, "toilet_seat_lost"
        end
        if current - task.seatedAt < 6000 then return true, "bathroom_break_seated" end
        task.phase = "standing"
    end
    if task and task.phase == "standing" then
        stopPeeSound(actor)
        local stood, reason = SC.NativeActions.leaveFurniture(actor)
        if not stood then return true, reason or "leaving_toilet" end
        if task.hygieneWardrobe then
            task.clothingSquare=U().squareOf(actor)
            task.phase="dressing"; return true,"getting_dressed"
        end
        return finishPee(actor,state,hour)
    end
    if task and task.phase == "animating" then
        local status = SC.NativeActions and SC.NativeActions.visualStatus(actor,
            peeAction(actor, task)) or "none"
        if status == "active" then return true, "bathroom_break" end
        if status == "completed" then
            stopPeeSound(actor)
            SC.NativeActions.clearVisual(actor)
            task.visualToken=nil
            if task.hygieneWardrobe then
                task.clothingSquare=U().squareOf(actor)
                task.phase="dressing"; return true,"getting_dressed"
            end
            return finishPee(actor,state,hour)
        end
        stopPeeSound(actor)
        local cancelled,why=Needs.cancel(actor,"pee_interrupted")
        if not cancelled then return true,why end
        state.nextPeeRetryAt = current + 30000
        return false, "bathroom_break_interrupted"
    end
    if current < (state.nextPeeRetryAt or 0) then return false, "bathroom_retry" end
    -- The Base Watch leader holds the camp's second view and must stay
    -- indoors: four seconds outside hands the watch to someone else. It never
    -- takes the outdoor fallback, and without a usable toilet it skips this
    -- break and waits for the next one.
    local indoorsOnly = SC.BaseWatch and type(SC.BaseWatch.isLeader) == "function"
        and SC.BaseWatch.isLeader(actor) == true
    local function giveUp(reason)
        -- Needs.cancel also stops eating and drinking; only a break already
        -- under way has anything of its own to cancel.
        if state.pee then Needs.cancel(actor, reason) end
        if indoorsOnly then
            local record = hygieneRecord(actor)
            if record then record.nextPeeHour = hour + nextPeeInterval(actor, hour) end
            return false, "bathroom_watcher_stays_indoors"
        end
        state.nextPeeRetryAt = current + 30000
        return false, "bathroom_spot_unavailable"
    end
    if not task then
        local inBase = SC.BaseLife and SC.BaseLife.isInside(actor) == true
        local insideRoom = select(1, U().call(U().squareOf(actor), "getRoom")) ~= nil
        local sits, style = peeStyle(actor, hour)
        local toilet = inBase and insideRoom and toiletTarget(actor, not sits) or nil
        local spot = toilet == nil and not indoorsOnly
            and outdoorTarget(actor, player, hour - due >= 2) or nil
        if not toilet and not spot then return giveUp("bathroom_spot_unavailable") end
        local x, y = U().position(actor)
        task = { toilet = toilet, square = spot, startedAt = current,
            sits = sits, style = style,
            commandSerial=(SC.Commands and SC.Commands.peek(actor) or {}).commandSerial or 0,
            lastX = x, lastY = y, lastProgressAt = current }
        state.pee = task
        sayPee(actor, peeStartTopic(actor, task, hour))
        maybePeeReaction(actor, hour)
    end
    if current - task.startedAt > 45000 then
        Needs.cancel(actor, "bathroom_route_timeout")
        state.nextPeeRetryAt = current + 30000
        return false, "bathroom_route_timeout"
    end
    local x, y = U().position(actor)
    if x and task.lastX and (x - task.lastX)^2 + (y - task.lastY)^2 > 0.16 then
        task.lastX, task.lastY, task.lastProgressAt = x, y, current
    elseif current - (task.lastProgressAt or current) > 6000 then
        if task.toilet then
            task.toilet = nil
            task.square = not indoorsOnly and outdoorTarget(actor, player, true) or nil
            task.startedAt = current
            task.lastProgressAt = current
            if SC.Navigation then SC.Navigation.cancel(actor, "toilet_route_stalled") end
            if not task.square then return giveUp("bathroom_route_stalled") end
        else
            Needs.cancel(actor, "bathroom_route_stalled")
            state.nextPeeRetryAt = current + 30000
            return false, "bathroom_route_stalled"
        end
    end
    local arrived, status
    if task.toilet then
        arrived = task.sits
            and U().directInteractionAccess(actor, task.toilet.object) == true
            or not task.sits and U().sameSquare(actor, task.toilet.targets[1])
        if not arrived and SC.Navigation then
            local accepted
            accepted, status = SC.Navigation.requestAny(actor, task.toilet.targets,
                "walk", { action = "move_to_water_source",
                    object = task.toilet.object,
                    arrivalDistance = task.sits and 0.6 or 0.15,
                    requireSameSquare = not task.sits })
            if not accepted then status = nil end
        end
    else
        arrived = U().sameSquare(actor, task.square)
        if not arrived and SC.Navigation then
            local accepted
            accepted, status = SC.Navigation.request(actor, task.square, "walk",
                { action = "move_to_water_source", arrivalDistance = 0.5 })
            if not accepted then status = nil end
        end
    end
    if arrived ~= true then
        if task.toilet and status == "arrived" and task.sits then
            task.toilet = nil
            task.square = not indoorsOnly and outdoorTarget(actor, player, true) or nil
            task.startedAt = current
            task.lastProgressAt = current
            if task.square then return true, "bathroom_spot_changed" end
            return giveUp("toilet_seat_unreachable")
        end
        if status == nil then
            Needs.cancel(actor, "bathroom_route_failed")
            state.nextPeeRetryAt = current + 30000
            return false, "bathroom_route_failed"
        end
        return true, "approaching_bathroom_spot"
    end
    if task.toilet and not task.clothesReady then
        task.clothingSquare=U().squareOf(actor)
        task.phase="undressing"
        local ready,why=toiletClothes(actor,state,task)
        if ready==false then
            state.nextPeeRetryAt=current+30000
            Needs.cancel(actor,why); return true,why
        end
        if ready==nil then return true,"removing_lower_clothing" end
        task.phase,task.clothesReady=nil,true
    end
    if task.toilet and task.sits then
        local accepted, reason = U().move(actor, "walk", {
            action = "sit", object = task.toilet.object,
        })
        if not accepted then
            Needs.cancel(actor, "toilet_seat_rejected")
            state.nextPeeRetryAt = current + 30000
            return false, reason or "toilet_seat_rejected"
        end
        task.phase, task.seatingAt = "seating", current
        return true, "taking_toilet_seat"
    end
    local action = peeAction(actor, task)
    local accepted, reason = U().move(actor, "walk", {
        action = action, object = task.toilet and task.toilet.object or nil,
        durationMs = 6000,
    })
    if not accepted then
        Needs.cancel(actor, "bathroom_animation_rejected")
        state.nextPeeRetryAt = current + 30000
        return false, reason or "bathroom_animation_rejected"
    end
    task.phase = "animating"
    task.visualToken=SC.NativeActions and SC.NativeActions.visualToken
        and SC.NativeActions.visualToken(actor,action) or nil
    -- Make the effect UI available when the action starts; the render-tick
    -- hook also retries if the interface is still initializing.
    if SC.HygieneEffects and type(SC.HygieneEffects.ensureOverlay) == "function" then
        pcall(SC.HygieneEffects.ensureOverlay)
    end
    startPeeSound(actor)
    return true, "bathroom_break"
end

local function stateFor(actor, runtime)
    local root = U().actorState(actor, runtime)
    root.needs = root.needs or {}
    states[actor] = root.needs
    runtimes[actor] = root
    return root.needs
end

local NEED_ORDER = { "thirst", "hunger", "fatigue" }
local SEVERITY_NAME = { "noted", "serious", "urgent" }

local function thresholds(kind)
    if kind == "hunger" then
        return U().config("needsHungerThreshold"),
            U().config("needsHungerSerious"),
            U().config("needsHungerEmergency")
    end
    if kind == "thirst" then
        return U().config("needsThirstThreshold"),
            U().config("needsThirstSerious"),
            U().config("needsThirstEmergency")
    end
    return U().config("needsFatigueThreshold"),
        U().config("needsFatigueSerious"),
        U().config("needsFatigueEmergency")
end

local function severity(kind, value)
    local noted, serious, urgent = thresholds(kind)
    value = tonumber(value) or 0
    if value >= urgent then return 3 end
    if value >= serious then return 2 end
    if value >= noted then return 1 end
    return 0
end

local function unsafeForSpeech(runtime)
    local root = type(runtime) == "table" and runtime or {}
    local snapshot = type(root.senses) == "table" and root.senses.current or root.snapshot
    snapshot = type(snapshot) == "table" and snapshot or {}
    return (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) >= 1.5
end

-- Needs narration is a state observer only. It never changes the native stat,
-- the action choice, or the relationship stress domain.
function Needs.narrate(actor, runtime, current, supplied)
    if actor == nil then return false, "needs_speech_invalid_actor" end
    local state = stateFor(actor, runtime)
    state.speech = type(state.speech) == "table" and state.speech
        or { levels = {}, pending = {}, lastAt = -math.huge }
    local speech = state.speech
    speech.levels = type(speech.levels) == "table" and speech.levels or {}
    speech.pending = type(speech.pending) == "table" and speech.pending or {}
    supplied = type(supplied) == "table" and supplied or {}
    local values = {
        hunger = supplied.hunger ~= nil and supplied.hunger
            or U().characterStatValue(actor, "HUNGER", state.hunger or 0),
        thirst = supplied.thirst ~= nil and supplied.thirst
            or U().characterStatValue(actor, "THIRST", state.thirst or 0),
        fatigue = supplied.fatigue ~= nil and supplied.fatigue
            or U().characterStatValue(actor, "FATIGUE", state.fatigue or 0),
    }
    for _, kind in ipairs(NEED_ORDER) do
        local level = severity(kind, values[kind])
        local previous = speech.levels[kind]
        if previous == nil then
            speech.levels[kind] = level
        else
            if level > previous and level > 0 then
                speech.pending[kind] = math.max(level,
                    tonumber(speech.pending[kind]) or 0)
            elseif level < previous then
                speech.pending[kind] = nil
            end
            speech.levels[kind] = level
        end
    end
    if select(1, U().call(actor, "isAsleep")) == true then return false, "needs_speech_asleep" end
    if unsafeForSpeech(runtime) then return false, "needs_speech_unsafe" end
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then
        return false, "needs_speech_dialogue_unavailable"
    end
    current = tonumber(current) or U().nowMs()
    if current - (tonumber(speech.lastAt) or -math.huge)
        < (U().config("needsSpeechActorCooldownMs")) then
        return false, "needs_speech_cooldown"
    end
    if type(SC.Dialogue.lastSpokenAt) == "function"
        and current - SC.Dialogue.lastSpokenAt(actor)
            < (U().config("needsSpeechQuietMs")) then
        return false, "needs_speech_quiet"
    end
    local selectedKind, selectedLevel
    for _, kind in ipairs(NEED_ORDER) do
        local pending = tonumber(speech.pending[kind]) or 0
        if pending > 0 and (selectedLevel == nil or pending > selectedLevel) then
            selectedKind, selectedLevel = kind, pending
        end
    end
    if not selectedKind then return false, "needs_speech_no_transition" end
    local topic = "need." .. selectedKind .. "." .. SEVERITY_NAME[selectedLevel]
    local spoken, line = SC.Dialogue.say(actor, topic, nil, nil, {
        recentLimit = 4,
        salt = tostring(current) .. ":" .. selectedKind .. ":" .. tostring(selectedLevel),
    })
    if spoken == true then
        speech.pending[selectedKind] = nil
        speech.lastAt = current
        return true, topic, line
    end
    return false, line or "needs_speech_rejected"
end

local function enumValue(name)
    if CharacterStat == nil then return nil end
    local ok, value = pcall(function() return CharacterStat[name] end)
    return ok and value or nil
end

local function setStat(actor, name, value)
    local stats, statsOk = U().call(actor, "getStats")
    local stat = enumValue(name)
    if not statsOk or not stats or stat == nil then return false end
    value = U().clamp(tonumber(value) or 0, 0, 1)
    local result, called = U().call(stats, "set", stat, value)
    if not called or result == false then return false end
    local after, afterOk = U().call(stats, "get", stat)
    return afterOk and type(after) == "number" and math.abs(after - value) <= 0.001
end

-- IsoGameCharacter.calculateStats only advances awake hunger and thirst for
-- IsoPlayer.getInstance() in single player. A bridge companion runs that
-- generic update but is deliberately not the local player, so supply the
-- missing native stat growth from elapsed game time. Vanilla's per-tick rate
-- divided by GameTime's per-tick world-hour advance is 3600.
local function hourlyNeedGain(actor, statName)
    local asleep = select(1, U().call(actor, "isAsleep")) == true
    if statName == "HUNGER" and not asleep and MoodleType
        and MoodleType.FOOD_EATEN then
        local moodles = select(1, U().call(actor, "getMoodles"))
        local fedLevel = select(1, U().call(moodles,
            "getMoodleLevel", MoodleType.FOOD_EATEN))
        fedLevel = tonumber(fedLevel) or 0
        if fedLevel > 0 then return 0 end
    end
    local key = statName == "HUNGER"
        and (asleep and "HungerIncreaseWhileAsleep" or "HungerIncrease")
        or (asleep and "ThirstSleepingIncrease" or "ThirstIncrease")
    local fallback = statName == "HUNGER"
        and (asleep and 0.0000010 or 0.0000096)
        or (asleep and 0.0000010 or 0.0000080)
    local globals = type(ZomboidGlobals) == "table" and ZomboidGlobals or nil
    local base = tonumber(globals and globals[key]) or fallback
    local sandbox = SandboxOptions and SandboxOptions.instance
    local sandboxRate = select(1, U().call(sandbox,
        "getStatsDecreaseMultiplier"))
    sandboxRate = tonumber(sandboxRate) or 1
    local actorMethod = statName == "HUNGER"
        and "getHungerMultiplier" or "getThirstMultiplier"
    local actorRate = select(1, U().call(actor, actorMethod))
    actorRate = tonumber(actorRate) or 1
    return math.max(0, base * 3600 * sandboxRate * actorRate)
end

local function compensatePositiveDelta(actor, state, field, statName,
    currentValue, elapsedHours)
    local previous = state[field]
    if type(previous) ~= "number" then
        state[field] = currentValue
        return currentValue
    end
    local delta = currentValue - previous
    local limit = U().config("needsNaturalDeltaLimit")
    if delta >= 0 and delta <= limit then
        local nativeOrGameTimeDelta = math.max(delta,
            hourlyNeedGain(actor, statName) * elapsedHours)
        local multiplier = U().clamp(U().config("needsRateMultiplier"), 0, 2)
        local adjusted = U().clamp(previous + nativeOrGameTimeDelta * multiplier, 0, 1)
        if adjusted ~= currentValue and setStat(actor, statName, adjusted) then
            currentValue = adjusted
        end
    end
    -- Negative deltas are native food/drink effects and remain fully applied.
    state[field] = currentValue
    return currentValue
end

function Needs.updateRates(actor, runtime, current)
    if not actor then return false, "invalid_actor" end
    local state = stateFor(actor, runtime)
    current = current or U().nowMs()
    local sampleMs = U().config("needsRateSampleMs")
    if current < (state.nextRateSampleAt or 0) then return true, "needs_rate_deferred" end
    state.nextRateSampleAt = current + sampleMs
    local hour = worldHour()
    local elapsedHours = hour and state.sampledWorldHour
        and math.max(0, math.min(24, hour - state.sampledWorldHour)) or 0
    state.sampledWorldHour = hour
    local hunger = U().characterStatValue(actor, "HUNGER", 0)
    local thirst = U().characterStatValue(actor, "THIRST", 0)
    local fatigue = U().characterStatValue(actor, "FATIGUE", 0)
    hunger = compensatePositiveDelta(actor, state, "sampledHunger", "HUNGER",
        hunger, elapsedHours)
    thirst = compensatePositiveDelta(actor, state, "sampledThirst", "THIRST",
        thirst, elapsedHours)
    state.hunger, state.thirst, state.fatigue = hunger, thirst, fatigue
    Needs.narrate(actor, runtime, current, {
        hunger = hunger, thirst = thirst, fatigue = fatigue,
    })
    return true, "needs_rate_updated"
end

function Needs.assess(actor, runtime)
    local state = stateFor(actor, runtime)
    local active = false
    local actionFinished = false
    if SC.NativeActions and type(SC.NativeActions.needsStatus) == "function" then
        local ok, value, kind = pcall(SC.NativeActions.needsStatus, actor)
        active = ok and value == true
        if ok and value ~= true and kind ~= nil
            and type(SC.NativeActions.finishNeeds) == "function" then
            SC.Call.checked("needs", "finish-needs-action", SC.NativeActions.finishNeeds, actor)
            actionFinished = true
        end
    end
    if actionFinished then state.nextRateSampleAt = 0;state.routineWork,state.foodPending=nil,nil end
    local sampled = not actionFinished and state.nextRateSampleAt ~= nil
        and type(state.hunger) == "number" and type(state.thirst) == "number"
        and type(state.fatigue) == "number"
    local hunger, thirst, fatigue
    if sampled then
        hunger, thirst, fatigue = state.hunger, state.thirst, state.fatigue
    else
        hunger = U().characterStatValue(actor, "HUNGER", state.hunger or 0)
        thirst = U().characterStatValue(actor, "THIRST", state.thirst or 0)
        fatigue = U().characterStatValue(actor, "FATIGUE", state.fatigue or 0)
        state.hunger, state.thirst, state.fatigue = hunger, thirst, fatigue
    end
    -- A camp meal is one needs episode, even when it takes several small
    -- foods. Do not release duty after the first bite drops below the 70%
    -- admission threshold. Orders/travel still own whether eating is allowed.
    local hungerThreshold = U().config("needsHungerThreshold")
    local hungerUrgent = hunger >= U().config("needsHungerEmergency")
    if not hungerUrgent then state.lastStarvingReportAt = nil end
    local commands = needsCommands(actor)
    local atBase = commands.order == "base_duty" and not commands.expeditionMember
        and not commands.expeditionMoving and SC.BaseLife
        and type(SC.BaseLife.isInside) == "function" and SC.BaseLife.isInside(actor) == true
    if not atBase or hunger < 0.30 then state.baseMeal = nil
    elseif hunger >= hungerThreshold then state.baseMeal = true end
    local hour = worldHour()
    local peeDueAt = peeSchedule(actor, hour)
    local inVehicle = select(1, U().call(actor, "getVehicle")) ~= nil
    local hungry = hunger >= hungerThreshold or state.baseMeal == true
    return {
        hunger = hunger,
        thirst = thirst,
        fatigue = fatigue,
        mealInProgress = state.baseMeal == true,
        supplyMissing = (state.hungerSupplyMissing == true and (hunger >= hungerThreshold or state.baseMeal == true))
            or (state.thirstSupplyMissing == true and thirst >= (U().config("needsThirstThreshold"))),
        hungry = hungry,
        tinReturnDue = Tins.returnDue(actor,state,inVehicle,hungry,
            thirst >= U().config("needsThirstEmergency")),
        thirsty = thirst >= (U().config("needsThirstThreshold")),
        emergency = hungerUrgent or thirst >= (U().config("needsThirstEmergency")),
        hungerEmergency = hungerUrgent,
        thirstEmergency = thirst >= (U().config("needsThirstEmergency")),
        exhausted = fatigue >= (U().config("needsFatigueEmergency")),
        active = active or state.pee ~= nil,
        peeDue = hour ~= nil and peeDueAt ~= nil and hour >= peeDueAt
            and not inVehicle,
        peeOverdue = hour ~= nil and peeDueAt ~= nil and hour >= peeDueAt + 2,
    }
end

local function inventoryList(container)
    local items, okay = U().call(container, "getItems")
    if not okay and type(container) == "table" then return container.items or container end
    return items
end

local function walkInventory(container, limit, callback, visited)
    if not container or limit.remaining <= 0 then return end
    visited = visited or setmetatable({}, { __mode = "k" })
    if visited[container] then return end
    visited[container] = true
    local items = inventoryList(container)
    U().each(items, limit.remaining, function(item)
        limit.remaining = limit.remaining - 1
        if callback(item) == false or limit.remaining <= 0 then return false end
        local nested, nestedOk = U().call(item, "getInventory")
        if nestedOk and nested then walkInventory(nested, limit, callback, visited) end
        return limit.remaining > 0
    end)
end

local function unsafeFood(item, allowInedible)
    local rotten, rottenOk = U().call(item, "isRotten")
    local burnt, burntOk = U().call(item, "isBurnt")
    local dangerous, dangerousOk = U().call(item, "isbDangerousUncooked")
    local cooked, cookedOk = U().call(item, "isCooked")
    local poison, poisonOk = U().call(item, "getPoisonPower")
    local script, scriptOk, cantEat, cantEatOk
    if not allowInedible then
        script, scriptOk = U().call(item, "getScriptItem")
        cantEat, cantEatOk = U().call(script, "isCantEat")
    end
    if rottenOk and rotten then return true end
    if burntOk and burnt then return true end
    if dangerousOk and dangerous and (not cookedOk or cooked ~= true) then return true end
    if poisonOk and tonumber(poison) and tonumber(poison) > 0 then return true end
    if scriptOk and script and cantEatOk and cantEat then return true end
    return false
end

local function isSafeFood(item, allowInedible)
    -- A named Search can collect a medicinal ingredient that is not a meal.
    -- Its condition still matters, and it remains ineligible for consumption.
    if allowInedible == true then return item ~= nil and not unsafeFood(item, true) end
    if not U().instanceOf(item, "Food") and not U().hasMethod(item, "getHungerChange") then
        return false
    end
    local change, changeOk = U().call(item, "getHungerChange")
    return changeOk and type(change) == "number" and change < -0.001 and not unsafeFood(item)
end

-- Native metadata, rather than translated names, also covers modded food.
-- isFresh alone includes indefinitely shelf-stable foods in Build 42.
function Needs.foodTier(item)
    if not isSafeFood(item) then return nil end
    local spice=select(1,U().call(item,"isSpice"))==true
    local foodType=string.lower(tostring(select(1,U().call(item,"getFoodType")) or ""))
    if spice or foodType=="insect" or foodType=="worm" or foodType=="vermin"
        or foodType=="condiment" or foodType=="spice" then return 3 end
    local offAge=select(1,U().call(item,"getOffAge"))
    offAge=tonumber(offAge)
    local fresh=select(1,U().call(item,"isFresh"))==true
    return fresh and offAge and offAge<1000000000 and 1 or 2
end

local function hungerEmergency(assessment)
    return assessment.hungerEmergency==true
        or (tonumber(assessment.hunger) or 0)>=(U().config("needsHungerEmergency"))
end

local function thirstEmergency(assessment)
    return assessment.thirstEmergency==true
        or (tonumber(assessment.thirst) or 0)>=(U().config("needsThirstEmergency"))
end

local function fluidConstant(name)
    if Fluid == nil then return nil end
    local ok, value = pcall(function() return Fluid[name] end)
    return ok and value or nil
end

local function isSafeWaterItem(item)
    if SC.CleaningSupplies and SC.CleaningSupplies.containsCleaner(item) then return false end
    local fluid, fluidOk = U().call(item, "getFluidContainer")
    if not fluidOk or not fluid then return false end
    local empty, emptyOk = U().call(fluid, "isEmpty")
    if emptyOk and empty then return false end
    local canEmpty, canEmptyOk = U().call(fluid, "canPlayerEmpty")
    if canEmptyOk and canEmpty ~= true then return false end
    local capacity, capacityOk = U().call(fluid, "getCapacity")
    if capacityOk and tonumber(capacity) and tonumber(capacity) > 3 then return false end
    local poisonous, poisonousOk = U().call(fluid, "isPoisonous")
    local taintedStatus, taintedStatusOk = U().call(fluid, "isTainted")
    if poisonousOk and poisonous then return false end
    if taintedStatusOk and taintedStatus then return false end
    local tainted = fluidConstant("TaintedWater")
    local water = fluidConstant("Water")
    if tainted then
        local contains, containsOk = U().call(fluid, "contains", tainted)
        if containsOk and contains then return false end
    end
    -- isFilledWithCleanWater is a source configuration flag in Build 42,
    -- not a test of the liquid already inside a carried bottle.
    local waterOnly, waterOnlyOk = U().call(fluid, "isWaterOnlySource")
    if waterOnlyOk then return waterOnly == true end
    if water then
        local contains, containsOk = U().call(fluid, "contains", water)
        if containsOk then return contains == true end
    end
    local source, sourceOk = U().call(item, "isWaterSource")
    return sourceOk and source == true
end

function Needs.isSafeFoodItem(item, allowInedible)
    return isSafeFood(item, allowInedible)
end

function Needs.isSafeWaterItem(item)
    return isSafeWaterItem(item)
end

local function consumableFor(actor, predicate)
    return function(item)
        if SC.PersonalItems and SC.PersonalItems.isProtected(item, actor, "needs_consume") then return false end
        return predicate(item)
    end
end

local function carriedFoodFor(actor, emergency, rejected, current)
    return consumableFor(actor, function(item)
        if rejected and current < (rejected[item] or 0) then return false end
        local tier = Needs.foodTier(item)
        return tier ~= nil and (tier < 3 or emergency)
    end)
end

local function carriedScore(item, water)
    if water then
        local fluid = select(1, U().call(item, "getFluidContainer"))
        local amount = select(1, U().call(fluid, "getAmount"))
        return -Needs.drinkingContainerWeight(item), tonumber(amount) or 0
    end
    local change = select(1, U().call(item, "getHungerChange"))
    return (4 - (Needs.foodTier(item) or 3)) * 1000 + math.min(1, math.abs(tonumber(change) or 0)), 0
end

local function frameFor(container, parent, slot)
    local items = inventoryList(container)
    return { container = container, items = items, size = U().listSize(items),
        index = 0, parent = parent, slot = slot }
end

local function frameUnchanged(frame)
    local items = inventoryList(frame.container)
    return items == frame.items and U().listSize(items) == frame.size
        and (frame.index == 0 or U().listGet(items, frame.index - 1) == frame.last)
end

local function candidateCarried(item, frame, slot)
    if U().listGet(inventoryList(frame.container), slot) ~= item then return false end
    while frame.parent do
        local parent = frame.parent
        local bag = U().listGet(inventoryList(parent.container), frame.slot)
        if select(1, U().call(bag, "getInventory")) ~= frame.container then return false end
        frame = parent
    end
    return true
end

local function scanResult(scans, key, scan, predicate)
    if scan.best then
        local okay, eligible = pcall(predicate, scan.best)
        if not okay or not eligible then
            scans[key] = nil
            return nil, true
        end
    end
    return scan.best, false
end

-- Keep the cursor and the best item across pulses. Availability and selection
-- share the result. Large inventories get a short cache after a complete pass
-- so a preferred-food or water-source search can also make progress.
local function firstInventoryItem(actor, key, predicate, classify)
    local inventory = U().inventory(actor)
    if not inventory then return nil, false end
    local state = states[actor] or stateFor(actor)
    state.carriedScans = state.carriedScans or {}
    local scans = state.carriedScans
    local index = SC.InventoryIndex
    local version = index and index.version and index.version(actor)
    local now = U().nowMs()
    local scan = scans[key]
    if scan and (scan.root.container ~= inventory or scan.version ~= version
        or not frameUnchanged(scan.root)
        or scan.expires and (now >= scan.expires or now < scan.finishedAt)
        or scan.best and not candidateCarried(scan.best, scan.bestFrame, scan.bestSlot)) then
        scan = nil
    end
    if scan and scan.extra then
        for _, entry in pairs(scan.extra) do
            if not candidateCarried(entry.item, entry.frame, entry.slot) then scan = nil break end
        end
    end
    if scan then
        for i = 2, #scan.stack do
            if not frameUnchanged(scan.stack[i]) then scan = nil break end
        end
    end
    if not scan then
        local root = frameFor(inventory)
        scan = { root = root, stack = { root }, seen = { [inventory] = true }, version = version }
        scans[key] = scan
    end
    if scan.expires then
        local item, pending = scanResult(scans, key, scan, predicate)
        return item, pending, scan.extra
    end
    local budget = 256
    local clock=(classify or key=="restingFood") and SC.Performance and SC.Performance.preciseNowMs
    local deadline=clock and clock()+0.75
    if clock and SC.Performance.remainingBudgetMs then
        local remaining=SC.Performance.remainingBudgetMs()
        if remaining and remaining<=0 then return nil,true end
        if remaining then deadline=math.min(deadline,clock()+remaining) end
    end
    while #scan.stack > 0 do
        local frame = scan.stack[#scan.stack]
        if frame.index >= frame.size then
            scan.stack[#scan.stack] = nil
        elseif budget == 0 or deadline and budget<256 and clock()>=deadline then
            scan.yielded = true
            return nil, true
        else
            local slot = frame.index
            local item = U().listGet(frame.items, slot)
            frame.index, frame.last = slot + 1, item
            budget = budget - 1
            if item then
                local okay, eligible = pcall(predicate, item)
                if okay and eligible then
                    local score, amount = carriedScore(item, key == "water")
                    if not scan.score or score > scan.score or score == scan.score and amount > scan.amount then
                        scan.best, scan.score, scan.amount = item, score, amount
                        scan.bestFrame, scan.bestSlot = frame, slot
                    end
                elseif classify then
                    local kind, alternate = classify(item)
                    if kind then
                        scan.extra = scan.extra or {}
                        if not scan.extra[kind] or alternate and not scan.extra[alternate] then
                            local entry = { item = item, frame = frame, slot = slot }
                            scan.extra[kind] = scan.extra[kind] or entry
                            if alternate then scan.extra[alternate] = scan.extra[alternate] or entry end
                        end
                    end
                end
                local nested = select(1, U().call(item, "getInventory"))
                if nested and not scan.seen[nested] then
                    scan.seen[nested] = true
                    scan.stack[#scan.stack + 1] = frameFor(nested, frame, slot)
                end
            end
        end
    end
    if scan.yielded or classify then
        scan.finishedAt, scan.expires, scan.seen = now, now + 2000, nil
        local item, pending = scanResult(scans, key, scan, predicate)
        return item, pending, scan.extra
    end
    scans[key] = nil
    return scan.best, false
end

function Needs.carriedSuppliesAvailable(actor, assessment)
    assessment = type(assessment) == "table" and assessment or {}
    local water, waterPending, food, foodPending
    if assessment.thirsty == true then
        water, waterPending = firstInventoryItem(actor, "water", consumableFor(actor, isSafeWaterItem))
    end
    if water then return true end
    if assessment.hungry == true then
        local emergency = hungerEmergency(assessment)
        food, foodPending = firstInventoryItem(actor, emergency and "emergency_food" or "food",
            carriedFoodFor(actor, emergency))
    end
    if food then return true end
    if waterPending or foodPending then return nil, "carried_supply_scan_pending" end
    return false
end

local function nativeNeedsActive(actor, state)
    if not SC.NativeActions or type(SC.NativeActions.needsStatus) ~= "function" then return false end
    local active, kind = SC.NativeActions.needsStatus(actor)
    if active then return true, kind end
    if type(SC.NativeActions.finishNeeds) == "function" then
        SC.NativeActions.finishNeeds(actor)
        if kind ~= nil and state then state.nextRateSampleAt = 0;state.routineWork,state.foodPending=nil,nil end
    end
    return false
end

local function eat(actor, item, hunger, restingMeal)
    local change, changeOk = U().call(item, "getHungerChange")
    local reduction = changeOk and math.abs(tonumber(change) or 0) or 0
    if reduction <= 0 then return false, "food_has_no_hunger_reduction" end
    local desired = math.max(0.1, hunger - 0.25)
    local percentage = U().clamp(desired / reduction, 0.25, 1)
    return U().move(actor, "walk", {
        action = "eat_food",
        item = item,
        percentage = percentage,
        restingMeal = restingMeal,
        transactional = true,
    })
end

-- A helper can hold the patient while the action is on the helper's queue.
-- First aid queued in the health panel can also outlive the panel itself.
local drinkItem
local function beingTreated(actor)
    local medical = SC.Medical
    return medical and (medical.treatmentHolder and medical.treatmentHolder(actor) ~= nil
        or medical.playerSelfCareActive and medical.playerSelfCareActive(actor))
end

-- A posted patient may eat a ready meal already in their inventory. Never
-- enter the normal supply, tin, water or travel paths from this decision.
function Needs.interruptRestMeal(actor)
    local state = states[actor]
    local meal = state and state.restingMeal
    if meal and SC.NativeActions.cancelNeeds(actor, "resting_meal_interrupted", meal) then
        state.restingMeal = nil
    end
end

function Needs.restingMeal(actor, runtime, needs, snapshot, medical, commands)
    local state = stateFor(actor, runtime)
    if not snapshot.valid or (snapshot.immediateCount or 0) > 0 or (snapshot.pressure or 0) >= 1.5
        or (snapshot.closeThreatCount or 0) > 0 or (snapshot.threatCount or 0) > 0
        or snapshot.humanThreat and snapshot.humanThreat.visible
        or medical.needsBandage or (medical.bleedingCount or 0) > 0
        or state.restingMeal and beingTreated(actor) then
        Needs.interruptRestMeal(actor)
        return
    end
    if not needs or needs.active then return end
    state.restingMeal = nil
    local now = U().nowMs()
    if not (needs.hungry or needs.thirsty) or commands.order ~= "stay" or not commands.recruited
        or now < (state.nextRestMealAt or 0) then return end
    state.nextRestMealAt = now + 2000
    local entry, serial = SC.Registry.byId(U().idOf(actor)), commands.commandSerial
    if not entry or not SC.Rescue.fullRecruit(entry) or not SC.Commands.patientAtRest(actor, entry) then return end
    if beingTreated(actor) then return end
    local food = carriedFoodFor(actor, false, state.foodRejected, now)
    local function edible(item)
        return food(item) and not U().call(item, "getRequireInHandOrInventory")
            and not U().call(item, "isTaintedWater")
    end
    local ready, item, pending = consumableFor(actor, isSafeWaterItem)
    local drinking = needs.thirsty == true
    if drinking then item, pending = firstInventoryItem(actor, "water", ready) end
    -- Without carried water a thirsty patient can still eat.
    if not item and not pending and needs.hungry then
        drinking, ready = false, edible
        item, pending = firstInventoryItem(actor, "restingFood", ready)
    end
    if pending then state.nextRestMealAt = now + 250 end
    if not item then return end
    local meal = {}
    meal.valid = function(candidate)
        local live = SC.Commands.peekExisting(actor)
        return candidate == item and state.restingMeal == meal and live and live.commandSerial == serial
            and SC.Rescue.fullRecruit(entry) and SC.Commands.patientAtRest(actor, entry)
            and not beingTreated(actor) and ready(item)
    end
    meal.consumed = function(name, relief, interrupted)
        if SC.PatientCare and SC.PatientCare.meal then
            SC.Call.checked("needs", "patient-meal", SC.PatientCare.meal, actor, name, relief, interrupted)
        end
    end
    state.restingMeal = meal
    local started
    if drinking then started = drinkItem(actor, item, needs.thirst, meal)
    else started = eat(actor, item, needs.hunger, meal) end
    if not started then state.restingMeal = nil end
end

drinkItem = function(actor, item, thirst, restingMeal)
    local fluid, fluidOk = U().call(item, "getFluidContainer")
    local amount, amountOk
    if fluidOk and fluid then amount, amountOk = U().call(fluid, "getAmount") end
    local availableUses = amountOk and math.max(1, math.floor((tonumber(amount) or 0) / 0.12)) or 1
    local uses = math.min(availableUses, math.max(1, math.ceil(thirst * 10)))
    return U().move(actor, "walk", {
        action = "drink_item",
        item = item,
        uses = uses,
        restingMeal = restingMeal,
        transactional = true,
    })
end

local function validWaterSource(object)
    if not U().squareOf(object) then return false end
    local has, hasOk = U().call(object, "hasFluid")
    local amount, amountOk = U().call(object, "getFluidAmount")
    local tainted, taintedOk = U().call(object, "isTaintedWater")
    return hasOk and has == true and amountOk
        and (amount ~= nil and tonumber(tostring(amount)) or 0) > 0.05
        and (not taintedOk or tainted ~= true)
end

-- Refilling is narrower than drinking directly from an object: an uncertain
-- source must never turn a companion's safe carried water into a mixture.
local function cleanRefillSource(object)
    if not validWaterSource(object) then return false end
    local tainted, known = U().call(object, "isTaintedWater")
    if not known or tainted ~= false then return false end
    local fluid, fluidOk = U().call(object, "getFluidContainer")
    if fluidOk and fluid then
        local poisoned = select(1, U().call(fluid, "isPoisonous"))
        local dirty = select(1, U().call(fluid, "isTainted"))
        if poisoned == true or dirty == true then return false end
        local waterOnly, waterOnlyOk = U().call(fluid, "isWaterOnlySource")
        if waterOnlyOk and waterOnly ~= true then return false end
        if not waterOnlyOk then
            local clean, cleanOk = U().call(fluid, "isFilledWithCleanWater")
            if cleanOk and clean ~= true then return false end
        end
    end
    return true
end

local function containerLevel(item)
    local fluid, okay = U().call(item, "getFluidContainer")
    if not okay or not fluid then return nil end
    local amount = tonumber(tostring(select(1, U().call(fluid, "getAmount"))))
    local capacity = tonumber(tostring(select(1, U().call(fluid, "getCapacity"))))
    if not amount or not capacity or capacity <= 0 or capacity > 3
        or amount < 0 then return nil end
    -- A borrowed farm vessel belongs to its chore, including while empty.
    -- Refilling the milk bucket for hydration would interrupt its approach
    -- and change the exact loan before the native milking action can start.
    if SC.FarmWork and type(SC.FarmWork.isItemProtected)=="function"
        and SC.FarmWork.isItemProtected(item) then return nil end
    local canEmpty, canEmptyOk = U().call(fluid, "canPlayerEmpty")
    if canEmptyOk and canEmpty ~= true then return nil end
    local locked = select(1, U().call(fluid, "isInputLocked"))
    local poison = select(1, U().call(fluid, "isPoisonous"))
    if locked == true or poison == true then return nil end
    local water = fluidConstant("Water")
    if water then
        local allowed, checked = U().call(fluid, "canAddFluid", water)
        if checked and allowed ~= true then return nil end
    end
    if amount > 0 and not isSafeWaterItem(item) then return nil end
    return amount, capacity
end

local function refillableContainer(item)
    local amount, capacity = containerLevel(item)
    if not amount or capacity - amount < 0.12 then return nil end
    return amount, capacity
end

-- Almost anything hollow can hold water. These engine categories name what the
-- item is for instead, so an empty one is not water gear. Modded vessels with
-- their own category still count.
local NOT_WATER_GEAR={animal=true,appearance=true,cooking=true,firstaid=true,food=true,
    household=true,junk=true,material=true,memento=true}

function Needs.isDrinkingContainer(item)
    local amount,capacity=containerLevel(item)
    if amount==nil or capacity<0.12 then return false end
    -- A saucepan is still a weapon and a hydration pack still a bag, full or not.
    local category=string.lower(tostring((U().call(item,"getCategory"))))
    local display=string.lower(tostring((U().call(item,"getDisplayCategory"))))
    if category=="weapon" or category=="container" or display=="cookingweapon" or display=="bag" then return false end
    return amount>0 or not NOT_WATER_GEAR[display]
end

function Needs.drinkingContainerWeight(item)
    -- Compare the shell, not how much water happens to remain in it.
    local script=U().call(item,"getScriptItem")
    local weight=tonumber((U().call(script,"getWeightEmpty")))
    if not weight or weight<=0 then weight=tonumber((U().call(script,"getActualWeight"))) end
    if not weight or weight~=weight or weight<0 or weight==math.huge then return U().itemWeight(item) end
    return weight
end

local function carriedRefillContainers(actor)
    local rows, due = {}, false
    walkInventory(U().inventory(actor), { remaining = 256 }, function(item)
        local amount, capacity = refillableContainer(item)
        if amount then
            rows[#rows + 1] = item
            if amount / capacity < 0.5 then due = true end
        end
        return true
    end)
    return rows, due
end

local function stillCarried(actor, item)
    local found = false
    walkInventory(U().inventory(actor), { remaining = 256 }, function(candidate)
        if candidate == item then found = true return false end
        return true
    end)
    return found
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
function SC.DecisionCandidateOffers.Needs(context, scores, _, leaderSettled)
    local actor, commands, snapshot = context.actor, context.commands, context.snapshot
    local current, needs = context.current, context.needs
    local threatCount, bleeding, routineNeeds = context.threatCount, context.bleeding, context.routineNeeds
    if commands.recruited and commands.temporaryStay ~= true
        and commands.expeditionMoving ~= true
        -- Stay and Guard own their posts; routine water upkeep must not make
        -- them walk away from an explicit player order.
        and (commands.order == "base_duty" or commands.order == "follow")
        and threatCount == 0 and snapshot.humanThreat == nil
        and not bleeding and not (needs and needs.active)
        and SC.Needs and type(SC.Needs.refillDue) == "function" then
        local home = SC.BaseLife and SC.BaseLife.isInside(actor) == true
        local following = commands.order == "follow"
        if (not following or leaderSettled(context))
            and routineNeeds and SC.Needs.refillDue(actor, current) then
            return "water_refill", scores.water_refill, { mode = home and "home" or "nearby" }
        end
    end
end

function Needs.refillDue(actor, current)
    if not actor then return false end
    local state = states[actor] or stateFor(actor)
    current = current or U().nowMs()
    if state.refillSession then return true end
    if current < (state.refillBlockedUntil or 0) then return false end
    if current < (state.nextRefillInventoryAt or 0) then
        return state.refillInventoryDue == true
    end
    local _, due = carriedRefillContainers(actor)
    state.refillInventoryDue = due
    state.nextRefillInventoryAt = current + 4000
    return due
end

local function clearRefillSearch(state)
    state.refillCandidates, state.refillScan = nil, nil
    state.navigationChoice = nil
end

local function refuseRefill(state, reason)
    state.refillSession = nil
    clearRefillSearch(state)
    state.refillInventoryDue = false
    state.nextRefillInventoryAt = 0
    local sourceFailure = type(reason) == "string"
        and string.sub(reason, 1, 14) == "refill_source_"
    state.refillBlockedUntil = U().nowMs() + (sourceFailure and 30000 or 10000)
    return false, reason
end

local function refillChoices(actor, state, home, scope)
    local utility, now = U(), U().nowMs()
    local ax, ay, az = utility.position(actor)
    if ax == nil then return nil, "refill_position_missing" end
    local function addObjects(square, choices)
        utility.squareObjects(square, function(object)
            local retry = state.refillRetryAt and state.refillRetryAt[object] or 0
            if now >= retry and cleanRefillSource(object) and insideScope(object,scope) then
                choices[#choices + 1] = { id = tostring(object), object = object }
            end
        end, 48)
    end
    if not home then
        if not state.refillCandidates then
            local choices = {}
            for dx = -3, 3 do for dy = -3, 3 do
                if dx * dx + dy * dy <= 9 then
                    local square = utility.gridSquare(
                        math.floor(ax) + dx, math.floor(ay) + dy, math.floor(az))
                    if square then addObjects(square, choices) end
                end
            end end
            state.refillCandidates = choices
        end
    elseif not state.refillCandidates then
        local scan = state.refillScan
        local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
        if not base then return nil, "refill_camp_missing" end
        if not scan or scan.base ~= base then
            local zones = {}
            for _, zone in ipairs(base.zones or {}) do
                if zone.kind == "area" and math.abs((zone.z or 0) - math.floor(az)) <= 1 then
                    zones[#zones + 1] = zone
                end
            end
            table.sort(zones, function(a, b)
                local function distance(zone)
                    local x = math.max(zone.x1, math.min(ax, zone.x2))
                    local y = math.max(zone.y1, math.min(ay, zone.y2))
                    return math.abs((zone.z or 0) - az) * 30
                        + math.abs(x - ax) + math.abs(y - ay)
                end
                return distance(a) < distance(b)
            end)
            local nearby = {}
            for radius = 0, 6 do
                for dx = -radius, radius do for dy = -radius, radius do
                    if math.max(math.abs(dx), math.abs(dy)) == radius then
                        nearby[#nearby + 1] = { dx, dy }
                    end
                end end
            end
            scan = { base = base, zones = zones, zone = 1, offset = 0,
                originX = math.floor(ax), originY = math.floor(ay),
                floor = math.floor(az),
                nearby = nearby, nearbyIndex = 1 }
            state.refillScan = scan
        end
        local choices, scanned = {}, 0
        while scanned < 16 and #choices < 8 do
            local nearby = scan.nearby[scan.nearbyIndex]
            if nearby then
                scan.nearbyIndex, scanned = scan.nearbyIndex + 1, scanned + 1
                local square = utility.gridSquare(scan.originX + nearby[1],
                    scan.originY + nearby[2], scan.floor)
                if square and SC.BaseLife.isInside(square) == true then
                    addObjects(square, choices)
                end
            else
                local zone = scan.zones[scan.zone]
                if not zone then break end
                local width = zone.x2 - zone.x1 + 1
                local total = width * (zone.y2 - zone.y1 + 1)
                if scan.offset >= total then
                    scan.zone, scan.offset = scan.zone + 1, 0
                else
                    local offset = scan.offset
                    scan.offset, scanned = offset + 1, scanned + 1
                    local square = utility.gridSquare(zone.x1 + offset % width,
                        zone.y1 + math.floor(offset / width), zone.z)
                    if square then addObjects(square, choices) end
                end
            end
        end
        if #choices > 0 then state.refillCandidates = choices
        elseif not scan.nearby[scan.nearbyIndex]
            and not scan.zones[scan.zone] then return nil, "refill_source_missing"
        else return nil, "refill_source_scanning" end
    end
    local choices = state.refillCandidates
    if not choices or #choices == 0 then return nil, "refill_source_missing" end
    local available = {}
    for _, choice in ipairs(choices) do
        local retry = state.refillRetryAt and state.refillRetryAt[choice.object] or 0
        if now >= retry and cleanRefillSource(choice.object) then
            available[#available + 1] = choice
        end
    end
    if #available == 0 then
        state.refillCandidates, state.navigationChoice = nil, nil
        if home and state.refillScan
            and (state.refillScan.nearby[state.refillScan.nearbyIndex]
                or state.refillScan.zones[state.refillScan.zone]) then
            return nil, "refill_source_scanning"
        end
        return nil, "refill_source_missing"
    end
    state.refillCandidates = available
    if not SC.Navigation or type(SC.Navigation.selectInteraction) ~= "function" then
        return nil, "refill_navigation_unavailable"
    end
    local selected, reason = SC.Navigation.selectInteraction(actor, state,
        home and "camp_drinking_refill" or "nearby_drinking_refill", available,
        { nodeBudget = home and 1800 or 300, workCampOnly = home,
            maxRouteCost = not home and 4.5 or nil })
    if selected and cleanRefillSource(selected.object) then return selected.object end
    if reason == "pending" or reason == "unknown" then
        return nil, "refill_source_scanning"
    end
    state.refillCandidates, state.navigationChoice = nil, nil
    if home and state.refillScan
        and (state.refillScan.nearby[state.refillScan.nearbyIndex]
            or state.refillScan.zones[state.refillScan.zone]) then
        return nil, "refill_source_scanning"
    end
    return nil, "refill_source_unreachable"
end

function Needs.refill(actor, player, runtime, mode, options)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    local state = stateFor(actor, runtime)
    local allowed,scope=routineContext(actor,player,options)
    if not allowed then Needs.pauseRoutine(actor,"leader_moving");return false,"refill_waiting_for_pause" end
    state.routineWork,state.selectedNeed=true,"refill"
    if scope then mode="nearby" end
    local root = U().actorState(actor, runtime)
    local snapshot = root.senses and root.senses.current or root.snapshot or {}
    if (snapshot.immediateCount or 0) > 0 or (snapshot.pressure or 0) >= 1.5 then
        return refuseRefill(state, "refill_unsafe")
    end
    local active = nativeNeedsActive(actor, state)
    if active then return true, "refilling_water" end
    local session = state.refillSession
    if session and session.phase == "action" then
        local after = select(1, containerLevel(session.item))
        if after and after > (session.before or 0) + 0.02
            and (after == 0 or isSafeWaterItem(session.item)) then
            if session.capacity - after < 0.12 or session.attempts >= 2 then
                session.index, session.attempts = session.index + 1, 0
            else
                session.attempts = session.attempts + 1
            end
        else
            state.refillRetryAt = state.refillRetryAt or setmetatable({}, { __mode = "k" })
            state.refillRetryAt[session.source] = U().nowMs() + 15000
            clearRefillSearch(state)
            session.attempts = session.attempts + 1
            if session.attempts >= 2 then
                session.index, session.attempts = session.index + 1, 0
            end
        end
        session.phase, session.source, session.item = nil, nil, nil
    end
    if not session then
        local items, due = carriedRefillContainers(actor)
        if not due then return refuseRefill(state, "refill_not_needed") end
        session = { items = items, index = 1, attempts = 0 }
        state.refillSession = session
    end
    if session.mode ~= mode then
        clearRefillSearch(state)
        session.mode = mode
    end
    local item, amount, capacity
    while session.index <= #session.items do
        item = session.items[session.index]
        amount, capacity = refillableContainer(item)
        if amount then break end
        session.index, session.attempts = session.index + 1, 0
    end
    if not amount then
        state.refillSession = nil
        clearRefillSearch(state)
        state.refillInventoryDue, state.nextRefillInventoryAt = false, U().nowMs() + 4000
        return true, "water_refill_complete"
    end
    local source, reason = session.source, nil
    if not cleanRefillSource(source) or not insideScope(source,scope) then
        source, reason = refillChoices(actor, state, mode == "home",scope)
        if not source then
            -- Scanning is incremental. Let the normal order run between slices
            -- rather than holding a base worker idle while no source is known.
            if reason == "refill_source_scanning" then return false, reason end
            return refuseRefill(state, reason or "refill_source_missing")
        end
        session.source = source
    end
    local reached, targets, accessReason = U().directInteractionAccess(actor,
        source, { snapshot = snapshot })
    if not reached then
        if accessReason == "no_interaction_targets" then
            state.refillRetryAt = state.refillRetryAt or setmetatable({}, { __mode = "k" })
            state.refillRetryAt[source] = U().nowMs() + 15000
            session.source = nil
            clearRefillSearch(state)
            return true, "refill_source_retry"
        end
        local moving, moveReason = SC.Navigation.requestAny(actor, targets, "walk", {
            action = "move_to_water_refill", object = source,
            snapshot = snapshot, arrivalDistance = 0.35,
            requireSameSquare = true, continuousApproach = true,
            workCampOnly = mode == "home",
        })
        if moving then return true, moveReason end
        state.refillRetryAt = state.refillRetryAt or setmetatable({}, { __mode = "k" })
        state.refillRetryAt[source] = U().nowMs() + 15000
        session.source = nil
        clearRefillSearch(state)
        return false, moveReason or "refill_source_unreachable"
    end
    -- A bag may be exchanged while the worker walks to a sink. Never pass a
    -- remembered bottle from somebody else's inventory to moveItemToRoot.
    if not stillCarried(actor, item) then
        session.index, session.attempts = session.index + 1, 0
        session.source = nil
        return true, "refill_item_no_longer_carried"
    end
    session.item, session.before, session.capacity = item, amount, capacity
    session.phase = "action"
    local started, why = U().move(actor, "walk", {
        action = "refill_drinking_water", item = item, object = source,
        transactional = true,
    })
    if not started then
        session.phase = nil
        state.refillRetryAt = state.refillRetryAt or setmetatable({}, { __mode = "k" })
        state.refillRetryAt[source] = U().nowMs() + 15000
        session.source = nil
        clearRefillSearch(state)
    end
    return started, why or "refilling_water"
end

function Needs.cancelRefill(actor, reason)
    local state = actor and states[actor]
    if not state or not state.refillSession then return true end
    state.refillSession = nil
    clearRefillSearch(state)
    state.refillInventoryDue, state.nextRefillInventoryAt = false, 0
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("needs", "cancel-refill-path", false,
            SC.Navigation.cancel, actor, reason or "water_refill_deferred")
    end
    return true
end

local function campFloorRoute(actor, destination)
    return SC.BaseLife and type(SC.BaseLife.allowsFloorTransit) == "function"
        and SC.BaseLife.allowsFloorTransit(actor, destination,
            { workCampOnly = true }) == true
end

local function findWaterSource(actor, state, scope)
    local utility = U()
    local ax, ay, az = utility.position(scope and scope.origin or actor)
    if not ax then return nil end
    local radius = math.max(1, math.min(18,
        math.floor(utility.config("needsWaterSourceRadius"))))
    if scope then radius=math.min(radius,scope.radius) end
    local budget = math.max(1, math.floor(utility.config("needsWaterSquareBudget")))
    if not state.waterCandidateList then
        state.waterScanPhase = ((state.waterScanPhase or 0) + 1) % 4
    end
    local currentFloor = math.floor(az)
    local current = utility.nowMs()
    local function scanFloor(floor, limit, crossFloor)
        local scanned = 0
        local found = {}
        for distance = 0, radius do
            for dx = -distance, distance do
                for dy = -distance, distance do
                    if scanned >= limit then return found end
                    local edge = math.max(math.abs(dx), math.abs(dy)) == distance
                    local sampled = distance <= 5
                        or ((dx * 17 + dy * 31) % 4) == state.waterScanPhase
                    if edge and sampled then
                        local square = utility.gridSquare(ax + dx, ay + dy, floor)
                        if square then
                            scanned = scanned + 1
                            utility.squareObjects(square, function(object)
                                local retryAt = state.waterRetryAt
                                    and state.waterRetryAt[object] or nil
                                if (not retryAt or current >= retryAt)
                                    and validWaterSource(object) and insideScope(object,scope)
                                    and (not crossFloor
                                        or campFloorRoute(actor, square)) then
                                    found[#found + 1] = {
                                        id = tostring(object), object = object,
                                    }
                                    return false
                                end
                            end, 48)
                        end
                    end
                end
            end
        end
        return found
    end
    if not state.waterCandidateList then
        local candidates = scanFloor(currentFloor, budget, false)
        if #candidates > 0 then state.waterCandidateList = candidates end
    end
    if state.waterCandidateList then
        if SC.Navigation and type(SC.Navigation.selectInteraction) == "function" then
            local selected, reason = SC.Navigation.selectInteraction(actor, state,
                "needs_drinking_water", state.waterCandidateList,
                { nodeBudget = 1200 })
            if selected then
                state.waterCandidateList = nil
                return selected.object
            end
            if reason == "pending" then return nil, "water_route_pending" end
        else
            local first = state.waterCandidateList[1]
            state.waterCandidateList = nil
            return first.object
        end
        state.waterCandidateList = nil
    end
    if scope then return nil end
    local base = SC.BaseLife and type(SC.BaseLife.active) == "function"
        and SC.BaseLife.active() or nil
    if not base or SC.BaseLife.isInside(actor) ~= true then return nil end
    local campFloors = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" and math.abs(zone.z - currentFloor) == 1 then
            campFloors[zone.z] = true
        end
    end
    for _, floor in ipairs({ currentFloor + 1, currentFloor - 1 }) do
        if campFloors[floor] then
            local candidates = scanFloor(floor,
                math.max(60, math.floor(budget / 2)), true)
            if #candidates > 0 then return candidates[1].object end
        end
    end
    return nil
end

local function drinkWorldSource(actor, source, snapshot, state)
    local _, _, actorZ = U().position(actor)
    local _, _, sourceZ = U().position(source)
    local crossFloor = actorZ ~= nil and sourceZ ~= nil
        and math.floor(actorZ) ~= math.floor(sourceZ)
    if crossFloor and not campFloorRoute(state.waterOriginSquare or actor, source) then
        return false, "water_source_floor_unreachable"
    end
    local atSource, targets, accessReason = U().directInteractionAccess(actor,
        source, { snapshot = snapshot })
    if not atSource then
        if accessReason == "no_interaction_targets" then
            return false, accessReason
        end
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            return false, "water_source_navigation_unavailable"
        end
        return SC.Navigation.requestAny(actor, targets, "walk", {
            action = "move_to_water_source",
            object = source,
            snapshot = snapshot,
            arrivalDistance = 0.35,
            requireSameSquare = true,
            continuousApproach = true,
            workCampOnly = crossFloor,
        })
    end
    state.waterSource, state.waterOriginSquare = nil, nil
    return U().move(actor, "walk", {
        action = "drink_source",
        object = source,
        transactional = true,
    })
end

local function fetchFromCamp(actor, key, predicate, snapshot, searchOptions)
    if not SC.Encounter or type(SC.Encounter.takePlayerSupply) ~= "function" then
        return false, "camp_storage_unavailable"
    end
    -- Unreadable markers cannot supply this meal or drink. Camp jobs still
    -- wait for those markers to become readable before declaring a shortage.
    local options={origin=actor,snapshot=snapshot,moveMode="walk",skipUnresolvedMarkedStorage=true}
    if key=="needs_water" then
        local atHome=SC.BaseLife and SC.BaseLife.isInside and SC.BaseLife.isInside(actor)==true
        options.markedOnly=atHome
        options.completeSearch=atHome
        options.campFloors=atHome and not (searchOptions and searchOptions.radius)
        options.preferredCategories={"water"}
    end
    for key,value in pairs(searchOptions or {}) do options[key]=value end
    local status, reason, phase, storage = SC.Encounter.takePlayerSupply(actor, key, predicate, options)
    -- Remember the precise request, including the tool chosen for a tin.
    -- Encounter checks the live reservation again before the next decision.
    local state = states[actor]
    state.mealSupplyKey = key ~= "needs_water" and not options.locateOnly
        and status == "in_progress" and phase ~= "searching" and key or nil
    return status == "taken" or status == "in_progress", reason or status,status,phase,storage
end

local CAN_OPENER, RING_PULL = "OpenCannedFood", "OpenCannedFood2"
local KNIFE = "OpenCannedFoodWithKnifeOrSharpStoneFlake"
local MYSTERY, MYSTERY_KNIFE = "OpenUnlabeledCan", "OpenUnlabeledCanWithKnifeOrSharpStoneFlake"

function Tins.atCamp(actor)
    return SC.BaseLife and SC.BaseLife.isInside and SC.BaseLife.isInside(actor)==true
end

function Tins.returnDue(actor,state,inVehicle,hungry,thirstUrgent)
    local saved=hygieneRecord(actor)
    if not saved or saved.tinLoan==nil then return false end
    if inVehicle or state.tinCandidate or state.tinMeal and (state.tinMeal.finished==nil or hungry)
        or U().nowMs()<(state.tinReturnRetryAt or 0) or not Tins.atCamp(actor) then return false end
    -- A hungry companion may need the opener for the next tin. It goes back
    -- once they have had enough, or the search has found nothing more to eat.
    if not state.tinReturn and (hungry and U().nowMs()>=(state.foodRetryAt or 0)
        or thirstUrgent and state.thirstSupplyMissing~=true) then return false end
    return true
end

function Tins.canReturn(row,container)
    return row and type(row.id)=="string" and SC.BaseLife.storageAcceptsDeposit
        and SC.BaseLife.storageAcceptsDeposit(row,container)==true
end

function Tins.releaseReturn(actor,state,reason)
    local task=state.tinReturn
    if not task then return true end
    local released,why=SC.BaseWork.cancelHabitWithdrawal(actor,task,reason)
    if released~=true then return false,why end
    if task.walkingSince and SC.Navigation and SC.Navigation.cancel then
        SC.Navigation.cancel(actor,reason)
    end
    state.tinReturn=nil
    return true
end

-- A loan ends with a deposit. BaseWork checks access again before it moves
-- the tool. Keep the matching pose alive while Needs waits for that result.
function Needs.ownsTinReturn(actor, owner, name)
    if owner ~= "visual" or name ~= "loot_container" then return false end
    local state = states[actor]
    local task = state and state.tinReturn
    local visual = task and task.storageTransferVisual
    if not visual or task.failure or visual.take ~= false or visual.actor ~= actor
        or not visual.token or not task.container or visual.destination ~= task.container
        or not visual.item or visual.item ~= state.tinTool or not visual.source
        or not visual.storage then return false end
    local native = SC.NativeActions
    if not native or not native.visualToken or native.visualToken(actor, name) ~= visual.token then
        return false
    end
    local data = U().modData(actor)
    if visual.commandSerial ~= (data and data.SC_CommandSerial) then return false end
    local saved = hygieneRecord(actor)
    local loan = saved and saved.tinLoan
    return loan ~= nil and loan.sourceId ~= nil and loan.sourceId == visual.storage.id
        and loan.itemId ~= nil and loan.itemId == U().itemStableId(visual.item, false)
        and U().call(visual.item, "getContainer") == visual.source
        and SC.PersonalItems.ownedBy(visual.item, actor) == true
end

function Tins.returnLoan(actor,state)
    local saved=hygieneRecord(actor)
    local loan=saved and saved.tinLoan
    if not loan then return false end
    local function defer(reason)
        if state.tinReturn then state.tinReturn.failure=reason end
        local released,why=Tins.releaseReturn(actor,state,reason)
        if not released then return true,why end
        state.tinReturnRetryAt,state.tinReturnReason=U().nowMs()+180000,reason
        return false,reason
    end
    if state.tinReturn and state.tinReturn.failure then return defer(state.tinReturn.failure) end
    local item=state.tinTool
    if item and SC.PersonalItems.ownedBy(item,actor)~=true then item=nil end
    if not item then
        local pending
        item,pending=firstInventoryItem(actor,"tin_return",function(candidate)
            return U().itemStableId(candidate,false)==loan.itemId
        end)
        if pending then return true,"tin_loan_scan_pending" end
    end
    if not item then
        local released,why=Tins.releaseReturn(actor,state,"borrowed_supply_missing")
        if not released then return true,why end
        saved.tinLoan,state.tinTool=nil,nil
        return false
    end
    state.tinTool=item
    local row,container,gone=SC.BaseWork.loanShelf(actor,item,loan.sourceId)
    if not row then return defer(gone) end
    loan.sourceId=row.id
    if row.category=="tools" then
        local destination,target,why=SC.BaseWork.returnDestination(actor,row,container,item)
        if not destination then return defer(why) end
        row,container=destination,target
        loan.sourceId=row.id
    end
    local permitted,why=SC.BaseLife.storageAcceptsDeposit(row,container)
    if not permitted then return defer(why or "base_storage_deposits_disabled") end
    local room,roomReason=U().containerHasRoom(container,actor,item)
    if room~=true then return defer(roomReason or "destination_full") end
    if state.tinReturn and state.tinReturn.container~=container then
        local released,reason=Tins.releaseReturn(actor,state,"base_storage_changed")
        if not released then return true,reason end
    end
    local task=state.tinReturn or {container=container}
    state.tinReturn=task
    local arrived=false
    local handled,reason=SC.BaseWork.depositToStorage(actor,task,row,container,item,{
        source=U().call(item,"getContainer"),
        -- Release the walking deadline as soon as the deposit reaches its pose.
        deferCommit=function() arrived=true end,
    })
    if not handled then return defer(reason or "base_supply_return_failed") end
    if reason=="base_supply_returned" then
        local data=U().modData(item)
        if data then data.LF_MealTinLoan=nil end
        saved.tinLoan,state.tinTool,state.tinReturn=nil,nil,nil
    elseif arrived then
        task.walkingSince=nil
    else
        local now=U().nowMs()
        task.walkingSince=task.walkingSince or now
        if now-task.walkingSince>=30000 then return defer("tin_return_timeout") end
    end
    return true,reason
end

function Tins.tool(item,tag)
    return U().itemHasTag(item,tag) and select(1,U().call(item,"isBroken"))~=true
        and (tag~="base:sharpknife" or select(1,U().call(item,"isDull"))~=true)
end

function Tins.kind(item)
    local full=U().itemType(item)
    if full=="Base.DentedCan" or full=="Base.WaterRationCan" then return nil end
    local opening=full=="Base.MysteryCan" and MYSTERY or select(1,U().call(item,"getOpeningRecipe"))
    if opening==CAN_OPENER or opening==RING_PULL or opening==MYSTERY then
        if not unsafeFood(item,true) then return full=="Base.Dogfood" and "dogfood" or opening end
    end
end

-- A closed tin isn't a meal until someone opens it, but it's food to bring along. Never a dented one.
function Needs.isClosedTin(item)
    return not isSafeFood(item) and Tins.kind(item) ~= nil
end

-- The order for taking food: fresh, then lasting and tinned, spices, and last a tin of dog food or without a label.
function Needs.lootTier(item)
    local tier = Needs.foodTier(item)
    if tier then return tier end
    local kind = Tins.kind(item)
    return kind and ((kind == "dogfood" or kind == MYSTERY) and 4 or 2) or nil
end

function Tins.classify(actor,state,current)
    return consumableFor(actor,function(item)
        if state.foodRejected and current<(state.foodRejected[item] or 0) then return nil end
        local kind=Tins.kind(item)
        if kind then
            return kind,kind==CAN_OPENER and SC.NativeHabitActions.tinAccepts(KNIFE,actor,item,false)
                and "knife_tin" or nil
        end
        if Needs.mealCanOpener(actor,item) then
            return "opener"
        end
        if Tins.tool(item,"base:sharpknife") and SC.NativeHabitActions.tinAccepts(KNIFE,actor,item,true) then
            return "knife"
        end
    end)
end

-- A borrowed opener or knife belongs to its borrower until it's back on the
-- shelf. The mark means nothing once they are dead or no longer carry it.
function Tins.loanProtected(item,data,ctx)
    local holder=data.LF_MealTinLoan
    if not holder then return false end
    if ctx.operation=="needs_consume" and ctx.actor and U().idOf(ctx.actor)==holder then return false end
    local record=SC.Registry and SC.Registry.byId(holder)
    local actor=record and record.actor
    local downtime=record and record.state and record.state.downtime
    local loan=downtime and downtime.tinLoan
    return actor and not U().isDead(actor)
        and loan and loan.itemId==U().itemStableId(item,false)
        and SC.PersonalItems.ownedBy(item,actor)==true or false
end

if SC.Custody and not SC.Custody.registered("meal-tin-loan","SCNeeds") then
    SC.Custody.claim {
        name="meal-tin-loan",owner="SCNeeds",marks={"LF_MealTinLoan"},check=Tins.loanProtected,
    }
end

function Tins.recipe(actor,item,tier,noOpener)
    local kind=Tins.kind(item)
    local recipe,tag
    if tier==2.5 and kind==RING_PULL then recipe=RING_PULL
    elseif tier==2.5 and kind==CAN_OPENER and not noOpener then recipe,tag=CAN_OPENER,"opener"
    elseif tier==4 and kind==CAN_OPENER then recipe,tag=KNIFE,"knife"
    elseif tier==5 and kind==MYSTERY then
        if noOpener then recipe,tag=MYSTERY_KNIFE,"knife" else recipe,tag=MYSTERY,"opener" end
    elseif tier==6 and kind=="dogfood" then
        if noOpener then recipe,tag=KNIFE,"knife" else recipe,tag=CAN_OPENER,"opener" end
    end
    if recipe and SC.NativeHabitActions.tinAccepts(recipe,actor,item,false) then return recipe,tag end
end

function Needs.labelledTinRecipe(actor,item)
    return Tins.recipe(actor,item,2.5,false)
end

function Needs.mealCanOpener(actor,item)
    return Tins.tool(item,"base:canopener")
        and SC.NativeHabitActions.tinAccepts(CAN_OPENER,actor,item,true)
end

-- A cook who can't put the opener back now owes it like a hungry companion
-- does, and returns it later. False when they already owe another one.
function Needs.oweTinTool(actor,item,sourceId)
    local saved=hygieneRecord(actor)
    if not saved or saved.tinLoan~=nil then return false end
    local id=U().itemStableId(item,true)
    if type(id)~="string" then return false end
    saved.tinLoan={itemId=id,sourceId=sourceId}
    U().modData(item).LF_MealTinLoan=U().idOf(actor)
    return true
end

function Tins.tryMeal(actor,state,tier,carried,search,snapshot,commands)
    local saved=hygieneRecord(actor)
    local loan=saved and saved.tinLoan
    local habit=SC.NativeHabitActions
    if habit.canOpenMealTin and not habit.canOpenMealTin(actor) then
        state.tinCandidate,state.tinNoOpener=nil,nil
        return false
    end
    local base=Tins.atCamp(actor)
    local candidate=state.tinCandidate
    local function eligible(item)
        return (not state.foodRejected or U().nowMs()>=(state.foodRejected[item] or 0))
            and Tins.recipe(actor,item,tier,state.tinNoOpener)~=nil
    end
    local wanted=consumableFor(actor,eligible)
    local function clear()
        state.tinCandidate,state.tinNoOpener=nil,nil
    end
    if not candidate then
        local kinds=tier==2.5 and {RING_PULL,CAN_OPENER} or
            {tier==4 and "knife_tin" or tier==5 and MYSTERY or "dogfood"}
        for _,kind in ipairs(kinds) do
            local entry=carried[kind]
            if entry and wanted(entry.item) then
                candidate={item=entry.item,frame=entry.frame,slot=entry.slot}
                break
            end
        end
        -- Outside camp, followers and other companions use only carried tins
        -- and tools. Ordinary food keeps its existing field search.
        if not candidate and base and SC.Encounter then
            search.locateOnly,search.skipReserved,search.campOnly=true,true,true
            local pending,why,status,item=fetchFromCamp(actor,"needs_tin_"..tier,wanted,snapshot,search)
            search.locateOnly=nil
            if pending or status=="error" then return true,why end
            if status=="located" then candidate={item=item} end
        end
        if not candidate then clear();return false end
        candidate.serial=commands.commandSerial or 0
        candidate.startedAt=U().nowMs()
        state.tinCandidate=candidate
    end
    local item=candidate.item
    if candidate.frame and not candidateCarried(item,candidate.frame,candidate.slot) then
        clear()
        return true,"finding_preferred_food"
    end
    if U().nowMs()-candidate.startedAt>30000 then
        SC.Encounter.cancelPlayerSupply(actor)
        state.foodRejected=state.foodRejected or setmetatable({}, {__mode="k"})
        state.foodRejected[item]=U().nowMs()+15000
        clear()
        return true,"tin_supply_timeout"
    end
    local recipe,toolKind=Tins.recipe(actor,item,tier,state.tinNoOpener)
    if not recipe then clear();return false end
    local entry=toolKind and carried[toolKind]
    local tool=toolKind and loan and state.tinTool or entry and entry.item
    local toolTag=toolKind=="knife" and "base:sharpknife" or "base:canopener"
    local function usableTool(value)
        return value and Tins.tool(value,toolTag) and habit.tinAccepts(recipe,actor,value,true)
            and not (SC.PersonalItems and SC.PersonalItems.isProtected(value,actor,"needs_consume"))
    end
    if toolKind and not usableTool(tool) then
        if base and saved and not loan and SC.Encounter then
            local function receipt(value,source,destination,row)
                return row~=nil and type(U().itemStableId(value,true))=="string"
            end
            local _,why,status,value,row=fetchFromCamp(actor,"needs_tin_"..toolKind,usableTool,snapshot,{
                origin=search.origin,radius=search.radius,campOnly=true,campFloors=search.campFloors,
                completeSearch=true,skipReserved=true,mainInventory=true,revalidatePredicate=true,
                storageFilter=Tins.canReturn,beforeTransfer=receipt,preferredCategories={"tools","general"},
            })
            if status=="taken" then
                local id=U().itemStableId(value,false)
                saved.tinLoan={itemId=id,sourceId=row.id}
                U().modData(value).LF_MealTinLoan=U().idOf(actor)
                state.tinTool=value
                return true,"tin_tool_borrowed"
            end
            if status=="in_progress" or status=="error" then return true,why end
        end
        state.tinCandidate=nil
        if toolKind=="opener" then state.tinNoOpener=true;return true,"tin_opener_unavailable" end
        clear();return false
    end
    if not candidate.frame then
        search.skipReserved,search.campOnly=true,true
        local _,why,status=fetchFromCamp(actor,"needs_tin_"..tier,function(value)
            return value==item and wanted(value)==true
        end,snapshot,search)
        if status=="in_progress" then return true,why end
        if status~="taken" then
            state.foodRejected=state.foodRejected or setmetatable({}, {__mode="k"})
            state.foodRejected[item]=U().nowMs()+10000
            state.tinCandidate=nil
            return true,why
        end
    end
    -- The two withdrawals can leave the companion at a different square from
    -- the one that began the meal search. Validate the surface at craft time.
    local surface
    if toolKind=="knife" then
        surface=habit.tinSurface(actor)
        if not surface then clear();return false end
    end
    local meal={item=item,serial=commands.commandSerial or 0}
    local started,why=SC.NativeActions.openMealTin(actor,meal,recipe,tool,surface,function()
        local live=needsCommands(actor)
        local runtime=runtimes[actor]
        local seen=runtime and (runtime.senses and runtime.senses.current or runtime.snapshot) or {}
        return not meal.cancelled and (live.commandSerial or 0)==meal.serial
            and not live.expeditionMoving and not live.expeditionMember
            and not Needs.tinInterrupted(actor,live,seen) and not unsafeFood(item,true)
            and (not toolKind or usableTool(tool))
    end)
    clear()
    if started then state.tinMeal=meal;return true,"opening_tin" end
    state.foodRejected=state.foodRejected or setmetatable({}, {__mode="k"})
    state.foodRejected[item]=U().nowMs()+10000
    return true,why
end

function Needs.tinInterrupted(actor,commands,snapshot)
    local state=states[actor]
    local work=state and (state.tinMeal or state.tinCandidate)
    return work~=nil and (work.serial~=(commands.commandSerial or 0) or commands.expeditionMember
        or (snapshot.immediateCount or 0)>0 or (snapshot.pressure or 0)>=1.5
        or select(1,U().call(actor,"getVehicle"))~=nil)
end

local function eatIsPaced(reason)
    return type(reason)=="string" and reason:sub(1,14)=="action_pacing:"
end

local function feed(actor,player,state,assessment,snapshot,scope,options,commands)
    local emergency=hungerEmergency(assessment)
    local current=U().nowMs()
    local expedition=options.expeditionMember or options.expeditionTravel or commands.expeditionMember
    local tins=not expedition and select(1,U().call(actor,"getVehicle"))==nil
        and SC.NativeActions and SC.NativeActions.openMealTin and SC.NativeHabitActions
    local key=emergency and "emergency_food" or "food"
    local carried,pending,extras=firstInventoryItem(actor,tins and key.."_with_tins" or key,
        carriedFoodFor(actor,emergency,state.foodRejected,current),tins and Tins.classify(actor,state,current))
    if pending then return true,"carried_food_scan_pending" end
    if tins and extras~=state.tinExtras then
        -- An item found after a tier miss can make the carried meal viable.
        local previous=state.tinExtras
        state.tinExtras=extras
        for kind,entry in pairs(extras or {}) do
            if not state.tinCandidate and (not previous or not previous[kind] or previous[kind].item~=entry.item) then
                state.foodTier,state.foodRetryAt,state.tinNoOpener=nil,nil,nil
                break
            end
        end
    end
    local carriedTier=carried and Needs.foodTier(carried)
    local function consume()
        state.foodSearchSince=nil
        local accepted,why=eat(actor,carried,assessment.hunger)
        if accepted then
            state.foodTier,state.foodRetryAt,state.tinCandidate,state.tinNoOpener=nil,nil,nil,nil
            state.lastStarvingReportAt=nil
        elseif eatIsPaced(why) then return true,why
        else
            state.foodRejected=state.foodRejected or setmetatable({}, {__mode="k"})
            state.foodRejected[carried]=current+10000
        end
        return accepted,why
    end
    if carriedTier==1 then return consume() end
    if not tins and (not SC.Encounter or type(SC.Encounter.takePlayerSupply)~="function") then
        if carried then return consume() end
        return false,"camp_storage_unavailable"
    end
    if (options.expeditionMember or commands and commands.expeditionMember) and not emergency then
        if carried then return consume() end
        return false,"trip_food_unavailable"
    end
    if current<(state.foodRetryAt or 0) then
        if carried then return consume() end
        return false,"safe_food_unavailable"
    end
    local tier=state.foodTier or 1
    -- Without tins the tin tiers count as searched, so the search can end.
    if not tins and tier==2.5 then tier=3 end
    if carriedTier and carriedTier<=tier then return consume() end
    local maxTier=emergency and (tins and 6 or 3) or (tins and 2.5 or 2)
    if tier>maxTier then
        state.foodTier,state.foodRetryAt=nil,current+10000
        state.tinCandidate,state.tinNoOpener=nil,nil
        return false,"safe_food_unavailable"
    end
    local atHome=Tins.atCamp(actor)
    local search={markedOnly=atHome,campFloors=atHome and not scope,
        revalidatePredicate=true,completeSearch=true,squareBudget=220,
        preferredCategories=tier==1 and {"fresh_food","food"} or {"food","fresh_food"}}
    if scope then search.origin,search.radius=scope.origin,scope.radius end
    if not atHome and not scope then search.radius=6 end
    if tins and (tier==2.5 or tier>=4) then
        local handled,why=Tins.tryMeal(actor,state,tier,extras or {},search,snapshot,commands)
        if handled then return true,why end
        state.foodTier=tier==2.5 and 3 or tier+1
        return true,"finding_preferred_food"
    end
    local wanted=consumableFor(actor,function(item) return Needs.foodTier(item)==tier end)
    local fetched,why,status,phase=fetchFromCamp(actor,"needs_food_"..tier,wanted,snapshot,search)
    if carried and (phase=="searching" or status=="error") then
        if not state.foodSearchSince or current<state.foodSearchSince then state.foodSearchSince=current end
        -- Give preferred food a reservation interval to become accessible.
        -- Only emergency hunger makes carried bait and condiments eligible.
        if current-state.foodSearchSince>=U().config("campStorageReservationMs") then return consume() end
    else
        state.foodSearchSince=nil
    end
    if fetched then return true,why end
    -- Advance the storage search only after a completed miss. Absent a usable
    -- carried fallback, unfinished scans and held food stay on the same tier.
    if status=="missing" or (tins and status==nil) then
        state.foodTier=tins and tier==2 and 2.5 or tier+1
        return true,"finding_preferred_food"
    end
    if status=="error" then return true,"finding_reachable_food" end
    return false,why
end

local function starvationDetail(reader, ...)
    if type(reader) ~= "function" then return nil end
    local ok, value = pcall(reader, ...)
    if ok then return value end
end

local function reportStarving(actor, state, assessment, reason)
    if reason ~= "safe_food_unavailable" and reason ~= "camp_storage_unavailable"
        and reason ~= "trip_food_unavailable" then return end
    if not hungerEmergency(assessment) then return end
    local report = SC.Diagnostics and SC.Diagnostics.report
    if type(report) ~= "function" then return end
    local current = U().nowMs()
    if state.lastStarvingReportAt and current - state.lastStarvingReportAt < 600000 then return end
    local id = starvationDetail(U().idOf, actor)
    if id == nil then return end

    local body = U().call(actor, "getBodyDamage")
    local health = tonumber((U().call(body, "getOverallBodyHealth")))
    local healthText = health and health > -math.huge and health < math.huge
        and string.format("%.0f", health) or "unknown"
    local base = SC.BaseLife or {}
    local atCamp = starvationDetail(base.isInside, actor) == true
    local rows = starvationDetail(base.storageRows, nil, true)
    local count = type(rows) == "table" and #rows or 0
    local unreadable = 0
    for index = 1, math.min(count, 64) do
        if not starvationDetail(base.resolveContainer, rows[index]) then unreadable = unreadable + 1 end
    end
    local message = string.format("hungry and no food found: hunger %.2f, health %s, at camp %s, reason %s, marked storage %s, not readable %d",
        assessment.hunger, healthText, atCamp and "yes" or "no", reason,
        count > 64 and "64+" or tostring(count), unreadable)
    state.lastStarvingReportAt = current
    pcall(report, "starving", id, message, nil, true)
end

function Tins.afterOpening(actor,state,assessment,commands)
    local meal=state.tinMeal
    if not meal then return false end
    local item,pending
    if meal.finished and assessment.hungry and meal.serial==(commands.commandSerial or 0) then
        item=meal.openedFood
        -- The mystery recipe adds its result directly to the companion's
        -- inventory. Reuse the bounded food selector and its safety checks.
        if not item then
            item,pending=firstInventoryItem(actor,"opened_tin_food",
                carriedFoodFor(actor,hungerEmergency(assessment)))
        end
        if pending then return true,"opened_food_scan_pending" end
        if item and isSafeFood(item) then
            local started,why=eat(actor,item,assessment.hunger)
            if started then
                state.tinMeal,state.foodTier,state.foodRetryAt=nil,nil,nil
                state.lastStarvingReportAt=nil
                state.selectedNeed,state.routineWork="hunger",not hungerEmergency(assessment)
                return true,why
            end
            if eatIsPaced(why) then return true,why end
        end
    end
    state.foodRejected=state.foodRejected or setmetatable({}, {__mode="k"})
    state.foodRejected[meal.item]=U().nowMs()+10000
    state.tinMeal,state.foodTier=nil,nil
    return false
end

function Needs.update(actor, player, runtime, options)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    local state = stateFor(actor, runtime)
    options=type(options)=="table" and options or {}
    local routine,scope,commands=routineContext(actor,player,options)
    local hour = worldHour()
    local peeDueAt = peeSchedule(actor, hour)
    local root = U().actorState(actor, runtime)
    local snapshot = root.senses and root.senses.current or root.snapshot or {}
    if state.pee then
        if state.pee.cancelRequestedReason or state.pee.commandSerial~=nil
            and state.pee.commandSerial~=(commands.commandSerial or 0) then
            local cancelled,why=Needs.cancel(actor,state.pee.cancelRequestedReason or "new_order")
            return cancelled~=true,why or "bathroom_cleanup_pending"
        end
        if (snapshot.immediateCount or 0) > 0
            or (snapshot.pressure or 0) >= 1.5
            or select(1, U().call(actor, "getVehicle")) ~= nil then
            Needs.cancel(actor, "bathroom_break_unsafe")
            return false, "needs_unsafe"
        end
        if hour then return updatePee(actor, player, state, hour, peeDueAt or hour) end
        Needs.cancel(actor, "bathroom_clock_unavailable")
        return false, "bathroom_clock_unavailable"
    end
    local assessment = Needs.assess(actor, runtime)
    if not routine then Needs.pauseRoutine(actor,"leader_moving",assessment) end
    local inVehicle=select(1,U().call(actor,"getVehicle"))~=nil
    local unsafe=(snapshot.immediateCount or 0)>0 or (snapshot.pressure or 0)>=1.5
    if Needs.tinInterrupted(actor,commands,snapshot)
        or options.expeditionTravel and (state.tinMeal or state.tinCandidate) then
        Needs.cancel(actor,"tin_meal_interrupted")
        return false,"needs_unsafe"
    end
    local active, kind = nativeNeedsActive(actor, state)
    if active then
        return true, kind == "eat" and "eating"
            or kind == "open_tin" and "opening_tin" or kind == "refill" and "refilling_water" or "drinking"
    end
    if unsafe then
        return false, "needs_unsafe"
    end
    if not inVehicle and (routine or hungerEmergency(assessment)) then
        local handled,why=Tins.afterOpening(actor,state,assessment,commands)
        if handled then return handled,why end
    end
    local travelling = options.expeditionTravel == true or options.expeditionMember == true
        or commands.expeditionMember == true
    if assessment.tinReturnDue and routine and not travelling then
        local handled,why=Tins.returnLoan(actor,state)
        if handled then return handled,why end
    end
    local waterScope,foodScope=scope,scope
    if thirstEmergency(assessment) then waterScope=nil end
    if hungerEmergency(assessment) then foodScope=nil end
    local function track(accepted,why)
        if accepted then
            if state.selectedNeed=="thirst" then state.thirstSupplyMissing=nil
            elseif state.selectedNeed=="hunger" then state.hungerSupplyMissing=nil end
            state.routineWork=not (state.selectedNeed=="thirst"
                and thirstEmergency(assessment) or state.selectedNeed=="hunger" and hungerEmergency(assessment))
        end
        return accepted,why
    end
    local function consumable(predicate)
        return consumableFor(actor, predicate)
    end

    -- Thirst comes first, but no water must never stop a companion eating.
    -- Returning here left one that was thirsty and hungry starving beside its
    -- own food whenever no clean water (or no reachable sink) was in range.
    local thirstReason
    -- An urgent drink can interrupt a food search. Let a reserved meal
    -- reach its normal transfer checks before asking for the same slot.
    local urgentDrink = thirstEmergency(assessment)
    local finishingMeal = assessment.thirsty and state.foodPending and assessment.hungry
        and (not urgentDrink or (routine or hungerEmergency(assessment))
            and SC.Encounter and SC.Encounter.hasReservedMeal
            and SC.Encounter.hasReservedMeal(actor, state.mealSupplyKey))
    if assessment.thirsty and (routine or urgentDrink) and not finishingMeal then
        state.selectedNeed="thirst"
        local safeWater = consumable(isSafeWaterItem)
        local water, pending = firstInventoryItem(actor, "water", safeWater)
        if pending then return track(true, "carried_water_scan_pending") end
        -- A travelling crew uses its carried drink even while passing a camp
        -- sink. Repeated home-supply routes used to replace its mission route.
        if travelling and water then return track(drinkItem(actor, water, assessment.thirst)) end
        -- At camp a nearby tap or well saves carried drinking water. A bottle
        -- remains the immediate choice when the source is farther away.
        local source = state.waterSource
        if source and (not validWaterSource(source) or not insideScope(source,waterScope)) then
            source, state.waterSource, state.waterOriginSquare = nil, nil, nil
            state.waterCandidateList=nil
        end
        local current = U().nowMs()
        if not source and current >= (state.nextWaterSearchAt or 0)
            and (not travelling or assessment.emergency) then
            local sourceReason
            source, sourceReason = findWaterSource(actor, state,waterScope)
            state.waterSource = source
            state.waterOriginSquare = source and U().squareOf(actor) or nil
            state.nextWaterSearchAt = current
                + (sourceReason == "water_route_pending" and 0 or 3000)
            if sourceReason == "water_route_pending" and not water then
                return track(true, "water_route_pending")
            end
        end
        local nearbyCampSource = source and SC.BaseLife
            and SC.BaseLife.isInside(actor) == true
            and U().sameFloor(actor, source)
            and U().distance(actor, source) <= 6
        if water and not nearbyCampSource then
            return track(drinkItem(actor, water, assessment.thirst))
        end
        if source and (not travelling or assessment.emergency) then
            local accepted, reason = drinkWorldSource(actor, source, snapshot, state)
            if accepted == true then return track(true, reason) end
            thirstReason = reason or "water_source_unreachable"
            state.waterRetryAt = state.waterRetryAt or setmetatable({}, { __mode = "k" })
            state.waterRetryAt[source] = current + 15000
            state.waterSource, state.waterOriginSquare = nil, nil
            state.nextWaterSearchAt = 0
            if water then return track(drinkItem(actor, water, assessment.thirst)) end
            local fetched, fetchReason, fetchStatus, fetchPhase = fetchFromCamp(actor,
                "needs_water", safeWater, snapshot,waterScope and {origin=waterScope.origin,radius=waterScope.radius} or nil)
            state.thirstSupplyMissing=fetchStatus=="missing" or nil
            if fetched and not (assessment.hungry and fetchPhase=="searching") then return track(true, fetchReason) end
        elseif not travelling or assessment.emergency then
            local fetched, fetchReason, fetchStatus, fetchPhase = fetchFromCamp(actor, "needs_water", safeWater, snapshot,
                waterScope and {origin=waterScope.origin,radius=waterScope.radius} or nil)
            state.thirstSupplyMissing=fetchStatus=="missing" or nil
            if fetched and not (assessment.hungry and fetchPhase=="searching") then return track(true, fetchReason) end
            thirstReason = "clean_water_unavailable"
        end
    end

    local foodReason
    if assessment.hungry and (routine or hungerEmergency(assessment)) then
        state.selectedNeed="hunger"
        local handled,why=feed(actor,player,state,assessment,snapshot,foodScope,options,commands)
        state.foodPending=handled==true or nil
        if handled then return track(handled,why) end
        foodReason=why
        state.hungerSupplyMissing=why=="safe_food_unavailable" or nil
        reportStarving(actor, state, assessment, why)
    elseif not assessment.hungry then
        state.foodTier,state.foodRetryAt,state.foodPending,state.hungerSupplyMissing=nil,nil,nil,nil
        state.foodSearchSince,state.tinCandidate,state.tinNoOpener=nil,nil,nil
        state.tinExtras=nil
    end
    if not assessment.thirsty then state.thirstSupplyMissing=nil end
    if hour and peeDueAt and hour >= peeDueAt
        and select(1, U().call(actor, "getVehicle")) == nil then
        return updatePee(actor, player, state, hour, peeDueAt)
    end
    state.routineWork=nil
    return false, thirstReason or foodReason or "needs_satisfied"
end

function Needs.pauseRoutine(actor,reason,assessment)
    local state=actor and states[actor]
    if not state or (not state.routineWork and not state.refillSession) or state.pee then return true end
    if assessment and (state.selectedNeed=="hunger" and hungerEmergency(assessment)
        or state.selectedNeed=="thirst" and thirstEmergency(assessment)) then return true end
    local root=runtimes[actor]
    local decision=root and root.decision
    local token=SC.ActionSupervisor and type(SC.ActionSupervisor.current)=="function"
        and SC.ActionSupervisor.current(actor) or nil
    if token and token.owner~="needs"
        or not token and decision and decision.current~="needs"
        and decision.current~="water_refill" and decision.current~="activity" then
        state.routineWork,state.refillSession,state.foodPending,state.foodTier=nil,nil,nil,nil
        state.foodSearchSince=nil
        clearRefillSearch(state)
        return true
    end
    local released,why=Needs.cancel(actor,reason or "leader_moving")
    if released==true then
        state.routineWork,state.foodTier,state.foodPending=nil,nil,nil
        state.waterSource,state.waterCandidateList,state.waterOriginSquare=nil,nil,nil
        if SC.Navigation and type(SC.Navigation.cancel)=="function" then
            SC.Call.checkedUnless("needs", "pause-routine-path", false,
                SC.Navigation.cancel,actor,reason or "leader_moving")
        end
    end
    return released,why
end

function Needs.cancel(actor, reason)
    Needs.cancelRefill(actor, reason)
    if actor then stopPeeSound(actor) end
    local state = actor and states[actor]
    if state then
        if state.tinMeal then state.tinMeal.cancelled=true end
        state.foodSearchSince,state.tinCandidate,state.tinNoOpener,state.tinMeal=nil,nil,nil,nil
        if state.foodTier and state.foodTier>2 then state.foodTier=nil end
        local released,why=Tins.releaseReturn(actor,state,reason)
        if released~=true then return false,why end
    end
    if state and state.pee then
        local task=state.pee
        task.cancelRequestedReason=reason or "bathroom_break_cancelled"
        if (task.phase == "seating" or task.phase == "seated"
            or task.phase == "standing") and SC.NativeActions
            and type(SC.NativeActions.leaveSeating) == "function" then
            local stood,why=SC.NativeActions.leaveSeating(actor)
            if stood~=true then return false,why or "leaving_toilet" end
        end
        if task.visualToken and SC.NativeActions and type(SC.NativeActions.cancelVisualOwned)=="function" then
            local cancelled,why=SC.NativeActions.cancelVisualOwned(actor,task.visualToken,reason)
            if not cancelled then return false,why end
            task.visualToken=nil
        elseif task.phase=="animating" and SC.NativeActions and type(SC.NativeActions.cancelVisual) == "function" then
            local cancelled, cancelReason = SC.NativeActions.cancelVisual(actor,
                reason or "bathroom_break_cancelled")
            if cancelled ~= true then return false, cancelReason end
        end
        if task.hygieneWardrobe then
            local restored,why=SC.HygieneClothing.restore(actor,task,true)
            if restored~=true then return false,why or "bathroom_clothing_restore_pending" end
        end
        if SC.Navigation and type(SC.Navigation.cancel) == "function" then
            SC.Call.checkedUnless("needs", "cancel-bathroom-path", false,
                SC.Navigation.cancel, actor, reason or "bathroom_break_cancelled")
        end
        state.pee = nil
    end
    if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
        SC.Encounter.cancelPlayerSupply(actor)
    end
    if SC.NativeActions and type(SC.NativeActions.cancelNeeds) == "function" then
        local released,why=SC.NativeActions.cancelNeeds(actor, reason)
        if released==true and state then state.routineWork,state.foodPending=nil,nil end
        return released,why
    end
    if state then state.routineWork,state.foodPending=nil,nil end
    return true, reason or "needs_cancelled"
end

function Needs.peek(actor)
    return actor and states[actor] or nil
end

function Needs.reset(actor)
    if actor then
        local cancelled,why=Needs.cancel(actor,"needs_reset")
        if cancelled~=true then return false,why end
        local ownedRuntime=runtimes[actor]
        if ownedRuntime then ownedRuntime.needs=nil end
        runtimes[actor]=nil
        states[actor] = nil
        local runtime = U().peekActorState(actor)
        if runtime then runtime.needs = nil end
    else
        local pending=false
        for candidate in pairs(states) do if Needs.reset(candidate)~=true then pending=true end end
        if pending then return false,"needs_cleanup_pending" end
        states = setmetatable({}, { __mode = "k" })
        for _,runtime in pairs(runtimes) do runtime.needs=nil end
        runtimes=setmetatable({}, {__mode="k"})
        stoppedLeaders=setmetatable({}, {__mode="k"})
    end
    return true
end

return Needs
