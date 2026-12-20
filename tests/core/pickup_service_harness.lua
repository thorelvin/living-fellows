-- SPDX-License-Identifier: MIT
local F,SC=PICKUP,LivingFellows
local S,check=SC.PickupService,PICKUP.check

local known, live, lastPathHandles = {}, {}, nil
local function issue(kind)
    local handle = { kind = kind }
    known[handle], live[handle] = true, true
    return handle
end
local function liveCount()
    local count = 0
    for _ in pairs(live) do count = count + 1 end
    return count
end
local function stationsLive(stations, expected)
    if not stations or #stations ~= 2 then return false end
    for _, station in ipairs(stations) do
        if (live[station] == true) ~= expected then return false end
    end
    return true
end

local radio = SC.PickupRadio
radio.caller = function(_, source)
    if known[source] then
        if live[source] then return source, nil, false end
        return nil, "radio_source_invalid"
    end
    if not source then return nil, "radio_source_invalid" end
    return issue("caller"), nil, true
end
radio.stations = function() return { issue("station"), issue("station") } end
radio.path = function(_, _, source)
    if not F.deliver then return nil, "pickup_no_radio_contact" end
    assert(live[source], "roadside check lost its caller before contact")
    local handset = issue("driver")
    lastPathHandles = { handset, issue("fallback_station") }
    return { source, handset }, nil, lastPathHandles
end
radio.releaseAll = function(handles)
    for _, handle in ipairs(handles or {}) do
        assert(live[handle], "pickup released an already released or foreign radio handle")
        live[handle] = nil
    end
end

do
    local raw = { radio = true }
    local borrowed = issue("borrowed")
    local menu = { options = 0 }
    function menu:addOption() self.options = self.options + 1 end
    check(SC.PickupUI.fillInventory(menu, F.player, raw) and menu.options == 1 and liveCount() == 1,
        "inventory option probing frees the owned caller immediately")
    check(SC.PickupUI.fillInventory(menu, F.player, borrowed) and menu.options == 2 and live[borrowed],
        "inventory option probing leaves a borrowed caller valid")

    local capture, reserve = SC.HomeTrip.captureCamp, SC.PickupJourney.reserve
    local refusal = function() return nil, "pickup_camp_changed" end
    SC.HomeTrip.captureCamp = refusal
    local function refuses(source, reason)
        local accepted, why = S.beginPreview(F.player, source)
        check(not accepted and why == reason and S.previewCurrent() == nil
            and liveCount() == 1 and live[borrowed], "preview setup refusal settles owned handles: " .. reason)
    end
    refuses(raw, "pickup_camp_changed")
    refuses(borrowed, "pickup_camp_changed")
    SC.HomeTrip.captureCamp = capture
    F.player.z = 1
    refuses(raw, "pickup_ground_floor_required")
    F.player.z = 0
    SC.PickupJourney.reserve = function() return false, "pickup_other_trip_active" end
    refuses(raw, "pickup_other_trip_active")
    SC.PickupJourney.reserve = function() error("fixture reserve threw", 0) end
    local called, failure = pcall(S.beginPreview, F.player, raw)
    check(not called and failure == "fixture reserve threw" and S.previewCurrent() == nil
        and live[borrowed] and liveCount() == 1, "thrown setup preserves its error and frees the owned caller")
    SC.PickupJourney.reserve = reserve

    local opened, preview = S.beginPreview(F.player, raw)
    check(opened and live[preview.source], "preview retains its owned caller")
    local rawCaller = preview.source
    F.detached = F.driver.id
    F.tick()
    local unavailable = preview.stations
    check(stationsLive(unavailable, true) and not preview.ready, "preview retains one station list while waiting")
    F.tick()
    check(preview.stations == unavailable and liveCount() == 4, "retry delay does not allocate replacements")
    F.detached = nil
    F.time = F.time + 2001
    F.tick()
    local rechecked = preview.stations
    check(preview.ready and rechecked ~= unavailable and stationsLive(unavailable, false)
        and stationsLive(rechecked, true) and live[rawCaller] and liveCount() == 4,
        "due retry replaces its station cache and disposes temporary roadside handles")
    check(lastPathHandles and not live[lastPathHandles[1]] and not live[lastPathHandles[2]],
        "roadside preview releases even unused temporary handles")

    check(S.select(F.driver.id, 77) and stationsLive(rechecked, false) and live[rawCaller],
        "selection drops the stale station cache while preserving the caller")
    F.tick()
    local currentStations = preview.stations
    F.deliver = false
    local accepted, why = S.request(F.player)
    check(not accepted and why == "pickup_no_radio_contact" and S.previewCurrent() == preview
        and stationsLive(currentStations, true) and live[rawCaller],
        "refused delivery retains the preview and its radio ownership")
    F.deliver = true

    local close = SC.PickupJourney.closePreview
    SC.PickupJourney.closePreview = function() return false, "pickup_loader_release_pending" end
    accepted, why = S.closePreview()
    check(not accepted and why == "pickup_loader_release_pending" and S.previewCurrent() == preview
        and stationsLive(currentStations, true) and live[rawCaller],
        "refused close keeps the context handles until native release succeeds")
    SC.PickupJourney.closePreview = close
    F.tick()
    check(S.previewCurrent() == nil and stationsLive(currentStations, false) and not live[rawCaller]
        and liveCount() == 1, "successful close retry releases the preview-owned handles")

    opened, preview = S.beginPreview(F.player, borrowed)
    check(opened and preview.source == borrowed, "preview borrows the caller unchanged")
    F.tick()
    local cached = preview.stations
    check(S.request(F.player) and S.current() == preview and stationsLive(cached, true) and live[borrowed],
        "promotion retains the shared context cache and does not close a borrowed caller")
    local release = SC.PickupJourney.releaseLocal
    SC.PickupJourney.releaseLocal = function() return true end
    check(S.endHere() and S.current() == nil and stationsLive(cached, false) and live[borrowed],
        "ending a pickup in person releases its station cache and preserves borrowed caller")
    SC.PickupJourney.releaseLocal = release

    opened, preview = S.beginPreview(F.player, raw)
    check(opened, "raw preview is available for reset")
    F.tick()
    rawCaller, cached = preview.source, preview.stations
    check(S.reset() and S.previewCurrent() == nil and not live[rawCaller] and stationsLive(cached, false)
        and live[borrowed] and liveCount() == 1, "world reset releases preview-owned handles only")
    radio.releaseAll({ borrowed })
end

local followerState=SC.Commands.peek(F.follower)
F.follower.z=1
check(#SC.PickupDispatch.party(F.player)==1,"nearby party eligibility uses horizontal distance across floors")
F.follower.z=0 F.follower.x=186
check(#SC.PickupDispatch.party(F.player)==0,"companions beyond 35 metres are not summoned")
F.follower.x=151 followerState.rideWithPlayer=false
check(#SC.PickupDispatch.party(F.player)==0,"ride opt-out is respected")
followerState.rideWithPlayer=true followerState.followCarSqlId=88
check(#SC.PickupDispatch.party(F.player)==0,"separate car assignment is respected")
followerState.followCarSqlId=nil followerState.order="stay"
check(not SC.PickupDispatch.stillComing("sc-follower",F.car),"a changed companion order releases its boarding wait")
followerState.order="follow"
F.detached="sc-driver"
check(S.beginPreview(F.player,{radio=true}),"cold preview opens before driver restoration") F.tick()
check(not S.previewCurrent().ready,"pending camp driver is not replaced by a fabricated actor")
F.detached=nil F.time=F.time+2001 F.tick()
check(S.previewCurrent().ready,"cold preview rescans after the real driver finishes restoring")
S.closePreview()
local function ready()
    local okay,reason=S.beginPreview(F.player,{radio=true}) check(okay,"preview opens: "..tostring(reason))
    F.tick() check(S.previewCurrent().ready,"real pair and stop ready")
end
do
    SC.Driving.isImpaired = function(actor) return actor and actor.impaired == true end
    F.driver.impaired = true
    check(S.beginPreview(F.player,{radio=true}),"preview opens with an impaired camp driver")
    F.tick()
    local preview=S.previewCurrent()
    check(not preview.ready and preview.reason=="driver_impaired" and #preview.drivers==0
        and #preview.driverOptions==1 and preview.driverOptions[1].impaired,
        "automatic pickup filters the impaired driver while preserving the reason and named option")
    F.tick()
    check(preview.reason=="driver_impaired","impaired refusal survives bounded scan cooldown")
    F.driver.impaired=false
    F.time=F.time+2001 F.tick()
    check(preview.ready,"automatic pickup can select the driver again once sober")
    F.driver.impaired=true
    local accepted,reason=S.request(F.player,{radio=true})
    check(not accepted and reason=="driver_impaired" and not F.claim,
        "booking fails before reserving the vehicle when the driver became impaired since review")
    F.driver.impaired=false
    local deliver=SC.PickupRadio.deliver
    SC.PickupRadio.deliver=function(...)
        local okay,receipt=deliver(...)
        F.driver.impaired=true
        return okay,receipt
    end
    accepted,reason=S.request(F.player,{radio=true})
    check(not accepted and reason=="driver_impaired" and not F.claim and not S.current(),
        "the booking rechecks after radio and rolls back a provisional car claim")
    SC.PickupRadio.deliver=deliver
    check(S.closePreview(),"impaired pickup fixture releases its preview")
    local resident=SC.BaseLife.resident
    SC.BaseLife.resident=function(id)
        if id==F.follower.id then return {baseId=F.camp.id,duty=true} end
        return resident(id)
    end
    F.follower.x,followerState.order=110,"base_duty"
    check(S.beginPreview(F.player,{radio=true}),"preview opens with an alternative sober driver")
    F.tick()
    preview=S.previewCurrent()
    check(preview.ready and preview.driverId==F.follower.id,
        "automatic camp pickup chooses the other sober resident")
    check(S.select(F.driver.id,nil),"the named impaired resident can be reviewed")
    F.tick() F.tick()
    check(not preview.ready and preview.reason=="driver_impaired",
        "explicitly selecting the impaired resident never dispatches the sober alternative")
    F.driver.impaired=false
    F.follower.x,followerState.order=151,"follow"
    SC.BaseLife.resident=resident
    check(S.closePreview(),"alternate pickup fixture releases its preview")
end
ready()
F.deliver=false
local okay,reason=S.request(F.player,{radio=true})
check(not okay and reason=="pickup_no_radio_contact" and S.current()==nil and F.claim==nil,"undelivered dispatch has no authority")
F.deliver=true
check(S.request(F.player,{radio=true}),"acknowledged dispatch")
local ctx=S.current()
local activeStations = ctx.stations
check(stationsLive(activeStations, true) and liveCount() == 2,
    "dispatch releases its owned caller and carries only the cached stations into the active journey")
check(ctx.driverId=="sc-driver" and ctx.carSqlId==77 and ctx.seats["sc-follower"]==2 and ctx.playerSeat==1,"exact pair and party seats")
F.tick() check(ctx.phase=="board_driver","view acquired before driver boards")
S.step(F.driver,F.player,{}) F.tick() F.tick()
check(ctx.phase=="outbound" and F.drive~=nil and F.view=="pickup","empty outbound owns view")
F.driver.impaired=true F.tick()
check(ctx.phase=="held" and ctx.reason=="driver_impaired" and not F.drive,
    "the driver holds and stops an active pickup on newly observed impairment")
check(select(2,S.retry({radio=true}))=="driver_impaired","retry cannot resume the impaired driver")
F.driver.impaired=false
check(S.retry({radio=true}),"the original pickup resumes when the driver is sober")
F.tick() F.tick()
check(ctx.phase=="outbound" and F.drive~=nil,"sober retry reinstates the exact original driver")
local old=ctx.pickup
local roadside=SC.TaxiService.findRoadsideStop
SC.TaxiService.findRoadsideStop=function(at,search,accepts)
    if not search then return nil,nil,{} end
    return roadside(at,nil,accepts)
end
F.player.x=155
local pending,pendingReason=S.updatePickup({radio=true})
check(not pending and pendingReason=="pickup_finding_road" and ctx.pickup==old and ctx.updateRequested,
    "bounded search keeps the agreed point while its explicit update is pending")
F.tick()
check(ctx.pickup.x==155 and ctx.pickup~=old and not ctx.updateRequested,
    "one explicit update continues its search and changes the point only after delivery")
SC.TaxiService.findRoadsideStop=roadside F.tick()
old=ctx.pickup
local homeRoute=SC.ExpeditionRoute.planFromPoint
SC.ExpeditionRoute.planFromPoint=function() return nil,"no_route" end
local changed,why=S.updatePickup({radio=true})
check(not changed and why=="pickup_no_return_route" and ctx.pickup==old and F.drive~=nil,
    "pickup update reserves a real return route before changing the agreed point")
SC.ExpeditionRoute.planFromPoint=homeRoute
local deliver=SC.PickupRadio.deliver
SC.PickupRadio.deliver=function(...)
    local delivered,receipt=deliver(...)
    F.states[F.driver].commandSerial=5
    return delivered,receipt
end
local stale,staleReason=S.updatePickup({radio=true})
check(not stale and staleReason=="pickup_request_changed" and ctx.pickup==old,
    "an order changed during the native reply invalidates its stale update callback")
SC.PickupRadio.deliver=deliver F.states[F.driver].commandSerial=4
F.deliver=false F.player.x=160
check(not S.updatePickup({radio=true}) and ctx.pickup==old and F.drive~=nil,"failed update keeps agreed orders")
check(not S.cancel({radio=true}) and ctx.phase=="outbound","failed cancellation keeps driving")
F.deliver=true
local originalStop=SC.Driving.stop
SC.Driving.stop=function() return false,"pickup_waiting_for_stop" end
check(S.updatePickup({radio=true}) and ctx.pickup.x==160 and ctx.phase=="acquire_outbound",
    "delivered update is retained while the original car is still stopping")
F.tick()
check(ctx.phase=="acquire_outbound" and F.drive~=nil,"new route waits for release of the old wheel lease")
SC.Driving.stop=originalStop
F.tick() F.tick()
SC.ActionSupervisor={current=function() return {owner="medical"} end}
S.suspendForSurvival(F.driver,false)
check(ctx.phase=="held" and F.drive==nil,"an already active medical action stops the journey before decision ownership yields")
SC.ActionSupervisor=nil S.suspendForSurvival(F.driver,false)
check(S.retry({radio=true}),"medical hold has an explicit acknowledged retry") F.tick() F.tick()
F.arrive() F.tick()
check(ctx.phase=="waiting_board" and F.drive==nil and F.view==nil and F.reservation==ctx.requestId,"parked waiting releases wheel and visible view only")
check(not S.departHome(false),"cannot drive without booked player")
F.seat(F.player,1)
check(not S.departHome(false) and ctx.phase=="waiting_board","missing follower holds departure")
F.seat(F.follower,2)
F.snapGoal=true
check(S.depart({x=180,y=110,z=0},false),"local destination accepted with party seated")
check(ctx.destination.y==100,"map destinations use the reachable road stop")
F.snapGoal=nil
F.tick() F.tick()
check(ctx.phase=="ride" and F.drive.options.passenger==F.player and F.view==nil,"exact booked passenger lease in primary view")
local saved=S.export()
check(saved.state=="active" and saved.active.phase=="ride" and saved.active.restorePoint~=nil,"passenger journal has a restart anchor")
check(saved.active.actor==nil and saved.active.source==nil and saved.active.plan.vehicle==nil,"journal has no native object references")
F.arrive() F.tick()
check(ctx.phase=="drop_wait" and F.drive==nil,"drop-off waits for normal exits")
F.tick() check(ctx.phase=="drop_wait","never takes remaining passengers on empty return")
F.exit(F.player) F.tick() check(ctx.phase=="drop_wait","follower exit also required")
F.exit(F.follower) F.roadStop=true F.tick() F.tick() F.tick()
check(ctx.phase=="returning" and F.drive~=nil and F.view=="pickup" and F.drive.options.passenger==nil,"view reacquired before empty return")
F.arrive()
check(ctx.phase=="returning" and F.approaches==1,"road arrival continues towards the actual camp bay")
F.arrive() F.arrive() F.tick() F.roadStop=nil
check(ctx.phase=="exit_driver","original bay verified before exit")
S.step(F.driver,F.player,{}) F.tick()
F.driver.x,F.driver.y=100,100 F.tick() F.tick()
check(S.current() and S.current().phase=="finish" and F.detached=="sc-driver","native commit may detach before completing")
F.missing=true
F.tick()
check(S.current()==nil and F.claim==nil and F.reservation==nil,"remote completion releases all service authority")
check(stationsLive(activeStations, false) and liveCount() == 0, "remote finish releases the active station cache")
F.missing=false
check(S.export().outcome.result=="returned" and S.export().preferred.carSqlId==77,"successful pair remembered")
local idle=S.export()
S.reset() check(S.restore(idle) and S.current()==nil,"idle journal round trip")
S.reset() check(S.restore(nil) and S.current()==nil,"old saves default to idle")
check(S.restore(saved),"passenger journal accepted")
F.tick() check(S.current().restoring==nil,"restoration joins exact driver")
S.reset()
saved.active.seats["sc-follower"]=1
check(not S.restore(saved) and S.current()==nil,"duplicate player seat quarantined atomically")
saved.active.seats["sc-follower"]=2 saved.active.driverId="unknown"
check(not S.restore(saved),"unowned driver journal rejected")
saved.active.driverId="sc-driver" saved.active.restorePoint.x=0/0
check(not S.restore(saved),"nonfinite restore anchor rejected")
F.player.x,F.player.y=150,100 F.exit(F.driver)
ready() check(S.request(F.player,{radio=true}),"second request") F.tick()
SC.Commands.peek(F.driver).commandSerial=5 F.tick()
check(S.current().phase=="held" and S.current().reason=="pickup_new_player_order","manual orders invalidate driving authority")
local manualDrive={manual=true}
F.drive=manualDrive F.missing=true
F.tick()
check(F.drive==manualDrive and S.step(F.driver,F.player,{})==nil
    and not S.ownsSeat(F.driver,F.car),"held pickup never stops or owns a later manual journey")
local relinquished=S.export()
check(relinquished.active.relinquished==true,"manual takeover survives the journal")
local resetStations = S.current().stations
S.prepareReset() S.reset() F.drive=manualDrive
check(stationsLive(resetStations, false) and liveCount() == 0, "world reset releases active context radio handles")
check(S.restore(relinquished),"manual takeover journal restores") F.tick()
check(S.current().relinquished and F.drive==manualDrive,"restoring relinquished view does not require or move the old car")
SC_TEST_REPORT="PICKUP_SERVICE_PASS checks="..tostring(F.checks)
