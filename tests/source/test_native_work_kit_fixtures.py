# SPDX-License-Identifier: MIT
"""Causal controls for the native work kit source check."""

import unittest

from test_native_work_kit import METHODS, OWNER, check


FEATURE = "client/SCFixtureJob.lua"
OWNER_PREFIX = """local SC = LivingFellows
SC.NativeActions = {}
local actions = SC.NativeActions
function actions.workKind(actor) return "fixture" end
function actions.startCampFireAction(actor) return true end
function actions.startFishingNetAction(actor) return true end
"""
FUNCTIONS = "\n".join(f"local function {name}() end" for name in sorted(METHODS))
FIELDS = "\n".join(f"    {name} = {name}," for name in sorted(METHODS))
LITERAL = f"SC.NativeWorkKit = {{\n{FIELDS}\n}}\n"
BASE = f"{OWNER_PREFIX}\n{FUNCTIONS}\n{LITERAL}"


class NativeWorkKitFixtures(unittest.TestCase):
    def findings(self, module="", owner=BASE):
        return "\n".join(check({OWNER: owner, FEATURE: module}))

    def test_valid_literal_and_lexical_aliases(self):
        self.assertEqual(self.findings("""
local namespace = LivingFellows
local kit = namespace.NativeWorkKit
local work = kit
local okay = work.invoke(actor, "getInventory")
local handle = work["prepareWorkInventory"](actor)
local raw = rawget(namespace, "NativeWorkKit")
rawget(raw, "restoreWorkInventory")(actor, handle)
local host = namespace.NativeActions
host.workKind(actor)
host.startCampFireAction(actor)
host.startFishingNetAction(actor)
do
    local work = {}
    work.privateHelper(actor)
end
-- kit.startClothing(actor)
local sample = "SC.NativeActions.startFirstAid()"
"""), "")

    def test_valid_explicit_file_scope_functions(self):
        methods = "\n".join(f"function kit.{name}() end" for name in sorted(METHODS))
        self.assertEqual(self.findings(owner=f"{OWNER_PREFIX}\nSC.NativeWorkKit = {{}}\n"
                                            f"local kit = SC.NativeWorkKit\n{methods}"), "")

    def test_valid_local_literal_export_and_bracket_keys(self):
        literal = FIELDS.replace("    invoke = ", '    ["invoke"] = ')
        self.assertEqual(self.findings(owner=f"{OWNER_PREFIX}\n{FUNCTIONS}\n"
                                            f"local kit = {{\n{literal}\n}}\nSC.NativeWorkKit = kit\n"), "")

    def test_missing_and_extra_methods(self):
        missing = BASE.replace("    queueTrackedWork = queueTrackedWork,\n", "")
        self.assertIn("missing=['queueTrackedWork']", self.findings(owner=missing))
        extra = BASE.replace("    invoke = invoke,", "    invoke = invoke,\n    rawQueue = invoke,")
        self.assertIn("extra=['rawQueue']", self.findings(owner=extra))

    def test_duplicate_and_noncallable(self):
        duplicate = BASE + "SC.NativeWorkKit.invoke = invoke\n"
        self.assertIn("duplicate NativeWorkKit.invoke", self.findings(owner=duplicate))
        noncallable = BASE.replace("    invoke = invoke,", "    invoke = true,")
        self.assertIn("NativeWorkKit.invoke must bind a declared function", self.findings(owner=noncallable))

    def test_legacy_method_escape_hatches(self):
        for source in (
            "SC.NativeActions.startFirstAid(actor)",
            "local host = SC.NativeActions\nlocal alias = host\nalias['startFirstAid'](actor)",
            "local host = rawget(SC, 'NativeActions')\nrawget(host, 'startFirstAid')(actor)",
            "rawset(SC.NativeActions, 'startFirstAid', callback)",
            "(SC.NativeActions).startFirstAid(actor)",
        ):
            with self.subTest(source=source):
                self.assertIn("NativeActions.startFirstAid belongs to its feature owner", self.findings(source))

    def test_new_starter_and_host_literal(self):
        self.assertIn("NativeActions.startNewThing belongs to its feature owner",
                      self.findings("function SC.NativeActions.startNewThing(actor) end"))
        self.assertIn("NativeActions.startRecipeReading is outside the generic host",
                      self.findings(owner=BASE + "SC.NativeActions = SC.NativeActions or { startRecipeReading = action }"))
        self.assertIn("NativeActions.startAnimal is outside the generic host",
                      self.findings(owner=BASE + "local h = { startAnimal = callback }\nSC.NativeActions = h\n"))

    def test_host_cannot_re_export_kit(self):
        for source in (
            "SC.NativeActions = SC.NativeWorkKit",
            "local work = SC.NativeWorkKit\nSC.NativeActions = work",
            "SC.NativeActions = rawget(SC, 'NativeWorkKit')",
        ):
            with self.subTest(source=source):
                self.assertIn("cannot alias NativeActions to NativeWorkKit", self.findings(source))

    def test_caller_cannot_reach_past_the_contract(self):
        cases = {
            "SC.NativeActions.prepareWorkInventory(actor)": "use NativeWorkKit.prepareWorkInventory",
            "SC.NativeWorkKit.startClothing(actor)": "outside the five-method kit",
            "SC.NativeWorkKit:invoke(actor, 'getInventory')": "takes dot-call arguments",
            "local kit = SC.NativeWorkKit\nkit[key](actor)": "NativeWorkKit member must be a literal",
            "local alias = SC.NativeActions\nalias[key](actor)": "NativeActions member must be a literal",
            "rawget(SC.NativeWorkKit, key)": "NativeWorkKit member must be a literal",
        }
        for source, reason in cases.items():
            with self.subTest(source=source):
                self.assertIn(reason, self.findings(source))

    def test_other_files_cannot_publish_or_extend_kit(self):
        cases = {
            "SC.NativeWorkKit = {}": "only client/SCNativeActions.lua may declare",
            "local kit = SC.NativeWorkKit\nkit.invoke = replace": "cannot write NativeWorkKit.invoke",
            "function SC.NativeWorkKit.invoke(actor) end": "cannot write NativeWorkKit.invoke",
            "rawset(SC.NativeWorkKit, 'invoke', callback)": "cannot mutate NativeWorkKit with rawset",
            "rawset(SC, 'NativeWorkKit', {})": "cannot mutate NativeWorkKit with rawset",
            "setmetatable(SC.NativeWorkKit, {__index = source})": "cannot attach a metatable to NativeWorkKit",
        }
        for source, reason in cases.items():
            with self.subTest(source=source):
                self.assertIn(reason, self.findings(source))


if __name__ == "__main__":
    unittest.main()
