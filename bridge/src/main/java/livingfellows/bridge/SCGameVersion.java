// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.List;
import java.util.regex.Pattern;
import zombie.core.Core;

/** Exact game-build admission before the bridge touches version-sensitive native types. */
final class SCGameVersion {
    static final List<String> VERIFIED_BUILDS = List.of("42.23.0");
    private static final Pattern EXACT_BUILD = Pattern.compile("[0-9]+\\.[0-9]+\\.[0-9]+(?:-RC[1-9][0-9]*)?");
    private static final String UNAVAILABLE = "unavailable";

    private SCGameVersion() {}

    static String detected() {
        try {
            Core core = Core.getInstance();
            if (core == null) return UNAVAILABLE;
            String version = trim(core.getVersionNumber());
            return EXACT_BUILD.matcher(version).matches() ? version : UNAVAILABLE;
        } catch (RuntimeException | LinkageError failure) {
            return UNAVAILABLE;
        }
    }

    static boolean supports(String version) {
        return VERIFIED_BUILDS.contains(trim(version));
    }

    static String failure() {
        String version = detected();
        return supports(version) ? "" : "requires Project Zomboid "
                + String.join(" or ", VERIFIED_BUILDS) + "; detected " + version;
    }

    private static String trim(String value) {
        return value == null ? "" : value.trim();
    }
}
