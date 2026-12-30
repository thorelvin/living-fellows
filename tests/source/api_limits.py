# SPDX-License-Identifier: MIT
"""Keep the author limits page in step with the enforcing Lua values."""

from math import isqrt
from pathlib import Path
import re

LUA = Path("LivingFellows/42/media/lua")
NUMBER = r"(\d+(?:\.\d+)?)"


def check_limits(project):
    sources = {}

    def read(module):
        if module not in sources:
            path, = (project / LUA).glob(f"*/{module}.lua")
            sources[module] = path.read_text(encoding="utf-8")
        return sources[module]

    def constants(module, *names):
        """Read numeric locals, including Lua's multiple assignment form."""
        values = {}
        for keys, numbers in re.findall(
                r"^local ([\w, ]+) = ([\d., ]+)(?=\s*(?:--|$))", read(module), re.M):
            values.update(zip(keys.split(", "), numbers.strip().split(", "), strict=True))
        return tuple(values[name] for name in names)

    def literal(module, pattern):
        values = re.findall(pattern.replace("@", NUMBER), read(module))
        if not values or len(set(values)) != 1:
            raise ValueError(f"{module}: need one consistent limit matching {pattern}")
        return values[0] if isinstance(values[0], tuple) else (values[0],)

    timers, minute, minutes_per_hour, days, hours_per_day = literal(
        "SCApiTimers", r'maximum, minimumHours, maximumHours = @, @ / @, @ \* @')
    # The validator compares squared distance between the two square centres.
    squared = literal("SCRescue", r'local distance2 = dx\*dx \+ dy\*dy\n +return distance2 >= @ and distance2 <= @\nend')
    distances = tuple(str(isqrt(int(value))) for value in squared)
    if any(int(distance) ** 2 != int(value) for distance, value in zip(distances, squared)):
        raise ValueError("Assisted walks need whole tile distances on the limits page")
    expected = {
        "Saved timers per add-on and duration in game hours": (
            timers, minute, minutes_per_hour, str(int(days) * int(hours_per_day))),
        "Named values per conversation": constants("SCApiDialogueDefinitions", "VALUES"),
        "Add-on ID": literal("LivingFellowsAPI", r'#id >= @ and #id <= @'),
        "Local names and receipt keys": literal("SCStableValue", r'and #value <= @\n +and value:match'),
        "Translation key": literal("SCStableValue", r'isAddonText\(value\.translate, @\)'),
        "Add-on display name": literal("LivingFellowsAPI", r'registrationText\(name, @, "name",'),
        "Add-on version": literal("LivingFellowsAPI", r'validText\(addOnVersion, @\)'),
        "Private reason for sending a companion away": literal("SCApiPeople13", r'isAddonText\(reason, @\)'),
        "Job, activity and Talk topic labels, given names and surnames":
            literal("LivingFellowsAPI", r'registrationText\(definition\.label, @, "label",'),
        "Dialogue text, choice labels and speech": constants("SCAddonDialogue", "TEXT_BYTES"),
        "Voice line and clean twin": literal("LivingFellowsAPI", r'registrationText\((?:raw|clean), @, path'),
        "Voice arguments and length of each string": (
            *literal("SCApiVoice", r'key < 1 or key > @'),
            *literal("SCApiVoice", r'stringBytes = @'),
        ),
        "Player thoughts": constants("SCAddonPlayer", "THOUGHT_BYTES"),
        "Story start label and description": constants("SCApiScenarioDefinitions", "LABEL_BYTES", "DESCRIPTION_BYTES"),
        "Story outfit previews and clothing types": (
            *constants("SCApiScenarioDefinitions", "LOOK_BYTES", "MIN_CLOTHES", "MAX_CLOTHES"),
            *literal("SCFolkDefinition", r'local function itemType\(value, path\)\n +if type\(value\) == "string" and #value <= @'),
        ),
        "Notebook title, body, giver and place": literal("SCQuests", r'title = @, text = @, giver = @, place = @'),
        "Paper note title and body": (
            *literal("SCApiNotes", r'registrationText\(value\.title, @,'),
            *literal("SCApiNotes", r'registrationText\(value\.text, @,'),
        ),
        "Voice definition data": literal("LivingFellowsAPI", r'voiceDataLimits = \{ depth = @, entries = @,'),
        "Conversations per add-on": constants("SCApiDialogueDefinitions", "LIMIT"),
        "Talk topics per add-on and worldwide": (
            *constants("SCApiDialogueDefinitions", "TOPICS"),
            *constants("SCAddonDialogue", "TOPIC_LIMIT"),
        ),
        "Nodes, choices per node and lines per node": constants("SCApiDialogueDefinitions", "NODES", "CHOICES", "LINES"),
        "Interactions per add-on and worldwide": constants("SCInteractions", "MAX_PER_OWNER", "MAX_ENTRIES"),
        "Zombie targeting rules per add-on and worldwide":
            tuple(reversed(literal("SCTargetRules", r'#entries >= @ or ownerCount >= @'))),
        "Orders, behaviors and timed actions, per kind per add-on and worldwide": (
            *constants("SCApiWorkDefinitions", "maxDefinitions"), *constants("SCApiWork", "maxDefinitions"),
        ),
        "Strange Folk definitions per add-on and worldwide": (
            *literal("SCFolkDefinition", r'maxAdded = @'), *literal("SCOddballs", r'addedCount >= @'),
        ),
        "Search categories per add-on and worldwide": literal("SCSearchDefinition", r'maxAdded = @') * 2,
        "Group definitions per add-on and worldwide": literal("SCGroupDefinition", r'maxAdded = @, maxTotal = @'),
        "Members in a group or a story start": constants("SCApiScenarioDefinitions", "MAX_PEOPLE"),
        "Other NPC kinds per add-on and worldwide": constants("SCExternalNpcs", "PER_OWNER", "TOTAL"),
        "Story start definitions per add-on and worldwide": (
            *constants("SCApiScenarioDefinitions", "PER_ADDON"), *constants("SCScenarios", "MAX_LISTED"),
        ),
        "Paper note definitions per add-on and worldwide": (
            *literal("SCApiNotes", r'#entries >= @'), *literal("SCNotes", r'#ordered >= @'),
        ),
        "Immediate definition refusals recorded per add-on": literal("LivingFellowsAPI", r'ledger\.immediateRefusals >= @'),
        "Recruitment checks queued at registration per add-on": literal("SCApiPersonDefinitions13", r'pending\.count >= @'),
        "Search items, room fragments and length per entry": (
            *literal("SCSearchDefinition", r'copyStrings\(spec\.items, "items", @,'),
            *literal("SCSearchDefinition", r'copyStrings\(spec\.roomContains, "roomContains", @,'),
            *literal("SCSearchDefinition", r'#value <= @ and value:find'),
        ),
        "Pending spawn requests per add-on and worldwide": constants("SCPeople", "MAX_OWNER_PENDING", "MAX_PENDING"),
        "Total companion population": literal("SCConfig", r'    maxCompanions = @,'),
        "Strangers waiting or present": constants("SCPeopleStrangers", "MAX_STRANGERS"),
        "Named people per add-on": constants("SCPeople", "MAX_NAMED"),
        "Finished spawn requests worldwide": constants("SCPeople", "MAX_HISTORY"),
        "Spawn kit, clothes and body visuals": (
            *literal("SCPeopleSetup", r'kindList\(request\.kit, "kit", @,'),
            *literal("SCPeopleSetup", r'kindList\(value\.clothes, "appearance\.clothes", @,'),
            *literal("SCPeopleSetup", r'kindList\(value\.bodyVisuals, "appearance\.bodyVisuals", @,'),
        ),
        "Folk kit, line cues and lines per cue": (
            *literal("SCFolkDefinition", r'copyList\(value, "kit", @,'),
            *literal("SCFolkDefinition", r'#beats > @'),
            *literal("SCFolkDefinition", r'copyList\(value\[beat\], "lines\." \.\. beat, @,'),
        ),
        "Strange Folk story stage": literal(
            "SCFolkDefinition", r'function Definition\.validStage\(value\)\n +return fitsLegacyText\(value, @, false\)'),
        "Folk route points and wait per stop": (
            *literal("SCFolkDefinition", r'copyList\(value\.points, "route\.points", @, @,')[::-1],
            *literal("SCFolkDefinition", r'point.wait <= @'),
        ),
        "Time to answer a rescue offer": literal("SCRescueOffers", r'now >= o\.start \+ @ then'),
        "Distance of an assisted walk": distances,
        "Walks active at once": constants("SCCompanionControl", "ACTIVE_LIMIT"),
        "Stops per walking route and wait per stop": constants("SCCompanionControl", "POINTS_MAX", "WAIT_MAX_S"),
        "Recent walk, scene and clear endings per add-on": constants("SCCompanionControl", "HISTORY_PER_OWNER"),
        "Scenes active at once, people and beats per scene": constants("SCAddonScenes", "ACTIVE_MAX", "PEOPLE_MAX", "BEATS_MAX"),
        "Wait in a scene beat": literal("SCAddonScenes", r'wait >= @ and wait <= @'),
        "Escort and standoff endings per kind per add-on and worldwide": constants("SCAddonEndings", "PER_KIND", "TOTAL"),
        "Escort radius and duration": constants("SCPeopleEscort", "RADIUS_MAX", "HOURS_MAX"),
        "Standoff participants, exact demand and time to pay": constants(
            "SCAddonStandoff", "MAX_PEOPLE", "MAX_ITEMS", "PAY_MIN", "PAY_MAX"),
        "Story memories per companion per add-on": literal("SCRelationship", r'if count >= @ then table.remove\(memories, oldest\)'),
        "Thought display and per-add-on cooldown": constants("SCAddonPlayer", "ON_SCREEN_MS", "THOUGHT_GAP_MS"),
        "Wait after a successful `voice.say` per add-on": constants("SCApiVoice", "minimumIntervalMs"),
        "Building search distance": literal("SCPlaceBuildings", r'max < 0 or max > @ then return wrong\("maxDistance"'),
        "Prepared places per add-on and worldwide": constants("SCPreparedPlaces", "PER_OWNER", "TOTAL"),
        "Things per prepared place, bodies per place and items on each body":
            constants("SCPreparedPlaces", "MAX_THINGS", "MAX_BODIES", "MAX_BODY_ITEMS"),
        "Watches per add-on, circle radius and box side": constants("SCPlaces", "WATCHES_PER_OWNER", "RADIUS_MAX", "SIDE_MAX"),
        "Named zones per add-on": constants("SCPlaces", "MAX_ZONES"),
        "Clears per add-on per game day and clear radius": constants("SCPlaceClearing", "DAILY_LIMIT", "RADIUS_MAX"),
        "Active protections per add-on and worldwide": constants("SCPlaceProtection", "PER_OWNER", "TOTAL"),
        "Protection openings, room doors and tracked parts": constants("SCPlaceProtection", "OPENING_LIMIT", "ROOM_DOORS", "OBJECT_LIMIT"),
        "Protection lifetime": constants("SCPlaceProtection", "LIFETIME_HOURS"),
        "Rooms waiting for their doors to open worldwide": constants("SCPlaceProtection", "TOTAL"),
        "Recent protection endings per add-on": constants("SCPlaceProtection", "HISTORY_PER_OWNER"),
        "Exchange items per side, committed or pending receipts, rolled-back receipts and add-on receipt books":
            constants("SCCompanionExchange", "ITEMS_PER_SIDE", "KEPT_PER_ADDON", "ROLLED_BACK_PER_ADDON", "BOOK_LIMIT"),
        "Open and closed Notebook entries per add-on, and all entries worldwide":
            constants("SCQuests", "OPEN_MAX", "ENDED_MAX", "BOOK_MAX"),
        "Steps in a Notebook entry": constants("SCQuests", "STEP_MAX"),
        "Camp jobs per kind and per add-on at once": (
            *literal("LivingFellowsAPI", r'limit == 1 or limit == 2 or limit == @'),
            *literal("SCApiJobs", r'sameAddon >= @'),
        ),
        "Camp jobs in one camp": literal("SCConfig", r'    baseMaxJobs = @,'),
        "Camp job target": literal("SCApiJobs", r'payloadLimits = \{ depth = @, entries = @, stringBytes = @'),
        "Camp job planning and retry intervals": literal("LivingFellowsAPI", r'validTime\(definition\.(?:intervalMs|retryMs), @\)'),
        "Steps in a camp job, pose or wait duration and downtime duration": constants(
            "SCWorkSteps", "maxSteps", "maxDurationMs", "maxActivityDurationMs",
        ),
        "Add-on save data": literal("LivingFellowsAPI", r'saveDataLimits = \{ entries = @, depth = @'),
        "Custom save section, combined save sections and depth":
            constants("SCApiSave", "maximumEntries", "maximumTotal", "maximumDepth"),
        "String size in add-on save data": literal("LivingFellowsAPI", r'stringBytes = limits and limits\.stringBytes or @'),
        "Queued events and deliveries per update": constants("SCApiEvents", "capacity", "frameLimit"),
        "Task interval": literal("LivingFellowsAPI", r'intervalMs >= @ and intervalMs < math.huge'),
        "Scheduler frame time and slow callback threshold": (
            *literal("SCConfig", r'    frameBudgetMs = @,'),
            *constants("SCApiHealth", "SLOW_MS"),
        ),
    }
    # Where one page row describes several providers, check that their limits agree.
    for name, related in {
        "Exchange items per side, committed or pending receipts, rolled-back receipts and add-on receipt books": (
            literal("SCApiEvents", r'local function itemTypes\(source, allowNotes\)\n +if [^\n]+#source > @ then return end'),
        ),
        "Job, activity and Talk topic labels, given names and surnames": (
            constants("SCAddonDialogue", "LABEL_BYTES"), literal("SCPeopleSetup", r'AddonText\.copy\(raw, @\)'),
        ),
        "Members in a group or a story start": (
            literal("SCGroupDefinition", r'maxMembers = @'), constants("SCScenarios", "MAX_PEOPLE"),
        ),
        "Recent walk, scene and clear endings per add-on": (
            constants("SCAddonScenes", "HISTORY_MAX"), constants("SCPlaceClearing", "HISTORY_PER_OWNER"),
        ),
        "Named zones per add-on": (constants("SCApiSave", "areaLimit"),),
        "Building search distance": (literal("SCPlaceBuildings", r'if max == nil then max = @ end'),),
        "Other NPC kinds per add-on and worldwide": (constants("SCApiNpcDefinitions", "PER_ADDON"),),
    }.items():
        for actual in related:
            if actual != expected[name][:len(actual)]:
                raise ValueError(f"Lua limits disagree for {name}")
    if literal("LivingFellowsAPI", r'validTime\(definition\.durationMs, 1, @\)') != expected[
            "Steps in a camp job, pose or wait duration and downtime duration"][2:]:
        raise ValueError("Lua limits disagree for downtime duration")
    page = (project / "docs/api/limits.md").read_text(encoding="utf-8")
    rows = re.findall(r"^\| ([^|]+?) \| ([^|]+?) \| [^|]+ \|$", page, re.M)
    documented = {}
    for name, limit in rows:
        if name in {"What", "---"}:
            continue
        if name in documented:
            raise ValueError(f"Duplicate API limit: {name}")
        documented[name] = tuple(re.findall(NUMBER, limit.replace(",", "")))
    if documented.keys() != expected.keys():
        difference = sorted(documented.keys() ^ expected.keys())
        raise ValueError(f"Limits page and source check have different rows: {difference}")
    for name, values in expected.items():
        if documented[name] != values:
            raise ValueError(f"Limits page: {name} has {documented[name]}, expected {values} from Lua")
