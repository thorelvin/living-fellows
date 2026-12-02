-- SPDX-License-Identifier: MIT

local SC, Orders = LivingFellows, LivingFellows.RadioOrders
local player, radio, other = {}, {}, {}
local active, on, pickup, taxi, mission, watch, home = radio, true, nil, nil, nil, nil, nil
local bookingGeneration = 0
local reverseCallback
local checks, calls = 0, 0
local function check(value, message)
    checks=checks+1
    assert(value, "radio orders " .. checks .. " " .. message)
end
function getSpecificPlayer(index) if index==0 then return player end end
function getGameTime() return {getWorldAgeHours=function() return 90 end} end
local data={getIsTwoWay=function() return true end,getIsTurnedOn=function() return on end,
    getHasBattery=function() return true end,getPower=function() return 1 end,
    getTransmitRange=function() return 100 end,getMicIsMuted=function() return false end,
    isNoTransmit=function() return false end}
function radio:getDeviceData() return data end
function other:getDeviceData() return data end
function player:getVehicle() return self.vehicle end
SC.GameplayUtil={call=function(value,method,...)
    if value and value[method] then return value[method](value,...) end
end}
SC.RadioEndpoints={
    carryLocation=function(owner,item) if owner==player and (item==radio or item==other) then return "belt" end end,
    carried=function(owner,item)
        if owner==player and active and (not item or item==active) then return active,"radio_ready" end
        return nil,"radio_not_equipped"
    end,
}
SC.PickupService={
    current=function() return pickup end,previewCurrent=function() return nil end,available=function() return true end,
    journalState=function() return nil,nil,nil,0 end,
    radioStatus=function(item) check(item==radio,"pickup receives the exact item") return true,{localContact=pickup.near} end,
    updatePickup=function() pickup.updateRequested=true return false,"pickup_finding_road" end,
}
SC.PickupRadio={localContact=function() return false end,callerReady=function() return true end}
SC.PickupUI={open=function(_,item) check(item==radio,"pickup review pins the exact item") return true end}
SC.TaxiBooking={dispatchReady=true,current=function() return {generation=bookingGeneration} end,
    export=function() return {nextGeneration=bookingGeneration+1} end,
    checkRadio=function(owner,item) return owner==player and item==other,"radio_not_owned" end}
SC.TaxiService={current=function() return taxi end,isBookedPassenger=function() return player.vehicle~=nil end}
SC.UIContext={
    noteTaxiRadioAction=function(owner,item,action)
        check(owner==player and item==other,"Taxi keeps the exact owned but inactive radio")
        if action=="request" then
            bookingGeneration=bookingGeneration+1
            taxi={phase="searching",bookingGeneration=bookingGeneration}
        end
        return true,"booking_received"
    end,
    openRadioTaxiMap=function() return true end,
}
SC.ExpeditionPrototype={
    current=function() return mission end,
    sendRadioOrder=function(owner,command,arg,station,item,onReport)
        check(owner==player and item==radio and station==nil,"belt source stays distinct from station protocol")
        calls=calls+1
        if command=="progress_report" then
            check(type(onReport)=="function","panel status requests own their reverse-receipt callback")
            mission.pendingStatusReply=true
            reverseCallback=onReport
            return true,"radio_report_pending"
        end
        check(onReport==nil,"ordinary orders do not schedule a report")
        return true,"returning"
    end,
}
SC.HomeTrip={
    current=function() return mission end,
    radioState=function() return home end,
    requestRadio=function(_,verb,session,item)
        check(verb=="hold" and session=="home" and item==radio,"Home request pins session and handset")
        home.pending={id=10}
        return true,"home_radio_queued"
    end,
}
SC.UIHomeTrip={radioReportText=function(state) return state.report.place end}
SC.BaseWatch={describe=function() return watch end,isRemote=function() return watch~=nil end,
    radioAvailable=function() return true end,sendRadio=function() return true,"Base status received" end}

local function view(id,item) return assert(Orders.describe(player,id,item or radio)) end
local function action(view,id)
    for _, row in ipairs(view.actions) do if row.id==id then return row end end
end
local function issue(view,id,item) return Orders.issue(player,view.id,view.session,item or radio,id) end

mission={radioSession="trip",scout={kind="scout",phase="outbound"},leader={name="June"},radioTextHooked=true}
local expedition=view("expedition")
check(action(expedition,"status") and action(expedition,"recall"),"scouts now show status and recall")
local accepted, pending = issue(expedition,"status")
check(accepted and pending=="radio_report_pending" and calls==1,"live Expedition status queues once")
local calling = view("expedition")
check(calling.notice.state=="calling" and calling.report==nil,"forward receipt is Calling without an invented report")
for _, row in ipairs(calling.actions) do
    check(not row.enabled and row.reason=="radio_busy","pending status temporarily disables Expedition actions")
end
local repeated, busy = issue(expedition,"status")
check(not repeated and busy=="radio_busy" and calls==1,"calling status cannot issue again")
local firstReply=reverseCallback
mission.pendingStatusReply=nil
firstReply(true,"progress_acknowledged","Two crates recovered")
check(view("expedition").notice.state=="reply" and view("expedition").report.text=="Two crates recovered",
    "the deferred verified reverse receipt publishes the Expedition report")

check(issue(expedition,"status") and view("expedition").report.text=="Two crates recovered",
    "a new report request keeps the previous verified report while calling")
firstReply(true,"progress_acknowledged","Old callback")
check(view("expedition").notice.state=="calling" and view("expedition").report.text=="Two crates recovered",
    "an older callback cannot settle the current call")
mission.pendingStatusReply=nil
reverseCallback(false,"radio_no_return_ack")
check(view("expedition").notice.state=="failed" and view("expedition").notice.reason=="radio_no_return_ack"
    and view("expedition").report.text=="Two crates recovered",
    "a missing reverse acknowledgment leaves the previous verified report visible")
active=other
local stale, staleReason = issue(expedition,"recall")
check(not stale and staleReason=="radio_inactive" and calls==2,"a newly active handset cannot authorize a stale clicked one")
active=nil
on=false
check(action(view("expedition"),"status").reason=="radio_off","an off belt radio revives the actual local power message")
active,on=radio,true
mission.scout.pause={reported=true}
expedition=view("expedition")
check(expedition.urgent and expedition.actions[1].id=="hold" and not action(expedition,"recall"),
    "blocked-route actions take priority and avoid duplicate recall")
check(issue(expedition,"status"),"old session starts a status request")
local replacedReply=reverseCallback
mission={radioSession="trip",scout={kind="scout",phase="outbound"},leader={name="Mara"},radioTextHooked=true}
replacedReply(true,"progress_acknowledged","Reply from a replaced mission")
check(view("expedition").notice==nil and view("expedition").report==nil,
    "a replacement mission sharing a restored session ID ignores the old callback and history")
check(issue(view("expedition"),"status"),"new mission starts a request")
local resetReply=reverseCallback
Orders.reset()
mission.pendingStatusReply=nil
resetReply(true,"progress_acknowledged","Reply after world reset")
check(view("expedition").notice==nil and view("expedition").report==nil,
    "a late reply cannot resurrect a reset radio panel session")

mission={radioSession="home",scout={kind="home",travelMode="drive"},leader={name="June"}}
home={actions={status={enabled=true},hold={enabled=true},come_back={enabled=true}}}
local journey=view("home")
check(action(journey,"come_back").hintKey~=nil,"drive recall preserves its cargo consequence hint")
check(issue(journey,"hold") and view("home").notice.state=="calling","queueing is not a reply")
home.pending=nil
home.lastReply={id=10,acknowledged=true,reason="home_radio_holding"}
home.report={at=91,place="Near camp"}
check(view("home").notice.state=="reply" and view("home").report.text=="Near camp","verified Home reply replaces pending")
mission=nil

watch={radioSession="watch",leaderName="Cal"}
check(issue(view("watch"),"status") and view("watch").notice.state=="reply","Base Watch reports a confirmed reverse reply")
watch=nil

pickup={requestId="pickup-1",phase="outbound"}
check(issue(view("pickup"),"status") and view("pickup").notice.state=="reply","native pickup receipt is a reply")
pickup.near=true
check(issue(view("pickup"),"status") and view("pickup").notice.state=="accepted","local pickup contact is not a radio reply")
check(not issue(view("pickup"),"pickup_update") and view("pickup").notice.state=="calling","planned update remains pending")
pickup.updateRequested=nil
pickup.radioUpdate={source=radio,okay=true,receipt={}}
check(view("pickup").notice.state=="reply","deferred pickup update acquires its eventual receipt")
pickup=nil

local inactive=view("taxi",other)
check(action(inactive,"taxi_book").enabled and issue(inactive,"taxi_book",other),"Taxi works from the exact owned inactive radio")
local searching=view("taxi",other)
check(searching.notice.state=="accepted" and Orders.contacts(player)[1].id=="taxi","active Taxi is first and makes no radio-booking receipt claim")
taxi.phase="pickup_drive"
check(view("taxi",other).notice.state=="accepted" and not issue(searching,"taxi_update",other),
    "Taxi history survives a phase change, but older phase-specific actions do not")
taxi.phase,player.vehicle="ready_to_depart",{}
local boarded=view("taxi",other)
check(#boarded.actions==1 and action(boarded,"taxi_map") and issue(boarded,"taxi_map",other),
    "the seated ready fare links to the map instead of radio dispatch")
print("RADIO_ORDERS_PASS checks="..checks)
