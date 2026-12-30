-- SPDX-License-Identifier: MIT
-- Controllable world observations for the actual public story. API binding
-- and the save format run separately in the kit and integration tests.
local f = { events = {}, actions = {}, book = {}, player = {}, clock = 100 }
HomeTest = f
Events = { OnFillWorldObjectContextMenu = { Add = function(cb) f.menu = cb end } }
local p = f.player
function p:getX() return self.x end
function p:getY() return self.y end
function p:getZ() return self.z end
function p:getPlayerNum() return 0 end
function p:isDead() return false end
function getPlayer() return p end
function instanceof(object, kind) return object.kind == kind end
function f.device(kind, on, tv)
    local d = { kind = kind, power = on, writes = 0 }
    function d:getDeviceData() return self end
    function d:getIsTelevision() return tv == true end
    function d:getIsTurnedOn() return self.power end
    function d:setIsTurnedOn(value)
        self.power, self.writes = value, self.writes + 1
    end
    return d
end
function getCell()
    return { getGridSquare = function(_, x, y, z)
        if x == 10744 and y == 9411 and z == 1 then
            if not f.bedside then return nil end
            return {
                getRoom = function() return f.otherRoom or "bedroom" end,
                getObjects = function() return {
                    size = function() return #f.bedside end,
                    get = function(_, i) return f.bedside[i + 1] end,
                } end,
            }
        end
        return {
            getRoom = function() if x == 10748 and y == 9414 and z == 1 then return "bedroom" end end,
            isCanSee = function() return f.visible end,
        }
    end }
end
function getGameTime() return { getWorldAgeHours = function() return f.clock end } end

local lf = { save = {}, people = {}, quests = {}, scenarios = {}, events = {}, player = {},
    places = {}, timers = {}, dialogue = {}, companions = {}, interactions = {}, tasks = {} }
function require(module)
    assert(module == "LivingFellowsAPI")
    return { supports = function(v) return v == "1.0" end, addon = function(d)
        assert(d.id == "example.tildeath" and d.api == "1.0")
        return lf
    end }
end
function lf.save.data(data) f.story = data return data end
function lf.events.on(name, callback) assert(not f.events[name]) f.events[name] = callback return true end
function lf.scenarios.define(d) f.def = d return true end
function lf.scenarios.current() return f.answer, f.status end
function lf.tasks.every(t) f.tick = t.run return true end
function lf.timers.start(name, hours)
    assert(name == "visitor" and hours == 0.5)
    f.starts = f.starts + 1
    return not f.noTimer
end
function lf.timers.get(name) if f.noTimer then return nil, "timer_not_found" end return 0 end
function lf.places.trackZone(name, shape)
    assert(name == "home" and shape.z == nil and shape.x1 == 10744 and shape.y2 == 9416)
    f.tracked = f.tracked + 1
    return true
end
function lf.places.zoneStatus(name) assert(name == "home") return f.zone end
function lf.places.watch(shape, enter, leave)
    assert(shape.who == "companions")
    f.enter, f.leave = enter, leave
    return 42
end
function lf.places.unwatch(h) assert(h == 42) f.stopped = true return true end
function lf.places.stopZone(name) assert(name == "home") f.ended = true return true end
function lf.places.door(at, side)
    assert((at.x == 10744 and at.y == 9413 and side == "west")
        or (at.x == 10750 and at.y == 9414 and side == "south"))
    return f.doors[side]
end
function lf.places.inspect(at)
    if f.unknown then return { loaded = false } end
    local outside = at.x < 10744 or at.y > 9416
    local kitchen = at.x == 10746 and at.y == 9410 and at.z == 0
    return { loaded = true, hasBuilding = not outside, outside = outside, occupied = false,
        room = kitchen and "kitchen" or "bedroom", walkable = true, hasFloor = true,
        onFire = kitchen and f.fire or false, burntOut = false }
end
function lf.places.stove(at)
    assert(at.x == 10746 and at.y == 9410 and at.z == 0)
    return f.oven
end

function lf.people.find(key)
    if key == "kate" then return f.kate and f.kate.id, f.fate end
    assert(key == "bobby")
    return f.bobby and f.bobby.id, f.left
end
function lf.people.get(id)
    if f.kate and id == f.kate.id then return f.kate end
    if f.bobby and id == f.bobby.id then return f.bobby end
end
function lf.people.setCanRecruit(key, can) assert(key == "bobby" and not can({})) return true end
function lf.people.rescueStatus(id) assert(id == "n1") return f.help end
function lf.people.carry(id) assert(id == "n1") f.carries = f.carries + 1 return true end
function lf.people.assist(id) assert(id == "n1") f.assists = f.assists + 1 return true end
function lf.people.spawn(a)
    assert(a.identity.forename == "Bobby" and a.identity.surname == "Collins", "home story: visitor identity")
    assert(a.key == "bobby" and a.recruited == false and a.how == "walk_in" and a.at.x < 10744, "home story: visitor key")
    assert(a.stayGameHours <= 2 and a.canRecruit and not a.canRecruit({}) and not a.clear)
    f.requests = f.requests + 1
    return 101
end
function lf.people.spawnStatus(h) assert(h == 101) return f.spawnState, f.spawnReason end
function lf.people.say(id, words)
    if id == "b1" then
        f.warnings = f.warnings + 1
    else
        assert(id == "n1")
        if words == "Shut the door, honey. Are you hurt?" then
            f.greetings = f.greetings + 1
            if f.silence then return false, f.silence end
        end
    end
    return true
end
function lf.people.standoff(ids, d)
    assert(#ids == 1 and ids[1] == "b1" and d.take[1].type == "Base.Bandage" and d.take[1].count == 1)
    f.demands = f.demands + 1
    return "d1"
end
function lf.people.standoffStatus(h) assert(h == "d1") return f.result, f.reason end
function lf.people.leave(id) assert(id == "b1") f.leaves = f.leaves + 1 return true end
function lf.companions.remember(id, text) assert(id == "n1") f.memories = f.memories + 1 return true end
function lf.interactions.define(d) f.actions[d.name] = d return true end
function lf.dialogue.define(d) f.dialogue = d return true end
function lf.dialogue.open(id, name, options)
    assert(id == "n1" and name == f.dialogue.name)
    f.lines = options.values
    return not f.interrupted
end
function lf.player.think(text) f.thought = text return true end
function lf.quests.get(name) assert(name == "home") return f.book[name] end
function lf.quests.set(name, entry)
    assert(not f.book[name] or f.book[name].state == "open")
    f.writes = f.writes + 1
    entry.state = "open"
    f.book[name] = entry
    return true
end
function lf.quests.finish(name, result)
    assert(f.book[name].state == "open")
    f.book[name].state = result
    f.finishes = f.finishes + 1
    return true
end
