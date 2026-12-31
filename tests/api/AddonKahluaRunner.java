// SPDX-License-Identifier: MIT

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.stream.Stream;
import livingfellows.bridge.AddonKitTranslations;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;

/** Boot the real LF payload in stock Kahlua with a fresh world-loading environment. */
public final class AddonKahluaRunner {
    private static final List<String> PHASES = List.of("shared", "client", "server");
    private static final String MOD_LUA = "LivingFellows/42/media/lua";
    private static final String API_FILE = "livingfellowsapi.lua";

    private record Source(Path file, String name, boolean livingFellows) {}
    private record Phase(List<Source> stock, List<Source> payload, List<Source> addons) {}

    private final Path project;
    private final Path game;
    private final Path fixtures;
    private final String mode;
    private final J2SEPlatform platform = J2SEPlatform.getInstance();
    private final KahluaTable environment = platform.newEnvironment();
    private final KahluaThread thread = new KahluaThread(platform, environment);
    private final Map<String, Map<String, Source>> searchable = new HashMap<>();
    private final Map<Path, Object> returned = new HashMap<>();
    private final Set<Path> loading = new LinkedHashSet<>();
    private final Set<String> loadOrder = new HashSet<>();
    private final List<String> completed = new ArrayList<>();

    private AddonKahluaRunner(Path project, Path game, Path fixtures, String mode) throws Exception {
        this.project = project.toRealPath();
        this.game = game.toRealPath();
        this.fixtures = fixtures.toRealPath();
        this.mode = mode;
        var owner = KahluaThread.class.getDeclaredField("debugOwnerThread");
        owner.setAccessible(true);
        owner.set(thread, Thread.currentThread());
        environment.rawset("SC_TEST", Boolean.TRUE);
        environment.rawset("SC_ADDON_HARNESS_HAS_API",
            Files.isRegularFile(this.project.resolve(MOD_LUA).resolve("shared/LivingFellowsAPI.lua")));
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 5) {
            throw new IllegalArgumentException(
                "Usage: AddonKahluaRunner project game fixtures mode scenario [addon roots...]");
        }
        var addons = new ArrayList<Path>();
        for (int index = 5; index < args.length; index++) {
            addons.add(Path.of(args[index]).toRealPath());
        }
        var runner = new AddonKahluaRunner(Path.of(args[0]), Path.of(args[1]), Path.of(args[2]), args[3]);
        if ("kit".equals(runner.mode)) {
            runner.kitRoundTrip(addons, args[4]);
        } else {
            runner.boot(addons, args[4]);
        }
    }

    private void kitRoundTrip(List<Path> addons, String scenario) throws Exception {
        if (addons.isEmpty()) throw new IllegalArgumentException("The kit requires at least one add-on");
        environment.rawset("SC_ADDON_KIT_PHASE", "installed");
        boot(addons, scenario);
        var removed = new AddonKahluaRunner(project, game, fixtures, mode);
        removed.seedKit("removed", this);
        removed.boot(List.of(), scenario);
        var restored = new AddonKahluaRunner(project, game, fixtures, mode);
        restored.seedKit("restored", removed);
        restored.boot(addons, scenario);
    }

    private void seedKit(String phase, AddonKahluaRunner previous) {
        environment.rawset("SC_ADDON_KIT_PHASE", phase);
        environment.rawset("SC_ADDON_KIT_WORLD", copy(previous.environment.rawget("SC_TEST_GLOBAL_MOD_DATA")));
    }

    private Object copy(Object value) {
        if (!(value instanceof KahluaTable source)) return value;
        KahluaTable target = platform.newTable();
        var entries = source.iterator();
        while (entries.advance()) target.rawset(entries.getKey(), copy(entries.getValue()));
        return target;
    }

    /** The skill IDs the installed game knows, so the kit accepts and refuses the same names. */
    private KahluaTable perks() throws Exception {
        KahluaTable known = platform.newTable();
        for (var field : Class.forName("zombie.characters.skills.PerkFactory$Perks").getFields()) {
            Object perk = field.get(null);
            if (perk == null || Set.of("MAX", "None").contains(field.getName())) continue;
            known.rawset(perk.getClass().getMethod("getId").invoke(perk), Boolean.TRUE);
        }
        if (known.isEmpty()) throw new AssertionError("The installed game lists no skills");
        return known;
    }

    /** Only identifier and body slot pairs from this installation, read as data. */
    private KahluaTable clothingSlots() throws Exception {
        KahluaTable slots = platform.newTable();
        try (var stream = AddonKahluaRunner.class.getResourceAsStream("/kit-clothing.tsv")) {
            if (stream == null) throw new AssertionError("Missing kit clothing table");
            var reader = new BufferedReader(new InputStreamReader(stream, StandardCharsets.UTF_8));
            for (String row; (row = reader.readLine()) != null;) {
                String[] pair = row.split("\t", -1);
                if (pair.length != 2 || pair[0].isBlank() || pair[1].isBlank() || slots.rawget(pair[0]) != null)
                    throw new AssertionError("Invalid kit clothing row: " + row);
                slots.rawset(pair[0], pair[1]);
            }
        }
        if (slots.isEmpty()) throw new AssertionError("Empty kit clothing table");
        return slots;
    }

    private void boot(List<Path> addons, String scenario) throws Exception {
        Path payload = project.resolve(MOD_LUA);
        Path coreFixture = project.resolve("tests/core/core_fixture.lua");
        execute(coreFixture);
        environment.rawset("require", (JavaFunction) (frame, argumentCount) -> {
            if (argumentCount < 1 || !(frame.get(0) instanceof String name)) return frame.push((Object) null);
            return frame.push(require(name));
        });
        execute(fixtures.resolve("stock_fixture.lua"));

        if ("kit".equals(mode)) {
            // The stock test VM does not display Lua prints. Forward the host's author diagnostics verbatim.
            environment.rawset("print", (JavaFunction) (frame, argumentCount) -> {
                Object value = argumentCount == 1 ? frame.get(0) : null;
                if (value instanceof String message && message.startsWith("[LivingFellows/api] ")) {
                    System.out.println(message);
                }
                return 0;
            });
            environment.rawset("SC_ADDON_KIT_PERKS", perks());
            execute(fixtures.resolve("kit_perks.lua"));
            AddonKitTranslations.mount(platform, environment, game, project.resolve("LivingFellows"), addons);
            execute(fixtures.resolve("voice_text_dump.lua"));
            if (!"-".equals(scenario) && fixtures.resolve("kit_scenario.lua").equals(Path.of(scenario).toRealPath())) {
                environment.rawset("SC_ADDON_KIT_CLOTHING", clothingSlots());
                execute(fixtures.resolve("kit_assets.lua"));
            }
            Object world = environment.rawget("SC_ADDON_KIT_WORLD");
            if (world != null) environment.rawset("SC_TEST_GLOBAL_MOD_DATA", copy(world));
        }

        List<String> manifest = Files.readAllLines(
            project.resolve("tests/essential/GameLuaOrder.txt"), StandardCharsets.UTF_8);
        for (String line : manifest) {
            if (!line.isBlank() && !loadOrder.add(line)) throw new AssertionError("Duplicate payload rank " + line);
        }
        for (String name : PHASES) {
            Path directory = payload.resolve(name);
            String prefix = MOD_LUA.toLowerCase(Locale.ROOT) + "/" + name + "/";
            var files = new ArrayList<Source>();
            for (String entry : manifest) {
                if (entry.startsWith(prefix)) {
                    Path file = project.resolve(entry).toRealPath();
                    files.add(new Source(file, key(directory.relativize(file)), true));
                }
            }
            List<Source> actual = list(directory);
            if (!new HashSet<>(actual.stream().map(Source::name).toList())
                    .equals(new HashSet<>(files.stream().map(Source::name).toList()))) {
                throw new AssertionError("Stale LF Lua manifest for " + name);
            }
            var extensions = new ArrayList<Source>();
            for (Path addon : addons) {
                var addonPhase = new HashMap<String, Source>();
                for (String version : List.of("common", "42")) {
                    for (Source source : list(addon.resolve(version).resolve("media/lua").resolve(name))) {
                        addonPhase.put(source.name(), source);
                    }
                }
                extensions.addAll(addonPhase.values().stream()
                    .sorted((left, right) -> left.name().compareTo(right.name())).toList());
            }
            var phase = new Phase(list(game.resolve("media/lua").resolve(name)), files, extensions);
            mount(name, phase);
            if ("client".equals(name)) {
                require("ISUI/ISInventoryPage");
                require("ISUI/ISCollapsableWindow");
                require("ISUI/ISCollapsableWindowJoypad");
                require("ISUI/ISTabPanel");
            }
            if ("server-after-init".equals(mode) && "server".equals(name)) {
                execute(fixtures.resolve("world_init.lua"));
            }
            if ("addon-first".equals(mode) && "shared".equals(name)) {
                loadAll(extensions);
                loadAll(files);
            } else {
                loadAll(files);
                loadAll(extensions);
            }
        }
        if (!"server-after-init".equals(mode)) execute(fixtures.resolve("world_init.lua"));
        execute(fixtures.resolve("world_start.lua"));
        if (!"-".equals(scenario)) {
            Path scenarioFile = Path.of(scenario).toRealPath();
            if ("kit".equals(mode) && fixtures.resolve("kit_scenario.lua").equals(scenarioFile)) {
                execute(fixtures.resolve("kit_world.lua"));
                execute(fixtures.resolve("kit_definitions14.lua"));
                execute(fixtures.resolve("kit_folk.lua"));
                execute(fixtures.resolve("kit_search.lua"));
            }
            execute(scenarioFile);
        }
        Object observation = environment.rawget("SC_ADDON_HARNESS_REPORT");
        if (observation instanceof String report) System.out.println(report);
        if (completed.size() != loadOrder.size()) {
            throw new AssertionError("Only loaded " + completed.size() + " of " + loadOrder.size() + " LF Lua files");
        }
        System.out.printf("ADDON_ENGINE_PASS mode=%s addons=%d lf_files=%d%n",
            mode, addons.size(), completed.size());
    }

    private static List<Source> list(Path directory) throws Exception {
        if (!Files.isDirectory(directory)) return List.of();
        try (Stream<Path> entries = Files.walk(directory)) {
            var files = new ArrayList<Source>();
            for (Path path : entries.filter(Files::isRegularFile).toList()) {
                String name = key(directory.relativize(path));
                if (name.endsWith(".lua")) files.add(new Source(path.toRealPath(), name, false));
            }
            files.sort((left, right) -> left.name().compareTo(right.name()));
            return files;
        }
    }

    private static String key(Path path) {
        return path.toString().replace('\\', '/').toLowerCase(Locale.ROOT);
    }

    private void mount(String name, Phase phase) {
        var files = new HashMap<String, Source>();
        for (var group : List.of(phase.stock(), phase.payload(), phase.addons())) {
            for (Source source : group) files.put(source.name(), source);
        }
        searchable.put(name, files);
    }

    private void loadAll(List<Source> files) {
        for (Source source : files) load(source);
    }

    private Object require(String name) {
        String normalized = name.replace('\\', '/').toLowerCase(Locale.ROOT);
        if (!normalized.endsWith(".lua")) normalized += ".lua";
        for (String phase : PHASES) {
            Source source = searchable.getOrDefault(phase, Map.of()).get(normalized);
            if (source != null) return load(source);
        }
        // In a full game unsupported dependencies yield nil and warn too.
        if (!normalized.equals(API_FILE)) reportMissing(name);
        return null;
    }

    /** Name the add-on file at fault. The game's own files ask for some that are not there either. */
    private void reportMissing(String name) {
        Path asking = null;
        for (Path file : loading) asking = file;
        if (asking != null && asking.startsWith(game)) return;
        String from = asking == null ? "" : " (asked for by " + asking.getFileName() + ")";
        System.out.println("ADDON_REQUIRE_MISSING " + name + from);
    }

    private Object load(Source source) {
        Path file = source.file();
        if (returned.containsKey(file) && !"uncached".equals(mode)) return returned.get(file);
        if (!loading.add(file)) {
            System.out.println("ADDON_REQUIRE_RECURSIVE " + source.name());
            return null;
        }
        try {
            Object result = execute(file);
            // A successful chunk returning nil still participates in the cache.
            if (source.livingFellows() && !returned.containsKey(file)) {
                completed.add(key(project.relativize(file)));
            }
            returned.put(file, result);
            if ("kit".equals(mode) && source.livingFellows() && API_FILE.equals(source.name())) {
                execute(fixtures.resolve("kit_observer.lua"));
            }
            return result;
        } finally {
            loading.remove(file);
        }
    }

    private Object execute(Path path) {
        try (Reader reader = Files.newBufferedReader(path, StandardCharsets.UTF_8)) {
            Object closure = LuaCompiler.loadis(reader, path.toString(), environment);
            Object[] result = thread.pcall(closure, new Object[0]);
            if (result.length == 0 || !Boolean.TRUE.equals(result[0])) {
                var detail = new StringBuilder();
                for (int index = 1; index < result.length; index++) {
                    detail.append(System.lineSeparator()).append(result[index]);
                }
                throw new AssertionError(path + ":" + detail);
            }
            return result.length > 1 ? result[1] : null;
        } catch (Exception error) {
            throw new IllegalStateException("Could not run " + path, error);
        }
    }
}
