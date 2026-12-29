-- SPDX-License-Identifier: MIT
local F,SC=PICKUP_RADIO,LivingFellows
local R,E,check=SC.PickupRadio,SC.RadioEndpoints,PICKUP_RADIO.check
local function noHooks() for _ in pairs(F.hooks) do return false end return true end
local caller=R.caller(F.player,F.callerRadio)
local driver=R.driver(F.driver)
local station=E.station(F.player,F.callerPC)
local camp=E.campStation(F.player,F.campPC,"base-1")
check(caller and driver and station and camp,"four real endpoint contracts")
for _,source in ipairs({caller,station}) do
    for _,target in ipairs({driver,camp}) do
        local before=F.transmissions
        check(R.exchange(source,target,"request-1","request"),"endpoint request and acknowledgement")
        check(F.transmissions==before+2,"exactly one request and one acknowledgement")
        check(noHooks(),"temporary listener released")
    end
end
do
    local original,window=SC.Scenarios,SC.Terminal.window
    SC.Terminal.window={object=F.callerPC,player=F.player,system={locked=false}}
    check(E.activeReceiver(F.player)==station.receiver,"the active terminal owns its station")
    local blocked=true
    SC.Scenarios={blocks=function(key) return blocked and key=="emma" end}
    local before=F.transmissions
    check(not E.station(F.player,F.callerPC),"the story blocks a new player station")
    check(not E.activeReceiver(F.player),"a suspended computer cannot listen for the player")
    check(not E.ready(station) and not R.exchange(station,driver,"held","request")
        and F.transmissions==before,"a retained player endpoint cannot transmit during suspension")
    check(E.ready(caller) and E.ready(camp) and R.exchange(caller,camp,"held","request")
        and F.transmissions==before+2,"handhelds and the ordinary camp relay remain usable")
    blocked=false
    local resumed=E.station(F.player,F.callerPC)
    check(resumed and E.activeReceiver(F.player)==station.receiver and R.exchange(resumed,driver,"held","request"),
        "restored terminal access issues a working station endpoint")
    E.release(resumed)
    SC.Scenarios,SC.Terminal.window=original,window
end
for _,fault in ipairs({"wrongGuid","wrongCodes","wrongDevice","distorted"}) do
    F[fault]=true
    check(not R.exchange(caller,driver,"request-1","cancel"),"uncorrelated reception cannot acknowledge: "..fault)
    check(noHooks(),"listener released after failed reception")
    F[fault]=nil
end
F.receive=false check(not R.exchange(caller,driver,"request-1","update"),"no device event means no delivery") F.receive=nil
local data=F.driverRadio.data
for _,change in ipairs({{"on",false},{"power",0},{"mic",true},{"channel",90000},{"volume",0},{"media",true},{"noTransmit",true}}) do
    local key,value=change[1],change[2]
    local prior=data[key] data[key]=value
    local before=F.transmissions
    check(not R.exchange(caller,driver,"request-1","request"),"unusable endpoint refused: "..key)
    check(before==F.transmissions,"no packet emitted through unusable hardware")
    data[key]=prior
end
local ctx={requestId="request-1",camp={id="base-1"},player=F.player,stations={camp}}
F.driver.equipped=nil
check(R.deliver(ctx,F.driver,station,"request",false),"camp EMMA locally relays to a driver without a handset")
F.driver.camp=false
check(not R.deliver(ctx,F.driver,station,"update",false),"camp relay cannot reach a departed driver without a handset")
F.driver.equipped=F.driverRadio
check(R.deliver(ctx,F.driver,station,"update",false),"departed driver can receive a direct handset update")
F.campPC.generation=2
check(not E.ready(camp),"remounted radio invalidates exact endpoint")
F.campPC.generation=1 F.campPC.borrowed=true
check(not E.ready(camp),"borrowed computer power does not run camp radio") F.campPC.borrowed=nil
F.campPC.locked=true
check(not E.ready(camp),"locking the camp computer invalidates its issued radio endpoint") F.campPC.locked=nil
F.player.x=1000
check(not E.ready(station),"caller cannot use a computer after walking away") F.player.x=100
F.driver.x,F.driver.y=3000,3000
check(not E.link(caller,driver),"range uses both actual transmitters") F.driver.x,F.driver.y=800,800
F.mutate=function() F.driverRadio.data.on=false end
check(not R.exchange(caller,driver,"request-1","cancel"),"hardware lost in native callback invalidates receipt")
F.mutate=nil F.driverRadio.data.on=true
local car={} F.player.vehicle=car F.driver.vehicle=car
check(R.deliver(ctx,F.driver,nil,"destination",true),"local car instruction needs no radio")
check(not E.validate(F.player,{kind="station",owner=F.player}),"forged endpoint refused")
check(noHooks(),"all contacts leave no listener")

-- Account for real issued capabilities by identity. The endpoints used above
-- now act as inputs owned by another caller. A failed station can only be seen
-- inside its validate call because campStation never returns the handle.
local borrowed = { [caller]=true, [driver]=true, [station]=true, [camp]=true }
local opened, closed = {}, {}
local issued, released, borrowedReleased, duplicateReleases = 0, 0, 0, 0
local insideStation = false
local portable, campStation, validate, release = E.portable, E.campStation, E.validate, E.release
local function observe(endpoint)
    if endpoint and not borrowed[endpoint] and not opened[endpoint] then
        check(E.isEndpoint(endpoint), "the fixture only records real issued endpoints")
        opened[endpoint] = true
        issued = issued + 1
    end
end
E.portable = function(...)
    local endpoint, reason = portable(...)
    observe(endpoint)
    return endpoint, reason
end
E.campStation = function(...)
    insideStation = true
    local called, endpoint, reason = pcall(campStation, ...)
    insideStation = false
    if not called then error(endpoint, 0) end
    return endpoint, reason
end
E.validate = function(owner, endpoint)
    if insideStation and endpoint and endpoint.kind == "camp_station" then observe(endpoint) end
    return validate(owner, endpoint)
end
E.release = function(endpoint)
    if borrowed[endpoint] then borrowedReleased = borrowedReleased + 1 end
    if closed[endpoint] then duplicateReleases = duplicateReleases + 1 end
    if opened[endpoint] and E.isEndpoint(endpoint) then
        closed[endpoint] = true
        released = released + 1
    end
    return release(endpoint)
end

local function borrowedIntact()
    for endpoint in pairs(borrowed) do
        if not E.validate(endpoint.owner, endpoint) then return false end
    end
    return borrowedReleased == 0
end

local function fixedPath(context, source, expected)
    local path, _, owned = R.path(context, F.driver, source)
    check((path ~= nil) == expected, "the real path matches the requested hardware/channel")
    if path then
        check(path[1].owner == F.player and path[#path].owner == F.driver and #path == 2
            and E.ready(path[1]) and E.ready(path[2]), "a direct path stays usable before its last consumer")
    end
    -- The path consumer holds its scope until it has read the endpoint path.
    -- On the baseline there is no returned ownership list, exposing the leak.
    if owned then R.releaseAll(owned) end
end

local results, failures = {}, {}
local function balanced(label, run, permittedIssueCount, repeats)
    local failureCount = 0
    local ownedLeak = 0
    for iteration = 1, repeats or 1 do
        local priorIssued, priorReleased = issued, released
        local source = iteration % 2 == 1 and F.callerRadio or caller
        run(source)
        local newIssues, newReleases = issued - priorIssued, released - priorReleased
        if newIssues ~= newReleases then
            failureCount = failureCount + 1
            ownedLeak = ownedLeak + newIssues - newReleases
        end
        check(not permittedIssueCount or newIssues == permittedIssueCount, label .. " expected real issuance count")
        check(noHooks(), label .. " removes its temporary reception hook")
        check(borrowedIntact(), label .. " preserves already-issued caller and cached station handles")
        check(duplicateReleases == 0, label .. " never releases the same owned handle twice")
    end
    results[#results+1] = label .. " calls=" .. (repeats or 1) .. " unbalanced=" .. failureCount .. " owned=" .. ownedLeak
    if failureCount > 0 then failures[#failures+1] = label end
end

local fallback = {requestId="ownership-test",camp={id="base-1"},player=F.player}
F.player.vehicle,F.driver.vehicle=nil,nil
balanced("direct path", function(source) fixedPath(ctx,source,true) end, nil, 100)
balanced("wrong channel", function(source)
    data.channel=90000
    fixedPath(fallback,source,false)
    data.channel=88000
end, nil, 100)
balanced("failed delivery", function(source)
    F.receive=false
    local before=F.transmissions
    check(not R.deliver(ctx,F.driver,source,"request",false) and F.transmissions==before+1,
        "failed native receipt cannot acknowledge")
    F.receive=nil
end, nil, 100)
balanced("accepted delivery", function(source)
    local before=F.transmissions
    local accepted, receipt=R.deliver(ctx,F.driver,source,"request",false)
    check(accepted and receipt.requestId==ctx.requestId and F.transmissions==before+2,
        "direct delivery retains its exact request and acknowledgement")
end, nil, 100)
balanced("failed acknowledgement", function()
    F.dropAck=true
    local before=F.transmissions
    check(not R.deliver(ctx,F.driver,F.callerRadio,"update",false) and F.transmissions==before+2,
        "missing ACK fails after the verified request")
    F.dropAck=nil
end, 2)
balanced("rejected caller readiness", function()
    F.callerRadio.data.volume=0
    check(not R.caller(F.player,F.callerRadio), "silent raw caller refuses after portable issuance")
    F.callerRadio.data.volume=.8
end, 1)
balanced("station validation refusal", function()
    F.campPC.borrowed=true
    check(not E.campStation(F.player,F.campPC,ctx.camp.id), "an issued draft station refuses borrowed power")
    F.campPC.borrowed=nil
end, 1)
balanced("local delivery", function()
    F.player.vehicle,F.driver.vehicle=car,car
    local before=F.transmissions
    local accepted, receipt=R.deliver(ctx,F.driver,nil,"destination",true)
    check(accepted and receipt.localContact and F.transmissions==before,
        "same-car delivery needs neither a new endpoint nor a radio transmission")
    F.player.vehicle,F.driver.vehicle=nil,nil
end, 0)
balanced("thrown native transmit", function()
    F.throwTransmit=true
    check(not R.deliver(ctx,F.driver,F.callerRadio,"cancel",false), "native throw refuses the contact")
    F.throwTransmit=nil
end, 2)

-- Both handsets can reach the station but cannot reach each other. The same
-- station endpoint has to survive as first-hop target and second-hop sender.
F.campPC.x,F.campPC.y=450,450
local spare=F.station("alternate-camp",451,451,true)
F.stationObjects={spare,F.campPC,F.callerPC}
F.callerRadio.data.range,data.range=600,600
balanced("relay with unused alternative", function()
    F.packets={}
    local accepted, receipt=R.deliver(fallback,F.driver,F.callerRadio,"status",false)
    local packets=F.packets
    F.packets=nil
    check(accepted and receipt.requestId==fallback.requestId and #packets==4
        and packets[1].receiver==F.campPC.receiver and packets[2].receiver==F.callerRadio
        and packets[3].receiver==F.driverRadio and packets[4].receiver==F.campPC.receiver
        and packets[1].guid==packets[2].guid and packets[3].guid==packets[4].guid
        and packets[2].codes=="ACK-"..packets[1].codes and packets[4].codes=="ACK-"..packets[3].codes,
        "multi-hop relay keeps its middle station ready until the second acknowledged exchange")
end, 4)
balanced("borrowed relay cache", function()
    local before=F.transmissions
    check(R.deliver(ctx,F.driver,caller,"status",false) and F.transmissions==before+4,
        "a borrowed station serves both directions and retains its existing lifetime")
end, 1)
F.stationObjects=nil
F.callerRadio.data.range,data.range=2000,2000
F.campPC.x,F.campPC.y=800,800

if #failures > 0 then
    error("H2 pickup radio ownership failures=" .. #failures .. "\n" .. table.concat(results,"\n"))
end
check(issued==released and borrowedIntact(), "all owned handles settled and borrowed endpoints still validate")
SC_TEST_REPORT="PICKUP_RADIO_PASS checks="..tostring(F.checks).." tracked="..issued.." repeated=400"
