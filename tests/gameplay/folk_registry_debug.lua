-- SPDX-License-Identifier: MIT
local registry = assert(SC_TEST_FOLK_REGISTRY)
local SC = LivingFellows

registry.capture("isResidentRoom")
local routes = "siteForDefenseLeague siteForRadioVan siteForForestSoldier siteForKnight "
    .. "siteForRoyce siteForMose siteForVisitors siteForRivals siteForEbb siteForStreet siteForBigChris "
    .. "outdoorSiteFor siteForFan siteForRed siteForResident"
registry.wrap(routes .. " createAuthoredGroup")

function registry.debugSpawn(self)
    local oddballs = SC.Oddballs
    local saved = assert(oddballs.export())
    local oldUtility, oldActor, oldRandom = SC.GameplayUtil, SC.Actor, ZombRand
    local oldLoretta, oldCaleb = SC.OddballLoretta, SC.OddballCaleb
    local oldDebug = SC.Config._setForTests("debugSpawnEnabled", true)
    local player, room, building = {x = 100, y = 100, z = 0}, {}, {}
    local square = {}
    local selected, roomName, observed
    function room:getName() return roomName end
    function square:getRoom() return roomName and room or nil end
    function square:getBuilding() return roomName and building or nil end

    local function tag(name)
        return function(...)
            local args = { n = select("#", ...) }
            for index = 1, args.n do
                local value = select(index, ...)
                if value == player then
                    args[index] = "player"
                elseif value == square then
                    args[index] = "square"
                elseif value == selected then
                    args[index] = "definition"
                elseif value ~= nil then
                    assert(type(value) ~= "table", "unexpected debug site argument")
                    args[index] = value
                end
            end
            return { route = name, args = args }
        end
    end

    local overrides = {}
    for name in string.gmatch(routes, "%S+") do overrides[name] = tag(name) end
    overrides.createAuthoredGroup = function(site, definition, force)
        assert(definition == selected and observed == nil, "debug spawn selected the wrong definition")
        observed = { site = site, forced = force, id = definition.id }
        return { id = "fixture:" .. definition.id }
    end
    local previous = self.setLocalOverrides(overrides)
    SC.OddballLoretta = { siteFor = tag("Loretta.siteFor") }
    SC.OddballCaleb = { siteFor = tag("Caleb.siteFor") }
    SC.Actor = { checkBridge = function() return true end }
    SC.GameplayUtil = setmetatable({
        config = SC.Config.get,
        position = function(actor) return actor.x, actor.y, actor.z end,
        gridSquare = function() return square end,
        call = function(object, method, ...) return object[method](object, ...), true end,
    }, { __index = oldUtility })
    ZombRand = function() return 0 end

    for _, definition in ipairs(self.definitions) do
        selected = definition
        local retired, validRoom = {}, nil
        for _, other in ipairs(self.definitions) do
            if other ~= selected then retired[other.id] = "fixture_unavailable" end
        end
        for _, name in ipairs(self.roomNames) do
            if self.locals.isResidentRoom(selected.id, name) then
                validRoom = name
                break
            end
        end
        for _, mode in ipairs({"outdoors", "room"}) do
            roomName = mode == "room" and (validRoom or "fixture_unmatched") or nil
            observed = nil
            assert(oddballs.restore({ version = saved.version, seeded = {}, retired = retired }))
            local ok, reason = oddballs.debugSpawnRandom(player)
            self.emit("debug", selected.id, mode, roomName, ok, reason, observed)
        end
    end

    assert(oddballs.restore(saved))
    SC.Config._setForTests("debugSpawnEnabled", oldDebug)
    SC.GameplayUtil, SC.Actor, ZombRand = oldUtility, oldActor, oldRandom
    SC.OddballLoretta, SC.OddballCaleb = oldLoretta, oldCaleb
    self.setLocalOverrides(previous)
end
