// SPDX-License-Identifier: MIT
package zombie.characters;

import zombie.characters.Moodles.Moodles;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoMovingObject;
import zombie.characters.BodyDamage.BodyDamage;
import zombie.core.skinnedmodel.visual.BaseVisual;
import zombie.core.skinnedmodel.ModelManager;
import zombie.core.skinnedmodel.advancedanimation.AdvancedAnimator;
import zombie.core.skinnedmodel.advancedanimation.IAnimationVariableSlot;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.characters.ecs.ECSComponent;
import zombie.characters.action.ActionContext;
import zombie.characters.CharacterTimedActions.BaseAction;
import zombie.pathfind.PathFindBehavior2;
import zombie.ai.StateMachine;
import zombie.ai.State;
import zombie.vehicles.BaseVehicle;
import zombie.chat.ChatElement;

public class IsoGameCharacter extends IsoMovingObject implements zombie.chat.ChatElementOwner {
    public void updateBallistics() {}
    private String sayLine;
    protected ChatElement chatElement = new ChatElement(this, 5, "character");
    private final java.util.Stack<BaseAction> characterActions = new java.util.Stack<>();
    private boolean aiming;
    private boolean aimAtFloor;
    private boolean performingAttackAnimation;
    private boolean performingShoveAnimation;
    private boolean performingStompAnimation;
    private BaseVehicle vehicleForTests;

    public class XP {
        public int level;
        public int lastlevel;
        public float totalXp;
        public java.util.HashMap<zombie.characters.skills.PerkFactory.Perk, Float> xpMap = new java.util.HashMap<>();
        public java.util.HashMap<zombie.characters.skills.PerkFactory.Perk, XPMultiplier> xpMapMultiplier =
                new java.util.HashMap<>();
        // Test record of each call that reached the stub, newest last.
        public final java.util.List<String> callsForTests = new java.util.ArrayList<>();

        public XP(IsoGameCharacter owner) {}

        public void AddXP(zombie.characters.skills.PerkFactory.Perk type, float amount) {
            callsForTests.add("gated(" + type.getId() + "," + amount + ")");
        }
        public void AddXPHaloText(zombie.characters.skills.PerkFactory.Perk type, float amount) {
            callsForTests.add("gatedHalo(" + type.getId() + "," + amount + ")");
        }
        public void AddXP(zombie.characters.skills.PerkFactory.Perk type, float amount, boolean noMultiplier) {
            callsForTests.add("gated(" + type.getId() + "," + amount + "," + noMultiplier + ")");
        }
        public void AddXP(zombie.characters.skills.PerkFactory.Perk type, float amount, boolean noMultiplier,
                boolean haloText) {
            callsForTests.add("gated(" + type.getId() + "," + amount + "," + noMultiplier + "," + haloText + ")");
        }
        public void AddXP(zombie.characters.skills.PerkFactory.Perk type, float amount, boolean callLua,
                boolean doXPBoost, boolean remote) {
            callsForTests.add("full5(" + type.getId() + "," + amount + "," + callLua + "," + doXPBoost
                    + "," + remote + ")");
        }
        public void AddXP(zombie.characters.skills.PerkFactory.Perk type, float amount, boolean callLua,
                boolean doXPBoost, boolean remote, boolean haloText) {
            callsForTests.add("full6(" + type.getId() + "," + amount + "," + callLua + "," + doXPBoost
                    + "," + remote + "," + haloText + ")");
        }
        public float getXP(zombie.characters.skills.PerkFactory.Perk type) {
            Float value = xpMap.get(type);
            return value == null ? 0.0f : value;
        }
        public java.util.HashMap<zombie.characters.skills.PerkFactory.Perk, XPMultiplier> getMultiplierMap() {
            return xpMapMultiplier;
        }
    }

    public static class PerkInfo {
        public int level;
        public zombie.characters.skills.PerkFactory.Perk perk;

        public int getLevel() { return level; }
    }

    public java.util.ArrayList<PerkInfo> getPerkList() { return null; }

    public static class XPMultiplier {
        public float multiplier;
        public int minLevel;
        public int maxLevel;
    }
    private XP stubXp = new XP(this);

    public void MoveForward(float dist, float x, float y, float soundDelta) {}
    public void addLineChatElement(String line) { addLineChatElement(line, 1f, 1f, 1f); }
    public void addLineChatElement(String line, float r, float g, float b) {
        addLineChatElement(line, r, g, b, zombie.ui.UIFont.Dialogue, 30f, "default");
    }
    public void addLineChatElement(String line, float r, float g, float b,
            zombie.ui.UIFont font, float range, String tag) {
        addLineChatElement(line, r, g, b, font, range, tag, false, false, false, false, false, true);
    }
    public void addLineChatElement(String line, float r, float g, float b,
            zombie.ui.UIFont font, float range, String tag, boolean images, boolean icons,
            boolean colors, boolean fonts, boolean bbcode, boolean equalize) {
        sayLine = line;
        if (chatElement != null) chatElement.addChatLine(line, r, g, b, font, range,
                tag, images, icons, colors, fonts, bbcode, equalize);
    }
    public String getSayLine() { return sayLine; }
    public void setSayLine(String line) {
        if (line == null) throw new NullPointerException("speech line");
        sayLine = line;
    }
    public void setLastSpokenLine(String line) {}
    public void setSpeaking(boolean speaking) {}
    public void setSpeakTime(int milliseconds) {}
    public ChatElement getChatElement() { return chatElement; }
    public void SayDebug(int channel, String line) { sayLine = line; }
    public void addToWorld() {}
    public boolean canStandAt(float x, float y, float z) { return false; }
    public IsoCell getCell() { return null; }
    public BodyDamage getBodyDamage() { return null; }
    public Stats getStats() { return null; }
    public float getRecoveryMod() { return 1; }
    public zombie.characters.traits.CharacterTraits getCharacterTraits() { return null; }
    public double getFatiqueMultiplier() { return 1.0; }
    public boolean isSitting() { return false; }
    public boolean isResting() { return false; }
    public boolean isGodMod() { return false; }
    public boolean isInvulnerable() { return false; }
    public void setGodMod(boolean enabled) {}
    public ActionContext getActionContext() { return null; }
    public java.util.Stack<BaseAction> getCharacterActions() { return characterActions; }
    public void StartAction(BaseAction action) { characterActions.add(action); }
    public void triggerContextualAction(String action) {}
    public void triggerContextualAction(String action, Object first) {}
    public void triggerContextualAction(String action, Object first, Object second) {}
    public void triggerContextualAction(String action, Object first, Object second,
            Object third) {}
    public void triggerContextualAction(String action, Object first, Object second,
            Object third, Object fourth) {}
    public IsoGridSquare getCurrentSquare() { return null; }
    public void smashWindow(zombie.iso.objects.IsoWindow window) {}
    public void climbThroughWindow(zombie.iso.objects.IsoWindow window) {}
    public void climbThroughWindow(zombie.iso.objects.IsoWindow window, Integer flags) {}
    public void climbThroughWindow(zombie.iso.objects.IsoThumpable window) {}
    public void climbThroughWindow(zombie.iso.objects.IsoThumpable window, Integer flags) {}
    public void climbThroughWindowFrame(zombie.iso.objects.IsoWindowFrame window) {}
    public void climbThroughWindow(zombie.iso.IsoObject window) {}
    public boolean isInTrees() { return false; }
    public boolean isInTreesNoBush() { return false; }
    public BaseCharacterSoundEmitter getEmitter() { return null; }
    public Moodles getMoodles() { return null; }
    public BaseVisual getVisual() { return null; }
    public AdvancedAnimator getAdvancedAnimator() { return null; }
    public AnimationPlayer getAnimationPlayer() { return null; }
    public boolean hasAnimationPlayer() { return false; }
    public zombie.iso.Vector2 getForwardDirection() { return null; }
    public PathFindBehavior2 getPathFindBehavior2() { return null; }
    public zombie.ai.astar.AStarPathFinderResult getFinder() { return null; }
    public void setPath2(zombie.pathfind.Path path) {}
    public <T> T get(State.Param<T> parameter) { return null; }
    public <T> void set(State.Param<T> parameter, T value) {}
    public StateMachine getStateMachine() { return null; }
    public void changeState(State state) {}
    public void pathToLocationF(float x, float y, float z) {}
    public void pathToLocation(int x, int y, int z) {}
    public void pathToCharacter(IsoGameCharacter target) {}
    public void pathToSound(int x, int y, int z) {}
    public BaseVehicle getVehicle() { return vehicleForTests; }
    public void setVehicleForTests(BaseVehicle vehicle) { vehicleForTests = vehicle; }
    public int getWorldObjectIndex() { return -1; }
    public XP getXp() { return stubXp; }
    public float getX() { return 0; }
    public float getY() { return 0; }
    public float getZ() { return 0; }
    public float getHealth() { return 0; }
    public float Hit(zombie.inventory.types.HandWeapon weapon, IsoGameCharacter wielder,
            float damageSplit, boolean ignoreDamage, float modDelta, boolean remote) { return 0; }
    private java.util.ArrayList<zombie.network.fields.hit.HitInfo> stubHitInfoList;
    public java.util.ArrayList<zombie.network.fields.hit.HitInfo> getHitInfoList() {
        if (stubHitInfoList == null) stubHitInfoList = new java.util.ArrayList<>();
        return stubHitInfoList;
    }
    public boolean helmetFall(boolean hitHead) { return false; }
    public void addBlood(zombie.characterTextures.BloodBodyPartType part, boolean scratched,
            boolean bitten, boolean allLayers) {}
    public int getLastHitCount() { return 0; }
    public boolean isDead() { return false; }
    public boolean isKnockedDown() { return false; }
    public boolean isSitOnGround() { return false; }
    public boolean isSittingOnFurniture() { return false; }
    public boolean isOnKillDone() { return false; }
    public final void Kill(IsoGameCharacter killer) {}
    public boolean isOnFloor() { return false; }
    public boolean isClimbing() { return false; }
    public boolean isFalling() { return false; }
    public boolean isbFalling() { return false; }
    public void climb() {}
    public void climbDown() {}
    public void climbIdleLadder() {}
    public boolean isClimbingLadder() { return false; }
    public zombie.ai.states.ClimbState.ClimbData getClimbData() { return null; }
    public zombie.iso.IsoDirections getForwardIsoDirection() { return null; }
    public boolean CanAttack() { return false; }
    public zombie.inventory.InventoryItem getPrimaryHandItem() { return null; }
    public zombie.inventory.InventoryItem getSecondaryHandItem() { return null; }
    public void clearVariable(String key) {}
    // IsoGameCharacter implements IGrappleableWrapper in 42.20.4, which supplies
    // these as public default methods. Compile-only declarations; the real
    // implementations come from the game at runtime. Verified present by
    // reflection on IsoPlayer -- see docs/combat-native-capabilities.md.
    public boolean isBeingGrappled() { return false; }
    public boolean isGrappling() { return false; }
    public boolean isManualFloorAtkButtonDown() { return false; }
    public boolean isMeleeButtonDown() { return false; }
    public zombie.pathfind.Path getPath2() { return null; }
    public zombie.iso.Vector2 getDeferredMovement(zombie.iso.Vector2 result) { return result; }
    protected void doDeferredMovement() {}
    public boolean isBlockMovement() { return false; }
    public void OnAnimEvent(zombie.core.skinnedmodel.advancedanimation.AnimLayer layer,
            zombie.core.skinnedmodel.animation.AnimationTrack track,
            zombie.core.skinnedmodel.advancedanimation.AnimEvent event) {}
    public boolean hasPath() { return false; }
    public boolean isAddedToModelManager() { return false; }
    public boolean hasActiveModel() { return false; }
    public boolean isOnDeathDone() { return false; }
    public void die() {}
    public boolean isBumpDone() { return false; }
    public void setVehicle(zombie.vehicles.BaseVehicle vehicle) {}
    public zombie.inventory.InventoryItem becomeCorpseItem(
            zombie.inventory.ItemContainer container, IsoGameCharacter actor) { return null; }
    public void addOnDiedListener(CharacterDiedListener listener, boolean autoRemove) {}
    public void OnDeath() {}
    private boolean asleepForTests;
    public boolean isAsleep() { return asleepForTests; }
    public boolean isOnBed() { return false; }
    public zombie.iso.IsoObject getSitOnFurnitureObject() { return null; }
    public void setAsleep(boolean asleep) { asleepForTests = asleep; }
    public void dropHandItems() {}
    public boolean shouldBecomeZombieAfterDeath() { return false; }
    public void forceAwake() {}
    public void initAttachedItems(String groupName) {}
    public void initWornItems(String groupName) {}
    public void removeFromSquare() {}
    public void removeFromWorld() {}
    public void setCurrentSquare(IsoGridSquare square) {}
    public void setSceneCulled(boolean sceneCulled) {}
    public boolean isInvisible() { return false; }
    public void setInvisible(boolean invisible) {}
    public zombie.characters.WornItems.WornItems getWornItems() { return null; }
    // No dressInNamedOutfit here: IsoPlayer's override only previews clothes
    // on a local player. Dress a SurvivorDesc and apply it with Dressup.
    public void Dressup(SurvivorDesc descriptor) {}
    public void removeWornItem(zombie.inventory.InventoryItem item) {}
    public void resetModelNextFrame() {}
    public void render(float x, float y, float z,
            zombie.core.textures.ColorInfo color, boolean bDoChild,
            boolean bWallLightingPass, zombie.core.opengl.Shader shader) {}
    public void renderShadow(float x, float y, float z) {}
    public void setAddedToModelManager(ModelManager manager, boolean added) {}
    public void setMovingSquare(IsoGridSquare square) {}
    public void setSquare(IsoGridSquare square) {}
    public void setForwardDirection(float x, float y) {}
    public boolean isAiming() { return aiming; }
    public void setIsAiming(boolean aiming) { this.aiming = aiming; }
    public boolean isAimAtFloor() { return aimAtFloor; }
    public void setAimAtFloor(boolean value) { aimAtFloor = value; }
    public void setDoShove(boolean value) {}
    public void setShoveStompAnim(boolean value) {}
    public boolean getVariableBoolean(String key) { return false; }
    public String GetVariable(String key) { return null; }
    public boolean isPerformingAttackAnimation() { return performingAttackAnimation; }
    public void setPerformingAttackAnimation(boolean value) { performingAttackAnimation = value; }
    public boolean isPerformingShoveAnimation() { return performingShoveAnimation; }
    public void setPerformingShoveAnimation(boolean value) { performingShoveAnimation = value; }
    public boolean isPerformingStompAnimation() { return performingStompAnimation; }
    public void setPerformingStompAnimation(boolean value) { performingStompAnimation = value; }
    public void postupdate() {}
    public <ComponentType extends ECSComponent> ComponentType getECSComponent(
            Class<ComponentType> componentTypeClass) { return null; }
    public IAnimationVariableSlot setVariable(String key, float value) { return null; }
    public IAnimationVariableSlot setVariable(String key, boolean value) { return null; }
    protected float getFootInjurySpeedModifier() { return 0.0f; }
    public boolean isMoving() { return false; }
    public void setMoving(boolean moving) {}
    public void setRunning(boolean running) {}
    public boolean isRunning() { return false; }
    public void setSneaking(boolean sneaking) {}
    public void setSprinting(boolean sprinting) {}
    public boolean isSprinting() { return false; }
    public void setXp(XP xp) { stubXp = xp; }
    public float setX(float x) { return x; }
    public float setY(float y) { return y; }
    public float setZ(float z) { return z; }
    public zombie.inventory.ItemContainer getInventory() { return null; }
    protected void updateBandages() {}
    public void setWornItem(zombie.scripting.objects.ItemBodyLocation location,
            zombie.inventory.InventoryItem item, boolean drop) {}
}
