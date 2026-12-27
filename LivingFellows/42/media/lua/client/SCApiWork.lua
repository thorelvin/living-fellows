-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Host = SC.ApiHost
local Work = {}
SC.ApiWork = Work

local definitions = { orders = {}, behaviors = {}, timedActions = {} }
local counts = { orders = 0, behaviors = 0, timedActions = 0 }
local orderedOrders, orderedBehaviors = {}, {}
local progress = setmetatable({}, { __mode = "k" })
local callbackBusy = false
local frame, frameOffers, frameCost = nil, 0, 0
local maxDefinitions, maxOffersPerFrame, maxProposalMs = 16, 4, 0.5
local pressureMemoryMs = 5000

local function enabled(spec, surface)
    return spec ~= nil and Host.isActive(spec.owner) and not Host.disabledReason(spec.owner, surface)
end

local function sortedInsert(list, spec)
    list[#list + 1] = spec
    table.sort(list, function(a, b) return a.id < b.id end)
end

local function call(spec, surface, name, callback, ...)
    if callbackBusy or not enabled(spec, surface) then return false, "addon_callback_unavailable" end
    callbackBusy = true
    local ok, result, reason = Host.guard(spec.owner, surface, name, callback, ...)
    callbackBusy = false
    return ok, result, reason
end

function Work.callbackBusy()
    return callbackBusy
end

function Work.reset(actor)
    if actor ~= nil then
        progress[actor] = nil
    else
        progress = setmetatable({}, { __mode = "k" })
        frame, frameOffers, frameCost = nil, 0, 0
    end
end

local function copied(value)
    return SC.ApiWorkDefinitions.copyPayload(value)
end

local function malformed(spec, surface, path, rule)
    Host.rejectCallback(spec.owner, surface, spec.id, path .. " " .. rule)
end

local function parseResult(value, field, spec, surface, registry)
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        malformed(spec, surface, "result", "must be a plain table")
        return nil
    end
    for key in pairs(value) do
        if key ~= field and key ~= "data" then
            malformed(spec, surface, "result", "contains an unsupported field")
            return nil
        end
    end
    local id = value[field]
    local target = type(id) == "string" and definitions[registry][id] or nil
    if not target or target.owner ~= spec.owner or not enabled(target, registry) then
        malformed(spec, surface, "result." .. field, "must name an active definition owned by the add-on")
        return nil
    end
    local data, reason = copied(value.data)
    if reason then
        malformed(spec, surface, "result.data", "must be bounded plain data (" .. reason .. ")")
        return nil
    end
    return id, data
end

function Work.resolveOrder(id)
    if type(id) ~= "string" then return nil end
    local spec = definitions.orders[id]
    if enabled(spec, "orders") then return spec end
end

-- The save codec also checks the exact order and serial. A stale intent
-- cannot become the input of another order after a save or command.
local function isRegistered(id)
    local spec = type(id) == "string" and definitions.orders[id] or nil
    return spec ~= nil and not Host.disabledReason(spec.owner, "orders")
end

function Work.copyIntent(id, value, serial)
    if type(value) ~= "table" or getmetatable(value) ~= nil or value.order ~= id
        or type(serial) ~= "number" or value.serial ~= serial or not isRegistered(id)
        or not SC.ApiWorkDefinitions.ownedId(definitions.orders[id].owner.id, value.behavior) then return nil end
    local behavior = definitions.behaviors[value.behavior]
    if not behavior or Host.disabledReason(behavior.owner, "behaviors") then return nil end
    local data, reason = copied(value.data)
    if reason then return nil end
    return { order = id, serial = serial, behavior = value.behavior, data = data }
end

local function menuContext(spec, payload)
    local at = type(payload) == "table" and payload.at
    local result = { menu = spec.menu }
    if spec.menu == "ground" then
        if type(at) ~= "table" then return nil end
        local x, y, z = at.x, at.y, at.z
        if type(x) ~= "number" or not (math.abs(x) <= 1000000)
            or type(y) ~= "number" or not (math.abs(y) <= 1000000)
            or type(z) ~= "number" or not (math.abs(z) <= 128) then return nil end
        result.at = { x = x, y = y, z = z }
    end
    return result
end

local function available(spec, id, context)
    local called, allowed = call(spec, "orders", "orders.available", spec.available, id, copied(context))
    return called and allowed == true
end

function Work.prepareOrder(spec, id, payload)
    local context = menuContext(spec, payload)
    if not context or not available(spec, id, context) then return nil, "order_unavailable" end
    local data
    if spec.payload then
        local called, result = call(spec, "orders", "orders.payload", spec.payload, id, copied(context))
        if not called then return nil, result end
        local reason
        data, reason = copied(result)
        if reason then
            malformed(spec, "orders", "payload", "must be bounded plain data (" .. reason .. ")")
            return nil, "order_payload_invalid"
        end
    end
    local called, result = call(spec, "orders", "orders.apply", spec.apply, id, data, copied(context))
    if not called then return nil, result end
    if result == nil then return nil, "order_declined" end
    local behavior, args = parseResult(result, "behavior", spec, "orders", "behaviors")
    if not behavior then return nil, "order_intent_invalid" end
    return { order = spec.id, behavior = behavior, data = args, anchor = context.at }
end

local function launch(binding, spec, group)
    local row = SC.Registry.byId(binding.id)
    if not row or row.actor ~= binding.actor or row.recruited ~= true
        or not SC.Registry.isActive(binding.actor, binding.id) then return false, "companion_unavailable" end
    local payload = binding.context
    if group then
        local state = SC.Commands.peekExisting(binding.actor)
        if not state or state.group ~= group then return false, "group_changed" end
        payload = { at = payload.at, scope = "group", group = group }
    end
    return SC.Commands.issue(binding.id, spec.id, payload, binding.player)
end

local function renderOrders(surface, menu, facts)
    if #orderedOrders == 0 then return end
    local row = facts and facts.row
    if not row or row.recruited ~= true or not row.actor then return end
    local record = SC.Registry.byId(row.id)
    if not record or record.actor ~= row.actor or not SC.Registry.isActive(row.actor, row.id) then return end
    local target = facts.popup and facts.popup.targetPayload
    local groups = {}
    for _, spec in ipairs(orderedOrders) do
        if spec.menu == surface and enabled(spec, "orders") then
            local context = menuContext(spec, { at = target })
            local label = SC.AddonText.resolve(spec.label, 48)
            if context and label and available(spec, row.id, context) then
                local owner = spec.owner
                local child = groups[owner.id]
                if not child then
                    local title = SC.AddonText.resolve(owner.name, 96)
                    if title then
                        child = SC.ContextMenu.group(menu, "addon.orders:" .. owner.id, title)
                        groups[owner.id] = child
                    end
                end
                if child then
                    local binding = { id = row.id, actor = row.actor, context = context, player = facts.player }
                    SC.ContextMenu.action(child, "addon.order:" .. spec.id, label, binding, launch, spec)
                    if spec.groupable then
                        local state = SC.Commands.peekExisting(row.actor)
                        local group = state and state.group
                        if group then
                            local groupLabel = getText("UI_SC_AddonOrder_Group", label)
                            SC.ContextMenu.action(child, "addon.group_order:" .. spec.id, groupLabel,
                                binding, launch, spec, group)
                        end
                    end
                end
            end
        end
    end
end

local function proposalBudget(now)
    local serial = SC.Runtime and SC.Runtime.frameSerial and SC.Runtime.frameSerial() or now
    if frame ~= serial then frame, frameOffers, frameCost = serial, 0, 0 end
    if frameOffers >= maxOffersPerFrame or frameCost >= maxProposalMs then return false end
    frameOffers = frameOffers + 1
    return true
end

local function position(actor)
    local x, y, z = SC.GameplayUtil.position(actor)
    if x then return { x = x, y = y, z = z } end
end

local function propose(spec, context, row, explicit)
    local now, actor, commands = context.current, context.actor, context.commands
    local order, serial = commands.order, commands.commandSerial
    local live = SC.Commands.peekExisting(actor)
    if not live or live.commandSerial ~= serial or live.order ~= order then return nil end

    local receipt = row[spec.id]
    if not receipt or receipt.serial ~= serial or receipt.order ~= order then
        receipt = { nextAt = 0, serial = serial, order = order }
        row[spec.id] = receipt
    end
    local running = receipt.offer
    if running then
        local status = SC.AddonTimedActions.poll(actor, running.action)
        if status == "active" or status == "uncertain" and SC.AddonTimedActions.isTracking(actor, running.action) then
            return running
        end
        if status == "uncertain" then receipt.uncertainAction = running.action end
        if receipt.started then receipt.offer, receipt.started = nil, nil end
        if receipt.offer and now < receipt.nextAt then return receipt.offer end
    end
    if now < receipt.nextAt or not proposalBudget(now) then return nil end
    receipt.offer, receipt.nextAt = nil, now + spec.intervalMs
    local id = SC.GameplayUtil.idOf(actor)
    local facts = { order = order, at = position(actor), threats = context.threatCount }
    if explicit then
        facts.data = copied(explicit.data)
        facts.recentThreats = row.dangerSerial == serial and now - row.dangerAt <= pressureMemoryMs
    end
    local precise = SC.Performance and SC.Performance.preciseNowMs
    local started = precise and precise()
    local okay, proposal = call(spec, "behaviors", "behaviors.propose", spec.propose, id, facts)
    if started then frameCost = frameCost + math.max(0, precise() - started) end
    if not okay or proposal == nil then return nil end
    local action, data = parseResult(proposal, "action", spec, "behaviors", "timedActions")
    if not action or action == receipt.uncertainAction then return nil end
    local current = SC.Commands.peekExisting(actor)
    if not current or current.commandSerial ~= serial or current.order ~= order then return nil end
    receipt.offer = { action = action, data = data, receipt = receipt, serial = serial,
        order = order, mode = serial }
    return receipt.offer
end

local function offer(context, addCandidate)
    local actor, commands = context.actor, context.commands
    local intent = commands.addonIntent
    local explicit = intent and intent.serial == commands.commandSerial and intent.order == commands.order and intent
    local danger = context.humanThreat or (context.threatCount or 0) > 0 or (context.immediate or 0) > 0
    if not context.recruitedOffers then return end
    if danger then
        if explicit then
            local row = progress[actor] or {}
            row.dangerSerial, row.dangerAt = commands.commandSerial, context.current
            progress[actor] = row
        end
        return
    end
    if context.bleeding or context.selfMedicalNeed or context.boarding or commands.expeditionMoving
        or SC.GameplayUtil.call(actor, "getVehicle") then return end
    local highStockScore, lowStockScore = 0, math.huge
    for _, stock in ipairs(context.candidates) do
        -- An authored routine choice must never displace survival, tactical,
        -- care, Talk, or a native resource handoff.
        if stock.safetyRank >= 3 or stock.kind == "conversation" or stock.kind == "needs"
            or stock.kind == "water_refill" or stock.kind == "logistics"
            or stock.kind == "force_tool_return" or stock.kind == "expedition_delivery" then return end
        highStockScore = math.max(highStockScore, stock.score)
        if stock.kind ~= "downtime" and stock.kind ~= "idle" and stock.kind ~= "purposeful_idle" then
            lowStockScore = math.min(lowStockScore, stock.score)
        end
    end
    if not explicit and commands.order ~= "stay" and commands.order ~= "base_duty" then return end
    local row = progress[actor]
    if not row then row = {}; progress[actor] = row end
    if explicit then
        local spec = definitions.behaviors[explicit.behavior]
        if enabled(spec, "behaviors") then
            local pending = propose(spec, context, row, explicit)
            if pending then addCandidate(context, spec.id, highStockScore + 20, false, pending) end
        end
    else
        for _, spec in ipairs(orderedBehaviors) do
            if enabled(spec, "behaviors") then
                local pending = propose(spec, context, row)
                if pending then
                    local rank = spec.tier == "routine" and 2 or 1
                    addCandidate(context, spec.id, math.min(highStockScore + rank, lowStockScore - 1), false, pending)
                    break
                end
            end
        end
    end
end

local function run(candidate, actor, _, _, commands)
    local intent = candidate.detail
    local spec = definitions.behaviors[candidate.kind]
    local row = progress[actor]
    local receipt = row and row[candidate.kind]
    if not enabled(spec, "behaviors") or type(intent) ~= "table" or receipt == nil
        or receipt ~= intent.receipt or receipt.offer ~= intent then return false, "behavior_unavailable" end
    local live = SC.Commands.peekExisting(actor)
    if not commands or not live or intent.serial ~= live.commandSerial or intent.order ~= live.order
        or intent.serial ~= commands.commandSerial or intent.order ~= commands.order then
        return false, "behavior_unavailable"
    end
    local native = SC.AddonTimedActions
    local action = definitions.timedActions[intent.action]
    if not enabled(action, "timedActions") or action.owner ~= spec.owner then return false, "timed_action_unavailable" end
    if intent.receipt.started then
        local status = native.poll(actor, action.id)
        return status == "active" or status == "uncertain" and native.isTracking(actor, action.id), status
    end
    intent.receipt.started = true
    local accepted, reason = native.start(actor, action.id, function(scope, exactActor)
        local kit = {
            invoke = scope.invoke, prepareWorkInventory = scope.prepare, restoreWorkInventory = scope.restore,
            queueTrackedWork = scope.queue, limitWorkWaterFill = scope.limitWaterFill,
        }
        local okay, refused, why = call(action, "timedActions", "timedActions.start",
            action.start, exactActor, kit, copied(intent.data))
        if not okay then return false, refused end
        return refused, why
    end, intent.receipt)
    return accepted, reason
end

local function leave(selected, recheck, actor, state)
    if state.current == selected.kind and state.currentKey == selected.key or recheck == true then return true end
    return SC.AddonTimedActions.cancel(actor, "behavior_changed")
end

local function bind(surface, spec)
    if counts[surface] >= maxDefinitions then
        return Host.fieldFailure(spec.id, false, "definition_limit_reached", "name",
            "allows sixteen definitions across enabled add-ons")
    end
    if spec.textChecks then
        local accepted, reason, path = Host.checkQueuedText(spec.id, spec.textChecks)
        if not accepted then return false, reason, path end
    end
    if surface == "behaviors" then
        local tier = spec.tier == "idle" and "IDLE" or "ROUTINE"
        local accepted, reason = SC.Decision.define(spec.id, {
            tier = tier, interval = { default = 125 }, run = run, leave = { slot = "early", run = leave },
        })
        if not accepted then
            return Host.fieldFailure(spec.id, false, reason, "name", "could not register the decision")
        end
        sortedInsert(orderedBehaviors, spec)
        SC.Decision.bindAddonOffers(offer)
    elseif surface == "orders" then
        sortedInsert(orderedOrders, spec)
    end
    definitions[surface][spec.id] = spec
    counts[surface] = counts[surface] + 1
    return true
end

Host.bindAtSeal("workDefinitions", function(record)
    if not record.workDefinitions then return true end
    for _, kind in ipairs({ "timedActions", "behaviors", "orders" }) do
        for _, spec in ipairs(SC.ApiWorkDefinitions.entries(record, kind) or {}) do
            Host.reportDefinition(record, spec, bind(kind, spec))
        end
    end
    return true
end)

SC.OrderRegistry.bindAddonOrders({
    isRegistered = isRegistered, resolve = Work.resolveOrder, prepare = Work.prepareOrder,
    copyIntent = Work.copyIntent, callbackBusy = Work.callbackBusy, reset = Work.reset,
    label = function(id)
        local spec = Work.resolveOrder(id)
        if spec then return SC.AddonText.resolve(spec.label, 48) end
    end,
})

SC.OrderRegistry.defineMenu("person.addonOrders", {
    { render = function(menu, facts) renderOrders("person", menu, facts) end },
})
SC.OrderRegistry.defineMenu("ground.addonOrders", {
    { render = function(menu, facts) renderOrders("ground", menu, facts) end },
})

return Work
