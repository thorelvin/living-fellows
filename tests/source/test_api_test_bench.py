# SPDX-License-Identifier: MIT
"""The API test bench (tests/addons/api-test-bench, 0.27.465) keeps the add-on
boundary, and no build ships it.

Only LFApiTestBenchPreview.lua may look inside Living Fellows: it opens the
API 1.4 preview, and the bench's core file requires it first. Once 1.4 is
published, that file goes and the bench passes the add-on check untouched.
"""

from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests/api"))

import check_addon  # noqa: E402

BENCH = ROOT / "tests/addons/api-test-bench"
PREVIEW = "LFApiTestBenchPreview.lua"
CORE = BENCH / "42/media/lua/shared/LFApiTestBench.lua"


class ApiTestBenchTests(unittest.TestCase):
    def test_only_the_preview_file_crosses_the_boundary(self):
        findings = list(check_addon.inspect(BENCH))
        outside = [finding for finding in findings if PREVIEW not in finding]
        self.assertEqual(outside, [], "the bench must use only require \"LivingFellowsAPI\"")

    def test_the_core_file_opens_the_preview_first(self):
        source = CORE.read_text(encoding="utf-8")
        code = [line for line in source.splitlines() if line.strip() and not line.lstrip().startswith("--")]
        if (BENCH / "42/media/lua/shared" / PREVIEW).is_file():
            self.assertEqual(code[0], 'require "LFApiTestBenchPreview"')
        self.assertIn('require "LivingFellowsAPI"', code[1])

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
