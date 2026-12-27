# SPDX-License-Identifier: MIT
"""The API test bench (tests/addons/api-test-bench, 0.27.465) keeps the add-on
boundary, and no build ships it.
"""

from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests/api"))

import check_addon  # noqa: E402

BENCH = ROOT / "tests/addons/api-test-bench"


class ApiTestBenchTests(unittest.TestCase):
    def test_bench_stays_inside_the_addon_boundary(self):
        self.assertEqual(list(check_addon.inspect(BENCH)), [])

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
