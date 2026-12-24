-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 Folk start and status (0.27.464) in the real
-- game. When the run's config asks for this probe, a test add-on registers on
-- the 1.4 preview as the game loads and defines a Folk with a background, two
-- skills and a starting trust and bond. The probe places that Folk near the
-- player and reads the real body: its profession, its perk levels and its
-- trust and bond. lf.folk.get reads the Folk waiting, then active with its
-- person ID, then met once the player has seen them; after a recruitment it
-- reads recruited with the companion's ID, and after the player dismisses
-- them, left.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local FOLK, TRUST, BOND = "live.probe:rook", 37, 14
-- Perk IDs, not the names the game shows: Carpentry is Woodwork, First Aid is
-- Doctor. A carpenter starts at Woodwork 4 and Doctor 0, so both levels differ
-- from the background's own, and Woodwork is set exactly even though lower.
local SKILLS = { Woodwork = 2, Doctor = 3 }

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(CONFIG_FILE)
        or type(getFileReader) == "function" and getFileReader(CONFIG_FILE, true) or nil
    if not reader then return nil end
    local found
    while true do
        local line = reader:readLine()
        if line == nil then break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    reader:close()
    return found
end

-- Registration has to happen while the game loads, before add-ons seal.
local addon, registerFailure, defined, defineWhy, definePath
if configured("folk_status_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.probe", name = "Live probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            defined, defineWhy, definePath = addon.folk.define({ name = "rook",
                identity = { forename = "Rook", surname = "Tester", gender = "male", background = "carpenter" },
                appearance = { outfit = "Tourist" }, where = { roadside = true }, moves = "roadside",
                skills = SKILLS, relationship = { trust = TRUST, bond = BOND },
                canRecruit = function() return true end })
        end
    else
        registerFailure = "preview_unavailable"
    end
end

local function disableArrivals(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end

local function occupied(square)
    local movers = square and square:getMovingObjects()
    return movers ~= nil and movers:size() > 0
end

-- The farthest free square, nearest to farthest m out, on a straight clear
-- line from the player (no wall, window or door between, same side of walls).
local function clearLine(U, actor, nearest, farthest)
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local from = actor:getCurrentSquare()
    local outside = from and from:isOutside()
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local previous, best = from, nil
        for distance = 1, farthest do
            local square = squareAt(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:isOutside() ~= outside then break end
            if distance >= nearest and not occupied(square) then best = square end
            previous = square
        end
        if best then return best end
    end
end

local function describe(status)
    if type(status) ~= "table" then return tostring(status) end
    return "state=" .. tostring(status.state) .. " stage=" .. tostring(status.stage) .. " met=" .. tostring(status.met)
        .. " person=" .. tostring(status.person) .. " companion=" .. tostring(status.companion)
end

local function level(actor, name)
    local ok, value = pcall(function() return actor:getPerkLevel(Perks.FromString(name)) end)
    return ok and value or nil
end

-- What the real body carries: profession, the two perk levels, trust and bond.
local function body(SC, actor)
    local profession = CharacterProfession.get(ResourceLocation.of("base:carpenter"))
    local current = actor:getDescriptor():getCharacterProfession()
    local state = SC.Commands.peek(actor) or {}
    return {
        carpenter = profession ~= nil and current == profession,
        profession = tostring(current),
        carpentry = level(actor, "Woodwork"), doctor = level(actor, "Doctor"),
        trust = state.trust, bond = state.bond,
    }
end

local function bodyReport(b)
    return "carpenter=" .. tostring(b.carpenter) .. " (" .. b.profession .. ") Carpentry=" .. tostring(b.carpentry)
        .. " Doctor=" .. tostring(b.doctor) .. " trust=" .. tostring(b.trust) .. " bond=" .. tostring(b.bond)
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.folkStatus = H.folkStatus or {}
    local s = H.folkStatus
    local function fail(name, detail)
        result("FAIL", "folk_status_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local player = H.player
    if H.phase == "api_folk_load" then
        if not s.loadAt then
            disableArrivals(SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if defined ~= true then
            return fail("define", tostring(defineWhy) .. " at " .. tostring(definePath))
        end
        s.met, s.recruited = {}, {}
        addon.events.on("folk.met", function(data) s.met[#s.met + 1] = data end)
        addon.events.on("folk.recruited", function(data) s.recruited[#s.recruited + 1] = data end)
        local waiting = addon.folk.get("rook")
        local missing, missingWhy = addon.folk.get("nobody")
        check("folk_status_waiting", type(waiting) == "table" and waiting.state == "waiting" and waiting.met == false
                and waiting.stage == "unmet" and waiting.person == nil and missing == nil
                and missingWhy == "folk_not_found",
            describe(waiting) .. " nobody=" .. tostring(missingWhy))
        setPhase("api_folk_spawn", current)
        return
    end
    -- Placed the way LF places a roadside Folk, 3 to 5 m from the player.
    if H.phase == "api_folk_spawn" then
        if not s.group then
            local square = clearLine(U, player, 3, 5)
            if not square then return fail("site", "no clear line 3 to 5 m from the player") end
            local definition = SC.Oddballs.definition(FOLK)
            if not definition then return fail("define", "the Folk is not bound") end
            local point = { x = square:getX(), y = square:getY(), z = square:getZ() }
            local group, why = SC.Factions.createOddballGroup({ kind = "roamer", spawn = point, anchor = point,
                house = { id = "folk-status-live", anchor = point, interior = { point }, openings = {},
                    bounds = { x1 = point.x - 8, x2 = point.x + 8, y1 = point.y - 8, y2 = point.y + 8, z = point.z },
                    roomGroup = "outdoor_fixture" } }, definition, false)
            if not group then return fail("spawn", tostring(why)) end
            s.group = group
            return
        end
        local actor = SC.OddballKit.livingActor(s.group)
        if not actor then
            if waited(60000) then return fail("spawn", "no Folk body after 60 s") end
            return
        end
        s.actor, s.id = actor, SC.Registry.idOf(actor)
        setPhase("api_folk_body", current)
        return
    end
    -- The real body: background, exact skills, starting trust and bond.
    if H.phase == "api_folk_body" then
        if not waited(2000) then return end
        local b = body(SC, s.actor)
        local status = addon.folk.get("rook")
        check("folk_status_body", b.carpenter and b.carpentry == SKILLS.Woodwork and b.doctor == SKILLS.Doctor
                and b.trust == TRUST and b.bond == BOND, bodyReport(b))
        check("folk_status_active", type(status) == "table" and status.state == "active"
                and status.person ~= nil and status.person == s.id and status.companion == nil,
            describe(status) .. " actor=" .. tostring(s.id))
        setPhase("api_folk_meet", current)
        return
    end
    -- The player sees them within 6 m: LF's own meeting marks them met.
    if H.phase == "api_folk_meet" then
        local status = addon.folk.get("rook")
        -- Add-on events arrive a tick after the change, with the qualified ID.
        if not (status and status.met and #s.met > 0) and not waited(30000) then return end
        local event = s.met[#s.met]
        check("folk_status_met", status ~= nil and status.met == true and status.state == "active"
                and status.folk == FOLK and event ~= nil and event.folk == FOLK,
            describe(status) .. " event=" .. tostring(event and event.folk) .. " after "
                .. tostring(current - H.phaseStartedAt) .. " ms")
        getCore():TakeFullScreenshot("lf-folk-status-met.png")
        setPhase("api_folk_join", current)
        return
    end
    -- Recruited through LF's own trial (forced, so no conditions apply here):
    -- active during the trial, recruited with the companion's ID after.
    if H.phase == "api_folk_join" then
        local Recruitment = SC.FactionRecruitment
        if not s.asked then
            s.asked = { Recruitment.ask(s.group, player, true) }
            s.trial = { Recruitment.startTrial(s.group, player, true) }
            s.during = addon.folk.get("rook")
            s.joined = { Recruitment.decide(s.group, player, "join") }
            return
        end
        local status = addon.folk.get("rook")
        if not (status and status.state == "recruited" and #s.recruited > 0) and not waited(20000) then return end
        local companion = status and status.companion and SC.Registry.byId(status.companion)
        local actor = companion and companion.actor
        local b = actor and body(SC, actor) or nil
        local event = s.recruited[#s.recruited]
        check("folk_status_trial", s.asked[1] == true and s.trial[1] == true and type(s.during) == "table"
                and s.during.state == "active" and s.during.person == s.id,
            "ask=" .. tostring(s.asked[1]) .. "/" .. tostring(s.asked[2]) .. " trial=" .. tostring(s.trial[1]) .. "/"
                .. tostring(s.trial[2]) .. " during " .. describe(s.during))
        check("folk_status_recruited", s.joined[1] == true and status ~= nil and status.state == "recruited"
                and status.person == nil and actor ~= nil and status.companion == SC.Registry.idOf(actor)
                and event ~= nil and event.folk == FOLK and event.companion == status.companion,
            "join=" .. tostring(s.joined[1]) .. "/" .. tostring(s.joined[2]) .. " " .. describe(status)
                .. " event=" .. tostring(event and event.companion))
        -- The same body: skills stay, LF's recruitment bonus goes on top of trust.
        check("folk_status_companion_body", b ~= nil and b.carpenter and b.carpentry == SKILLS.Woodwork
                and b.doctor == SKILLS.Doctor and type(b.trust) == "number" and b.trust >= TRUST,
            b and bodyReport(b) or "no companion body")
        s.companionId = status and status.companion
        setPhase("api_folk_dismiss", current)
        return
    end
    -- The player dismisses them: left, and the ending stays after a reload.
    if H.phase == "api_folk_dismiss" then
        if not s.dismissed then
            if not waited(2000) then return end
            if not s.companionId then return fail("dismiss", "no companion to dismiss") end
            s.dismissed = { SC.Commands.issue(s.companionId, "dismiss", nil, player) }
            return
        end
        local status = addon.folk.get("rook")
        if not (status and status.state == "left") and not waited(10000) then return end
        check("folk_status_left", s.dismissed[1] ~= false and s.dismissed[1] ~= nil and status ~= nil
                and status.state == "left" and status.companion == s.companionId and status.met == true,
            "dismiss=" .. tostring(s.dismissed[1]) .. "/" .. tostring(s.dismissed[2]) .. " " .. describe(status))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCFolkStatusProbe = Probe
return Probe
