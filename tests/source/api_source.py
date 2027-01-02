# SPDX-License-Identifier: MIT
"""Compare the public reference with the Lua validators and refusal sites."""

from pathlib import Path
import re


# Scan the author-facing text, including Lua examples and add-on metadata.
# An add-on's own version, the game build and fractional gameplay values
# are independent of the API number.
API_NUMBER = re.compile(r"""(?ix)
    (?: \bapi \b (?: \s* \. \s* (?:supports | version) | \s+ (?:versions?|supports|requires) )?
        | \[\s*["']api["']\s*\] | ["']api["'] | \bapi(?:Version|_version)
    )
    [\s`*:=~("'–-]* v? (?P<number>\d+(?:\.\d+)+)
    (?: [\s`*"'–-]* (?:through|to|[-–]) [\s`*"']* (?P<end>\d+(?:\.\d+)+) )?
    | \b(?P<before>\d+(?:\.\d+)+)[`* ]+ (?:API|handles?)\b
""")
RETIRED_LINK = re.compile(r"#what-each-api-version-added|#api-\d{2,}\b|Present on handles declaring|Available since API", re.I)


def check_author_versions(project, versions):
    """An example may register for any published version: older ones keep working."""
    for folder in ("docs/api", "docs/modding-guide", "addons"):
        for path in sorted((project / folder).rglob("*")):
            if not path.is_file() or path.suffix.lower() not in {".md", ".lua", ".info", ".txt", ".json"}:
                continue
            text = path.read_text(encoding="utf-8-sig")
            if RETIRED_LINK.search(text):
                raise ValueError(f"{path.relative_to(project)}: obsolete API history")
            for match in API_NUMBER.finditer(text):
                found = match["number"] or match["before"]
                if found in versions and match["end"]:
                    found = match["end"]
                if found not in versions:
                    line = text.count("\n", 0, match.start()) + 1
                    raise ValueError(f"{path.relative_to(project)}:{line}: found API {found}, expected one of {', '.join(versions)}")


# Each entry identifies a record and the Lua field-set tables used by its validator.
FIELDS = {
    "DialogueDefinition": ("SCApiDialogueDefinitions", "definitionFields"),
    "DialogueNode": ("SCApiDialogueDefinitions", "nodeFields"),
    "DialogueChoice": ("SCApiDialogueDefinitions", "choiceFields"),
    "DialogueTopic": ("SCApiDialogueDefinitions", "topicFields"),
    "FolkDefinition": ("SCFolkDefinition", "fields"),
    "FolkPlacement": ("SCFolkDefinition", "placementFields"),
    "FolkMenuChoice": ("SCFolkDefinition", "choiceFields"),
    "FolkRoute": ("SCFolkDefinition", "routeFields"),
    "FolkRoutePoint": ("SCFolkDefinition", "routePointFields"),
    "FolkRouteHours": ("SCFolkDefinition", "hoursFields"),
    "StartingRelationship": ("SCFolkDefinition", "relationshipFields"),
    "PersonSpawnRequest": ("SCPeople", "requestFields"),
    "PersonIdentity": ("SCPeopleSetup", "identityFields"),
    "PersonAppearance": ("SCPeopleSetup", "appearanceFields"),
    "PersonSpawnWeapon": ("SCPeopleSetup", "weaponFields"),
    "JobDefinition": ("LivingFellowsAPI", "jobFields"),
    "GroupDefinition": ("SCGroupDefinition", "fields"),
    "GroupMember": ("SCGroupDefinition", "memberFields"),
    "GroupIdentity": ("SCGroupDefinition", "identityFields"),
    "GroupPlacement": ("SCGroupDefinition", "whereFields"),
    "NpcDefinition": ("SCApiNpcDefinitions", "FIELDS"),
    "ScenarioDefinition": ("SCApiScenarioDefinitions", "FIELDS"),
    "ScenarioSite": ("SCApiScenarioDefinitions", "SITE_FIELDS"),
    "ScenarioOutfit": ("SCApiScenarioDefinitions", "OUTFIT_FIELDS"),
    "ScenarioPerson": ("SCApiScenarioDefinitions", "PERSON_FIELDS"),
    "QuestEntry": ("SCQuests", "fields"),
    "NoteDefinition": ("SCApiNotes", "fields"),
    "PlaceSearch": ("SCPlaceBuildings", "findFields"),
    "PlacePreparation": ("SCPreparedPlaces", "orderFields"),
    "PreparedThing": ("SCPreparedPlaces", "thingFields"),
    "PreparedBody": ("SCPreparedPlaces", "bodyFields"),
    "QuestStep": ("SCQuests", "stepFields"),
    "EscortTarget": ("SCPeopleEscort", "TARGET_FIELDS"),
    "Scene": ("SCAddonScenes", "SCENE_FIELDS"),
    "SceneBeat": ("SCAddonScenes", "BEAT_FIELDS"),
    "StandoffDemand": ("SCAddonStandoff", "DEMAND_FIELDS"),
    "DowntimeDefinition": ("LivingFellowsAPI", "downtimeFields"),
}


# Public call to implementation and the helpers whose refusal codes it forwards.
# The Api wrappers are added below wherever method names agree.
CALLS = {
    "companions.moveTo": ("SCCompanionControl", "Control.moveTo companion controlOrder"),
    "people.moveTo": ("SCCompanionControl", "Control.moveTo ownPerson"),
    "people.moveStatus": ("SCCompanionControl", "Control.moveStatus"),
    "people.stopMove": ("SCCompanionControl", "Control.stopMove"),
    "companions.moveStatus": ("SCCompanionControl", "Control.moveStatus"),
    "companions.stopMove": ("SCCompanionControl", "Control.stopMove"),
    "companions.order": ("SCCompanionControl", "Control.order companion"),
    "companions.emote": ("SCCompanionControl", "Control.emote person"),
    "companions.adjust": ("SCCompanionAdjust", "Adjust.adjust"),
    "timers.start": ("SCApiTimers", "Timers.start lookup change"),
    "timers.stop": ("SCApiTimers", "Timers.stop lookup change"),
    "timers.get": ("SCApiTimers", "Timers.get lookup"),
    "inventory.list": ("SCCompanionExchange", "Exchange.list companion"),
    "inventory.exchange": ("SCCompanionExchange", "Exchange.exchange companion normalize"),
    "inventory.status": ("SCCompanionExchange", "Exchange.status"),
    "places.watch": ("SCPlaces", "Places.watch"),
    "places.unwatch": ("SCPlaces", "Places.unwatch"),
    "places.trackZone": ("SCPlaces", "Places.trackZone"),
    "places.zoneStatus": ("SCPlaces", "Places.zoneStatus"),
    "places.stopZone": ("SCPlaces", "Places.stopZone"),
    "places.describe": ("SCPlaces", "Places.describe"),
    "places.inspect": ("SCPlaces", "Places.inspect"),
    "places.door": ("SCPlaces", "Places.door loadedSquare"),
    "places.stove": ("SCPlaces", "Places.stove loadedSquare"),
    "definitions.validate": ("LivingFellowsAPI", "Definitions.validate Host.copyGroupDraft"),
    "definitions.limits": ("LivingFellowsAPI", "Definitions.limits"),
    "places.find": ("SCPlaceBuildings", "Buildings.find wrong"),
    "places.prepare": ("SCPreparedPlaces", "Prepared.prepare invalid"),
    "places.prepareStatus": ("SCPreparedPlaces", "Prepared.status"),
    "places.clear": ("SCPlaceClearing", "Clearing.start open"),
    "places.clearStatus": ("SCPlaceClearing", "Clearing.status"),
    "places.protect": ("SCPlaceProtection", "Protect.start Protect.begin"),
    "places.release": ("SCPlaceProtection", "Protect.release"),
    "places.protectStatus": ("SCPlaceProtection", "Protect.status"),
    "companions.remember": ("SCCompanionControl", "Control.remember companion"),
    "people.say": ("SCAddonDialogue", "Dialogue.say"),
    "people.carry": ("SCApiRescue", "Api.offer"),
    "people.assist": ("SCApiRescue", "Api.offer"),
    "people.walkWith": ("SCApiRescue", "Api.offer"),
    "people.setDown": ("SCApiRescue", "Api.offer"),
    "people.rescueStatus": ("SCApiRescue", "Api.rescueStatus"),
    "people.playScene": ("SCAddonScenes", "Scenes.start ready"),
    "people.stopScene": ("SCAddonScenes", "Scenes.stop"),
    "people.sceneStatus": ("SCAddonScenes", "Scenes.status"),
    "people.escort": ("SCPeopleEscort", "Escort.start"),
    "people.escortStatus": ("SCPeopleEscort", "Escort.status"),
    "people.stopEscort": ("SCPeopleEscort", "Escort.stop"),
    "people.standoff": ("SCAddonStandoff", "Standoff.start checkPerson"),
    "people.standoffStatus": ("SCAddonStandoff", "Standoff.status"),
    "people.stopStandoff": ("SCAddonStandoff", "Standoff.stop"),
    "people.leave": ("SCPeopleStrangers", "Strangers.leave"),
    "people.setLimp": ("SCAddonBody", "Body.setLimp"),
    "dialogue.define": ("SCApiDialogueDefinitions", "Definitions.define Definitions.copy copyChoice copyNode copyLines copyTopic copyText"),
    "dialogue.open": ("SCAddonDialogue", "Dialogue.open refusal openingValues mergeValues "
                                        "renderDialogue renderText substitute"),
    "groups.define": ("LivingFellowsAPI", "registerGroup"),
    "groups.get": ("SCApiGroups", "Api.get"),
    "groups.checkSite": ("SCAddonGroups", "Groups.checkSite"),
    "groups.invite": ("SCAddonGroups", "Groups.invite"),
    "groups.setStanding": ("SCAddonGroups", "Groups.setStanding"),
    "groups.place": ("SCAddonGroups", "Groups.place"),
    "folk.get": ("SCApiFolk", "Api.get resolve"),
    "folk.setStage": ("SCAddonFolk", "AddonFolk.setStage subject"),
    "folk.leave": ("SCAddonFolk", "AddonFolk.leave subject"),
    "folk.define": ("LivingFellowsAPI", "registerFolk"),
    "npcs.define": ("SCApiNpcDefinitions", "define Definitions.copy"),
    "npcs.status": ("SCApiNpcDefinitions", "status"),
    "player.think": ("SCAddonPlayer", "Player.think showThought"),
    "player.hurt": ("SCAddonPlayer", "Player.hurt"),
    "scenarios.define": ("SCApiScenarioDefinitions", "define Definitions.copy"),
    "scenarios.current": ("SCApiScenarioDefinitions", "current"),
    "content.get": ("SCScenarios", "Scenarios.getContent contentOwner"),
    "content.set": ("SCScenarios", "Scenarios.setContent contentOwner"),
    "save.data": ("LivingFellowsAPI", "saveData"),
    "jobs.define": ("LivingFellowsAPI", "registerJob"),
    "downtime.define": ("LivingFellowsAPI", "registerDowntime"),
    "notes.define": ("SCApiNotes", "Api.define Api.copy Api.bind"),
    "notes.create": ("SCApiNotes", "Api.call"),
    "notes.readAt": ("SCNotes", "Notes.readAt"),
    "quests.set": ("SCQuests", "Quests.set invalid commit"),
    "quests.finish": ("SCQuests", "Quests.finish finish invalid commit"),
    "quests.remove": ("SCQuests", "Quests.remove invalid commit"),
    "quests.get": ("SCQuests", "Quests.get invalid"),
    "quests.list": ("SCQuests", "Quests.list"),
}

WRAPPERS = {
    "companions": ("SCApiCompanionControl", "Api"),
    "places": ("SCApiPlaces", "Api"),
    "people": ("SCApiPeopleEscort", "Api"),
    "player": ("SCApiPlayer", "Api"),
    "inventory": ("SCApiInventory", "Inventory"),
}

LOOKUPS = {
    "inventory.exchange": ("SCCompanionExchange", "publicReasons"),
    "places.protect": ("SCPlaceProtection", "HOUSE_REASONS"),
}

# A successful second result or a secondary diagnostic, rather than a refusal.
NON_REFUSALS = {
    "pending",  # A status is pending in the first result. Exchange keeps pending as a refusal.
    "unknown",  # Receipt status.
    "not_offered",  # Scenario state.
    "floor",  # Internal dialogue readiness detail.
    "request",  # Internal validation path returned by normalizers.
}

FUNCTION = re.compile(r"(?m)^(?:local )?function ([\w.]+)\(")
CODE = r'"([a-z][a-z0-9]*(?:_[a-z0-9]+)*)"'


def check_api_source(project: Path, declarations):
    lua = project / "LivingFellows/42/media/lua"

    def source(module):
        for layer in ("shared", "client"):
            path = lua / layer / (module + ".lua")
            if path.is_file():
                return re.sub(r"(?m)--[^\n]*", "", path.read_text(encoding="utf-8"))
        raise ValueError(f"missing API source module {module}")

    def literal_table(module, variable):
        match = re.search(rf"\b{variable}\s*=\s*\{{([^{{}}]*)\}}", source(module), re.S)
        if not match:
            raise ValueError(f"{module}.{variable}: missing validator table")
        return match.group(1)

    for name, (module, tables) in FIELDS.items():
        accepted = set()
        for table in tables.split():
            accepted.update(re.findall(r"\b(\w+)\s*=\s*true\b", literal_table(module, table)))
        if name == "PersonSpawnRequest":
            accepted.remove("owner")  # The handle inserts its own owner and rejects authors supplying it.
        entry = declarations["records", name]
        declared = set(entry.get("fields", {}))
        if accepted != declared:
            raise ValueError(f"{name}: missing fields {sorted(accepted - declared)}, "
                             f"extra fields {sorted(declared - accepted)}")

    switches = re.findall(r'"(\w+)"', literal_table("SCConfig", "storyNames"))
    if (len(switches) != 12 or len(set(switches)) != len(switches)
            or switches != declarations["records", "ContentKey"].get("values")
            or set(switches) != set(declarations["records", "StoryContent"].get("fields", {}))):
        raise ValueError("ContentKey and StoryContent must match the twelve ordered story settings")

    ready = source("SCApiEvents").split("local function addReadyFacts(", 1)[1].split("\nend", 1)[0]
    if set(re.findall(r"\bdata\.(\w+)\s*=", ready)) != set(declarations["events", "game.ready"]["fields"]):
        raise ValueError("game.ready: the public payload fields differ from the event copier")

    # The public action names are also the values delivered to the requester.
    actions = set(re.findall(r'=\s*"(\w+)"', literal_table("SCApiRescue", "names")))
    methods = {call.split(".")[1] for call, (module, _) in CALLS.items() if module == "SCApiRescue"}
    people = declarations["records", "PeopleHandle"]["fields"]
    if actions != methods - {"rescueStatus"} or any(people.get(k) != "function" for k in methods):
        raise ValueError("PeopleHandle: rescue methods differ from the public actions")
    for module, start, key in (
        ("SCApiRescue", "snapshot", ("records", "RescueStatus")),
        ("SCApiEvents", "copyRescue", ("events", "rescue.changed")),
    ):
        body = source(module).split(f"local function {start}(", 1)[1].split("\nend", 1)[0]
        row = re.search(r"\breturn\s*\{([^{}]*)\}", body)
        if not row or set(re.findall(r"\b(\w+)\s*=(?!=)", row[1])) != set(declarations[key]["fields"]):
            raise ValueError(f"{key[1]}: public fields differ from the returned table")

    # The four offers share one translation from game checks to API reasons.
    # Only walkWith accepts a destination. Only setDown needs a landing.
    mapped = dict(re.findall(r"\b(\w+)\s*=\s*" + CODE, literal_table("SCApiRescue", "reasons")))
    common = {"UI_SC_Rescue_Busy", "UI_SC_Rescue_Wait", "rescue_busy", "api_unavailable"}
    effort = {"UI_SC_Rescue_Rest", "UI_SC_Rescue_Load"}
    lift = effort | {"UI_SC_Rescue_FreeHands", "UI_SC_Rescue_MoveCloser"}
    checks = {
        "carry": lift, "assist": lift,
        "walkWith": effort | {"UI_SC_Rescue_Destination", "rescue_target_invalid"},
        "setDown": {"UI_SC_Rescue_Landing"},
    }
    if set(mapped) != common.union(*checks.values()):
        raise ValueError("Assign each rescue refusal to the actions that can return it")

    def codes(module, names, move_area=None):
        code = source(module)
        chunks = {}
        matches = list(FUNCTION.finditer(code))
        for index, match in enumerate(matches):
            stop = matches[index + 1].start() if index + 1 < len(matches) else len(code)
            # A top-level local assignment following the function is separate.
            chunks[match[1]] = code[match.end():stop].split("\nend", 1)[0]
        found = set()
        for name in names.split():
            if name not in chunks:
                raise ValueError(f"{module}: missing refusal source {name}")
            body = chunks[name]
            if move_area and name == "Control.moveTo":
                # Both surfaces share this validator. Select only this caller's refusal.
                body = re.sub(r'\bpeople and ' + CODE + r' or ' + CODE,
                              lambda m: '"' + m[1 if move_area == "people" else 2] + '"', body)
            found.update(re.findall(r"\breturn\s+(?:nil|false|refused)\s*,\s*" + CODE, body))
            found.update(re.findall(r"\breturn\s+refuse\(\s*" + CODE, body))
            found.update(re.findall(r"\bfieldFailure\([^()\n]*?,\s*(?:false|nil)\s*,\s*" + CODE, body))
            found.update(re.findall(r"\breturn\s+(?:nil|false)\s*,[^\n]*?\bor\s+" + CODE, body))
        return found

    for call, (module, methods) in CALLS.items():
        area, method = call.split(".")
        found = codes(module, methods, area if method == "moveTo" else None)
        if call in {"places.trackZone", "places.zoneStatus", "places.stopZone"}:
            gate = source("SCApiPlaces").split("local function zoneFailure(", 1)[1].split("\nend", 1)[0]
            found.update(re.findall(r"\breturn\s+" + CODE, gate))
        if area == "content":
            found.update(codes("SCApiScenarioDefinitions", f"story {method}Content"))
        if call in {"folk.setStage", "folk.leave"}:
            found.update(codes("SCApiFolk", f"Api.{method} resolve"))
        wrapper = WRAPPERS.get(area)
        if call in {"people.moveTo", "people.moveStatus", "people.stopMove"}:
            wrapper = WRAPPERS["companions"]
        if module == "SCApiRescue":
            wrapper = None
            if method != "rescueStatus":
                found.update(codes("SCApiPersonDefinitions13", "offer"))
                card = codes("SCRescueOffers", "Offers.request request present")
                if method != "walkWith":
                    card.discard("rescue_target_invalid")
                found.update(card)
                found.update(mapped[key] for key in common | checks[method])
        # These two live in SCApiPeople13, which checks the same way.
        if wrapper and call not in ("companions.adjust", "people.setLimp"):
            found.update(codes(wrapper[0], f"{wrapper[1]}.{method}"))
        if call in LOOKUPS:
            found.update(re.findall(r"=\s*" + CODE, literal_table(*LOOKUPS[call])))
        if call == "dialogue.open":
            # The readiness helper returns the refusal as its first result.
            text = source("SCAddonDialogue").split("local function refusal(", 1)[1].split("\nend", 1)[0]
            found.update(re.findall(r"\breturn\s+" + CODE, text))
        if call == "notes.define":
            found.update(codes("SCNotes", "Notes.define"))
            found.add("api_sealed")  # The registration gate is shared.
        if call == "notes.create":
            found.update(codes("SCNotes", "Notes.createKey"))
        if call in {"dialogue.define", "groups.define", "scenarios.define", "notes.define"}:
            found.add("text_key_not_found")  # registrationText is shared by these validators.
        if call == "groups.define":
            found.add("group_definition_invalid")  # SCGroupDefinition.reject.
        if call == "definitions.validate":
            for validator, helpers in (
                ("SCApiDialogueDefinitions", "Definitions.copy copyChoice copyNode copyLines copyTopic copyText"),
                ("SCApiNpcDefinitions", "Definitions.copy"),
                ("SCApiScenarioDefinitions", "Definitions.copy"),
                ("SCApiNotes", "Api.copy"),
                ("SCFolkDefinition", "Definition.copy"),
                ("SCGroupDefinition", "Definition.copy reject"),
            ):
                found.update(codes(validator, helpers))
            # Fallback codes supplied by local refusal helpers.
            found.update({"scenario_invalid", "note_invalid", "folk_definition_invalid"})
        if call == "groups.checkSite":
            found.update(codes("SCApiGroups", "Api.checkSite"))
            found.update(codes("SCGroupDefinition", "Definition.copy reject"))
        if call == "groups.invite":
            found.update(codes("SCApiGroups", "Api.invite"))
            found.update(codes("SCFactionContracts", "Contracts.inviteGuest"))
        if call == "groups.setStanding":
            found.update(codes("SCApiGroups", "Api.setStanding"))
        if call == "groups.place":
            found.update(codes("SCApiGroups", "Api.place"))
        if call == "scenarios.define":
            found.add("scenario_invalid")  # The local refusal helper supplies the fallback.
        if call == "inventory.exchange":
            # The code signals incomplete rollback as a refusal in the second result.
            found = found - NON_REFUSALS | {"pending"}
        else:
            found -= NON_REFUSALS
        declaration = declarations["functions", "lf." + call]
        documented = set(declaration.get("reasons", []))
        if (module == "SCApiRescue" or call in {
                "places.trackZone", "places.zoneStatus", "places.stopZone"}) and documented - found:
            raise ValueError(f"lf.{call}: extra refusal codes {sorted(documented - found)}")
        if found - documented:
            raise ValueError(f"lf.{call}: missing refusal codes {sorted(found - documented)}")

    definition_handle = source("LivingFellowsAPI").split("handle.definitions = {", 1)[1].split("\n        }", 1)[0]
    for method in ("list", "get"):
        body = definition_handle.split(f"{method} = function(", 1)[1].split("\n            end,", 1)[0]
        found = set(re.findall(r"\breturn\s+nil\s*,\s*" + CODE, body))
        declared = declarations["functions", f"lf.definitions.{method}"].get("reasons", [])
        if found != set(declared):
            raise ValueError(f"lf.definitions.{method}: refusal codes differ from the handle")
    # Keep the former coverage boundary explicit now that every call shares
    # the same version. A new call must identify its refusal source above.
    covered = {"lf." + key for key in CALLS} | {"lf.definitions.list", "lf.definitions.get"}
    other_calls = set("""
        API.addon API.addons API.supports lf.behaviors.define lf.camp.get lf.companions.get
        lf.companions.list lf.companions.sendAway lf.companions.zombify lf.events.off lf.events.on
        lf.interactions.define lf.isActive lf.orders.define lf.people.find lf.people.get
        lf.people.setCanRecruit lf.people.spawn lf.people.spawnStatus lf.save.section lf.supplies.define
        lf.targets.define lf.tasks.every lf.timedActions.define lf.voice.define lf.voice.extend lf.voice.say
    """.split())
    calls = {name for kind, name in declarations if kind == "functions"}
    if missing := sorted(calls - covered - other_calls):
        raise ValueError(f"new calls have no refusal source: {missing}")
