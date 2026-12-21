-- SPDX-License-Identifier: MIT
-- One bounded, off-screen preparation pass. Never an ongoing zombie aura.
require "SCNamespace"
require "SCGameplayUtil"
local SC=LivingFellows
SC.SpawnSafety=SC.SpawnSafety or {}
local S=SC.SpawnSafety
local function U() return SC.GameplayUtil end
local function livingZombie(zombie)
    return U().isZombie(zombie) and not U().isDead(zombie)
        and not (U().isCorpseProxy and U().isCorpseProxy(zombie))
end
local function inRadius(dx,dy,radius)
    return dx*dx+dy*dy<=radius*radius
end
function S.canClear(zombie,player)
    if not livingZombie(zombie) then return false end
    if SC.Actor and SC.Actor.isCompanion and SC.Actor.isCompanion(zombie) then return false end
    -- Never dissolve somebody's active fight or a visible actor.
    if select(1,U().call(zombie,"getTarget"))~=nil then return false end
    if player then
        if U().canSee(player,zombie)==true then return false end
        local sq=U().squareOf(zombie)
        local num=select(1,U().call(player,"getPlayerNum"))
        if type(num)=="number" and select(1,U().call(sq,"isCanSee",num))==true then return false end
    end
    return true
end
function S.begin(square,player,radius)
    local x,y,z=U().position(square)
    if not x or z~=0 then return nil,"spawn_safety_square_unavailable" end
    radius=math.max(0,math.min(30,math.floor(tonumber(radius) or 8)))
    local cell=select(1,U().call(square,"getCell"))
    if not cell then return nil,"spawn_safety_cell_unavailable" end
    return {x=x,y=y,z=z,radius=radius,player=player,cell=cell,dx=-radius,dy=-radius,
        phase="scan",items={},known={},started=U().nowMs(),removed=0,index=1}
end
local function inside(job,zombie)
    local x,y,z=U().position(zombie)
    return x and z==job.z and inRadius(x-job.x,y-job.y,job.radius)
end
function S.step(job)
    if type(job)~="table" then return "failed","spawn_safety_job_unavailable" end
    if U().nowMs()-job.started>30000 then return "failed","spawn_safety_timed_out" end
    local squares,objects=0,0
    while job.phase=="scan" and squares<128 and objects<64 do
        if job.list then
            local size=select(1,U().call(job.list,"size")) or 0
            if job.listIndex>=size then job.list=nil
            else
                local zombie=select(1,U().call(job.list,"get",job.listIndex))
                job.listIndex=job.listIndex+1;objects=objects+1
                if zombie and livingZombie(zombie) and inside(job,zombie) then
                    if not S.canClear(zombie,job.player) then return "failed","spawn_safety_active_threat" end
                    if not job.known[zombie] then
                        if #job.items>=512 then return "failed","spawn_safety_population_limit" end
                        job.known[zombie]=true;job.items[#job.items+1]=zombie
                    end
                end
            end
        elseif job.dx>job.radius then job.phase="clear"
        else
            local dx,dy=job.dx,job.dy
            job.dy=job.dy+1
            if job.dy>job.radius then job.dy=-job.radius;job.dx=job.dx+1 end
            squares=squares+1
            if inRadius(dx,dy,job.radius) then
                local sq=select(1,U().call(job.cell,"getGridSquare",job.x+dx,job.y+dy,job.z))
                job.list=select(1,U().call(sq,"getMovingObjects"));job.listIndex=0
            end
        end
    end
    -- Removal changes native lists: inspect first, then mutate the retained
    -- identities, with a fresh ownership/visibility check immediately before it.
    local applied=0
    while job.phase=="clear" and job.index<=#job.items and applied<16 do
        local zombie=job.items[job.index];job.index=job.index+1;applied=applied+1
        if inside(job,zombie) and not U().isDead(zombie) then
            if not S.canClear(zombie,job.player) then return "failed","spawn_safety_changed" end
            local _,world=U().call(zombie,"removeFromWorld")
            local _,square=U().call(zombie,"removeFromSquare")
            if not world or not square then return "failed","spawn_safety_removal_failed" end
            job.removed=job.removed+1
        end
    end
    if job.phase=="clear" and job.index>#job.items then return "ready",job.removed end
    return "pending","spawn_safety_preparing"
end

-- Read-only admission for an add-on arrival in the loaded three-tile disc.
function S.checkArrival(square)
    local x,y,z=U().position(square)
    local cell=U().call(square,"getCell")
    if not cell or x==nil or y==nil or z==nil then return false end
    local radius,remaining=3,128
    for dx=-radius,radius do
        for dy=-radius,radius do
            if inRadius(dx,dy,radius) then
                local near=U().call(cell,"getGridSquare",x+dx,y+dy,z)
                local list=U().call(near,"getMovingObjects")
                local size=U().call(list,"size")
                if type(size)~="number" or size<0 or size>remaining
                    or math.floor(size)~=size then return false end
                remaining=remaining-size
                for index=0,size-1 do
                    local subject,read=U().call(list,"get",index)
                    if not read or not subject or livingZombie(subject) then return false end
                end
            end
        end
    end
    return true
end

return S
