-- SPDX-License-Identifier: MIT
-- The orders panel describes existing service actions. Each service still owns
-- its session, exact send/receive proof, and any resulting order.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.ExpeditionKinds and type(require) == "function" then require "SCExpeditionKinds" end
local Kinds = SC.ExpeditionKinds
local Orders = {}
SC.RadioOrders = Orders

local actionKeys = {
    status="Status", recall="Recall", hold="Hold", try_route="TryRoute",
    ["return"]="Recall", come_back="ComeBack", resume="Resume",
    pickup_open="PickupOpen", pickup_update="PickupUpdate", pickup_retry="PickupRetry",
    pickup_cancel="PickupCancel", taxi_book="TaxiBook", taxi_update="TaxiUpdate",
    taxi_cancel="TaxiCancel", taxi_map="TaxiMap",
}
local existingKeys = {
    walk="UI_SC_Select_MoveWalk", sneak="UI_SC_Select_MoveSneak",
    defense_rotation="UI_SC_Base_Defense_rotation",
    defense_role_based="UI_SC_Base_Defense_role_based",
    defense_all_hands="UI_SC_Base_Defense_all_hands",
}
local expeditionOrders = {
    recall={"return_now","now"},
    hold={"expedition_decision","hold_position"}, try_route={"expedition_decision","push_on"},
    ["return"]={"expedition_decision","return"},
    walk={"set_move_mode","walk"}, sneak={"set_move_mode","sneak"},
}
local homeOrders = { status="status", come_back="come_back", hold="hold", resume="push_on" }
local defense = { defense_rotation="rotation", defense_role_based="role_based", defense_all_hands="all_hands" }
local pickupOrders = { status="radioStatus", pickup_update="updatePickup", pickup_retry="retry", pickup_cancel="cancel" }
local taxiOrders = { status="status", taxi_book="request", taxi_update="updatePickup", taxi_cancel="cancel" }
local pickupUpdate = { outbound=true, waiting_board=true, pickup_handoff=true }
local pickupCancel = { acquire=true, acquire_outbound=true, board_driver=true, outbound=true,
    pickup_handoff=true, waiting_board=true, held=true, ride_start=true, ride=true }
local taxiCancel = { searching=true, pickup_drive=true, waiting_board=true, ready_to_depart=true, held=true }
local contactOrder = { "expedition", "home", "watch", "pickup", "taxi" }
local history = {}

local function call(object, method, ...)
    local result = SC.GameplayUtil.call(object, method, ...)
    return result
end

local function at()
    local game = type(getGameTime) == "function" and getGameTime()
    return game and tonumber(call(game, "getWorldAgeHours"))
end

local function add(actions, id, reason, urgent, hintKey)
    actions[#actions+1] = { id=id, labelKey=existingKeys[id] or ("UI_SC_RadioOrders_"..actionKeys[id]),
        enabled=reason==nil, reason=reason, urgent=urgent==true, hintKey=hintKey }
end

local function localRadio(player, expected)
    local endpoints = SC.RadioEndpoints
    local item, reason = expected, nil
    if expected then
        local location
        location,reason = endpoints.carryLocation(player,expected)
        if not location then return nil,reason end
    else
        item,reason = endpoints.carried(player)
        if not item then return nil,reason or "radio_not_equipped" end
    end
    local data = call(item, "getDeviceData")
    if not data or call(data, "getIsTwoWay") ~= true
        or (tonumber(call(data, "getTransmitRange")) or 0) <= 0 then return nil, "radio_receive_only" end
    if call(data, "getIsTurnedOn") ~= true then return nil, "radio_off" end
    if call(data, "getHasBattery") ~= true
        or (tonumber(call(data, "getPower")) or 0) <= 0 then return nil, "radio_flat" end
    if call(data, "getMicIsMuted") == true or call(data, "isNoTransmit") == true then return nil, "radio_muted" end
    local selected, why = endpoints.carried(player,item)
    if not selected and expected and endpoints.carried(player) then return nil,"radio_inactive" end
    return selected,why
end

local function taxiHandset(player, expected)
    local item = expected or SC.RadioEndpoints.carried(player)
    local ready, reason = SC.TaxiBooking.checkRadio(player,item)
    return ready and item or nil, reason
end

local function contact(player, id)
    local live, session, name, urgent, active, historySession
    if id == "expedition" or id == "home" then
        live = SC.Expedition and SC.Expedition.current()
        if not live or live.terminal or not live.scout or not live.leader then return nil end
        local tripType = Kinds.forActive(live.scout)
        if (tripType and tripType.radioService or "expedition") ~= id then return nil end
        session, name, active = live.radioSession, live.leader.name, true
        urgent = live.scout.pause and live.scout.pause.reported == true
    elseif id == "watch" then
        local watch = SC.BaseWatch
        live = watch and watch.describe()
        if not live or not watch.isRemote(player) then return nil end
        session, name, active = live.radioSession, live.leaderName, true
    elseif id == "pickup" then
        local service = SC.PickupService
        if not service then return nil end
        live = service.current() or service.previewCurrent()
        if not live and not service.available() then return nil end
        if live then
            session, active = live.requestId, true
            local record = live.driverId and SC.Registry.byId(live.driverId)
            name = record and record.actor and SC.GameplayUtil.nameOf(record.actor)
        else
            local _, _, _, sequence = service.journalState()
            session = "pickup:new:"..tostring(sequence)
        end
    elseif id == "taxi" then
        local taxi, booking = SC.TaxiService, SC.TaxiBooking
        if not taxi or not booking or booking.dispatchReady ~= true then return nil end
        live = taxi.current()
        if live then
            local current = booking.current()
            local generation = live.bookingGeneration or live.generation or (current and current.generation)
            historySession = "taxi:"..tostring(generation)
            session, active = historySession..":"..tostring(live.phase), true
        else
            session = "taxi:new:"..tostring(booking.export().nextGeneration)
        end
    end
    if not session then return nil end
    return { id=id, session=session, name=name, active=active==true, urgent=urgent==true }, live, historySession or session
end

function Orders.contacts(player)
    if not player or getSpecificPlayer(0) ~= player then return {} end
    local active, other = {}, {}
    for _, id in ipairs(contactOrder) do
        local row = contact(player, id)
        if row then
            local rows=row.active and active or other
            rows[#rows+1]=row
        end
    end
    for _, row in ipairs(other) do active[#active+1]=row end
    return active
end

local function expeditionActions(view, live, reason)
    local scout, actions = live.scout, view.actions
    if live.pendingStatusReply then reason = "radio_busy"
    elseif live.restoring or not live.radioTextHooked then reason = reason or "radio_receive_hook_unavailable"
    elseif live.pendingRadio or live.pendingReport then reason = reason or "radio_busy" end
    if view.urgent then
        add(actions, "hold", reason, true)
        add(actions, "try_route", reason, true)
        add(actions, "return", reason, true)
    end
    if Kinds.hasRadioStatus(scout) then add(actions, "status", reason) end
    local line = Kinds.trapLineForRadio(scout)
    if not view.urgent and scout.phase ~= "inbound"
        and not (line and (scout.phase=="awaiting_player" or line.pendingReturn)) then
        add(actions, "recall", reason)
    end
    add(actions, "walk", reason)
    add(actions, "sneak", reason)
end

local function homeActions(view, player, item, reason, known)
    local state = SC.HomeTrip.radioState(player, item)
    local actions = view.actions
    local function option(id)
        local action = state.actions[homeOrders[id]]
        if action then
            local blocked = reason
            if not blocked and not action.enabled then blocked=action.reason or "home_radio_unavailable" end
            local hint = id=="come_back" and SC.HomeTrip.current().scout.travelMode=="drive"
                and "UI_SC_HomeTrip_RadioDriveRecallHint" or nil
            add(actions, id, blocked, id=="resume" and state.blocked, hint)
        end
    end
    option("status")
    if not state.holding then option("hold") end
    if state.holding or state.blocked then option("resume") end
    option("come_back")
    local pending, reply = state.pending, state.lastReply
    if pending then
        view.notice = {state="calling"}
    elseif reply and (not known or known.requestId==reply.id) then
        view.notice = {state=reply.acknowledged and "reply" or "failed", reason=reply.reason}
    end
    if state.report and type(state.report.at)=="number"
        and SC.UIHomeTrip and SC.UIHomeTrip.radioReportText then
        local text = SC.UIHomeTrip.radioReportText(state)
        if text then view.report={text=text, at=state.report.at} end
    end
end

local function pickupActions(view, live, player, item, reason)
    local actions = view.actions
    local radio = SC.PickupRadio
    if not live or live.phase == "preview" then
        if not reason then
            local ready, why = radio.callerReady(player, item)
            if not ready then reason=why or "radio_unavailable" end
        end
        add(actions, "pickup_open", reason)
        return
    end
    add(actions, "pickup_open", reason)
    local vehicle = call(player, "getVehicle")
    local localContact = radio and radio.localContact(player, live.actor)
    local actionReason = reason
    if not actionReason and not localContact then
        local ready, why = radio.callerReady(player, item)
        if not ready then actionReason=why or "radio_unavailable" end
    end
    add(actions, "status", actionReason)
    if pickupUpdate[live.phase] and not vehicle then
        add(actions, "pickup_update", live.updateRequested and "pickup_finding_road" or actionReason)
    end
    if live.phase=="held" then add(actions, "pickup_retry", actionReason) end
    if not live.cancelled and pickupCancel[live.phase] then add(actions, "pickup_cancel", actionReason) end
    if view.notice and view.notice.state=="calling" and view.notice.reason=="pickup_finding_road"
        and not live.updateRequested then
        local update = live.radioUpdate
        local same = update and update.source==item
        local receipt = same and update.receipt
        local state = same and update.okay
            and (type(receipt)=="table" and not receipt.localContact and "reply" or "accepted") or "failed"
        view.notice={state=state,reason=type(receipt)=="string" and receipt
            or state=="failed" and "pickup_update_unavailable" or nil}
    end
end

local function taxiActions(view, live, player, reason)
    local actions = view.actions
    if not live then add(actions, "taxi_book", reason) return end
    local car = call(player, "getVehicle")
    local boarded = car and SC.TaxiService.isBookedPassenger(player, car) == true
    if boarded then
        if live.phase=="ready_to_depart" then add(actions, "taxi_map", nil, false, "UI_SC_Taxi_MapHintDetail") end
        return
    end
    add(actions, "status", reason)
    if live.phase=="searching" then add(actions, "taxi_update", reason) end
    if taxiCancel[live.phase] then add(actions, "taxi_cancel", reason) end
end

function Orders.describe(player, serviceId, expectedItem)
    if not player or getSpecificPlayer(0)~=player then return nil end
    local view, live, historySession = contact(player, serviceId)
    if not view then return nil end
    local item, reason
    if serviceId=="taxi" then item,reason=taxiHandset(player,expectedItem)
    else item,reason=localRadio(player,expectedItem) end
    if item then reason=nil end
    view.actions = {}
    local remembered = history[serviceId]
    if remembered and remembered.session==historySession and (not remembered.mission or remembered.mission==live) then
        view.notice, view.report = remembered.notice, remembered.report
    else remembered = nil end
    if serviceId=="expedition" then expeditionActions(view,live,reason)
    elseif serviceId=="home" then homeActions(view,player,item,reason,remembered)
    elseif serviceId=="watch" then
        if not reason and not SC.BaseWatch.radioAvailable(player, item) then reason="base_watch_radio_unavailable" end
        if live.lastReport then view.report={text=live.lastReport,at=live.lastReportAt} end
        add(view.actions,"status",reason)
        for _, action in ipairs({"defense_rotation","defense_role_based","defense_all_hands"}) do
            add(view.actions,action,reason)
        end
    elseif serviceId=="pickup" then pickupActions(view,live,player,item,reason)
    elseif serviceId=="taxi" then taxiActions(view,live,player,reason) end
    return view
end

local function requestExpeditionReport(player, session, item)
    local expedition = SC.Expedition
    local active = expedition.current()
    local previous = history.expedition
    local entry = {session=session, mission=active, waiting=true}
    if previous and previous.session==session and (not previous.mission or previous.mission==active) then
        entry.report=previous.report
    end
    history.expedition=entry

    local function finish(okay, reason, reportText)
        if not entry.waiting or history.expedition~=entry or expedition.current()~=active
            or getSpecificPlayer(0)~=player then return end
        entry.waiting=false
        local time = at()
        entry.notice = {state=okay and "reply" or "failed", reason=reason, at=time}
        if okay and type(reportText)=="string" then entry.report={text=reportText, at=time} end
    end

    local okay, reason, reportText = expedition.sendRadioOrder(player,"progress_report","status",nil,item,finish)
    if okay and reason=="radio_report_pending" then
        if entry.waiting then entry.notice={state="calling", at=at()} end
    else
        finish(okay==true,reason,reportText)
    end
    return okay==true,reason
end

function Orders.issue(player, serviceId, session, expectedItem, actionId)
    local view = Orders.describe(player, serviceId, expectedItem)
    if not view or view.session~=session then return false,"radio_order_changed" end
    local choice
    for _, action in ipairs(view.actions) do
        if action.id==actionId then choice=action break end
    end
    if not choice then return false,"radio_order_changed" end
    if not choice.enabled then return false,choice.reason end
    if actionId=="taxi_map" then return SC.UIContext.openRadioTaxiMap(player) end
    local item
    if serviceId=="taxi" then item=taxiHandset(player,expectedItem)
    else item=SC.RadioEndpoints.carried(player,expectedItem) end
    if not expectedItem or not item then return false,"radio_not_equipped" end
    if actionId=="pickup_open" then return SC.PickupUI.open(player,item) end
    if serviceId=="expedition" and actionId=="status" then return requestExpeditionReport(player,session,item) end

    local _,_,historySession = contact(player,serviceId)
    local okay, reason, outcome, requestId, text
    if serviceId=="expedition" then
        local entry = expeditionOrders[actionId]
        okay,reason = SC.Expedition.sendRadioOrder(player,entry[1],entry[2],nil,item)
        outcome = "delivered"
    elseif serviceId=="home" then
        okay,reason = SC.HomeTrip.requestRadio(player,homeOrders[actionId],session,item)
        local state = okay and SC.HomeTrip.radioState(player,item)
        requestId = state and state.pending and state.pending.id
        outcome = "calling"
    elseif serviceId=="watch" then
        local value = defense[actionId]
        okay,reason = SC.BaseWatch.sendRadio(player,value and "defense" or "status",value,item)
        outcome = reason=="base_watch_defense_set_reply_lost" and "delivered" or "reply"
        if okay and outcome=="reply" then text=reason end
    elseif serviceId=="pickup" then
        okay,reason = SC.PickupService[pickupOrders[actionId]](item)
        outcome = type(reason)=="table" and not reason.localContact and "reply" or "accepted"
        if not okay and reason=="pickup_finding_road" then outcome="calling" end
        reason = type(reason)=="string" and reason or nil
    elseif serviceId=="taxi" then
        okay,reason = SC.UIContext.noteTaxiRadioAction(player,item,taxiOrders[actionId])
        outcome = "accepted"
        local updated,_,updatedHistory = contact(player,"taxi")
        if okay and updated then historySession=updatedHistory end
    end
    if not okay and outcome~="calling" then outcome="failed" end
    local old = history[serviceId]
    local time = at()
    history[serviceId] = { session=historySession, requestId=requestId,
        notice={state=outcome, reason=reason, text=text, at=time},
        report=text and {text=text, at=time} or old and old.session==historySession and old.report or nil }
    return okay==true,reason
end

function Orders.reset() history = {} end

return Orders
