// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Map;
import zombie.MainThread;

/** Exposes the narrow bridge into the game's Kahlua environment after LuaManager initializes. */
final class SCExposure {
    private static final long INIT_STABILITY_NANOS = 250_000_000L;
    private static Object candidateEnvironment;
    private static Object candidateExposer;
    private static long candidateSince;

    private SCExposure() {}

    static boolean exposeNow() throws ReflectiveOperationException {
        if (Thread.currentThread() != MainThread.mainThread) {
            throw new IllegalStateException("Kahlua exposure must run on the main thread");
        }
        ClassLoader loader = SCExposure.class.getClassLoader();
        Class<?> manager = Class.forName("zombie.Lua.LuaManager", false, loader);
        Field environmentField = manager.getField("env");
        Field exposerField = manager.getField("exposer");
        Object environment = environmentField.get(null);
        Object exposer = exposerField.get(null);
        if (environment == null || exposer == null) {
            clearCandidate();
            return false;
        }

        Class<?> tableClass = Class.forName("se.krka.kahlua.vm.KahluaTable", false, loader);
        Method rawget = tableClass.getMethod("rawget", Object.class);
        Field typeMapField = exposer.getClass().getField("typeMap");
        Object typeMapValue = typeMapField.get(exposer);
        boolean initSentinels = typeMapValue instanceof Map<?, ?> typeMap
                && typeMap.containsKey("function") && typeMap.containsKey("table")
                && rawget.invoke(environment, "IsoPlayer") != null;
        if (!initSentinels) {
            clearCandidate();
            return false;
        }

        // LuaManager.init() replaces env/exposer and exposeAll() mutates their
        // maps. Require the completed sentinels and a short stable generation
        // before touching either structure from the queued main-thread callback.
        long now = System.nanoTime();
        if (candidateEnvironment != environment || candidateExposer != exposer) {
            candidateEnvironment = environment;
            candidateExposer = exposer;
            candidateSince = now;
            return false;
        }
        if (now - candidateSince < INIT_STABILITY_NANOS) return false;
        Object bridgeGlobal = rawget.invoke(environment, "SCBridge");
        Object attackTypeGlobal = rawget.invoke(environment, "AttackType");
        if (bridgeGlobal != null && hasRequiredAttackTypes(
                tableClass, rawget, attackTypeGlobal)) return true;

        // A rebuilt Lua environment can reload translation files under the same mod IDs.
        SCAddonTranslationText.reset();

        Method setExposed = exposer.getClass().getMethod("setExposed", Class.class);
        Method expose = exposer.getClass().getMethod("exposeLikeJava", Class.class, tableClass);
        // Build 42.20.4 exposes CharacterActionAnims but not zombie.AttackType.
        // SCNativeActions must select an exact shove/stomp/shot/melee request
        // before invoking IsoPlayer.DoAttack(), so expose this one version-pinned
        // enum alongside the narrow bridge instead of relying on an absent
        // stock Kahlua global.
        Class<?> attackType = Class.forName("zombie.AttackType", false, loader);
        Class<?> nativeRadio = Class.forName("zombie.radio.ZomboidRadio", false, loader);
        // Fishing expeditions can choose mapped shore beyond loaded chunks.
        // The stock map UI exposes UIWorldMap, but not the feature classes
        // returned by getWorldMap()/getCell(). Expose those read-only data
        // types so Lua can inspect water polygons through the minimap.
        Class<?> worldMap = Class.forName("zombie.worldMap.WorldMap", false, loader);
        Class<?> mapCell = Class.forName("zombie.worldMap.WorldMapCell", false, loader);
        Class<?> mapFeature = Class.forName("zombie.worldMap.WorldMapFeature", false, loader);
        Class<?> mapGeometry = Class.forName("zombie.worldMap.WorldMapGeometry", false, loader);
        Class<?> mapPoints = Class.forName("zombie.worldMap.WorldMapPoints", false, loader);
        Class<?> mapProperties = Class.forName("zombie.worldMap.WorldMapProperties", false, loader);
        for (Class<?> type : new Class<?>[] {
                SCBridge.class, SCNativeCompanion.class,
                SCSplitScreenProbe.class, attackType, nativeRadio,
                worldMap, mapCell, mapFeature, mapGeometry,
                mapPoints, mapProperties }) {
            setExposed.invoke(exposer, type);
            expose.invoke(exposer, type, environment);
        }
        // Companion XP methods resolve through this subclass's own metatable.
        // Loaded by name: if the game's XP could not be extended, skip it and
        // leave companions on the stock XP rather than fail the bridge.
        Class<?> companionXp = companionXpClass(loader);
        if (companionXp != null) {
            setExposed.invoke(exposer, companionXp);
            expose.invoke(exposer, companionXp, environment);
        }
        // The convoy live run attaches a test-only helper beside the game; a
        // release ships none, so the lookup simply finds nothing there.
        Class<?> convoyHarness = liveHarness("livingfellows.harness.SCConvoyHarness");
        if (convoyHarness != null) {
            setExposed.invoke(exposer, convoyHarness);
            expose.invoke(exposer, convoyHarness, environment);
        }
        return rawget.invoke(environment, "SCBridge") != null
                && hasRequiredAttackTypes(tableClass, rawget,
                        rawget.invoke(environment, "AttackType"));
    }

    private static Class<?> companionXpClass(ClassLoader loader) {
        if (!SCNativeCompanion.skillTrainingFailure().isEmpty()) return null;
        try {
            return Class.forName("livingfellows.bridge.SCCompanionXP", false, loader);
        } catch (ClassNotFoundException | LinkageError unavailable) {
            return null;
        }
    }

    private static Class<?> liveHarness(String name) {
        if (!"1".equals(System.getenv("SC_LIVE_CONVOY_HARNESS"))) return null;
        try {
            return Class.forName(name, true, SCExposure.class.getClassLoader());
        } catch (ClassNotFoundException | LinkageError missing) {
            return null;
        }
    }

    private static boolean hasRequiredAttackTypes(Class<?> tableClass,
            Method rawget, Object attackTypes) throws ReflectiveOperationException {
        if (!tableClass.isInstance(attackTypes)) return false;
        for (String name : new String[] { "SHOVE", "STOMP", "SHOT", "MELEE_SWING" }) {
            if (rawget.invoke(attackTypes, name) == null) return false;
        }
        return true;
    }

    private static void clearCandidate() {
        candidateEnvironment = null;
        candidateExposer = null;
        candidateSince = 0L;
    }
}
