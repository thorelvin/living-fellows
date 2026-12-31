# SPDX-License-Identifier: MIT

from pathlib import Path
import json
import re
import zipfile


ROOT = Path(__file__).resolve().parents[2]


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def capture(pattern: str, text: str, label: str) -> str:
    match = re.search(pattern, text, re.MULTILINE)
    require(match is not None, f"missing {label}")
    return match.group(1)


namespace = (ROOT / "LivingFellows/42/media/lua/shared/SCNamespace.lua").read_text(
    encoding="utf-8"
)
bridge = (ROOT / "bridge/src/main/java/livingfellows/bridge/SCBridge.java").read_text(
    encoding="utf-8"
)
game_builds = (ROOT / "bridge/src/main/java/livingfellows/bridge/SCGameVersion.java").read_text(
    encoding="utf-8"
)
manifest = (ROOT / "bridge/native/MANIFEST.MF").read_text(encoding="utf-8")
architecture = (ROOT / "ARCHITECTURE.md").read_text(encoding="utf-8")
version = (ROOT / "VERSION.txt").read_text(encoding="utf-8").strip()
readme = (ROOT / "README.md").read_text(encoding="utf-8")
payload_readme = (ROOT / "LivingFellows/README.txt").read_text(encoding="utf-8")
changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
native_installer = (ROOT / "scripts/Install-NativeBridge.ps1").read_text(
    encoding="utf-8"
)
runtime_manifest = json.loads((ROOT / "tests/core/pz-runtime.json").read_text(
    encoding="utf-8"))

lua_release = capture(r'release\s*=\s*"([^"]+)"', namespace, "Lua release")
lua_mod_id = capture(r'modId\s*=\s*"([^"]+)"', namespace, "Lua mod ID")
lua_game = capture(r'gameVersion\s*=\s*"([^"]+)"', namespace, "Lua game version")
lua_protocol = capture(r'bridgeProtocol\s*=\s*"([^"]+)"', namespace, "Lua protocol")
save_key = capture(r'worldSaveKey\s*=\s*"([^"]+)"', namespace, "world save key")
save_schema = capture(r'saveSchema\s*=\s*(\d+)', namespace, "save schema")
java_protocol = capture(r'PROTOCOL\s*=\s*"([^"]+)"', bridge, "Java protocol")
java_game = capture(r'COMPILED_GAME_VERSION\s*=\s*"([^"]+)"', bridge, "Java game version")
java_verified_builds = re.findall(r'"([^"]+)"', capture(
    r'VERIFIED_BUILDS\s*=\s*List\.of\(([^)]+)\)', game_builds, "Java verified game builds"))
jar_protocol = capture(r'^SC-Bridge-Protocol:\s*(\S+)', manifest, "JAR protocol")
jar_game = capture(r'^SC-Compiled-Game-Version:\s*(\S+)', manifest, "JAR game version")
jar_verified_builds = capture(r'^SC-Verified-Game-Builds:\s*(\S+)',
    manifest, "JAR verified game builds").split(',')
jar_release = capture(r'^Implementation-Version:\s*(\S+)', manifest, "JAR release")
installer_protocol = capture(
    r"\$ExpectedProtocol\s*=\s*'([^']+)'", native_installer, "installer protocol"
)
installer_compiled_game = capture(
    r"\$ExpectedCompiledGame\s*=\s*'([^']+)'",
    native_installer,
    "installer compiled game version",
)

installer_verified_builds = re.findall(r"'([^']+)'", capture(
    r"\$ExpectedGameBuilds\s*=\s*@\(([^)]+)\)", native_installer, "installer verified game builds"))

catalog = runtime_manifest["builds"]
require(isinstance(catalog, list) and catalog, "runtime build catalog is empty")
for build in catalog:
    require(re.fullmatch(r"\d+\.\d+\.\d+(?:-RC[1-9]\d*)?", build["gameVersion"])
            and re.fullmatch(r"[0-9A-F]{64}", build["projectZomboidJarSha256"])
            and type(build["projectZomboidJarBytes"]) is int and build["projectZomboidJarBytes"] > 0
            and type(build["worldVersion"]) is int and build["worldVersion"] > 0
            and build["modFileStorage"] in ("legacy-lua", "mod-storage")
            and type(build["verified"]) is bool,
            f"invalid pinned runtime build {build['gameVersion']}")
require(len({build["gameVersion"] for build in catalog}) == len(catalog)
        and len({build["projectZomboidJarSha256"] for build in catalog}) == len(catalog),
        "runtime catalog contains duplicate build identifiers or JAR hashes")
verified = [build["gameVersion"] for build in catalog if build["verified"]]
require(verified == java_verified_builds == jar_verified_builds == installer_verified_builds,
        "verified runtime catalog, Java, source JAR, and installer game builds disagree")
require(lua_game in verified and runtime_manifest["gameVersion"] == lua_game,
        "primary release runtime and source game versions disagree")

require(version == lua_release, "VERSION.txt and SC.Identity.release disagree")
require(version == jar_release, "source JAR release disagrees with VERSION.txt")
require(lua_mod_id == "LivingFellows", "unexpected Lua mod ID")
require(f"release-{version}-blue.svg" in readme,
        "README release badge disagrees with VERSION.txt")
require(payload_readme.startswith(f"Living Fellows {version} - release"),
        "shipped README version disagrees with VERSION.txt")
require(re.search(rf"^## {re.escape(version)}(?:\s|$)", changelog, re.MULTILINE) is not None,
        "CHANGELOG has no current release heading")
# A bridge protocol bump changes what a release needs installed. It must ship
# under a release entry that names it, never quietly under an older version
# (0.26.42's branch moved from -23 to -24 after that release was published).
current_entry = re.search(
    rf"^## {re.escape(version)}(?:\s[^\n]*)?\n(.*?)(?=^## |\Z)",
    changelog, re.MULTILINE | re.DOTALL)
require(current_entry is not None and lua_protocol in current_entry.group(1),
        f"the CHANGELOG entry for {version} must name bridge protocol {lua_protocol}")
for info_path in (ROOT / "LivingFellows/mod.info", ROOT / "LivingFellows/42/mod.info"):
    info = info_path.read_text(encoding="utf-8")
    require(capture(r'^modversion=(\S+)', info, str(info_path)) == version,
            f"{info_path} version disagrees")
    require(capture(r'^id=(\S+)', info, str(info_path)) == lua_mod_id
            and capture(r'^name=(.+)$', info, str(info_path)) == "Living Fellows",
            f"{info_path} must expose the Living Fellows identity")
    require(capture(r'^javaJarFile=(\S+)', info, str(info_path)) == "media/java/LivingFellowsBridge.jar"
            and capture(r'^javaPkgName=(\S+)', info, str(info_path)) == "livingfellows.bridge",
            f"{info_path} names a different bridge for Java loaders")
    require(capture(r'^versionMin=(\S+)', info, str(info_path)) == verified[0]
            and capture(r'^versionMax=(\S+)', info, str(info_path)) == verified[-1],
            f"{info_path} version bounds disagree with the verified runtimes")
require(lua_protocol == java_protocol == jar_protocol == installer_protocol,
        "Lua, Java, source JAR, and installer protocols disagree")
require(lua_game == java_game == jar_game == installer_compiled_game,
        "Lua, Java, source JAR, and installer game versions disagree")
require(lua_protocol in architecture and "42.20-isocompanion-4" not in architecture,
        "architecture protocol documentation drifted")
require(save_key == "SC_WorldV1" and save_schema == "3"
        and "Global ModData key `SC_WorldV1` with document schema 3" in architecture,
        "stable save key/schema documentation drifted")
payload_jar = ROOT / "LivingFellows/42/media/java/LivingFellowsBridge.jar"
with zipfile.ZipFile(payload_jar) as archive:
    packaged_manifest = archive.read("META-INF/MANIFEST.MF").decode("utf-8")
    packaged_manifest = re.sub(r"\r?\n ", "", packaged_manifest)
    packaged_manifest = re.split(r"\r?\n\r?\n", packaged_manifest, maxsplit=1)[0]
    require("livingfellows/bridge/SCBridge.class" in archive.namelist()
            and all("survivorcompanion" not in entry.lower() for entry in archive.namelist()),
            "packaged bridge classes must use the Living Fellows package")
    for helper in (
        "SCBedFrame", "SCBedRest", "SCBedRest$Frame",
        "SCBracePose", "SCCarryHeight", "SCCarryRig", "SCGripArc", "SCRescueGround",
        "SCRescueGround$Mark", "SCRescueGround$Point", "SCRescueGround$Post", "SCRescueGround$Refused",
        "SCRescueLink", "SCRescueRest", "SCRescueStep", "SCRescueStep$Before", "SCRestPose",
        "SCStepPace", "SCStepPace$Claim", "SCTreadDrop", "SCTreadRest", "SCWallSight",
    ):
        require(archive.namelist().count(f"livingfellows/bridge/{helper}.class") == 1,
                f"packaged bridge needs exactly one {helper}")
require(capture(r'^SC-Bridge-Protocol:\s*(\S+)', packaged_manifest, "packaged JAR protocol") == lua_protocol
        and capture(r'^SC-Compiled-Game-Version:\s*(\S+)', packaged_manifest, "packaged JAR game") == lua_game
        and capture(r'^SC-Verified-Game-Builds:\s*(\S+)', packaged_manifest,
                    "packaged JAR verified game builds").split(',') == verified
        and capture(r'^Implementation-Version:\s*(\S+)', packaged_manifest, "packaged JAR release") == version,
        "packaged bridge metadata disagrees with source constants")

# Release tags name the add-on API version (from 0.27.449). LivingFellowsAPI.lua
# holds the only source value; the tag workflow reads it with the same pattern.
API_VERSION_PATTERN = r'(?m)^local version = "(\d+\.\d+)"\r?$'
api_source = (ROOT / "LivingFellows/42/media/lua/shared/LivingFellowsAPI.lua").read_text(
    encoding="utf-8")
api_versions = re.findall(API_VERSION_PATTERN, api_source)
require(len(api_versions) == 1, "LivingFellowsAPI.lua must declare exactly one API version")
api_version = api_versions[0]
surface_golden = (ROOT / "tests/api/api_surface.golden.txt").read_text(encoding="utf-8")
require(f'properties\tAPI.version\t{{"added": "1.0", "type": "string", "value": "{api_version}"}}'
        in surface_golden, "the surface golden's API.version disagrees with LivingFellowsAPI.lua")
compatibility = (ROOT / "docs/api/compatibility.md").read_text(encoding="utf-8")
require(f'Declare `api = "{api_version}"` for the initial release.' in compatibility,
        "docs/api/compatibility.md names a different supported API version")
tag_workflow = (ROOT / ".github/workflows/real-jar-compatibility.yml").read_text(encoding="utf-8")
require("'" + API_VERSION_PATTERN + "'" in tag_workflow
        and "./LivingFellows/42/media/lua/shared/LivingFellowsAPI.lua" in tag_workflow
        and '$expected = "v$version-pz$game-api$api"' in tag_workflow,
        "the release tag workflow must read the API version from LivingFellowsAPI.lua")
contributing = (ROOT / "CONTRIBUTING.md").read_text(encoding="utf-8")
require("Tags use `v<version>-pz<game version>-api<API version>`" in contributing,
        "CONTRIBUTING.md must describe the API version in release tags")

print(
    "RELEASE_SYNC_PASS "
    f"release={version} protocol={lua_protocol} game={lua_game} "
    f"save={save_key}/schema-{save_schema}"
)
