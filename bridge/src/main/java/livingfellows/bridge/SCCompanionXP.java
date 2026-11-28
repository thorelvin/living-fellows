// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.HashMap;

import zombie.characters.IsoGameCharacter;
import zombie.characters.skills.PerkFactory;

/**
 * A companion's native XP. Build 42's four short award methods credit only a
 * local player, so a companion silently lost the XP from weapon hits, weapon
 * wear, reloading, farming, animal care, fishing and most other work: the Lua
 * {@code addXp} global and the game's Java awards both call them. Each
 * override here passes the award to the full method with the arguments the
 * stock local-player branch uses, so the game's own rates, trait and
 * profession boosts, sandbox multipliers, skill books and level-ups apply.
 *
 * <p>Two deliberate differences from the local-player branch: halo text is
 * never requested, because a companion has no screen of its own and its
 * reserved player index could name a split-screen player's; and a disabled or
 * retired companion keeps the stock behaviour, which drops the award.
 */
public final class SCCompanionXP extends IsoGameCharacter.XP {
    private static final String CONTRACT_FAILURE = resolveContractFailure();

    private final SCNativeCompanion owner;

    /**
     * Typed as the stock XP so that callers never name this class in a type
     * check the verifier must resolve: if a game update made XP impossible to
     * extend, only this call fails, not the class that makes it.
     */
    static IsoGameCharacter.XP create(SCNativeCompanion owner, IsoGameCharacter.XP stock) {
        return new SCCompanionXP(owner, stock);
    }

    private SCCompanionXP(SCNativeCompanion owner, IsoGameCharacter.XP stock) {
        super(owner, owner);
        this.owner = owner;
        if (stock != null) {
            xpMap.putAll(stock.xpMap);
            xpMapMultiplier.putAll(stock.xpMapMultiplier);
            level = stock.level;
            lastlevel = stock.lastlevel;
            totalXp = stock.totalXp;
        }
    }

    @Override
    public void AddXP(PerkFactory.Perk type, float amount) {
        if (!owner.skillTrainingActive()) { super.AddXP(type, amount); return; }
        AddXP(type, amount, true, true, false);
    }

    @Override
    public void AddXPHaloText(PerkFactory.Perk type, float amount) {
        if (!owner.skillTrainingActive()) { super.AddXPHaloText(type, amount); return; }
        AddXP(type, amount, true, true, false, false);
    }

    @Override
    public void AddXP(PerkFactory.Perk type, float amount, boolean noMultiplier) {
        if (!owner.skillTrainingActive()) { super.AddXP(type, amount, noMultiplier); return; }
        AddXP(type, amount, true, !noMultiplier, false, false);
    }

    @Override
    public void AddXP(PerkFactory.Perk type, float amount, boolean noMultiplier, boolean haloText) {
        if (!owner.skillTrainingActive()) { super.AddXP(type, amount, noMultiplier, haloText); return; }
        AddXP(type, amount, true, !noMultiplier, false, false);
    }

    /** "" when this game's XP class can be extended as above, else why not. */
    static String contractFailure() {
        return CONTRACT_FAILURE;
    }

    /**
     * Each override only takes effect if the game still declares the same
     * overridable method with the same descriptor. A renamed or reshaped
     * method would leave an override dead without any error, so check them
     * all, and what the constructor copies, before any companion uses this.
     */
    private static String resolveContractFailure() {
        try {
            Class<?> xp = IsoGameCharacter.XP.class;
            Class<?> perk = PerkFactory.Perk.class;
            if (Modifier.isFinal(xp.getModifiers()) || !Modifier.isPublic(xp.getModifiers())) {
                return "XP class is final or not public";
            }
            Constructor<?> constructor = xp.getDeclaredConstructor(
                    IsoGameCharacter.class, IsoGameCharacter.class);
            if (!Modifier.isPublic(constructor.getModifiers())) return "XP constructor is not public";
            String failure = overridable(xp, "AddXP", perk, float.class);
            if (failure.isEmpty()) failure = overridable(xp, "AddXPHaloText", perk, float.class);
            if (failure.isEmpty()) failure = overridable(xp, "AddXP", perk, float.class, boolean.class);
            if (failure.isEmpty()) failure = overridable(xp, "AddXP", perk, float.class, boolean.class, boolean.class);
            if (failure.isEmpty()) failure = callable(xp, "AddXP", perk, float.class,
                    boolean.class, boolean.class, boolean.class);
            if (failure.isEmpty()) failure = callable(xp, "AddXP", perk, float.class,
                    boolean.class, boolean.class, boolean.class, boolean.class);
            if (failure.isEmpty()) failure = field(xp, "xpMap", HashMap.class);
            if (failure.isEmpty()) failure = field(xp, "xpMapMultiplier", HashMap.class);
            if (failure.isEmpty()) failure = field(xp, "level", int.class);
            if (failure.isEmpty()) failure = field(xp, "lastlevel", int.class);
            if (failure.isEmpty()) failure = field(xp, "totalXp", float.class);
            if (failure.isEmpty()) {
                Method get = IsoGameCharacter.class.getMethod("getXp");
                Method set = IsoGameCharacter.class.getMethod("setXp", xp);
                if (get.getReturnType() != xp || set.getReturnType() != void.class) {
                    failure = "getXp/setXp changed";
                }
            }
            return failure;
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            return failure.getClass().getSimpleName() + messageSuffix(failure.getMessage());
        }
    }

    private static String overridable(Class<?> owner, String name, Class<?>... parameters)
            throws NoSuchMethodException {
        String failure = callable(owner, name, parameters);
        if (!failure.isEmpty()) return failure;
        Method method = owner.getDeclaredMethod(name, parameters);
        return Modifier.isFinal(method.getModifiers())
                ? name + signature(parameters) + " is final" : "";
    }

    private static String callable(Class<?> owner, String name, Class<?>... parameters)
            throws NoSuchMethodException {
        Method method = owner.getDeclaredMethod(name, parameters);
        int modifiers = method.getModifiers();
        if (!Modifier.isPublic(modifiers) || Modifier.isStatic(modifiers)
                || method.getReturnType() != void.class) {
            return name + signature(parameters) + " changed";
        }
        return "";
    }

    private static String field(Class<?> owner, String name, Class<?> type) throws NoSuchFieldException {
        Field field = owner.getDeclaredField(name);
        int modifiers = field.getModifiers();
        if (field.getType() != type || !Modifier.isPublic(modifiers)
                || Modifier.isStatic(modifiers) || Modifier.isFinal(modifiers)) {
            return "XP field " + name + " changed";
        }
        return "";
    }

    private static String signature(Class<?>[] parameters) {
        StringBuilder text = new StringBuilder("(");
        for (int index = 0; index < parameters.length; index++) {
            if (index > 0) text.append(',');
            text.append(parameters[index].getSimpleName());
        }
        return text.append(')').toString();
    }

    private static String messageSuffix(String message) {
        if (message == null || message.isBlank()) return "";
        String clean = message.replaceAll("[\\r\\n\\t]+", " ").trim();
        return ": " + (clean.length() > 160 ? clean.substring(0, 160) : clean);
    }
}
