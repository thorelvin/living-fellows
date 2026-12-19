# SPDX-License-Identifier: MIT
"""Check a Build 42 add-on's layout and Lua boundary before stock Kahlua runs it."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys

PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT / "tests/source"))

from custody_registrations import tokenize
from test_config_contract import lua_string
from test_api_surface import DESCRIPTOR, GOLDEN, check_history, load_descriptor, load_frozen


PHASES = {"shared", "client", "server"}
VERSIONS = {"42", "common"}
INTERNALS = {"LivingFellows", "SurvivorCompanion"}


def dependency_error(path):
    requirements = []
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        field, equals, value = line.partition("=")
        if equals and field.strip().lower() == "require":
            requirements.append(value.strip().split(","))
    if len(requirements) != 1 or not any(
        dependency.strip() == r"\LivingFellows" for dependency in requirements[0]
    ):
        return f"{path.name} must declare require=\\LivingFellows (it may also list other dependencies)"
    return None


def inspect_source(path, relative):
    source = path.read_text(encoding="utf-8-sig")
    tokens = list(tokenize(source))
    for index, token in enumerate(tokens):
        location = f"{relative}:{source.count(chr(10), 0, token.start) + 1}"
        if token.kind == "name" and token.text in INTERNALS:
            yield f"{location}: use require \"LivingFellowsAPI\" instead of {token.text}"
        if token.kind in {"string", "long"} and lua_string(token) in INTERNALS:
            previous = tokens[index - 1].text if index else None
            if previous in {"[", ","}:
                yield f"{location}: internal namespace lookup {token.text}"
        if token.text != "require":
            continue
        argument_index = index + 1
        if argument_index < len(tokens) and tokens[argument_index].text == "(":
            argument_index += 1
        if argument_index == len(tokens):
            continue
        module = lua_string(tokens[argument_index])
        if module and module.replace("\\", "/").rsplit("/", 1)[-1].upper().startswith("SC"):
            yield f"{location}: internal require {module!r}"


def inspect(root):
    version_info = root / "42/mod.info"
    if not version_info.is_file():
        yield "Build 42 requires 42/mod.info inside the add-on root"
    for metadata in (root / "mod.info", version_info):
        if metadata.is_file() and (failure := dependency_error(metadata)):
            yield f"{metadata.relative_to(root)}: {failure}"

    lf_lua = PROJECT / "LivingFellows/42/media/lua"
    shipped = {path.relative_to(lf_lua).as_posix().casefold() for path in lf_lua.rglob("*.lua")}
    paths = [path for path in root.rglob("*") if path.is_file() and path.suffix.lower() == ".lua"]
    if not paths:
        yield "No add-on Lua files"
    for path in sorted(paths):
        relative = path.relative_to(root)
        folded = tuple(part.casefold() for part in relative.parts)
        if len(folded) < 5 or folded[0] not in VERSIONS or folded[1:3] != ("media", "lua") \
                or folded[3] not in PHASES:
            yield f"{relative}: place Lua under 42/media/lua or common/media/lua, inside shared, client or server"
            continue
        if path.name.lower().startswith(("sc", "livingfellowsapi")):
            yield f"{relative}: reserved Lua filename prefix"
        if "/".join(folded[3:]) in shipped:
            yield f"{relative}: Lua path replaces a Living Fellows file"
        yield from inspect_source(path, relative)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    try:
        root = args.root.resolve(strict=True)
        if not root.is_dir():
            raise ValueError("add-on root must be a directory")
        check_history(load_frozen(GOLDEN), load_descriptor(DESCRIPTOR))
        errors = list(inspect(root))
    except (OSError, TypeError, ValueError) as error:
        errors = [str(error)]
    for error in errors:
        print(f"ADDON_STATIC_FAIL {error}", file=sys.stderr)
    if errors:
        return 1
    print("ADDON_STATIC_PASS layout dependencies namespaces descriptor")
    return 0


if __name__ == "__main__":
    sys.exit(main())
