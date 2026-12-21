// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import static java.util.Map.entry;

import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

import org.json.JSONException;
import org.json.JSONObject;
import zombie.ZomboidFileSystem;
import zombie.core.Language;
import zombie.core.Translator;

/** Reads raw 42.23 translation text before the game's single-digit formatter. */
final class SCAddonTranslationText {
    private static final String TRANSLATE_DIR = "media/lua/shared/Translate/";
    private static final int MAX_FILE_BYTES = 8 * 1024 * 1024;
    private static final int MAX_CACHED_CATALOGS = 32;
    private static final long MAX_CACHED_BYTES = 16 * 1024 * 1024;
    // Generic Translator.getTextOrNull namespaces. Item, recipe and moveable lookups
    // use their own engine methods and aren't generic translation-key namespaces.
    private static final Map<String, String> CATEGORIES = Map.ofEntries(
            entry("UI_", "UI"), entry("IGUI_", "IG_UI"), entry("Moodles_", "Moodles"),
            entry("SurvivalGuide_", "SurvivalGuide"), entry("Farming_", "Farming"),
            entry("ContextMenu_", "ContextMenu"), entry("GameSound_", "GameSound"),
            entry("Sandbox_", "Sandbox"), entry("Tooltip_", "Tooltip"), entry("Challenge_", "Challenge"),
            entry("MakeUp", "MakeUp"), entry("Stash_", "Stash"), entry("RM_", "Recorded_Media"),
            entry("SurvivorName_", "SurvivorNames"), entry("SurvivorSurname_", "SurvivorNames"),
            entry("Attributes_", "Attributes"), entry("Fluid_", "Fluids"),
            entry("Print_Media_", "Print_Media"), entry("Print_Text_", "Print_Text"),
            entry("EC_", "Entity"), entry("RD_", "RadioData"), entry("BODYPART_", "BodyParts"),
            entry("MapLabel_", "MapLabel"), entry("credits_", "Credits"), entry("AEBS_", "DynamicRadio"));
    private static final Catalogs NATIVE = new Catalogs(SCAddonTranslationText::visitGameCatalogs);
    private static List<String> activeMods = List.of();

    private SCAddonTranslationText() {}

    static String language() {
        Language selected = Translator.getLanguage();
        return selected == null ? null : selected.name();
    }

    static synchronized String english(String key) {
        String category = category(key);
        if (category == null) return null;
        Language english = Translator.getDefaultLanguage();
        if (english == null) return null;
        checkActiveMods();
        return NATIVE.find(key, category, List.of(english.name()));
    }

    static synchronized String locale(String key) {
        String category = category(key);
        if (category == null) return null;
        checkActiveMods();
        List<String> languages = new ArrayList<>();
        Translator.forLanguageStack(language -> {
            if (language != null) languages.add(language.name());
        });
        return NATIVE.find(key, category, languages);
    }

    static synchronized void reset() {
        NATIVE.clear();
        activeMods = List.of();
    }

    private static void checkActiveMods() {
        List<String> mods = ZomboidFileSystem.instance.getModIDs();
        if (!activeMods.equals(mods)) {
            NATIVE.clear();
            activeMods = List.copyOf(mods);
        }
    }

    static String category(String key) {
        if (key == null) return null;
        for (Map.Entry<String, String> entry : CATEGORIES.entrySet()) {
            if (key.startsWith(entry.getKey())) return entry.getValue();
        }
        return null;
    }

    private static void visitGameCatalogs(String language, String category, Consumer<Path> visit) {
        // The filesystem walks stock, then each active mod's common and version roots.
        String fileName = category + ".json";
        ZomboidFileSystem.instance.walkGameAndModFiles(TRANSLATE_DIR + language, false, (file, dir) -> {
            if (file.getName().equals(fileName) && file.isFile()) visit.accept(file.toPath());
        });
    }

    @FunctionalInterface
    interface CatalogSource {
        void visit(String language, String category, Consumer<Path> visitor);
    }

    static final class Catalogs {
        private record CatalogKey(String language, String category) {}
        private record Catalog(Map<String, String> values, long bytes) {}

        private final CatalogSource source;
        private final LinkedHashMap<CatalogKey, Catalog> cache = new LinkedHashMap<>(16, 0.75f, true);
        private long cachedBytes;

        Catalogs(CatalogSource source) {
            this.source = source;
        }

        void clear() {
            cache.clear();
            cachedBytes = 0;
        }

        String find(String textKey, String category, List<String> languages) {
            // A missing entry in a higher-priority locale leaves the last match intact.
            String result = null;
            for (String language : languages) {
                if (language.isEmpty() || !ZomboidFileSystem.isPlainFolderName(language)) continue;
                CatalogKey key = new CatalogKey(language, category);
                String value = catalog(key).values().get(textKey);
                if (value != null) result = value;
            }
            return result;
        }

        private Catalog catalog(CatalogKey key) {
            Catalog cached = cache.get(key);
            if (cached != null) return cached;

            Map<String, String> values = new HashMap<>();
            source.visit(key.language(), key.category(), file -> overlay(file, values));
            long bytes = values.entrySet().stream()
                    .mapToLong(entry -> 64L + 2L * (entry.getKey().length() + entry.getValue().length()))
                    .sum();
            Catalog loaded = new Catalog(values, bytes);
            if (bytes <= MAX_CACHED_BYTES) {
                while (cache.size() >= MAX_CACHED_CATALOGS || cachedBytes + bytes > MAX_CACHED_BYTES) {
                    var oldest = cache.values().iterator();
                    cachedBytes -= oldest.next().bytes();
                    oldest.remove();
                }
                cache.put(key, loaded);
                cachedBytes += bytes;
            }
            return loaded;
        }
    }

    private static void overlay(Path file, Map<String, String> values) {
        try (InputStream stream = Files.newInputStream(file)) {
            byte[] bytes = stream.readNBytes(MAX_FILE_BYTES + 1);
            if (bytes.length > MAX_FILE_BYTES) return;
            String text = StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
            JSONObject json = new JSONObject(text);
            for (String key : json.keySet()) {
                if (json.opt(key) instanceof String value && !value.isEmpty()) values.put(key, value);
            }
        } catch (IOException | JSONException invalidCatalog) {
            // An unreadable or invalid overlay cannot replace an earlier usable value.
        }
    }
}
