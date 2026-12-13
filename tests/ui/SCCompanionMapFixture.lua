-- SPDX-License-Identifier: MIT

require = function(name)
    assert(name == "ISUI/Maps/ISMiniMap" or name == "ISUI/Maps/ISWorldMap"
        or name == "SCExpeditionMap" or name == "SCContextMenu" or name == "SCUIExpeditionNotes"
        or name == "ISUI/ISContextMenu")
    return true
end

UIFont = { Small = "Small" }

local records = {}
SCCompanionMapFixture = {
    records = records,
    baseRenderCount = 0,
    reports = {},
    factions = {},
}

ISMiniMapInner = {
    render = function(self)
        SCCompanionMapFixture.baseRenderCount = SCCompanionMapFixture.baseRenderCount + 1
        self.baseRendered = true
    end,
}

Events = { OnRenderTick = {
    Add = function(callback) assert(not SCCompanionMapFixture.renderTick) SCCompanionMapFixture.renderTick = callback end,
    Remove = function(callback) assert(SCCompanionMapFixture.renderTick == callback) SCCompanionMapFixture.renderTick = nil end,
} }

ISWorldMap = {
    close = function(self) self.visible = false end,
    render = function(self)
        SCCompanionMapFixture.worldMapBaseRenderCount =
            (SCCompanionMapFixture.worldMapBaseRenderCount or 0) + 1
        self.worldMapBaseRendered = true
    end,
}

getTexture = function(path)
    assert(path == "media/ui/LootableMaps/map_house.png")
    return { path = path }
end

getTextManager = function()
    return {
        MeasureStringX = function(_, _, value)
            return #tostring(value or "") * 6
        end,
    }
end

LivingFellows = {
    Factions = {
        list = function(discoveredOnly)
            assert(discoveredOnly == true)
            return SCCompanionMapFixture.factions
        end,
    },
    Registry = {
        records = function() return records end,
    },
    Diagnostics = {
        report = function(...)
            SCCompanionMapFixture.reports[#SCCompanionMapFixture.reports + 1] = { ... }
        end,
    },
    GameplayUtil = {
        call = function(object, methodName, ...)
            local method = object and object[methodName] or nil
            if type(method) ~= "function" then return nil, false end
            local ok, value = pcall(method, object, ...)
            if not ok then return nil, false end
            return value, true
        end,
        isDead = function(actor) return actor.dead == true end,
        position = function(actor) return actor.x, actor.y, actor.z end,
        nameOf = function(actor) return actor.name end,
    },
}
