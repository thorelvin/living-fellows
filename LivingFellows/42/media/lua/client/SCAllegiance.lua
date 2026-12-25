-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.Allegiance = SC.Allegiance or {}
local Allegiance = SC.Allegiance

-- A standoff phase in which an add-on's robbers and the party fight.
local fighting = { attacking = true, grudge = true }

local function hostileGroup(group)
    return type(group) == "table" and (group.archetype == "bandit_camp"
        or group.standing == "Hostile" or group.lifecycle == "hostile")
end

-- Facts are resolved by SCFactions so this policy remains independent of the
-- mutable registry. Direction is intentional: bandits may challenge before a
-- player-party actor is allowed to attack them, while bandits themselves remain
-- hostile to a party member once that party member is a valid target.
local function isCompliantBandit(affiliation)
    local group, member = affiliation and affiliation.group, affiliation and affiliation.member
    return group and group.archetype == "bandit_camp" and member
        and (member.surrendered == true or member.banditLeaving == true)
end

function Allegiance.isHostile(facts)
    if type(facts) ~= "table" or facts.sourceExists ~= true
        or facts.targetExists ~= true or facts.same == true then return false end
    if facts.externalHostile == true then return true end
    if facts.playerConflictHostile == true or facts.playerCampRaid == true then return true end
    -- An add-on's standoff (API 1.4): robbers and the party hold fire until
    -- it turns into a fight, as with LF's own camps.
    if facts.sourceStandoff ~= nil and facts.targetParty == true then return fighting[facts.sourceStandoff] == true end
    if facts.targetStandoff ~= nil and facts.sourceParty == true then return fighting[facts.targetStandoff] == true end
    local sourceAffiliation = facts.sourceAffiliation
    local targetAffiliation = facts.targetAffiliation
    if facts.activeRaid == true and sourceAffiliation and targetAffiliation
        and facts.sourceParty ~= true and facts.targetParty ~= true
        and sourceAffiliation.factionId ~= targetAffiliation.factionId
        and not isCompliantBandit(sourceAffiliation)
        and not isCompliantBandit(targetAffiliation) then return true end
    if sourceAffiliation and facts.targetParty == true then
        if facts.quietBandit == true then
            local bandit = sourceAffiliation.group and sourceAffiliation.group.bandit
            local engagement = bandit and bandit.engagement
            if engagement ~= "attacking" and engagement ~= "grudge" then return false end
        end
        return not isCompliantBandit(sourceAffiliation) and hostileGroup(sourceAffiliation.group)
    end
    if targetAffiliation and facts.sourceParty == true then
        local group = targetAffiliation.group
        if type(group) ~= "table" then return false end
        if group.archetype == "bandit_camp" then
            local engagement = type(group.bandit) == "table" and group.bandit.engagement
            return not isCompliantBandit(targetAffiliation)
                and (engagement == "attacking" or engagement == "grudge")
        end
        return group.standing == "Hostile" or group.lifecycle == "hostile"
    end
    return false
end

function Allegiance.relationship(facts)
    if type(facts) ~= "table" or facts.sourceExists ~= true
        or facts.targetExists ~= true then return "unknown" end
    if facts.same == true then return "self" end
    if Allegiance.isHostile(facts) then return "hostile" end
    if facts.sourceParty == true and facts.targetParty == true then return "party_ally" end
    local sourceAffiliation = facts.sourceAffiliation
    local targetAffiliation = facts.targetAffiliation
    if sourceAffiliation and targetAffiliation
        and sourceAffiliation.factionId == targetAffiliation.factionId then
        return "faction_ally"
    end
    return "neutral"
end

function Allegiance.areAllies(facts)
    local relationship = Allegiance.relationship(facts)
    return relationship == "party_ally" or relationship == "faction_ally"
end

function Allegiance.isProtected(facts)
    local relationship = Allegiance.relationship(facts)
    return relationship == "party_ally" or relationship == "faction_ally"
        or relationship == "neutral"
end

return Allegiance
