# SPDX-License-Identifier: MIT
"""Cheap content references; production UI behavior is exercised in Lua."""

import json
from pathlib import Path
import re
import unittest

PROJECT = Path(__file__).resolve().parents[2]
PAYLOAD = PROJECT / "LivingFellows"
TRANSLATE = PAYLOAD / "42/media/lua/shared/Translate"


class TranslationReferences(unittest.TestCase):
    def test_payload_literal_keys_have_english_text(self):
        english = json.loads((TRANSLATE / "EN/UI.json").read_text(encoding="utf-8"))
        literals, prefixes = set(), set()
        for path in PAYLOAD.rglob("*.lua"):
            source = path.read_text(encoding="utf-8-sig")
            literals.update(re.findall(
                r"\b(?:getText|getTextOrNull)\s*\(\s*[\"']([^\"']+)[\"']\s*(?=[,)])", source))
            literals.update(re.findall(
                r"\bpcall\s*\(\s*(?:getText|getTextOrNull)\s*,\s*[\"']([^\"']+)[\"']\s*(?=[,)])", source))
            literals.update(re.findall(r"[\"']((?:UI|IGUI)_SC_[A-Za-z0-9_]+)[\"']", source))
            prefixes.update(re.findall(r"[\"']((?:UI|IGUI)_SC_[A-Za-z0-9_]+)[\"']\s*\.\.", source))
        required = literals - prefixes
        self.assertFalse(required - english.keys(), f"Missing English keys: {sorted(required - english.keys())}")
        for key in required:
            self.assertTrue(english[key].strip() and english[key] != key, key)

    def test_camp_retry_is_automatic(self):
        client = PAYLOAD / "42/media/lua/client"
        surfaces = {
            "SCUI.lua": (r'retry_(?:job|gather|production)"', r'"cancel_(?:job|gather|production)"'),
            "SCUIContext.lua": (r'Blueprint_Retry|BaseLife\.retryJob\b', r'Blueprint_Cancel'),
            "SCTerminalBrain.lua": (r'retry_job"|To retry now:', r'job_retry_minutes'),
            "SCTerminalActions.lua": (r'retry_job"|BaseLife\.retryJob\b', r'GeneratorRefuel\.queue'),
        }
        for name, (removed, remaining) in surfaces.items():
            with self.subTest(surface=name):
                source = (client / name).read_text(encoding="utf-8")
                action = re.search(removed, source)
                self.assertIsNone(action, f"camp Retry is still available in {name}")
                self.assertRegex(source, remaining)

    def test_automatic_camp_help(self):
        english = json.loads((TRANSLATE / "EN/UI.json").read_text(encoding="utf-8"))
        manual = r"(?i)\b(?:(?:use|press|then|before|or|also|manual) retry(?:ing)?|retry ends the job|retry job)\b"
        for key, line in english.items():
            if key.startswith(("UI_SC_Base_", "UI_SC_Feedback_fire_spread_")):
                self.assertNotRegex(line, manual, key)
        self.assertIn("Cancel", english["UI_SC_Base_PreserveReview"])
        for reason in ("barricade_target_gone", "camp_job_target_gone"):
            self.assertIn("check again", english["UI_SC_Base_Reason_" + reason])
        for key in ("UI_SC_Loot_Retry", "UI_SC_Expedition_WoodRetryDelivery", "UI_SC_Action_RetryForceOpen"):
            self.assertIn("Retry", english[key])
        client = PAYLOAD / "42/media/lua/client"
        for name in ("SCTerminalKnowledge.lua", "SCTerminalConversation.lua", "SCActionFeedback.lua"):
            source = (client / name).read_text(encoding="utf-8")
            self.assertNotRegex(source, r"(?i)press retry|retry ends the job|base tab keeps manual retry|retry job followed by")

    def test_home_trip_percent_placeholders_are_valid(self):
        english = json.loads((TRANSLATE / "EN/UI.json").read_text(encoding="utf-8"))
        for key in ("UI_SC_HomeTrip_CarChoice", "UI_SC_HomeTrip_FuelCheck", "UI_SC_HomeTrip_FuelKnown"):
            self.assertNotIn("%", re.sub(r"%%|%[1-9]", "", english[key]), key)


    def test_information_line_labels_take_one_value(self):
        # addInformationLine(panel, y, key, value) fills only %1. A label with
        # %2 showed raw placeholders ("Stage: %1$s | Completed %2$s times").
        english = json.loads((TRANSLATE / "EN/UI.json").read_text(encoding="utf-8"))
        offenders = []
        for path in (PAYLOAD / "42/media/lua/client").glob("*.lua"):
            source = path.read_text(encoding="utf-8-sig")
            for key in re.findall(r"addInformationLine\(\s*[^,]+,\s*[^,]+,\s*\"([A-Za-z0-9_]+)\"", source):
                if re.search(r"%[2-9]", english.get(key, "")):
                    offenders.append(f"{path.name}: {key}")
        self.assertFalse(offenders, offenders)

    def test_story_window_text_matches_its_fallbacks(self):
        # The window's own strings stand in when a key is missing; the
        # approved text lives in UI.json. They must not drift apart.
        english = json.loads((TRANSLATE / "EN/UI.json").read_text(encoding="utf-8"))
        source = (PAYLOAD / "42/media/lua/client/SCScenarioUI.lua").read_text(encoding="utf-8")
        found = dict(re.findall(r'text\("(UI_SC_Story_[A-Za-z]+)", "([^"]+)"[,)]', source))
        found["UI_SC_Story_People"] = "%1" + re.search(
            r'"UI_SC_Story_People", count \.\. "([^"]+)", count\)', source).group(1)
        parts = re.search(r'"UI_SC_Story_OverLimit", "([^"]+)" \.\. count \.\. "([^"]+)"\s*'
                          r'\.\. limit \.\. "([^"]+)", count, limit\)', source).groups()
        found["UI_SC_Story_OverLimit"] = "%1".join(parts[:2]) + "%2" + parts[2]
        # Both clothing buttons append the same separator and story label.
        tail = re.search(r'local tail = "( *)" \.\. string\.char\((\d+)\) \.\. "( *)" \.\. label\b', source)
        self.assertIsNotNone(tail)
        suffix = tail[1] + chr(int(tail[2])) + tail[3] + "%1"
        choices = re.findall(r'text\("(UI_SC_Story_(?:Keep|Wear))", "([^"]+)" \.\. tail, label\)', source)
        self.assertCountEqual([key for key, _ in choices], ["UI_SC_Story_Keep", "UI_SC_Story_Wear"])
        for key, caption in choices:
            found[key] = caption + suffix
        self.assertEqual(found, {key: text for key, text in english.items() if key.startswith("UI_SC_Story_")})


if __name__ == "__main__":
    unittest.main()
