// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import zombie.characters.IsoGameCharacter;

/** Reports an installed optimizer while its older runtime adapter is unavailable. */
final class SCPZOptimizerCompatibility {
    private record Status(String state, String reason) {}

    private static final Status ABSENT = new Status("absent", "PZ_Optimization is not loaded");
    private static final Status LAUNCHER_ONLY = new Status("absent",
            "PZ_Optimization is not loaded (prop11 PZO Launcher detected)");
    private static final Status UNSUPPORTED = new Status("unsupported",
            "PZ_Optimization is loaded. No adapter is verified for this game build.");
    private static final Status DISABLED = new Status("disabled", "PZ_Optimization compatibility is off");

    private static Status detected;
    private static Status current;

    private SCPZOptimizerCompatibility() {}

    static synchronized boolean configure(boolean requested) {
        current = requested ? detectedStatus() : DISABLED;
        return false;
    }

    private static Status detectedStatus() {
        if (detected == null) {
            detected = detect(SCPZOptimizerCompatibility.class.getClassLoader(),
                    IsoGameCharacter.class.getClassLoader());
        }
        return detected;
    }

    private static synchronized Status status() {
        return current == null ? detectedStatus() : current;
    }

    private static Status detect(ClassLoader bridge, ClassLoader game) {
        if (hasResource(bridge, game, "pzopt/ActionEval.class")
                || hasResource(bridge, game, "pzopt/overrides/zombie/characters/action/ActionContext.class")) {
            return UNSUPPORTED;
        }
        if (hasResource(bridge, game, "com/pzoptimizer/PZOEntrypoint.class")) {
            return LAUNCHER_ONLY;
        }
        return ABSENT;
    }

    private static boolean hasResource(ClassLoader bridge, ClassLoader game, String resource) {
        return bridge.getResource(resource) != null || (game != bridge && game.getResource(resource) != null);
    }

    static String state() { return status().state(); }
    static String reason() { return status().reason(); }
}
