-- SPDX-License-Identifier: MIT
-- Exercise real planner rendering and dispatch with a recording UI surface.
local M = SC_TEST_EXPEDITION_MATRIX
M.captures("SCUIExpeditions.lua", "dispatchPlan dispatchTrapLine finishDispatch addDeliveryItems TASKS TRAP_TASKS")

local taskKinds = { "scout", "search", "fish", "forage", "wood", "fuel", "trap_set", "trap_check" }
local deliveryKinds = { "scout", "search", "fish", "forage", "wood", "fuel", "trap_line", "home" }

local function text(key, ...)
    local args = { ... }
    local template = M.plannerEnglish[key]
    if template then
        return (template:gsub("%%(%d+)", function(index)
            return tostring(args[tonumber(index)] or "")
        end))
    end
    return key
end

local function draftFor(kind, travel, place)
    return {
        kind = kind, travelMode = travel, trapTravelMode = travel,
        style = "stealth", hours = 2, group = "alpha", leaderId = "sc-matrix",
        placeId = place.id, placesLoaded = true, places = { place },
        fuelSite = place, forestSite = place, forageSite = place, trapForestId = place.id,
        forageFocus = "anything", category = "food", quantity = 4,
        restockBaseDuty = true, vehicleSqlId = 23, parkingZoneId = "matrix_bay",
        woodQuantity = "full", fuelQuantity = 2,
        review = true, preview = {
            mode = travel, carSqlId = 23, carName = "Station Wagon",
            distance = 54, streets = { "Oak Street", "Park Lane" },
            fuel = 18, fuelRequired = 4, offRoadEnd = 2,
        },
    }
end

local function surface(rows, draft, roster)
    local detail = { expeditionDraft = draft, metrics = { buttonHeight = 24 },
        root = { roster = { items = { { item = roster } } } } }
    function detail:addSection(_, y, key)
        rows[#rows + 1] = { "section", y, key, text(key) }
        return y + 22
    end
    function detail:addInformationLine(_, y, key, value)
        if type(value) == "function" then value = value() end
        rows[#rows + 1] = { "line", y, key, value }
        return y + 18
    end
    local panel = { getWidth = function() return 420 end }
    function panel:addChild(widget)
        rows[#rows + 1] = { "button", widget.x, widget.y, widget.width,
            widget.height, widget.caption, widget.tooltip, widget.scExpeditionAction, widget.scTripId }
    end
    return detail, panel
end

local function delivery(kind, pending)
    return {
        kind = kind, tripId = "matrix-delivery", version = kind == "wood" and 2 or 1,
        requested = 4, collected = 3, broughtBack = 3, stored = pending and 1 or 3,
        pending = pending and 2 or 0, deliveryPending = pending,
        toolsPending = kind == "wood" and pending,
        trapLinePending = kind == "trap_line" and pending,
        trapLineReason = kind == "trap_line" and not pending and "trap_line_cargo_recovered" or nil,
        filled = 1, carriedLitres = 3, storedLitres = pending and 0 or 3,
        carFuelAdded = 2, generatorFuelUsed = 1,
        trunkPending = pending and 1 or 0, trunkUnverified = pending and 1 or 0,
        items = { { itemType = "Base.CannedCorn", finderName = "Ruth",
            finderId = "sc-matrix", carrierName = "Car trunk", carrierKind = "trunk",
            stored = not pending, amount = 3 } },
        members = { { id = "sc-matrix", name = "Ruth", shortages = { water = 1 } } },
    }
end

function M.planner()
    local SC = LivingFellows
    local expedition, planner = SC.Expedition, SC.UIExpeditions
    local tested = M.locals.SCUIExpeditions
    local actor, player = {}, {}
    local place = { id = "matrix_site", label = "Roadside Store" }
    local roster = { id = "sc-matrix", actor = actor, name = "Ruth",
        recruited = true, alive = true, available = true, group = "alpha" }
    local savedTrapLine, chosen
    M.withOverrides(function(set)
        local function missing() return false end
        set(_G, "getSpecificPlayer", function() return player end)
        set(_G, "SCSplitScreenProbe", {})
        set(_G, "UIFont", { Small = {} })
        set(_G, "ISButton", { new = function(_, x, y, width, height, caption)
            return { x = x, y = y, width = width, height = height, caption = caption,
                initialise = function() end }
        end })
        set(SC, "UI", { text = text, fitText = function(_, value) return value end })
        set(SC, "UIHomeTrip", nil)
        set(SC, "Registry", { byId = function(id) if id == roster.id then return roster end end })
        set(SC, "Commands", { describe = function(id) if id == roster.id then return roster end end })
        set(SC, "TrapLineWork", {})
        set(SC, "BaseLife", { trapLine = function() return savedTrapLine end })
        set(expedition, "current", function() return nil end)
        set(expedition, "hasCamp", function() return true end)
        set(expedition, "plannedReturnCamp", function() return nil end)
        set(expedition, "lastDebrief", function() return nil end)
        set(expedition, "pendingDeliveryReports", function() return {} end)
        set(expedition, "placeCandidates", function() return { place } end)
        set(expedition, "fishingBankCandidates", function() return { place } end)
        for _, name in ipairs({ "refreshTrapLinePreview", "refreshFuelPreview",
            "refreshForagePreview", "refreshForestPreview" }) do
            set(planner, name, missing)
        end
        for _, name in ipairs({ "startAtPlace", "startAtFishingBank", "startTrapLine",
            "startFuelCollection", "startWoodCollection", "startForage" }) do
            set(expedition, name, function(records, ...)
                assert(#records == 1 and records[1] == roster, "planner dropped its selected crew")
                chosen = { name, ... }
                return true
            end)
        end
        for _, kind in ipairs(taskKinds) do
            local tripModes = kind == "fuel" and { "drive" }
                or kind:match("^trap_") and { "straight", "drive" } or { "straight", "road", "drive" }
            for _, mode in ipairs(tripModes) do
                savedTrapLine = kind == "trap_check" and { anchor = { x = 12, y = 20, z = 0 },
                    sites = { { x = 12, y = 20, z = 0 } } } or nil
                chosen = nil
                local rows, draft = {}, draftFor(kind, mode, place)
                local detail, panel = surface(rows, draft, roster)
                local finalY = planner.build(detail, panel)
                local dispatch = kind:match("^trap_") and tested.dispatchTrapLine or tested.dispatchPlan
                local accepted, reason = dispatch(detail)
                M.emit("planner", kind .. "/" .. mode, draft.kind, accepted, reason, chosen, finalY, rows)
            end
        end
        M.emit("planner", "home/no_draft", tested.TASKS, tested.TRAP_TASKS)

        for _, reason in ipairs({ "return_delivery_queue_full", "wood_delivery_queue_full" }) do
            local detail = { expeditionDraft = {}, rebuild = missing }
            tested.finishDispatch(detail, false, reason)
            assert(detail.feedback == "The squad can't leave yet. Finish an earlier delivery to make room for this one."
                and not detail.feedbackSuccess, "queue-full launch feedback must explain how to retry")
        end
        for _, kind in ipairs(deliveryKinds) do
            for _, pending in ipairs({ false, true }) do
                local rows = {}
                local detail, panel = surface(rows, {}, roster)
                local finalY = tested.addDeliveryItems(detail, panel, 0, delivery(kind, pending))
                M.emit("delivery", kind .. "/" .. (pending and "pending" or "complete"), finalY, rows)
            end
        end
    end)
end
