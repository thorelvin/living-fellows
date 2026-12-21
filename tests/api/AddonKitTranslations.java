// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;

/** Mounts actual game and add-on catalog files in the kit's isolated Lua VM. */
public final class AddonKitTranslations {
    private AddonKitTranslations() {}

    public static void mount(J2SEPlatform platform, KahluaTable environment,
            Path game, Path payload, List<Path> addons) {
        List<Path> roots = new ArrayList<>();
        roots.add(game);
        roots.add(payload.resolve("common"));
        roots.add(payload.resolve("42"));
        for (Path addon : addons) {
            roots.add(addon.resolve("common"));
            roots.add(addon.resolve("42"));
        }
        var catalogs = new SCAddonTranslationText.Catalogs((language, category, visit) -> {
            String relative = "media/lua/shared/Translate/" + language + "/" + category + ".json";
            for (Path root : roots) {
                Path catalog = root.resolve(relative);
                if (Files.isRegularFile(catalog)) visit.accept(catalog);
            }
        });

        KahluaTable bridge = environment.rawget("SCBridge") instanceof KahluaTable existing
                ? existing : platform.newTable();
        environment.rawset("SCBridge", bridge);
        bridge.rawset("addonEnglishText", (JavaFunction) (frame, count) ->
                frame.push(find(catalogs, count > 0 ? frame.get(0) : null, List.of("EN"))));
        bridge.rawset("addonLocaleText", (JavaFunction) (frame, count) -> {
            String locale = selectedLocale(environment);
            return frame.push(find(catalogs, count > 0 ? frame.get(0) : null,
                    locale.equals("EN") ? List.of("EN") : List.of("EN", locale)));
        });
        bridge.rawset("addonTextLanguage", (JavaFunction) (frame, count) ->
                frame.push(selectedLocale(environment)));
        environment.rawset("SC_ADDON_KIT_CATALOG_FOR", (JavaFunction) (frame, count) ->
                frame.push(count > 0 && frame.get(0) instanceof String key
                        ? SCAddonTranslationText.category(key) : null));
    }

    private static String selectedLocale(KahluaTable environment) {
        Object override = environment.rawget("SC_ADDON_KIT_TEST_LOCALE");
        return override instanceof String language ? language : "EN";
    }

    private static String find(SCAddonTranslationText.Catalogs catalogs, Object argument, List<String> stack) {
        if (!(argument instanceof String key)) return null;
        String category = SCAddonTranslationText.category(key);
        return category == null ? null : catalogs.find(key, category, stack);
    }
}
