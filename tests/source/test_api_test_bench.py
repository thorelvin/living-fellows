# SPDX-License-Identifier: MIT
"""The API test bench uses the public add-on API and stays outside release builds.
"""

from pathlib import Path
import re
import sys
import unittest
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests/api"))

import check_addon  # noqa: E402

BENCH = ROOT / "tests/addons/api-test-bench"


class ApiTestBenchTests(unittest.TestCase):
    def test_bench_stays_inside_the_addon_boundary(self):
        self.assertEqual(list(check_addon.inspect(BENCH)), [])

    def test_literal_addon_api_checks_only_public_registrations(self):
        def inspect(lua):
            path = Mock()
            path.read_text.return_value = 'local api = require("LivingFellowsAPI")\n' + lua
            return list(check_addon.inspect_source(path, "author.lua"))

        for field in ('api = "1.3"', '["api"]="1.4"', 'api = [[2.0]]', 'api = "bad"'):
            with self.subTest(field=field):
                failures = inspect('api.addon({ version = "1.4", ' + field + ' })')
                self.assertEqual(len(failures), 1)
                self.assertIn("author.lua:2: unsupported add-on API", failures[0])
        for lua in ('api.addon { api = "1.0", version = "2.0" }', 'api.addon { api = "1.2" }', 'api.addon { api = B.apiAsked }',
                    'api.addon { api = "1." .. minor }', 'other.addon { api = "2.0" }',
                    'other.api.addon { api = "1.4" }', '-- api.addon { api = "1.1" }'):
            with self.subTest(lua=lua):
                self.assertEqual(inspect(lua), [])

    def test_bench_uses_one_api_for_all_rows(self):
        lua = BENCH / "42/media/lua"
        entry = (lua / "shared/LFApiTestBench.lua").read_text(encoding="utf-8")
        self.assertIn('B.apiAsked = "1.0"', entry)
        self.assertEqual(entry.count("api = B.apiAsked,"), 2)
        for path in lua.rglob("*.lua"):
            text = path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r"\bB\.(?:api\d+|eventAllowed)\b|\.since\b|\bsince\s*=", path.name)

    def test_no_build_or_payload_names_the_bench(self):
        for script in (ROOT / "scripts").glob("Build-*.ps1"):
            text = script.read_text(encoding="utf-8-sig")
            self.assertNotIn("api-test-bench", text, script.name)
            self.assertNotIn("LFApiTestBench", text, script.name)
        payload = ROOT / "LivingFellows"
        names = [path.name for path in payload.rglob("LFApiTestBench*")]
        self.assertEqual(names, [])

    def test_mod_info_requires_living_fellows(self):
        for info in (BENCH / "mod.info", BENCH / "42/mod.info"):
            text = info.read_text(encoding="utf-8")
            self.assertRegex(text, re.compile(r"^id=LFApiTestBench$", re.M))
            self.assertRegex(text, re.compile(r"^require=\\LivingFellows$", re.M))


if __name__ == "__main__":
    unittest.main()
