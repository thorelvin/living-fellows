# SPDX-License-Identifier: MIT
"""Small source and stock fixtures for the engine-name gate."""

from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from zipfile import ZipFile

import test_engine_call_names as gate


def mock_class(methods):
    """A minimal class-file header and unimplemented public or native methods."""
    def utf8(value):
        data = value.encode("ascii")
        return b"\x01" + struct.pack(">H", len(data)) + data

    constants = [
        utf8("Stock"), b"\x07\x00\x01", utf8("java/lang/Object"), b"\x07\x00\x03",
        utf8("()V"), *(utf8(name) for name, _ in methods),
    ]
    header = struct.pack(">IHHH", 0xCAFEBABE, 0, 52, len(constants) + 1)
    body = struct.pack(">6H", 0x0421, 2, 4, 0, 0, len(methods))
    declarations = [
        struct.pack(">4H", access, index, 5, 0)
        for index, (_, access) in enumerate(methods, 6)
    ]
    return header + b"".join(constants) + body + b"".join(declarations) + b"\x00\x00"


class EngineMethodGate(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory(prefix="lf-engine-names-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.game = self.root / "game"
        (self.game / "media/lua").mkdir(parents=True)
        self.file = self.root / gate.LUA_PATH / "client/SCExample.lua"
        self.file.parent.mkdir(parents=True)
        source = self.root / gate.SOURCE_PATH
        source.mkdir(parents=True)
        self.namefile = source / gate.NAMES_FILE
        self.exceptions = source / gate.EXCEPTIONS_FILE
        self.exceptions.write_text("\t".join(gate.EXCEPTION_HEADER) + "\n", encoding="utf-8")
        gate.write_manifest(self.namefile, {})
        bridge = self.root / "bridge/src/main/java/Bridge.java"
        bridge.parent.mkdir(parents=True)
        bridge.write_text(
            "class Bridge {\n"
            "    public static <T> T bridgeMethod(T value) { return value; }\n"
            "    private static void privateBridgeMethod() {}\n"
            "    // public static void commentedBridgeMethod() {}\n"
            "}\n", encoding="utf-8"
        )

    def put_lua(self, source):
        self.file.write_text(source, encoding="utf-8")

    def put_stock(self, *methods):
        with ZipFile(self.game / "projectzomboid.jar", "w") as jar:
            jar.writestr("Stock.class", mock_class(methods))
        (self.game / "media/lua/Stock.lua").write_text(
            "function Stock:vanillaMethod() end\n"
            "Stock.vanillaField = function() end\n"
            "-- function Stock:commentedVanillaMethod() end\n",
            encoding="utf-8",
        )

    def run_gate(self, *flags, ceiling=frozenset()):
        output, error = StringIO(), StringIO()
        with redirect_stdout(output), redirect_stderr(error):
            result = gate.main(["--project-root", str(self.root), *flags], ceiling)
        return result, output.getvalue(), error.getvalue()

    def test_core_helpers_literals_and_dynamic_names(self):
        self.put_lua("""
            U.call(actor, "jarName")
            U().call(actor, 'jarName')
            utility.call(actor, [[jarName]])
            SC.GameplayUtil.call(actor, "jarName")
            Call.value(actor, "jarName")
            Call.method(actor, "jarName")
            Call.static(actor, "jarName")
            SC.Call.value(actor, "jarName")
            SC.Call.method(actor, "jarName")
            SC.Call.static(actor, "jarName")
            SC.Call.resolve(actor, "jarName")
            SC.NativeWorkKit.invoke(actor, "jarName")
            local workKit = SC.NativeWorkKit
            workKit.invoke(actor, "jarName")
            ControlUtil.call(actor, "jarName")
            SC.ControlUtil.call(actor, runtimeName)
            actor:ignoreColonCall("isWeaponX")
            unrelated.call(actor, "notAnEngineCall")
            -- Call.method(actor, "ignoredComment")
            local unrelatedString = [[Call.value(actor, "ignoredString")]]
        """)
        gate.write_manifest(self.namefile, {"jarName": "jar"})
        result, out, err = self.run_gate("--report")
        self.assertEqual(result, 0, err)
        self.assertIn("names=1 literal_uses=14 literal_sites=14 dynamic_sites=1", out)
        self.assertNotIn("ignoreColonCall", out)
        self.assertNotIn("notAnEngineCall", out)
        self.assertNotIn("ignoredComment", out)
        self.assertNotIn("ignoredString", out)

    def test_forwarding_locals_reordered_parameters_and_table_lists(self):
        self.put_lua("""
            local function runner(obj, verb)
                return SC.Call.method(obj, verb)
            end
            local facade = function(verb, obj)
                return runner(obj, verb)
            end
            local function collection(obj, verbs)
                for _, verb in ipairs(verbs) do
                    runner(obj, verb)
                end
            end
            facade("throughOuter", actor)
            collection(actor, { "fromTableA", "fromTableB", liveName })
            do
                local function runner(obj, verb)
                    return verb
                end
                runner(actor, "unrelatedShadow")
            end
        """)
        methods = {"throughOuter": "jar", "fromTableA": "jar", "fromTableB": "jar"}
        gate.write_manifest(self.namefile, methods)
        result, out, err = self.run_gate("--report")
        self.assertEqual(result, 0, err)
        self.assertIn("literal_uses=3 literal_sites=2 dynamic_sites=4", out)
        for name in methods:
            self.assertIn(f"\t{name}\tjar\n", out)
        self.assertNotIn("unrelatedShadow", out)

    def test_lf_and_bridge_functions_resolve(self):
        self.put_lua("""
            local Surface = {}
            function Surface:ownMethod() end
            Surface.lfAssigned = function() end
            local function share() return true end
            local exported = {
                ownAlias = share,
                linkedAlias = Surface.lfAssigned,
                ["ownField"] = function() end,
            }
            SC.Call.value(actor, "ownMethod")
            SC.Call.value(actor, "lfAssigned")
            SC.Call.value(actor, "ownAlias")
            SC.Call.value(actor, "linkedAlias")
            SC.Call.value(actor, "ownField")
            SC.Call.value(actor, "bridgeMethod")
        """)
        result, out, err = self.run_gate("--report")
        self.assertEqual(result, 0, err)
        self.assertEqual(out.count("\tlf-lua\n"), 5)
        self.assertIn("\tbridgeMethod\tbridge\n", out)

    def test_unknown_name_and_dead_fallback_are_rejected(self):
        self.put_lua("""
            local function reader(value)
                return U.call(value, "HasStairs")
            end
            -- function Fake:isWeaponX() end
            local payload = [[Fake.isWeaponX = function() end]]
            local function unrelated()
                local function isWeaponX() end
            end
            Call.value(actor, "isWeaponX")
            SC.Call.value(actor, "privateBridgeMethod")
            SC.Call.value(actor, "commentedBridgeMethod")
            U.call(square, "hasStairs")
        """)
        gate.write_manifest(self.namefile, {"HasStairs": "jar"})
        result, _, err = self.run_gate()
        self.assertEqual(result, 1)
        for name in ("isWeaponX", "privateBridgeMethod", "commentedBridgeMethod", "hasStairs"):
            self.assertIn(f"unknown engine name '{name}'", err)

    def test_a_used_name_dropped_from_manifest_fails_offline(self):
        self.put_lua('U.call(actor, "HasStairs")\n')
        result, _, err = self.run_gate()
        self.assertEqual(result, 1)
        self.assertIn("unknown engine name 'HasStairs'", err)

    def test_exceptions_exact_keys_and_deletion_only(self):
        self.put_lua('local function retire(actor) U.call(actor, "oldName") end\n')
        with self.exceptions.open("a", encoding="utf-8") as stream:
            stream.write("client/SCExample.lua\tretire\toldName\tdead_pending_g2\tRetire in G2.\n")
        ceiling = frozenset({("client/SCExample.lua", "retire", "oldName", "dead_pending_g2")})
        result, out, err = self.run_gate("--report", ceiling=ceiling)
        self.assertEqual(result, 0, err)
        self.assertIn("\toldName\tdead_pending_g2\n", out)
        result, _, err = self.run_gate()
        self.assertEqual(result, 1)
        self.assertIn("new exception is forbidden", err)
        self.put_lua('local function retire(actor) U.call(actor, "HasStairs") end\n')
        gate.write_manifest(self.namefile, {"HasStairs": "jar"})
        result, _, err = self.run_gate(ceiling=ceiling)
        self.assertEqual(result, 1)
        self.assertIn("unused exception", err)

    def test_refresh_retains_only_used_public_stock_names(self):
        self.put_stock(("usedMethod", 0x0401), ("unusedMethod", 0x0401), ("privateMethod", 0x0102))
        self.put_lua("""
            U.call(actor, "usedMethod")
            U.call(actor, "vanillaMethod")
            U.call(actor, "vanillaField")
            U.call(actor, "bridgeMethod")
        """)
        result, _, err = self.run_gate("--refresh", "--game-root", str(self.game))
        self.assertEqual(result, 0, err)
        self.assertEqual(gate.read_manifest(self.namefile),
                         {"usedMethod": "jar", "vanillaMethod": "vanilla-lua", "vanillaField": "vanilla-lua"})
        self.put_lua(self.file.read_text(encoding="utf-8") + 'U.call(actor, "privateMethod")\n')
        result, _, err = self.run_gate("--refresh", "--game-root", str(self.game))
        self.assertEqual(result, 1)
        self.assertIn("unknown engine name 'privateMethod'", err)

    def test_verify_rejects_stale_jar_name_and_origin(self):
        self.put_stock(("current", 0x0401))
        self.put_lua('U.call(actor, "vanillaMethod")\nU.call(actor, "removed")\n')
        gate.write_manifest(self.namefile, {"removed": "jar", "vanillaMethod": "jar"})
        result, _, err = self.run_gate()
        self.assertEqual(result, 0, err)
        result, _, err = self.run_gate("--verify", "--game-root", str(self.game))
        self.assertEqual(result, 1)
        self.assertIn("stale removed: recorded=jar current=-", err)
        self.assertIn("stale vanillaMethod: recorded=jar current=vanilla-lua", err)


if __name__ == "__main__":
    unittest.main()
