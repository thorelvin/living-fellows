# SPDX-License-Identifier: MIT
"""Pin author-kit stock item matching and sex-specific outfit validation."""

from __future__ import annotations

from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))

from check_folk_assets import check, requests  # noqa: E402
from check_search_items import installed_scripts  # noqa: E402
from kit_clothing import clothing_slots  # noqa: E402


class FolkAssetsTest(unittest.TestCase):
    def setUp(self):
        fixture = TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.game = Path(fixture.name)
        outfits = self.game / "media/clothing/clothing.xml"
        outfits.parent.mkdir(parents=True)
        outfits.write_text("""
            <outfitManager>
                <m_FemaleOutfits><m_Name>WorkClothes</m_Name></m_FemaleOutfits>
                <m_MaleOutfits><m_Name>Mechanic</m_Name></m_MaleOutfits>
            </outfitManager>""", encoding="utf-8")
        items = self.game / "media/scripts/a.txt"
        items.parent.mkdir()
        items.write_text(
            "module Base { item Thread { } item Needle { } item NailsBox { }"
            " item Note { ItemType = base:literature, }"
            " item Notebook { ItemType = base:literature, CanBeWrite = true, } }",
            encoding="utf-8",
        )

    def items_and_outfits(self, *rows):
        return list(check(self.game, *requests(rows)))

    def test_accepts_known_assets_and_ignores_other_log_rows(self):
        self.assertEqual(self.items_and_outfits(
            "ADDON_SEARCH_ITEM\texample.fix:parts\tBase.NailsBox",
            "ADDON_FOLK_OUTFIT\texample.fix:host\tfemale\tWorkClothes",
            "ADDON_FOLK_ITEM\texample.fix:host\tkit\tBase.Thread",
            "ADDON_FOLK_ITEM\texample.fix:host\textra\tBase.Needle",
            "ADDON_FOLK_ITEM\texample.fix:host\task\tBase.NailsBox",
            "ADDON_FOLK_ITEM\texample.fix:host\tgive\tBase.Thread",
        ), [])

    def test_story_outfit_uses_exact_installed_slots(self):
        (self.game / "media/scripts/clothes.txt").write_text("""
            module Base {
                item WorkShirt { BodyLocation = base:shirt, }
                item SpareShirt { BodyLocation = base:shirt }
                item WorkBoots {
                    /* BodyLocation = base:shirt, */
                    BodyLocation = base:shoes, // BodyLocation = base:skirt,
                }
                item Bag {
                    DisplayName = "Clothes, BodyLocation = base:dress, Tools",
                    part Inside { BodyLocation = base:jacket, }
                }
            }""", encoding="utf-8")
        self.assertEqual(clothing_slots(installed_scripts(self.game)), {
            "Base.WorkShirt": "base:shirt", "Base.SpareShirt": "base:shirt",
            "Base.WorkBoots": "base:shoes",
        })

    def test_refuses_empty_or_conflicting_slot_data(self):
        with self.assertRaisesRegex(ValueError, "No installed clothing"):
            clothing_slots(installed_scripts(self.game))
        with self.assertRaisesRegex(ValueError, "Conflicting body locations"):
            clothing_slots([("Base.Top", "BodyLocation=base:shirt, BodyLocation=base:jacket,")])

    def test_rejects_wrong_gender_and_case(self):
        self.assertEqual(self.items_and_outfits(
            "ADDON_FOLK_OUTFIT\texample.fix:host\tfemale\tMechanic",
            "ADDON_FOLK_OUTFIT\texample.fix:guest\tmale\tmechanic",
            "ADDON_FOLK_ITEM\texample.fix:host\task\tBase.nailsBox",
        ), [
            "example.fix:guest: unknown installed male outfit mechanic",
            "example.fix:host: unknown installed female outfit Mechanic",
            "example.fix:host: unknown installed ask item type Base.nailsBox",
        ])

    def test_notes_require_nonwritable_stock_literature(self):
        self.assertEqual(self.items_and_outfits(
            "ADDON_FOLK_ITEM\texample.fix:paper\tnote\tBase.Note",
            "ADDON_FOLK_ITEM\texample.fix:paper\tnote\tBase.Notebook",
            "ADDON_FOLK_ITEM\texample.fix:paper\tnote\tBase.Thread",
        ), [
            "example.fix:paper: Base.Notebook must be nonwritable literature",
            "example.fix:paper: Base.Thread must be nonwritable literature",
        ])

    def test_rejects_malformed_records(self):
        for row in (
            "ADDON_FOLK_OUTFIT",
            "ADDON_FOLK_OUTFIT\texample.fix:host\tunknown\tMechanic",
            "ADDON_FOLK_ITEM\twrong id\tkit\tBase.Thread",
            "ADDON_FOLK_ITEM\texample.fix:host\tkit\tThread",
            "ADDON_FOLK_ITEM\texample.fix:host\tkit\tBase.Thread\tstray",
        ):
            with self.subTest(row=row), self.assertRaisesRegex(ValueError, "malformed Folk asset record"):
                requests([row])


if __name__ == "__main__":
    unittest.main()
