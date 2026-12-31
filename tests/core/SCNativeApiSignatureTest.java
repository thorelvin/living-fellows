// SPDX-License-Identifier: MIT

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;

/** Signature gate against the installed Project Zomboid 42.23.0 JAR. */
public final class SCNativeApiSignatureTest {
    private SCNativeApiSignatureTest() {}

    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static Method method(Class<?> type, String name, Class<?>... parameters)
            throws NoSuchMethodException {
        return type.getMethod(name, parameters);
    }

    private static void rescueMethod(Class<?> companion, String name, Class<?> result,
            Class<?>... parameters) throws NoSuchMethodException {
        Method call = method(companion, name, parameters);
        require(call.getDeclaringClass() == companion && !Modifier.isStatic(call.getModifiers())
                        && call.getReturnType() == result,
                "Native rescue signature changed for " + name);
    }

    private static Method declaredMethodInHierarchy(Class<?> type, String name,
            Class<?>... parameters) throws NoSuchMethodException {
        Class<?> current = type;
        while (current != null) {
            try {
                return current.getDeclaredMethod(name, parameters);
            } catch (NoSuchMethodException failure) {
                current = current.getSuperclass();
            }
        }
        throw new NoSuchMethodException(type.getName() + "." + name);
    }

    private static void roadsideApi(Class<?> bridge, Class<?> companion, Class<?> character,
                                    Class<?> square, Class<?> cell, Class<?> isoObject)
            throws ReflectiveOperationException {
        Class<?> vehicle = Class.forName("zombie.vehicles.BaseVehicle");
        Class<?> vector2 = Class.forName("zombie.iso.Vector2");
        require(method(isoObject, "getSpriteName").getReturnType() == String.class
                        && method(vehicle, "testCollisionWithObject", isoObject, float.class, vector2)
                                .getReturnType() == vector2
                        && vehicle.getField("currentFrontEndDurability").getType() == int.class
                        && vehicle.getField("currentRearEndDurability").getType() == int.class,
                "roadside native pole contact or crash damage changed");
        require(method(bridge, "driveRoadside", companion).getReturnType() == boolean.class
                        && method(bridge, "roadsidePole", isoObject).getReturnType() == boolean.class
                        && method(bridge, "driveRoadsideImpact", companion, isoObject)
                                .getReturnType() == boolean.class,
                "roadside driving bridge signatures changed");

        Class<?> vector3f = Class.forName("org.joml.Vector3f");
        Class<?> vehicleScript = Class.forName("zombie.scripting.objects.VehicleScript");
        Class<?> fire = Class.forName("zombie.iso.objects.IsoFire");
        Class<?> fireManager = Class.forName("zombie.iso.objects.IsoFireManager", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        Class<?> serverOptions = Class.forName("zombie.network.ServerOptions", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        Class<?> fireOption = serverOptions.getField("noFire").getType();
        require(method(vehicleScript, "getCenterOfMassOffset").getReturnType() == vector3f
                        && method(vehicle, "getWorldPos", float.class, float.class, float.class, vector3f)
                                .getReturnType() == vector3f
                        && method(square, "isOutside").getReturnType() == boolean.class
                        && method(square, "haveFire").getReturnType() == boolean.class,
                "roadside hood and fire square contracts changed");
        require(serverOptions.getField("instance").getType() == serverOptions
                        && method(fireOption, "getValue").getReturnType() == boolean.class
                        && method(fireManager, "StartFire", cell, square, boolean.class, int.class, int.class)
                                .getReturnType() == void.class
                        && method(fire, "CanAddFire", square, boolean.class).getReturnType() == boolean.class
                        && fire.getField("age").getType() == int.class
                        && fire.getField("smoke").getType() == boolean.class
                        && fire.getField("spreadDelay").getType() == int.class
                        && fire.getField("spreadTimer").getType() == int.class,
                "roadside sandbox fire switch, start, or spread limits changed");

        Class<?> part = Class.forName("zombie.vehicles.VehiclePart");
        Class<?> inventory = Class.forName("zombie.inventory.ItemContainer");
        Class<?> item = Class.forName("zombie.inventory.InventoryItem");
        Class<?> vehiclesDb = Class.forName("zombie.vehicles.VehiclesDB2", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        require(method(vehicle, "getPartForSeatContainer", int.class).getReturnType() == part
                        && method(vehicle, "clearPassenger", int.class).getReturnType() == boolean.class
                        && method(character, "setVehicle", vehicle).getReturnType() == void.class
                        && method(part, "getItemContainer").getReturnType() == inventory,
                "roadside native driver's seat and passenger release changed");
        require(method(character, "isBumpDone").getReturnType() == boolean.class
                        && method(character, "die").getReturnType() == void.class
                        && method(character, "isOnDeathDone").getReturnType() == boolean.class
                        && method(character, "becomeCorpseItem", inventory, character).getReturnType() == item
                        && method(item, "isHumanCorpse").getReturnType() == boolean.class
                        && method(inventory, "canHumanCorpseFit", character).getReturnType() == boolean.class
                        && method(inventory, "contains", item).getReturnType() == boolean.class
                        && method(inventory, "getItems").getReturnType() == java.util.ArrayList.class
                        && vehiclesDb.getField("instance").getType() == vehiclesDb
                        && method(vehiclesDb, "updateVehicle", vehicle).getReturnType() == void.class,
                "roadside native death, corpse transfer, or vehicle save changed");
        require(method(bridge, "roadsideFireAllowed").getReturnType() == boolean.class
                        && method(bridge, "igniteRoadsideWreck", vehicle, String.class)
                                .getReturnType() == boolean.class
                        && method(bridge, "roadsideDeathDone", vehicle, String.class)
                                .getReturnType() == boolean.class
                        && method(bridge, "finishRoadsideSeatedDeath", companion, vehicle, String.class)
                                .getReturnType() == boolean.class
                        && method(bridge, "finishRoadsideFallDeath", companion, vehicle, String.class)
                                .getReturnType() == boolean.class,
                "roadside fire or death bridge signatures changed");
    }

    private static void clothingApi(Class<?> player, Class<?> companion)
            throws ReflectiveOperationException {
        Class<?> slot = Class.forName("zombie.scripting.objects.ItemBodyLocation", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        Class<?> item = Class.forName("zombie.inventory.InventoryItem");
        Class<?> bag = Class.forName("zombie.inventory.ItemContainer");
        Class<?> worn = Class.forName("zombie.characters.WornItems.WornItems");
        Field bandage = slot.getField("BANDAGE");
        require(bandage.getType() == slot && Modifier.isStatic(bandage.getModifiers())
                        && method(item, "isHidden").getReturnType() == boolean.class
                        && method(item, "getContainer").getReturnType() == bag
                        && method(item, "getFullType").getReturnType() == String.class
                        && method(player, "getInventory").getReturnType() == bag
                        && method(player, "getWornItems").getReturnType() == worn
                        && method(worn, "contains", item).getReturnType() == boolean.class
                        && method(bag, "Remove", item).getReturnType() == void.class,
                "Bandage inventory signatures changed");
        Method update = declaredMethodInHierarchy(player, "updateBandages");
        Method wear = method(player, "setWornItem", slot, item, boolean.class);
        require(update.getReturnType() == void.class && Modifier.isProtected(update.getModifiers())
                        && !Modifier.isFinal(update.getModifiers()) && !Modifier.isStatic(update.getModifiers())
                        && companion.getDeclaredMethod("updateBandages").getReturnType() == void.class
                        && wear.getReturnType() == void.class && !Modifier.isFinal(wear.getModifiers())
                        && !Modifier.isStatic(wear.getModifiers())
                        && companion.getDeclaredMethod("setWornItem", slot, item, boolean.class)
                                .getReturnType() == void.class,
                "The two bandage hooks must override the stock methods");
    }

    public static void main(String[] args) throws Exception {
        Class<?> player = Class.forName("zombie.characters.IsoPlayer");
        Class<?> character = Class.forName("zombie.characters.IsoGameCharacter");
        Class<?> zombie = Class.forName("zombie.characters.IsoZombie");
        Class<?> survivor = Class.forName("zombie.characters.IsoSurvivor");
        Class<?> cell = Class.forName("zombie.iso.IsoCell");
        Class<?> descriptor = Class.forName("zombie.characters.SurvivorDesc");
        Class<?> survivorFactory = Class.forName("zombie.characters.SurvivorFactory");
        Class<?> survivorType = Class.forName("zombie.characters.SurvivorFactory$SurvivorType");
        Class<?> attackType = Class.forName("zombie.AttackType");
        Class<?> inventoryItem = Class.forName("zombie.inventory.InventoryItem");
        Class<?> drainableItem = Class.forName("zombie.inventory.types.DrainableComboItem");
        require(method(drainableItem, "getCurrentUsesFloat").getReturnType() == float.class
                && method(drainableItem, "setCurrentUsesFloat", float.class).getReturnType() == void.class,
                "terminal backup battery charge accessors changed");
        require(method(inventoryItem, "saveWithSize", java.nio.ByteBuffer.class, boolean.class).getReturnType() == void.class
                && method(inventoryItem, "loadItem", java.nio.ByteBuffer.class, int.class).getReturnType() == inventoryItem,
                "terminal native item serialization accessors changed");
        Class<?> handWeapon = Class.forName("zombie.inventory.types.HandWeapon");
        Class<?> keyItem = Class.forName("zombie.inventory.types.Key");
        Class<?> foodItem = Class.forName("zombie.inventory.types.Food");
        Class<?> bodyDamage = Class.forName("zombie.characters.BodyDamage.BodyDamage");
        Class<?> bodyPart = Class.forName("zombie.characters.BodyDamage.BodyPart");
        Class<?> movingObject = Class.forName("zombie.iso.IsoMovingObject");
        Class<?> combatManager = Class.forName("zombie.CombatManager");
        Class<?> isoObject = Class.forName("zombie.iso.IsoObject");
        Class<?> isoFlag = Class.forName("zombie.iso.SpriteDetails.IsoFlagType");
        for (String name : new String[]{"solid", "solidtrans"}) {
            Field flag = isoFlag.getField(name);
            require(flag.getType() == isoFlag && Modifier.isStatic(flag.getModifiers()),
                    "bed obstruction flag changed: " + name);
        }
        require(method(isoObject, "hasModData").getReturnType() == boolean.class,
                "SWM non-allocating mod-data ownership access changed");
        Class<?> stats = Class.forName("zombie.characters.Stats");
        Class<?> characterStat = Class.forName("zombie.characters.CharacterStat");
        Class<?> systemDisabler = Class.forName("zombie.SystemDisabler");
        Class<?> fluidContainer = Class.forName("zombie.entity.components.fluids.FluidContainer");
        Class<?> window = Class.forName("zombie.iso.objects.IsoWindow");
        Class<?> pathBehavior = Class.forName("zombie.pathfind.PathFindBehavior2");
        Class<?> luaGlobals = Class.forName("zombie.Lua.LuaManager$GlobalObject");
        require(method(player,"save",java.nio.ByteBuffer.class).getReturnType()==void.class
                && method(player,"load",java.nio.ByteBuffer.class,int.class).getReturnType()==void.class
                && method(luaGlobals,"setPlayerMouse",player).getReturnType()==void.class
                && method(luaGlobals,"setPlayerJoypad",int.class,int.class,player,String.class,boolean.class).getReturnType()==void.class,
                "Handover native serialization or existing-player admission changed");
        Class<?> handoverMap=Class.forName("zombie.iso.IsoChunkMap");
        require(method(handoverMap,"update").getReturnType()==void.class
                && method(handoverMap,"calculateZExtentsForChunkMap").getReturnType()==void.class
                && method(player,"setCurrentSquareFromPosition").getReturnType()==void.class,
                "Handover paused streaming entry points changed");
        Class<?> handoverJoypads=Class.forName("zombie.input.JoypadManager");
        Class<?> handoverJoypad=method(handoverJoypads,"getFromPlayer",int.class).getReturnType();
        require(method(handoverJoypad,"getID").getReturnType()==int.class,"Handover controller binding changed");
        Class<?> handoverData=Class.forName("zombie.savefile.PlayerDB$PlayerData");
        Class<?> handoverStore=Class.forName("zombie.savefile.PlayerDB$SQLPlayerStore");
        require(handoverData.getDeclaredMethod("setBytes",byte[].class).getReturnType()==void.class
                && handoverStore.getDeclaredMethod("save",handoverData).getReturnType()==void.class
                && handoverStore.getDeclaredMethod("Reset").getReturnType()==void.class,
                "Handover pre-world native store transaction changed");
        handoverStore.getDeclaredMethod("init",Class.forName("gnu.trove.set.hash.TIntHashSet"));
        for(String key:new String[]{"sqlId","x","y","z","worldVersion","isDead","name"}) handoverData.getDeclaredField(key);
        Class<?> companion = Class.forName("livingfellows.bridge.SCNativeCompanion");
        Class<?> bridge = Class.forName("livingfellows.bridge.SCBridge");
        Class<?> square = Class.forName("zombie.iso.IsoGridSquare");
        clothingApi(player, companion);
        roadsideApi(bridge, companion, character, square, cell, isoObject);
        require(method(square, "getObjects").getReturnType() == java.util.List.class
                        && method(character, "getHitInfoList").getReturnType() == java.util.ArrayList.class,
                "42.22 world/combat List and ArrayList return types changed");
        require(method(character, "climb").getReturnType() == void.class
                        && method(character, "climbDown").getReturnType() == void.class
                        && method(character, "canClimbSheetRope", square).getReturnType() == boolean.class
                        && method(character, "canClimbDownSheetRope", square).getReturnType() == boolean.class,
                "42.22 shared rope/ladder climb entry points changed");
        for (Class<?> nativeType : new Class<?>[] {bridge, companion}) {
            try (java.io.InputStream bytes = nativeType.getResourceAsStream(
                    nativeType.getSimpleName() + ".class")) {
                require(bytes != null && !new String(bytes.readAllBytes(),
                                java.nio.charset.StandardCharsets.ISO_8859_1)
                                .contains("zombie/util/list/PZArrayList"),
                        "native bridge still links the removed PZArrayList type: " + nativeType.getSimpleName());
            }
        }
        Class<?> edge = Class.forName("zombie.iso.objects.GridSquareEdge");
        Class<?> windowFrame = Class.forName("zombie.iso.objects.IsoWindowFrame");
        Class<?> globalModData = Class.forName("zombie.world.moddata.GlobalModData");
        Class<?> camera = Class.forName("zombie.iso.IsoCamera");
        Class<?> playerCamera = Class.forName("zombie.iso.PlayerCamera");
        Class<?> zoomBuffer = Class.forName("zombie.core.textures.MultiTextureFBO2");
        Class<?> core = Class.forName("zombie.core.Core");
        Class<?> gameCharacter = Class.forName("zombie.characters.IsoGameCharacter");
        Class<?> mainThread = Class.forName("zombie.MainThread");
        Class<?> luaEventManager = Class.forName("zombie.Lua.LuaEventManager");
        Class<?> luaEvent = Class.forName("zombie.Lua.Event");
        Class<?> gameTime = Class.forName("zombie.GameTime");
        Class<?> vehicleScript = Class.forName("zombie.scripting.objects.VehicleScript");
        Class<?> wheel = Class.forName("zombie.scripting.objects.VehicleScript$Wheel");
        Class<?> vector3f = Class.forName("org.joml.Vector3f");
        require(vehicleScript.getField("maxSpeed").getType() == float.class
                        && method(vehicleScript, "getWheelCount").getReturnType() == int.class
                        && method(vehicleScript, "getWheel", int.class).getReturnType() == wheel
                        && method(vehicleScript, "getSteeringClamp", float.class).getReturnType() == float.class
                        && wheel.getField("front").getType() == boolean.class
                        && method(wheel, "getOffset").getReturnType() == vector3f,
                "native corner profile wheel geometry or steering access changed");
        require(method(player, "updateLOS").getReturnType() == void.class,
                "local-player sight pass needed by the companion split view changed");
        Class<?> roomDef = Class.forName("zombie.iso.RoomDef");
        Class<?> mapItem = Class.forName("zombie.inventory.types.MapItem");
        Class<?> worldMapSymbols = Class.forName("zombie.worldMap.symbols.WorldMapSymbols");
        Class<?> worldMapBaseSymbol = Class.forName("zombie.worldMap.symbols.WorldMapBaseSymbol");
        Class<?> worldMapTextSymbol = Class.forName("zombie.worldMap.symbols.WorldMapTextSymbol");
        Class<?> uiWorldMap = Class.forName("zombie.worldMap.UIWorldMap");
        Class<?> uiWorldMapV3 = Class.forName("zombie.worldMap.UIWorldMapV3");
        Class<?> worldMap = Class.forName("zombie.worldMap.WorldMap");
        Class<?> worldMapData = Class.forName("zombie.worldMap.WorldMapData");
        Class<?> zomboidFileSystem = Class.forName("zombie.ZomboidFileSystem");
        Class<?> worldMapStreetsV1 = Class.forName(
                "zombie.worldMap.streets.WorldMapStreetsV1");
        Class<?> worldMapStreets = Class.forName(
                "zombie.worldMap.streets.WorldMapStreets");
        Class<?> worldMapStreet = Class.forName(
                "zombie.worldMap.streets.WorldMapStreet");
        Class<?> worldMapSymbolsV2 = Class.forName("zombie.worldMap.symbols.WorldMapSymbolsV2");
        Class<?> worldMapTextSymbolV2 = Class.forName(
                "zombie.worldMap.symbols.WorldMapSymbolsV2$WorldMapTextSymbolV2");
        Class<?> kahluaTable = Class.forName("se.krka.kahlua.vm.KahluaTable");
        Class<?> baseAction = Class.forName(
                "zombie.characters.CharacterTimedActions.BaseAction");
        Class<?> chatElement = Class.forName("zombie.chat.ChatElement");
        Class<?> actionContext = Class.forName("zombie.characters.action.ActionContext");
        Class<?> actionGroup = Class.forName("zombie.characters.action.ActionGroup");
        Class<?> actionState = Class.forName("zombie.characters.action.ActionState");
        Class<?> vector2 = Class.forName("zombie.iso.Vector2");
        Class<?> state = Class.forName("zombie.ai.State");
        Class<?> stateMachine = Class.forName("zombie.ai.StateMachine");
        Class<?> zombieAttackState = Class.forName("zombie.ai.states.AttackState");
        Class<?> playerActionsState = Class.forName("zombie.ai.states.PlayerActionsState");
        Class<?> isoDirection = Class.forName("zombie.iso.IsoDirections");
        Class<?> thumpable = Class.forName("zombie.iso.objects.IsoThumpable");
        Class<?> clothing = Class.forName("zombie.inventory.types.Clothing");
        Class<?> isoWorld = Class.forName("zombie.iso.IsoWorld");
        Class<?> humanVisual = Class.forName("zombie.core.skinnedmodel.visual.HumanVisual");
        Class<?> immutableColor = Class.forName("zombie.core.ImmutableColor");

        require(bridge.getDeclaredMethod("captureItemFacts", inventoryItem, kahluaTable)
                        .getReturnType() == int.class
                        && bridge.getDeclaredMethod("fillBodyFacts", gameCharacter,
                                kahluaTable).getReturnType() == int.class
                        && bridge.getDeclaredMethod("fillEdgeFacts", gameCharacter,
                                square, square, kahluaTable).getReturnType() == boolean.class
                        && bridge.getDeclaredMethod("fillZombieSnapshot", kahluaTable,
                                int.class).getReturnType() == int.class
                        && bridge.getDeclaredMethod("getBootstrapGeneration")
                                .getReturnType() == long.class
                        && bridge.getDeclaredMethod("setViewOffset", float.class, float.class)
                                .getReturnType() == boolean.class
                        && bridge.getDeclaredMethod("clearViewOffset")
                                .getReturnType() == boolean.class
                        && bridge.getDeclaredMethod("readExpeditionZoom", kahluaTable)
                                .getReturnType() == boolean.class
                        && bridge.getDeclaredMethod("setExpeditionZoomStep", int.class)
                                .getReturnType() == boolean.class
                        && bridge.getDeclaredMethod("restoreExpeditionZoom")
                                .getReturnType() == boolean.class,
                "native bulk-read/view signatures changed");
        Field zoomBufferField = core.getDeclaredField("offscreenBuffer");
        require(zoomBufferField.getType() == zoomBuffer
                        && method(zoomBuffer, "getTargetZoom", int.class)
                                .getReturnType() == float.class
                        && method(zoomBuffer, "setTargetZoom", int.class, float.class)
                                .getReturnType() == void.class
                        && method(zoomBuffer, "getMinZoom").getReturnType() == float.class
                        && method(zoomBuffer, "getMaxZoom").getReturnType() == float.class
                        && method(core, "isZoomEnabled").getReturnType() == boolean.class
                        && method(core, "getAutoZoom", int.class).getReturnType() == boolean.class
                        && method(core, "setAutoZoom", int.class, boolean.class)
                                .getReturnType() == void.class,
                "protocol-16 per-player zoom target contract changed");
        require(camera.getField("cameras").getType().isArray()
                        && camera.getField("cameras").getType().getComponentType() == playerCamera
                        && playerCamera.getField("deferedX").getType() == float.class
                        && playerCamera.getField("deferedY").getType() == float.class
                        && playerCamera.getField("rightClickX").getType() == float.class
                        && playerCamera.getField("rightClickY").getType() == float.class
                        && method(playerCamera, "getOffX").getReturnType() == float.class
                        && method(playerCamera, "getOffY").getReturnType() == float.class,
                "protocol-9 camera offset composition surface changed");
        require(method(kahluaTable, "rawset", Object.class, Object.class)
                                .getReturnType() == void.class
                        && method(kahluaTable, "rawset", int.class, Object.class)
                                .getReturnType() == void.class
                        && method(kahluaTable, "wipe").getReturnType() == void.class
                        && method(cell, "getZombieList").getReturnType()
                                == java.util.ArrayList.class
                        && method(isoWorld, "getCell").getReturnType() == cell,
                "protocol-8 Kahlua/zombie snapshot dependencies changed");
        require(method(inventoryItem, "getFullType").getReturnType() == String.class
                        && method(inventoryItem, "getCurrentAmmoCount").getReturnType()
                                == int.class
                        && method(inventoryItem, "getMaxAmmo").getReturnType() == int.class
                        && method(clothing, "getDirtiness").getReturnType() == float.class
                        && method(clothing, "getWetness").getReturnType() == float.class,
                "protocol-8 item fact dependencies changed");
        require(method(drainableItem, "getCurrentUsesFloat").getReturnType() == float.class,
                "protocol-8 drainable fact dependencies changed");
        require(method(player, "getHumanVisual").getReturnType() == humanVisual
                        && method(humanVisual, "getHairModel").getReturnType() == String.class
                        && method(humanVisual, "setHairModel", String.class).getReturnType() == void.class
                        && method(humanVisual, "getBeardModel").getReturnType() == String.class
                        && method(humanVisual, "setBeardModel", String.class).getReturnType() == void.class
                        && method(humanVisual, "getSkinTexture").getReturnType() == String.class
                        && method(humanVisual, "setSkinTextureName", String.class).getReturnType() == void.class
                        && method(humanVisual, "getSkinTextureIndex").getReturnType() == int.class
                        && method(humanVisual, "setSkinTextureIndex", int.class).getReturnType() == void.class
                        && method(humanVisual, "getHairColor").getReturnType() == immutableColor
                        && method(humanVisual, "setHairColor", immutableColor).getReturnType() == void.class
                        && method(humanVisual, "getSkinColor").getReturnType() == immutableColor
                        && method(humanVisual, "setSkinColor", immutableColor).getReturnType() == void.class
                        && method(immutableColor, "getRedFloat").getReturnType() == float.class
                        && immutableColor.getConstructor(float.class, float.class,
                                float.class, float.class) != null,
                "exact companion appearance persistence signatures changed");
        require(method(square, "getWindowThumpableTo", square).getReturnType() == thumpable
                        && method(square, "getSpecialObjects").getReturnType()
                                == java.util.List.class
                        && method(square, "testPathFindAdjacent", movingObject,
                                int.class, int.class, int.class).getReturnType() == boolean.class
                        && method(thumpable, "TestCollide", movingObject, square, square)
                                .getReturnType() == boolean.class,
                "protocol-8 edge fact dependencies changed");
        require(edge.getField("NORTH").getType() == edge
                        && edge.getField("WEST").getType() == edge
                        && method(square, "getDoor", edge).getReturnType() == isoObject
                        && method(square, "getWindow", edge).getReturnType() == window
                        && method(square, "getThumpableWindow", edge).getReturnType() == thumpable
                        && method(square, "getWindowFrame", edge).getReturnType() == windowFrame,
                "42.21 edge-selector door/window signatures changed");

        require(Modifier.isFinal(survivor.getModifiers()), "stock IsoSurvivor must remain final");
        require(player.isAssignableFrom(companion) && Modifier.isFinal(companion.getModifiers()),
                "SCNativeCompanion must remain a final IsoPlayer subtype");
        rescueMethod(companion, "restoreInjuryPosition", boolean.class, float.class, float.class, float.class);
        rescueMethod(companion, "holdCompanionInjury", boolean.class, boolean.class);
        rescueMethod(companion, "isCompanionRestingInjured", boolean.class);
        rescueMethod(companion, "bindCompanionInjuryBed", boolean.class, isoObject);
        rescueMethod(companion, "hasCompanionInjuryBed", boolean.class);
        rescueMethod(companion, "isCompanionOnInjuryBed", boolean.class);
        rescueMethod(companion, "getCompanionInjuryBedRise", float.class);
        rescueMethod(companion, "beginCompanionRescue", String.class, player, boolean.class);
        rescueMethod(companion, "advanceCompanionRescue", String.class, player);
        rescueMethod(companion, "lowerCompanionRescue", boolean.class, player);
        rescueMethod(companion, "stopCompanionRescue", boolean.class, player);
        rescueMethod(companion, "companionRescueSaveReady", boolean.class, player);
        rescueMethod(companion, "hasCompanionRescuePost", boolean.class);
        rescueMethod(companion, "companionRescuePost", java.util.ArrayList.class, player, boolean.class);
        rescueMethod(companion, "companionDormantPost", java.util.ArrayList.class, player, boolean.class, boolean.class);
        rescueMethod(companion, "planSupportedWalk", boolean.class, player, float.class, float.class, float.class);
        rescueMethod(companion, "faceSupportedWalk", boolean.class, player, float.class, float.class, float.class);
        rescueMethod(companion, "finishSupportedWalk", boolean.class, player);
        require(companion.getField("RESERVED_NON_LOCAL_PLAYER_INDEX").getInt(null) == 3,
                "SCNativeCompanion reserved player index changed");
        require(companion.getDeclaredMethod("isLocalPlayer").getReturnType() == boolean.class,
                "SCNativeCompanion non-local override changed");
        require(companion.getDeclaredMethod("getCompanionActionGroupName").getReturnType()
                        == String.class
                        && companion.getDeclaredMethod("getCompanionActionStateName")
                                .getReturnType() == String.class,
                "SCNativeCompanion action-context diagnostics changed");
        require(companion.getDeclaredMethod("isMoving").getReturnType() == boolean.class
                        && companion.getDeclaredMethod("isPlayerMoving").getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("setMoving", boolean.class).getReturnType()
                                == void.class,
                "SCNativeCompanion player locomotion ownership changed");
        require(companion.getDeclaredMethod("MoveForward", float.class, float.class,
                        float.class, float.class).getReturnType() == void.class,
                "SCNativeCompanion deferred movement override changed");
        require(companion.getDeclaredMethod("update").getReturnType() == void.class,
                "SCNativeCompanion guarded update override changed");
        require(companion.getDeclaredMethod("StartAction", baseAction).getReturnType() == void.class
                        && companion.getDeclaredMethod("isCompanionActionStartPending", baseAction)
                                .getReturnType() == boolean.class
                        && companion.getDeclaredMethod("cancelCompanionPendingAction", baseAction)
                                .getReturnType() == boolean.class,
                "SCNativeCompanion deferred timed-action contract changed");
        require(companion.getDeclaredMethod("setIsAiming", boolean.class).getReturnType()
                        == void.class
                        && companion.getDeclaredMethod("setCompanionTacticalMovement",
                                boolean.class, float.class, float.class).getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("isCompanionTacticalMovement")
                                .getReturnType() == boolean.class,
                "SCNativeCompanion tactical locomotion contract changed");
        require(companion.getDeclaredMethod("isCompanionMovementClear",
                        float.class, float.class, float.class).getReturnType() == boolean.class
                        && companion.getDeclaredMethod("isCompanionPathEdgeClear", square, square)
                                .getReturnType() == boolean.class,
                "SCNativeCompanion continuous collision contract changed");
        require(companion.getDeclaredMethod("setCompanionMovementTarget", float.class,
                        float.class, float.class, float.class, int.class).getReturnType() == boolean.class
                        && companion.getDeclaredMethod("getCompanionPathStatus").getReturnType() == String.class,
                "SCNativeCompanion bounded movement/path lifecycle contract changed");
        require(companion.getDeclaredMethod("cancelCompanionTraversal").getReturnType() == boolean.class
                        && companion.getDeclaredMethod("climbCompanionOverWall", isoDirection)
                                .getReturnType() == boolean.class
                        && companion.getDeclaredMethod("releaseCompanionStaleAttack")
                                .getReturnType() == boolean.class
                        && companion.getDeclaredMethod("getCompanionCollisionDiagnostic").getReturnType() == String.class
                        && companion.getDeclaredMethod("isCompanionTraversalActive").getReturnType() == boolean.class
                        && method(stateMachine, "getSubStateCount").getReturnType() == int.class
                        && method(stateMachine, "getSubStateAt", int.class).getReturnType() == state
                        && method(actionContext, "clearEvent", String.class).getReturnType() == void.class
                        && method(actionContext, "hasEventOccurred", String.class).getReturnType() == boolean.class,
                "pending native traversal cancellation contract changed");
        for (Class<?>[] parameters : new Class<?>[][] {
                { String.class },
                { String.class, Object.class },
                { String.class, Object.class, Object.class },
                { String.class, Object.class, Object.class, Object.class },
                { String.class, Object.class, Object.class, Object.class, Object.class } }) {
            require(method(character, "triggerContextualAction", parameters).getReturnType()
                            == void.class
                            && companion.getDeclaredMethod("triggerContextualAction", parameters)
                                    .getReturnType() == void.class,
                    "companion contextual-action isolation no longer overrides every stock overload");
        }
        require(companion.getDeclaredMethod("getCompanionContextualActionDiagnostic")
                        .getReturnType() == String.class
                        && method(player, "hopFence", isoDirection, boolean.class).getReturnType()
                                == boolean.class,
                "companion contextual-action diagnostic or low-fence edge test signature changed");
        require(companion.getDeclaredMethod("setCompanionFloorAttackInput", boolean.class, boolean.class)
                        .getReturnType() == boolean.class
                        && method(character, "isManualFloorAtkButtonDown").getReturnType() == boolean.class
                        && method(character, "isMeleeButtonDown").getReturnType() == boolean.class
                        && method(player, "isAimControlActive").getReturnType() == boolean.class
                        && method(Class.forName("zombie.core.skinnedmodel.animation.AnimationPlayer"),
                            "setTargetAndCurrentDirection", float.class, float.class).getReturnType() == void.class
                        && method(character, "ensureExistsBallisticsTarget", character).getReturnType()
                            == Class.forName("zombie.core.physics.BallisticsTarget")
                        && method(Class.forName("zombie.core.physics.BallisticsTarget"), "add")
                            .getReturnType() == void.class,
                "actor-owned native manual floor-attack input contract changed");
        Class<?> modelManager = Class.forName("zombie.core.skinnedmodel.ModelManager", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        Class<?> bedTrack = Class.forName("zombie.core.skinnedmodel.animation.AnimationTrack", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        require(!Modifier.isStatic(method(modelManager, "getAnimationClip", String.class).getModifiers())
                        && method(modelManager, "getAnimationClip", String.class).getReturnType()
                            == Class.forName("zombie.core.skinnedmodel.animation.AnimationClip", false,
                                    SCNativeApiSignatureTest.class.getClassLoader())
                        && method(bedTrack, "getBoneWeight", int.class).getReturnType() == float.class
                        && method(bedTrack, "getDuration").getReturnType() == float.class
                        && method(bedTrack, "getUseDeferredMovement").getReturnType() == boolean.class
                        && method(bedTrack, "getUseDeferredRotation").getReturnType() == boolean.class,
                "native awake bed animation API changed");
        Class<?> bedRotation = Class.forName("org.lwjgl.util.vector.Quaternion");
        Class<?> bedVector = Class.forName("org.lwjgl.util.vector.Vector3f");
        require(method(bedTrack, "UpdateKeyframes", float.class).getReturnType() == void.class
                        && method(bedTrack, "get", int.class, bedVector, bedRotation, bedVector)
                                .getReturnType() == void.class
                        && method(bedTrack, "setBonePoseAdjustment", int.class, bedVector, bedRotation,
                                bedVector).getReturnType() == void.class,
                "native awake root adjustment changed");
        Class<?> stateParam = Class.forName("zombie.ai.State$Param");
        Class<?> openWindowState = Class.forName("zombie.ai.states.OpenWindowState");
        Class<?> swipeState = Class.forName("zombie.ai.states.SwipeStatePlayer");
        Class<?> finderResult = Class.forName("zombie.ai.astar.AStarPathFinderResult");
        require(method(openWindowState, "instance").getReturnType() == openWindowState
                        && openWindowState.getField("WINDOW").getType() == stateParam
                        && method(window, "ToggleWindow", character).getReturnType() == void.class
                        && method(window, "IsOpen").getReturnType() == boolean.class
                        && method(window, "getObjectIndex").getReturnType() == int.class
                        && method(stateMachine, "getSubStateCount").getReturnType() == int.class
                        && method(stateMachine, "getSubStateAt", int.class).getReturnType() == state,
                "native window success event effect contract changed");
        // The bridge adopts a vanilla timed path (furniture, bed entry) by
        // scanning the action stack for one that pathfinds. If either method
        // moves, that adoption silently stops and the companion animates in place.
        require(method(baseAction, "isPathfinding").getReturnType() == boolean.class
                        && java.util.List.class.isAssignableFrom(
                                method(character, "getCharacterActions").getReturnType()),
                "native timed-path adoption contract changed");
        require(method(character, "get", stateParam).getReturnType() == Object.class
                        && method(character, "set", stateParam, Object.class).getReturnType() == void.class
                        && swipeState.getField("ATTACKED").getType() == stateParam
                        && method(stateMachine, "isSubstate", state).getReturnType() == boolean.class,
                "native per-swing collision latch contract changed");
        require(method(character, "getFinder").getReturnType() == finderResult
                        && finderResult.getField("progress").getType()
                            == Class.forName("zombie.ai.astar.AStarPathFinder$PathFindProgress")
                        && method(pathBehavior, "getIsCancelled").getReturnType() == boolean.class
                        && method(gameTime, "getMultiplier").getReturnType() == float.class,
                "native path readiness/manual timestep contract changed");
        require(companion.getDeclaredMethod("cancelCompanionStuckClimb").getReturnType()
                        == boolean.class
                        && method(character, "isClimbing").getReturnType() == boolean.class
                        && method(playerActionsState, "instance").getReturnType()
                                == playerActionsState,
                "SCNativeCompanion stale-climb cancellation contract changed");
        require(method(square, "getDoorTo", square).getReturnType() == isoObject
                        && method(square, "getHoppableTo", square).getReturnType() == isoObject
                        && method(square, "getWallHoppableTo", square).getReturnType() == isoObject
                        && method(character, "climbOverFence", isoDirection).getReturnType()
                                == void.class
                        && method(player, "canClimbOverWall", isoDirection).getReturnType()
                                == boolean.class
                        && method(player, "climbOverWall", isoDirection).getReturnType()
                                == boolean.class
                        && method(player, "isClimbOverWallSuccess").getReturnType()
                                == boolean.class
                        && method(player, "isClimbOverWallStruggle").getReturnType()
                                == boolean.class,
                "Build 42 open-gate and low/high fence traversal signatures changed");
        require(companion.getDeclaredMethod("getCompanionAttackCollisionSerial")
                        .getReturnType() == int.class
                        && companion.getDeclaredMethod("getCompanionAttackCollisionHitCount")
                                .getReturnType() == int.class
                        && companion.getDeclaredMethod("getCompanionAttackCollisionTarget")
                                .getReturnType() == movingObject
                        && companion.getDeclaredMethod("didCompanionAttackCollisionHitTarget")
                                .getReturnType() == boolean.class
                        && method(character, "getHealth").getReturnType() == float.class
                        && method(character, "getLastHitCount").getReturnType() == int.class
                        && method(character, "setShoveStompAnim", boolean.class)
                                .getReturnType() == void.class,
                "SCNativeCompanion attack-impact evidence contract changed");
        require(method(player, "getCoopPVP").getReturnType() == boolean.class
                        && method(player, "setCoopPVP", boolean.class).getReturnType()
                                == void.class
                        && method(combatManager, "checkPVP", movingObject, movingObject,
                                boolean.class).getReturnType() == boolean.class,
                "Build 42 player-versus-native-NPC hit-gate signatures changed");
        require(method(isoObject, "setOutlineHighlight", int.class, boolean.class)
                                .getReturnType() == void.class
                        && method(isoObject, "setOutlineHighlightCol", int.class,
                                float.class, float.class, float.class, float.class)
                                .getReturnType() == void.class,
                "Build 42 per-player base-storage outline signatures changed");
        require(companion.getDeclaredMethod("addLineChatElement", String.class).getReturnType()
                        == void.class
                        && companion.getDeclaredMethod("emitCompanionSpeech", String.class,
                                float.class, float.class, float.class, int.class).getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("setCompanionSpeechDisplayMillis", int.class)
                                .getReturnType() == boolean.class
                        && companion.getDeclaredMethod("clearCompanionSpeech").getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("hasCompanionSpeech").getReturnType()
                                == boolean.class,
                "SCNativeCompanion readable/clearable overhead speech contract changed");
        require(companion.getDeclaredMethod("isScheduled").getReturnType() == boolean.class
                        && companion.getDeclaredMethod("ensureScheduled").getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("ensureWorldMembership").getReturnType()
                                == boolean.class
                        && companion.getDeclaredMethod("ensureUnscheduled").getReturnType()
                                == boolean.class,
                "SCNativeCompanion cell scheduler ownership contract changed");
        require(method(character, "getChatElement").getReturnType() == chatElement
                        && method(character, "setSayLine", String.class).getReturnType()
                                == void.class
                        && method(character, "setLastSpokenLine", String.class).getReturnType()
                                == void.class
                        && method(character, "setSpeaking", boolean.class).getReturnType()
                                == void.class
                        && method(character, "setSpeakTime", int.class).getReturnType()
                                == void.class
                        && method(chatElement, "clear", int.class).getReturnType() == void.class
                        && method(chatElement, "IsSpeaking").getReturnType() == boolean.class
                        && method(chatElement, "getHasChatToDisplay").getReturnType()
                                == boolean.class,
                "Build 42 overhead-chat cleanup signatures changed");
        require(method(bridge, "requestSpawn", square, String.class, String.class,
                boolean.class, String.class).getReturnType() == long.class,
                "deferred bridge requestSpawn signature changed");
        require(method(bridge, "getSpawnState", long.class).getReturnType() == String.class
                        && method(bridge, "getSpawnResult", long.class).getReturnType() == companion
                        && method(bridge, "cancelSpawnRequest", long.class).getReturnType() == boolean.class,
                "deferred bridge poll/cancel signatures changed");
        require(method(bridge, "recover", companion, square).getReturnType() == boolean.class,
                "native companion recovery signature changed");
        require(method(bridge, "retryCleanup", companion).getReturnType() == boolean.class
                        && method(bridge, "retryCleanupAll").getReturnType() == boolean.class
                        && method(bridge, "getCleanupPendingCount").getReturnType() == int.class
                        && method(bridge, "getCleanupFailure", companion).getReturnType()
                                == String.class,
                "native cleanup ownership/retry signatures changed");
        require(method(bridge, "getBridgeOrigin").getReturnType() == String.class
                        && method(bridge, "getBridgeRelease").getReturnType() == String.class,
                "bridge edition signatures changed");
        // The Lua names a mixed Workshop/standalone setup from this result, so
        // each place a bridge JAR really comes from must classify exactly.
        Class<?> bridgeOrigin = Class.forName("livingfellows.bridge.SCBridgeOrigin");
        Method classifyOrigin = bridgeOrigin.getDeclaredMethod("classify", String.class, boolean.class);
        classifyOrigin.setAccessible(true);
        String[][] origins = {
            {"C:\\Program Files (x86)\\Steam\\steamapps\\common\\ProjectZomboid\\LivingFellowsBridge.jar", "launcher"},
            {"D:\\Games\\steamapps\\workshop\\content\\108600\\3805760339\\mods\\LivingFellows\\42\\media\\java\\LivingFellowsBridge.jar", "workshop"},
            {"C:\\Users\\Player\\Zomboid\\Workshop\\LivingFellows\\Contents\\mods\\LivingFellows\\42\\media\\java\\LivingFellowsBridge.jar", "staging"},
            {"C:\\Users\\Player\\Zomboid\\mods\\LivingFellows\\42\\media\\java\\LivingFellowsBridge.jar", "mods"},
            {"/home/player/Zomboid/mods/LivingFellows/42/media/java/LivingFellowsBridge.jar", "mods"},
            {"D:\\Games\\steamapps\\workshop\\content\\108600\\3805760339\\mods\\SurvivorCompanion\\42\\media\\java\\SurvivorCompanionBridge.jar", "unknown"},
            {"C:\\work\\build\\native-bridge\\LivingFellowsBridge.jar", "unknown"},
            {"", "unknown"}
        };
        for (String[] row : origins) {
            Object classified = classifyOrigin.invoke(null, row[0], row[1].equals("launcher"));
            require(row[1].equals(classified),
                    "bridge origin " + row[0] + " classified as " + classified + ", expected " + row[1]);
        }
        require("unknown".equals(classifyOrigin.invoke(null, null, false)),
                "a missing bridge location must classify as unknown");
        Method runtimeContract = companion.getDeclaredMethod("runtimeContractFailure");
        runtimeContract.setAccessible(true);
        require("".equals(runtimeContract.invoke(null)),
                "native private-method runtime contract failed: "
                        + runtimeContract.invoke(null));
        Method combatCollisionFailure = companion.getDeclaredMethod("combatCollisionFailure");
        combatCollisionFailure.setAccessible(true);
        Method combatCollisionReady = companion.getDeclaredMethod("combatCollisionReady");
        combatCollisionReady.setAccessible(true);
        require(Boolean.TRUE.equals(combatCollisionReady.invoke(null)),
                "native combat collision capability is unavailable (review 4.3): "
                        + combatCollisionFailure.invoke(null));
        Method floorAttackReady = companion.getDeclaredMethod("floorAttackReady");
        floorAttackReady.setAccessible(true);
        require(Boolean.TRUE.equals(floorAttackReady.invoke(null)),
                "native floor-attack (stomp) capability is unavailable (review 4.3)");
        require(method(bridge, "isCombatCollisionReady").getReturnType() == boolean.class
                        && method(bridge, "isFloorAttackReady").getReturnType() == boolean.class
                        && method(bridge, "getCombatCapabilityFailure").getReturnType()
                                == String.class,
                "combat capability bridge signatures changed (review 4.3)");
        Method skillTrainingFailure = companion.getDeclaredMethod("skillTrainingFailure");
        skillTrainingFailure.setAccessible(true);
        require("".equals(skillTrainingFailure.invoke(null)),
                "companion skill training contract failed: " + skillTrainingFailure.invoke(null));
        Class<?> perkInfo = Class.forName("zombie.characters.IsoGameCharacter$PerkInfo");
        require(method(character, "getPerkList").getReturnType() == java.util.ArrayList.class
                        && method(perkInfo, "getLevel").getReturnType() == int.class
                        && perkInfo.getField("perk").getType() == Class.forName("zombie.characters.skills.PerkFactory$Perk")
                        && method(bridge, "readCompanionSkillLevels", companion,
                                Class.forName("se.krka.kahlua.vm.KahluaTable")).getReturnType() == boolean.class,
                "live companion skill reader signatures changed");
        require(method(bridge, "isSkillTrainingReady").getReturnType() == boolean.class
                        && method(bridge, "getSkillTrainingFailure").getReturnType() == String.class
                        && method(bridge, "readSkillMultipliers", character,
                                Class.forName("se.krka.kahlua.vm.KahluaTable")).getReturnType() == int.class
                        && method(companion, "getCompanionSkillTrainingFailure").getReturnType() == String.class,
                "skill training bridge signatures changed");
        // Every SCCompanionXP instance method must override a declared,
        // overridable XP method with the same descriptor, or it is dead code.
        Class<?> companionXp = Class.forName("livingfellows.bridge.SCCompanionXP");
        Class<?> stockXp = Class.forName("zombie.characters.IsoGameCharacter$XP");
        require(companionXp.getSuperclass() == stockXp, "SCCompanionXP no longer extends IsoGameCharacter.XP");
        int xpOverrides = 0;
        for (Method declared : companionXp.getDeclaredMethods()) {
            if (Modifier.isStatic(declared.getModifiers()) || declared.isSynthetic()) continue;
            Method stock = stockXp.getDeclaredMethod(declared.getName(), declared.getParameterTypes());
            require(Modifier.isPublic(stock.getModifiers()) && !Modifier.isFinal(stock.getModifiers())
                            && !Modifier.isStatic(stock.getModifiers())
                            && stock.getReturnType() == declared.getReturnType(),
                    "SCCompanionXP." + declared.getName() + " no longer overrides the stock XP method");
            xpOverrides++;
        }
        require(xpOverrides == 4, "SCCompanionXP must override exactly the four gated XP awards, found "
                + xpOverrides);
        for (String reflected : new String[] {
                "updateInternal", "updateWhileInVehicle", "checkActionGroup" }) {
            Class<?> owner = reflected.equals("updateInternal") ? character : player;
            Method privateMethod = owner.getDeclaredMethod(reflected);
            require(privateMethod.getParameterCount() == 0
                            && privateMethod.getReturnType() == void.class,
                    "version-pinned private method changed: " + owner.getSimpleName()
                            + "." + reflected);
        }
        require(method(luaEventManager, "getEvents", java.util.ArrayList.class,
                        java.util.HashMap.class).getReturnType() == void.class
                        && luaEvent.getField("callbacks").getType() == java.util.ArrayList.class
                        && luaEvent.getField("callbacks").getGenericType().getTypeName()
                                .contains("se.krka.kahlua.vm.LuaClosure"),
                "constructor event-guard signatures changed");
        require(method(globalModData, "save").getReturnType() == void.class
                        && java.util.Arrays.asList(method(globalModData, "save")
                                .getExceptionTypes()).contains(java.io.IOException.class),
                "42.21 global ModData save failure contract changed");
        require(method(mainThread, "queueInvokeOnMainThread", Runnable.class).getReturnType()
                        == void.class,
                "Project Zomboid main-thread queue signature changed");
        require(method(mainThread, "isRunning").getReturnType() == boolean.class,
                "Project Zomboid main-thread readiness signature changed");
        require(method(gameTime, "getWorldAgeHours").getReturnType() == double.class
                        && method(gameTime, "getTimeOfDay").getReturnType() == float.class,
                "faction-life GameTime signatures changed");
        require(method(roomDef, "getFreeUnoccupiedSquare").getReturnType() == square,
                "faction-life RoomDef free-square signature changed");
        require(Modifier.isStatic(method(mapItem, "getSingleton").getModifiers())
                        && method(mapItem, "getSingleton").getReturnType() == mapItem
                        && method(mapItem, "getSymbols").getReturnType() == worldMapSymbols
                        && Modifier.isStatic(method(mapItem, "SaveWorldMap").getModifiers())
                        && method(mapItem, "SaveWorldMap").getReturnType() == void.class,
                "global world-map item signatures changed");
        require(Modifier.isStatic(method(worldMapSymbols, "getDefaultTextLayerID").getModifiers())
                        && method(worldMapSymbols, "getDefaultTextLayerID").getReturnType()
                                == String.class
                        && method(worldMapSymbols, "addTranslatedText", String.class,
                                String.class, float.class, float.class, float.class, float.class,
                                float.class, float.class).getReturnType() == worldMapTextSymbol,
                "world-map rumour text signatures changed");
        require(method(worldMapTextSymbol, "getTranslatedText").getReturnType() == String.class,
                "world-map rumour duplicate-detection signature changed");
        require(Modifier.isPublic(uiWorldMap.getConstructor(kahluaTable).getModifiers())
                        && method(uiWorldMap, "getAPIv3").getReturnType() == uiWorldMapV3
                        && method(uiWorldMapV3, "setMapItem", mapItem).getReturnType() == void.class
                        && method(uiWorldMapV3, "getSymbolsAPIv2").getReturnType()
                                == worldMapSymbolsV2
                        && method(worldMapSymbolsV2, "addTranslatedText", String.class,
                                String.class, float.class, float.class).getReturnType()
                                == worldMapTextSymbolV2,
                "Kahlua-visible world-map rumour bridge signatures changed");
        require(method(uiWorldMapV3, "getStreetsAPI").getReturnType() == worldMapStreetsV1
                        && method(worldMapStreetsV1, "getStreetDataCount").getReturnType()
                                == int.class
                        && method(worldMapStreetsV1, "getStreetDataByIndex", int.class)
                                .getReturnType() == worldMapStreets
                        && method(worldMapStreets, "getStreetCount").getReturnType() == int.class
                        && method(worldMapStreets, "getStreetByIndex", int.class).getReturnType()
                                == worldMapStreet
                        && method(worldMapStreet, "getTranslatedText").getReturnType()
                                == String.class
                        && method(worldMapStreet, "getNumPoints").getReturnType() == int.class
                        && method(worldMapStreet, "getWidth").getReturnType() == int.class
                        && method(worldMapStreet, "getPointX", int.class).getReturnType()
                                == float.class
                        && method(worldMapStreet, "getPointY", int.class).getReturnType()
                                == float.class
                        && method(worldMapStreet, "getMinX").getReturnType() == float.class
                        && method(worldMapStreet, "getMinY").getReturnType() == float.class
                        && method(worldMapStreet, "getMaxX").getReturnType() == float.class
                        && method(worldMapStreet, "getMaxY").getReturnType() == float.class,
                "world-map nearest-street signatures changed");
        require(method(uiWorldMap, "getWorldMap").getReturnType() == worldMap
                        && worldMap.getField("data").getType()
                                == java.util.ArrayList.class
                        && worldMapData.getField("relativeFileName").getType()
                                == String.class
                        && zomboidFileSystem.getField("instance").getType()
                                == zomboidFileSystem
                        && method(zomboidFileSystem, "getString", String.class)
                                .getReturnType() == String.class,
                "world-map fishing XML source signatures changed");
        // Build 42 exposes WorldMapStreetsV1 to Kahlua but not WorldMapStreets, so
        // the street walk runs in the bridge and Lua passes the streets API object.
        require(method(livingfellows.bridge.SCBridge.class, "nearestStreet", Object.class,
                        double.class, double.class, double.class).getReturnType() == String.class,
                "Kahlua-visible nearest-street bridge signature changed");
        require(method(livingfellows.bridge.SCBridge.class, "planRoadRoute", Object.class,
                        double.class, double.class, double.class, double.class,
                        se.krka.kahlua.vm.KahluaTable.class).getReturnType() == boolean.class,
                "Kahlua-visible road route bridge signature changed");
        require(method(livingfellows.bridge.SCBridge.class, "planRoadRouteAvoiding",
                        Object.class, double.class, double.class, double.class,
                        double.class, double.class, double.class, double.class,
                        se.krka.kahlua.vm.KahluaTable.class).getReturnType() == boolean.class,
                "Kahlua-visible road avoidance bridge signature changed");
        require(method(worldMapBaseSymbol, "setAnchor", float.class, float.class).getReturnType()
                        == void.class
                        && method(worldMapBaseSymbol, "setRGBA", float.class, float.class,
                                float.class, float.class).getReturnType() == void.class
                        && method(worldMapBaseSymbol, "setPrivate").getReturnType() == void.class,
                "world-map rumour symbol configuration signatures changed");
        require(method(camera, "getCameraCharacter").getReturnType() == gameCharacter
                        && method(camera, "setCameraCharacter", gameCharacter).getReturnType()
                                == boolean.class,
                "Project Zomboid camera ownership signatures changed");
        Class<?> losUtil = Class.forName("zombie.iso.LosUtil");
        Class<?> chunk = Class.forName("zombie.iso.IsoChunk");
        Class<?> renderLevels = Class.forName("zombie.iso.fboRenderChunk.FBORenderLevels");
        Class<?> renderChunk = Class.forName("zombie.iso.fboRenderChunk.FBORenderChunk");
        Class<?> renderCell = Class.forName("zombie.iso.fboRenderChunk.FBORenderCell");
        Class<?> cutaways = Class.forName("zombie.iso.fboRenderChunk.FBORenderCutaways");
        Class<?> frameState = Class.forName("zombie.iso.IsoCamera$FrameState");
        require(losUtil.getField("cachecleared").getType() == boolean[].class
                        && Modifier.isStatic(losUtil.getField("cachecleared").getModifiers())
                        && cell.getField("playerCutawaysDirty").getType() == boolean[].class
                        && method(cell, "invalidatePeekedRoom", int.class).getReturnType()
                                == void.class
                        && player.getField("dirtyRecalcGridStack").getType() == boolean.class
                        && player.getField("dirtyRecalcGridStackTime").getType() == float.class
                        && chunk.getField("lightingNeverDone").getType() == boolean[].class
                        && method(chunk, "getRenderLevels", int.class).getReturnType()
                                == renderLevels
                        && method(renderLevels, "invalidateAll", long.class).getReturnType()
                                == void.class
                        && method(renderLevels, "isDirty", int.class, long.class, float.class).getReturnType()
                                == boolean.class
                        && renderChunk.getField("DIRTY_CUTAWAYS").getLong(null) == 2048L,
                "primary-view sight and cutaway invalidation signatures changed");
        require(method(renderCell, "Reset").getReturnType() == void.class
                        && method(cutaways, "getInstance").getReturnType() == cutaways
                        && method(cutaways, "squareChanged", square).getReturnType() == void.class
                        && camera.getField("frameState").getType() == frameState
                        && frameState.getField("frameCount").getType() == int.class
                        && frameState.getField("camCharacter").getType() == gameCharacter
                        && frameState.getField("camCharacterSquare").getType() == square
                        && frameState.getField("offscreenWidth").getType() == int.class
                        && frameState.getField("offscreenHeight").getType() == int.class
                        && frameState.getField("zoom").getType() == float.class
                        && core.getField("debug").getType() == boolean.class
                        && method(core, "getOffscreenWidth", int.class).getReturnType() == int.class
                        && method(core, "getOffscreenHeight", int.class).getReturnType() == int.class
                        && method(core, "getZoom", int.class).getReturnType() == float.class
                        && method(square, "getPlayerCutawayFlag", int.class, long.class).getReturnType() == int.class
                        && chunk.getDeclaredField("renderLevels").getType().getComponentType() == renderLevels,
                "deferred primary-frame restore or diagnostic signatures changed");
        Class<?> splitProbe = Class.forName("livingfellows.bridge.SCSplitScreenProbe");
        require(method(splitProbe, "pollPrimaryViewRestore").getReturnType() == String.class
                        && method(splitProbe, "debugSetPrimaryViewRestoreMode", String.class).getReturnType() == boolean.class
                        && method(splitProbe, "debugPrimaryCutawaySample", int.class, int.class, int.class).getReturnType() == String.class,
                "deferred primary-view Lua capability signatures changed");
        require(method(splitProbe, "debugReleaseStockObserver", player).getReturnType() == boolean.class
                        && method(splitProbe, "debugPlayerSqlId", player).getReturnType() == int.class,
                "private stock comparator capability signatures changed");
        Constructor<?> constructor = player.getConstructor(cell, descriptor,
                int.class, int.class, int.class, boolean.class);
        require(Modifier.isPublic(constructor.getModifiers()), "IsoPlayer NPC constructor is not public");
        require(player.getField("sqlId").getType() == int.class
                        && !Modifier.isStatic(player.getField("sqlId").getModifiers()),
                "IsoPlayer local save identity field changed");
        Class<?> playerDb = Class.forName("zombie.savefile.PlayerDB");
        require(method(playerDb, "getInstance").getReturnType() == playerDb
                        && Modifier.isStatic(method(playerDb, "getInstance").getModifiers())
                        && method(playerDb, "saveLocalPlayersForce").getReturnType()
                                == void.class,
                "PlayerDB forced local-player save signatures changed");
        require(method(player, "setNpc", boolean.class).getReturnType() == void.class,
                "setNpc(boolean) signature changed");
        require(method(player, "isNpc").getReturnType() == boolean.class,
                "isNpc() signature changed");
        require(method(player, "isLocalPlayer").getReturnType() == boolean.class,
                "isLocalPlayer() signature changed");
        require(method(player, "isPlayerMoving").getReturnType() == boolean.class
                        && method(player, "updateMovementRates").getReturnType() == void.class,
                "IsoPlayer locomotion-animation signatures changed");
        require(method(player, "isRunning").getReturnType() == boolean.class
                        && method(player, "isSprinting").getReturnType() == boolean.class
                        && method(player, "isSneaking").getReturnType() == boolean.class
                        && method(player, "setRunning", boolean.class).getReturnType() == void.class
                        && method(player, "setSprinting", boolean.class).getReturnType() == void.class
                        && method(player, "setSneaking", boolean.class).getReturnType() == void.class,
                "Copy-player locomotion signatures changed");
        require(method(player, "setIsAiming", boolean.class).getReturnType() == void.class
                        && method(player, "isAiming").getReturnType() == boolean.class,
                "IsoPlayer weapon-ready animation signatures changed");
        require(method(player, "setInstance", player).getReturnType() == void.class,
                "IsoPlayer.setInstance(IsoPlayer) signature changed");
        require(method(survivorFactory, "CreateSurvivor", survivorType, boolean.class)
                        .getReturnType() == descriptor,
                "gender-correct SurvivorFactory overload changed");
        require(method(descriptor, "isFemale").getReturnType() == boolean.class
                        && method(descriptor, "getVoicePrefix").getReturnType() == String.class
                        && method(descriptor, "setVoicePrefix", String.class).getReturnType() == void.class,
                "SurvivorDesc voice-identity signatures changed");
        // A companion is dressed through its descriptor and Dressup, the
        // constructor's own path; IsoPlayer.dressInNamedOutfit is a local
        // player's preview and puts nothing on an NPC.
        require(method(descriptor, "dressInNamedOutfit", String.class).getReturnType() == void.class
                        && method(character, "Dressup", descriptor).getReturnType() == void.class,
                "SurvivorDesc.dressInNamedOutfit or IsoGameCharacter.Dressup signature changed");
        require(method(player, "playerVoiceSound", String.class).getReturnType() == long.class
                        && declaredMethodInHierarchy(player, "updateEmitter").getReturnType()
                                == void.class,
                "positional player-vocal signatures changed");
        Method specificPlayer = method(luaGlobals, "getSpecificPlayer", int.class);
        require(Modifier.isStatic(specificPlayer.getModifiers())
                        && specificPlayer.getReturnType() == player,
                "Lua getSpecificPlayer(int) signature changed");
        Method activePlayers = method(luaGlobals, "getNumActivePlayers");
        require(Modifier.isStatic(activePlayers.getModifiers())
                        && activePlayers.getReturnType() == int.class,
                "Lua getNumActivePlayers() signature changed");

        require(method(player, "AttemptAttack").getParameterCount() == 0,
                "AttemptAttack must take zero arguments");
        require(method(player, "DoAttack", float.class).getReturnType() == boolean.class,
                "DoAttack(float) signature changed");
        require(method(player, "CanAttack").getReturnType() == boolean.class,
                "CanAttack() signature changed");
        // Combat waits for the body to face its zombie: CombatManager aims a
        // swing along this look angle, not the forward direction.
        require(method(player, "getLookAngleRadians").getReturnType() == float.class,
                "getLookAngleRadians() signature changed");
        require(method(player, "setDoShove", boolean.class).getReturnType() == void.class
                        && method(player, "isDoShove").getReturnType() == boolean.class,
                "shove action-state signatures changed");
        require(method(player, "setDoGrapple", boolean.class).getReturnType() == void.class
                        && method(player, "isDoGrapple").getReturnType() == boolean.class,
                "grapple action-state signatures changed");
        require(method(player, "setAttackType", attackType).getReturnType() == void.class,
                "setAttackType(AttackType) signature changed");
        require(method(player, "getAttackType").getReturnType() == attackType
                        && method(player, "getUseHandWeapon").getReturnType() == handWeapon
                        && method(player, "getPrimaryHandItem").getReturnType() == inventoryItem
                        && method(player, "getSecondaryHandItem").getReturnType() == inventoryItem,
                "native attack/equipment readback signatures changed");
        require(method(keyItem, "getKeyId").getReturnType() == int.class
                        && method(keyItem, "setKeyId", int.class).getReturnType() == void.class
                        && inventoryItem.isAssignableFrom(drainableItem)
                        && method(drainableItem, "getCurrentUsesFloat").getReturnType() == float.class
                        && method(drainableItem, "setCurrentUsesFloat", float.class).getReturnType()
                                == void.class,
                "key identity/drainable-use persistence signatures changed");
        require(method(foodItem, "getBaseHunger").getReturnType() == float.class
                        && method(foodItem, "setBaseHunger", float.class).getReturnType() == void.class
                        && method(foodItem, "getHungChange").getReturnType() == float.class
                        && method(foodItem, "setHungChange", float.class).getReturnType() == void.class
                        && method(foodItem, "getThirstChangeUnmodified").getReturnType() == float.class
                        && method(foodItem, "setThirstChange", float.class).getReturnType() == void.class
                        && method(foodItem, "getBoredomChangeUnmodified").getReturnType() == float.class
                        && method(foodItem, "setBoredomChange", float.class).getReturnType() == void.class
                        && method(foodItem, "getUnhappyChangeUnmodified").getReturnType() == float.class
                        && method(foodItem, "setUnhappyChange", float.class).getReturnType() == void.class
                        && method(foodItem, "getCalories").getReturnType() == float.class
                        && method(foodItem, "setCalories", float.class).getReturnType() == void.class
                        && method(foodItem, "getCarbohydrates").getReturnType() == float.class
                        && method(foodItem, "setCarbohydrates", float.class).getReturnType() == void.class
                        && method(foodItem, "getLipids").getReturnType() == float.class
                        && method(foodItem, "setLipids", float.class).getReturnType() == void.class
                        && method(foodItem, "getProteins").getReturnType() == float.class
                        && method(foodItem, "setProteins", float.class).getReturnType() == void.class
                        && method(foodItem, "getHeat").getReturnType() == float.class
                        && method(foodItem, "setHeat", float.class).getReturnType() == void.class
                        && method(foodItem, "getFreezingTime").getReturnType() == float.class
                        && method(foodItem, "setFreezingTime", float.class).getReturnType() == void.class
                        && method(foodItem, "getPoisonPower").getReturnType() == int.class
                        && method(foodItem, "setPoisonPower", int.class).getReturnType() == void.class
                        && method(foodItem, "getPoisonDetectionLevel").getReturnType() == int.class
                        && method(foodItem, "setPoisonDetectionLevel", int.class).getReturnType() == void.class
                        && method(foodItem, "getUseForPoison").getReturnType() == int.class
                        && method(foodItem, "setUseForPoison", int.class).getReturnType() == void.class
                        && method(foodItem, "getLastCookMinute").getReturnType() == int.class
                        && method(foodItem, "setLastCookMinute", int.class).getReturnType() == void.class
                        && method(foodItem, "isCookedInMicrowave").getReturnType() == boolean.class
                        && method(foodItem, "setCookedInMicrowave", boolean.class).getReturnType() == void.class
                        && method(foodItem, "isPackaged").getReturnType() == boolean.class
                        && method(foodItem, "setPackaged", boolean.class).getReturnType() == void.class
                        && method(foodItem, "isbDangerousUncooked").getReturnType() == boolean.class
                        && method(foodItem, "setbDangerousUncooked", boolean.class).getReturnType() == void.class
                        && method(foodItem, "isRemoveNegativeEffectOnCooked").getReturnType() == boolean.class
                        && method(foodItem, "setRemoveNegativeEffectOnCooked", boolean.class)
                                .getReturnType() == void.class,
                "food nutrition persistence signatures changed");
        require(method(player, "isPerformingAttackAnimation").getReturnType() == boolean.class
                        && method(player, "clearHandToHandAttack").getReturnType() == void.class,
                "native attack animation lifecycle signatures changed");
        require(method(player, "setAuthorizedHandToHandAction", boolean.class).getReturnType() == void.class
                        && method(player, "isAuthorizedHandToHandAction").getReturnType() == boolean.class,
                "melee-action authorization signatures changed");
        require(method(player, "setAuthorizedHandToHand", boolean.class).getReturnType() == void.class
                        && method(player, "isAuthorizedHandToHand").getReturnType() == boolean.class,
                "shove authorization signatures changed");
        require(method(player, "setAuthorizeShoveStomp", boolean.class).getReturnType() == void.class,
                "setAuthorizeShoveStomp(boolean) signature changed");
        for (String constant : new String[] { "SHOVE", "STOMP", "SHOT", "MELEE_SWING" }) {
            require(Enum.valueOf(attackType.asSubclass(Enum.class), constant) != null,
                    "AttackType." + constant + " is unavailable");
        }

        require(method(character, "faceLocationF", float.class, float.class).getReturnType() == boolean.class,
                "faceLocationF(float,float) signature changed");
        require(method(character, "getForwardDirectionX").getReturnType() == float.class,
                "getForwardDirectionX() signature changed");
        require(method(character, "getForwardDirectionY").getReturnType() == float.class,
                "getForwardDirectionY() signature changed");
        require(method(character, "isTurning").getReturnType() == boolean.class,
                "isTurning() signature changed");
        require(method(character, "MoveForward", float.class, float.class, float.class,
                float.class).getReturnType() == void.class, "MoveForward signature changed");
        require(method(character, "canStandAt", float.class, float.class,
                float.class).getReturnType() == boolean.class, "canStandAt signature changed");
        require(method(character, "setForwardDirection", float.class,
                float.class).getReturnType() == void.class, "setForwardDirection signature changed");
        require(method(character, "setSittingOnFurniture", boolean.class).getReturnType() == void.class,
                "setSittingOnFurniture signature changed");
        require(method(character, "setSitOnFurnitureObject", isoObject).getReturnType() == void.class,
                "setSitOnFurnitureObject signature changed");
        require(method(character, "playEmote", String.class).getReturnType() == void.class,
                "playEmote(String) signature changed");
        require(method(character, "hasFullInventory").getReturnType() == boolean.class,
                "hasFullInventory() signature changed");
        require(method(stats, "get", characterStat).getReturnType() == float.class,
                "Stats.get(CharacterStat) signature changed");
        require(method(stats, "set", characterStat, float.class).getReturnType() == boolean.class,
                "Stats.set(CharacterStat,float) signature changed");
        Class<?> traits = Class.forName("zombie.characters.traits.CharacterTraits");
        Class<?> trait = Class.forName("zombie.scripting.objects.CharacterTrait");
        Class<?> sandbox = Class.forName("zombie.SandboxOptions", false,
                SCNativeApiSignatureTest.class.getClassLoader());
        Class<?> globals = Class.forName("zombie.ZomboidGlobals");
        require(method(stats, "add", characterStat, float.class).getReturnType() == boolean.class
                        && method(character, "getCharacterTraits").getReturnType() == traits
                        && method(traits, "get", trait).getReturnType() == boolean.class
                        && method(character, "getFatiqueMultiplier").getReturnType() == double.class
                        && method(character, "isSitting").getReturnType() == boolean.class
                        && method(character, "isResting").getReturnType() == boolean.class
                        && method(gameTime, "getDeltaMinutesPerDay").getReturnType() == float.class
                        && method(sandbox, "getStatsDecreaseMultiplier").getReturnType() == double.class
                        && globals.getField("fatigueIncrease").getType() == double.class
                        && trait.getField("NEEDS_LESS_SLEEP").getType() == trait
                        && trait.getField("NEEDS_MORE_SLEEP").getType() == trait,
                "companion natural-fatigue contract changed");
        require(method(stats, "getNicotineStress").getReturnType() == float.class
                        && characterStat.getField("STRESS").getType() == characterStat
                        && characterStat.getField("NICOTINE_WITHDRAWAL").getType() == characterStat
                        && Modifier.isStatic(systemDisabler.getField("doCharacterStats").getModifiers())
                        && systemDisabler.getField("doCharacterStats").getType() == boolean.class,
                "native interior-state probe signatures changed");
        require(method(isoObject, "hasFluid").getReturnType() == boolean.class
                        && method(isoObject, "getFluidAmount").getReturnType() == float.class
                        && method(isoObject, "isTaintedWater").getReturnType() == boolean.class,
                "IsoObject water-source signatures changed");
        require(method(fluidContainer, "isFilledWithCleanWater").getReturnType() == boolean.class
                        && method(fluidContainer, "isPoisonous").getReturnType() == boolean.class
                        && method(fluidContainer, "isTainted").getReturnType() == boolean.class
                        && method(fluidContainer, "canPlayerEmpty").getReturnType() == boolean.class,
                "FluidContainer clean-water safety signatures changed");
        // An assisted pair replaces a route with its already checked straight lane.
        Class<?> route = Class.forName("zombie.pathfind.Path");
        require(method(route, "clear").getReturnType() == void.class && method(route, "size").getReturnType() == int.class
                        && method(route, "getNode", int.class).getReturnType() == Class.forName("zombie.pathfind.PathNode")
                        && method(route, "addNode", float.class, float.class, float.class).getReturnType()
                                == Class.forName("zombie.pathfind.PathNode"),
                "a walking route can no longer be replaced by a straight lane");
        require(method(pathBehavior, "pathToLocationF", float.class, float.class,
                float.class).getReturnType() == void.class, "pathToLocationF signature changed");
        require(method(pathBehavior, "isTargetLocation", float.class, float.class,
                float.class).getReturnType() == boolean.class, "isTargetLocation signature changed");
        require(method(pathBehavior, "shouldBeMoving").getReturnType() == boolean.class,
                "PathFindBehavior2.shouldBeMoving() signature changed");
        require(method(pathBehavior, "hasStartedMoving").getReturnType() == boolean.class
                        && method(pathBehavior, "isTurningToObstacle").getReturnType() == boolean.class
                        && method(pathBehavior, "isMovingUsingPathFind").getReturnType() == boolean.class
                        && method(pathBehavior, "allowTurnAnimation").getReturnType() == boolean.class
                        && method(pathBehavior, "isStrafing").getReturnType() == boolean.class,
                "PathFindBehavior2 movement telemetry signatures changed");
        require(method(pathBehavior, "pathToNearestTable", kahluaTable).getReturnType() == void.class,
                "PathFindBehavior2.pathToNearestTable(KahluaTable) signature changed");
        require(pathBehavior.getField("pathNextIsSet").getType() == boolean.class
                        && pathBehavior.getField("pathNextX").getType() == float.class
                        && pathBehavior.getField("pathNextY").getType() == float.class,
                "PathFindBehavior2 next-node telemetry fields changed");
        require(method(window, "removeBrokenGlass").getReturnType() == void.class,
                "removeBrokenGlass signature changed");
        require(method(window, "isGlassRemoved").getReturnType() == boolean.class,
                "isGlassRemoved signature changed");
        require(method(movingObject, "isExistInTheWorld").getReturnType() == boolean.class,
                "isExistInTheWorld signature changed");
        require(method(square, "getMovingObjects").getReturnType()
                        == java.util.ArrayList.class,
                "IsoGridSquare moving-object membership signature changed");
        require(method(movingObject, "removeFromSquare").getReturnType() == void.class,
                "removeFromSquare signature changed");
        require(method(movingObject, "removeFromWorld").getReturnType() == void.class,
                "removeFromWorld signature changed");
        require(method(character, "setSceneCulled", boolean.class).getReturnType() == void.class,
                "setSceneCulled(boolean) signature changed");
        require(method(character, "isAddedToModelManager").getReturnType() == boolean.class,
                "isAddedToModelManager() signature changed");
        require(method(character, "hasActiveModel").getReturnType() == boolean.class,
                "hasActiveModel() signature changed");

        for (String component : new String[] {
                "getBodyDamage", "getMoodles", "getXp", "getEmitter", "getVisual" }) {
            require(method(player, component).getReturnType() != void.class,
                    component + " return type changed");
        }
        require(method(player, "update").getReturnType() == void.class,
                "IsoPlayer.update() signature changed");

        require(method(bodyDamage, "setInfected", boolean.class).getReturnType() == void.class,
                "BodyDamage.setInfected(boolean) signature changed");
        require(method(bodyDamage, "setInfectionTime", float.class).getReturnType() == void.class,
                "BodyDamage.setInfectionTime(float) signature changed");
        require(method(bodyDamage, "setInfectionMortalityDuration", float.class).getReturnType() == void.class,
                "BodyDamage.setInfectionMortalityDuration(float) signature changed");
        require(method(bodyDamage, "setOverallBodyHealth", float.class).getReturnType() == void.class,
                "BodyDamage.setOverallBodyHealth(float) signature changed");
        require(method(bodyDamage, "getOverallBodyHealth").getReturnType() == float.class,
                "BodyDamage.getOverallBodyHealth() signature changed");
        require(method(bodyDamage, "ReduceGeneralHealth", float.class).getReturnType() == void.class,
                "BodyDamage.ReduceGeneralHealth(float) signature changed");
        require(method(bodyDamage, "calculateOverallHealth").getReturnType() == void.class,
                "BodyDamage.calculateOverallHealth() signature changed");
        require(method(bodyPart, "SetHealth", float.class).getReturnType() == void.class,
                "BodyPart.SetHealth(float) signature changed");
        require(method(bodyDamage, "getBodyParts").getReturnType() == java.util.ArrayList.class
                        && method(bodyDamage, "getHealth").getReturnType() == float.class
                        && method(bodyDamage, "IsInfected").getReturnType() == boolean.class
                        && method(bodyDamage, "getApparentInfectionLevel").getReturnType() == float.class
                        && method(bodyDamage, "getInfectionTime").getReturnType() == float.class
                        && method(bodyDamage, "getInfectionMortalityDuration").getReturnType() == float.class,
                "BodyDamage bulk assessment inputs changed");
        for (String name : new String[] { "bleeding", "bitten", "isInfectedWound",
                "bandaged", "isBandageDirty", "scratched", "isCut", "deepWounded",
                "haveBullet", "haveGlass", "stitched", "isSplint" }) {
            require(method(bodyPart, name).getReturnType() == boolean.class,
                    "BodyPart." + name + "() signature changed");
        }
        for (String name : new String[] { "getBleedingTime", "getBurnTime",
                "getFractureTime", "getBiteTime", "getScratchTime", "getCutTime",
                "getDeepWoundTime", "getStitchTime", "getSplintFactor" }) {
            require(method(bodyPart, name).getReturnType() == float.class,
                    "BodyPart." + name + "() signature changed");
        }
        require(method(bodyPart, "getType").getReturnType()
                        == Class.forName("zombie.characters.BodyDamage.BodyPartType"),
                "BodyPart.getType() signature changed");
        Class<?> legType = method(bodyPart, "getType").getReturnType();
        require(legType.getField("LowerLeg_L").isEnumConstant()
                        && legType.getField("LowerLeg_R").isEnumConstant()
                        && method(bodyDamage, "getBodyPart", legType).getReturnType() == bodyPart,
                "Native lower leg lookup changed");
        require(method(bodyPart, "SetBitten", boolean.class).getReturnType() == void.class,
                "BodyPart.SetBitten(boolean) signature changed");
        require(method(bodyPart, "setScratched", boolean.class, boolean.class).getReturnType() == void.class,
                "BodyPart.setScratched(boolean,boolean) signature changed");
        // The second argument is forceNoInfection: a false value reaches
        // generateZombieInfection(7). The mod's policy is bites-only
        // transmission, so both the wound path and vitals restore pass true.
        // A signature check cannot prove that meaning -- this only guarantees
        // the operation we rely on to avoid it still exists.
        require(method(bodyPart, "generateZombieInfection", int.class).getReturnType() == void.class,
                "BodyPart.generateZombieInfection(int) signature changed");
        require(method(bodyPart, "setCut", boolean.class).getReturnType() == void.class,
                "BodyPart.setCut(boolean) signature changed");
        require(method(bodyPart, "setWoundInfectionLevel", float.class).getReturnType() == void.class
                        && method(bodyPart, "getWoundInfectionLevel").getReturnType() == float.class,
                "BodyPart wound-infection-level signature changed");
        // Native paired grapple. IsoGameCharacter implements IGrappleableWrapper,
        // so these resolve on a companion; the mod reads the real pair instead
        // of trusting its own record, and yields root motion while it is held.
        require(method(companion, "isBeingGrappled").getReturnType() == boolean.class
                        && method(companion, "isGrappling").getReturnType() == boolean.class
                        && method(companion, "isDraggingCorpse").getReturnType() == boolean.class
                        && companion.getDeclaredMethod("isCompanionCorpseDragActive")
                                .getReturnType() == boolean.class
                        && companion.getDeclaredMethod("isCompanionExclusiveGrappleActive")
                                .getReturnType() == boolean.class,
                "IGrappleable pair-state signature changed");
        require(method(companion, "getGrappledByType").getReturnType() == String.class,
                "IGrappleable.getGrappledByType() signature changed");
        require(method(companion, "isPerformingGrappleGrabAnimation").getReturnType() == boolean.class,
                "IGrappleable.isPerformingGrappleGrabAnimation() signature changed");
        require(method(zombie, "setAttackOutcome", String.class).getReturnType() == void.class
                        && method(zombie, "getAttackOutcome").getReturnType() == String.class,
                "IsoZombie attack-outcome signature changed");
        Field zombieCanSeeTarget = zombie.getDeclaredField("canSeeTarget");
        require(method(bridge, "startZombieAttack", zombie, companion).getReturnType()
                        == String.class
                        && zombieCanSeeTarget.getType() == boolean.class
                        && Modifier.isPrivate(zombieCanSeeTarget.getModifiers())
                        && method(zombie, "isFacingTarget").getReturnType() == boolean.class
                        && method(player, "isZombiesDontAttack").getReturnType() == boolean.class
                        && method(actionContext, "getGroup").getReturnType() == actionGroup
                        && method(actionContext, "setCurrentState", actionState).getReturnType()
                                == void.class
                        && method(actionGroup, "findState", String.class).getReturnType()
                                == actionState
                        && method(square, "isSomethingTo", square).getReturnType()
                                == boolean.class
                        && zombie.getField("vectorToTarget").getType() == vector2
                        && vector2.getField("x").getType() == float.class
                        && vector2.getField("y").getType() == float.class
                        && method(character, "changeState", state).getReturnType() == void.class
                        && method(character, "getStateMachine").getReturnType() == stateMachine
                        && method(stateMachine, "getCurrent").getReturnType() == state
                        && method(zombieAttackState, "instance").getReturnType()
                                == zombieAttackState,
                "native zombie-to-companion attack-state bridge signatures changed");
        require(method(bodyPart, "setBandaged", boolean.class, float.class,
                boolean.class, String.class).getReturnType() == void.class,
                "BodyPart.setBandaged(boolean,float,boolean,String) signature changed");

        // CB-02: SCNativeCompanion classifies an incoming reaction by exact
        // state-class name so it can yield position and facing to the engine.
        // A renamed or removed state would silently turn that classifier into
        // one that matches nothing, handing a reacting companion back to path
        // and manual movement. Resolve every name against the installed game.
        String[] reactionStates = {
            "PlayerHitReactionState", "PlayerHitReactionPVPState",
            "StaggerBackState", "PlayerFallDownState", "PlayerFallingState",
            "PlayerGetUpState", "PlayerOnGroundState", "PlayerSitOnGroundState",
            "BumpedState", "CollideWithWallState",
        };
        for (String reactionState : reactionStates) {
            Class<?> resolved = Class.forName("zombie.ai.states." + reactionState);
            require(state.isAssignableFrom(resolved)
                    && resolved.getSimpleName().equals(reactionState),
                    "native reaction state missing or renamed: " + reactionState);
        }
        // CB-01: postUpdateInternal recomputes canSeeTarget from
        // isTargetVisible() and zeroes targetSeenTime with it, every frame. The
        // per-frame continuation service restores exactly those two, so both
        // must keep the shape the bridge writes through.
        require(zombie.getDeclaredField("canSeeTarget").getType() == boolean.class
                && method(zombie, "setTargetSeenTime", float.class)
                        .getReturnType() == void.class
                && method(zombie, "getTargetSeenTime").getReturnType() == float.class,
                "zombie visibility/target-seen fields used by attack continuation changed");
        require(method(stateMachine, "getSubStateCount").getReturnType() == int.class
                && method(stateMachine, "getSubStateAt", int.class).getReturnType() == state,
                "state-machine sub-state accessors used by the reaction classifier changed");
        // Ranged criticals depend on a steadied aim: updateAimingDelay() decays
        // aimingDelay while aiming, and CombatManager.getAimDelayPenalty
        // subtracts that from crit chance. It is called only from
        // IsoPlayer.updateInternal2, which a companion deliberately omits.
        require(method(character, "updateAimingDelay").getReturnType() == void.class
                && method(character, "getAimingDelay").getReturnType() == float.class
                && method(character, "resetAimingDelay").getReturnType() == void.class,
                "aim-steadying accessors changed shape");

        // The companion drives its own swing/gunshot sound because
        // SwipeStatePlayer.OnAnimEvent_PlaySwingSound -- and the "Always"
        // variant it delegates to -- both return unless the character is the
        // local player. Pin the three calls that reproduction needs.
        require(Class.forName("zombie.CombatManager")
                        .getMethod("getWeapon", character).getReturnType() == handWeapon
                && handWeapon.getMethod("getSoundByID", String.class)
                        .getReturnType() == String.class
                && handWeapon.getMethod("getSwingSound").getReturnType() == String.class
                && method(character, "playSound", String.class).getReturnType() == long.class,
                "weapon swing-sound accessors changed shape");
        require(player.getMethod("playRangedWeaponShootSound", String.class).getReturnType() == long.class
                && character.getMethod("isUnlimitedAmmo").getReturnType() == boolean.class
                && handWeapon.getMethod("getCurrentAmmoCount").getReturnType() == int.class
                && handWeapon.getMethod("haveChamber").getReturnType() == boolean.class
                && handWeapon.getMethod("isRoundChambered").getReturnType() == boolean.class
                && handWeapon.getMethod("isManuallyRemoveSpentRounds").getReturnType() == boolean.class
                && handWeapon.getMethod("getSpentRoundCount").getReturnType() == int.class
                && handWeapon.getMethod("isJammed").getReturnType() == boolean.class,
                "native gunshot sound or spent-round evidence accessors changed shape");

        // The same gap one step later: the flesh noise belongs to the victim's
        // damage code, so a companion's shovel landed with a squish and no
        // shovel. CombatManager reads script HitSound through getZombieHitSound;
        // getImpactSound is a different field with a BaseballBatHit default.
        require(handWeapon.getMethod("getZombieHitSound").getReturnType() == String.class
                && handWeapon.getMethod("isRanged").getReturnType() == boolean.class,
                "weapon impact-sound accessors changed shape");

        // CB-09: the outgoing receipt channel must stay separate from the
        // completed-hit serial, or a consumer can read a failure as a hit.
        // The closed-door path guard rests on two engine facts: the boolean
        // overload's first flag really is LCC_IGNORE_DOORS, and IsoGameCharacter
        // sets that flag for every non-animal, non-zombie character -- which is
        // why the engine plans straight through closed doors in the first place.
        Class<?> polygonalMap = Class.forName("zombie.pathfind.PolygonalMap2");
        require(polygonalMap.getField("LCC_IGNORE_DOORS").getInt(null) == 1
                && polygonalMap.getField("LCC_CLOSE_TO_WALLS").getInt(null) == 2
                && polygonalMap.getMethod("lineClearCollide", float.class, float.class,
                        float.class, float.class, int.class,
                        Class.forName("zombie.iso.IsoMovingObject"),
                        boolean.class, boolean.class).getReturnType() == boolean.class,
                "PolygonalMap2 door-aware line test changed shape");
        require(companion.getMethod("getCompanionAttackAttemptSerial")
                        .getReturnType() == int.class
                && companion.getMethod("getCompanionAttackReceiptSerial")
                        .getReturnType() == int.class
                && companion.getMethod("getCompanionAttackReceiptOutcome")
                        .getReturnType() == String.class
                && companion.getMethod("getCompanionAttackReceiptCause")
                        .getReturnType() == String.class
                && companion.getMethod("getCompanionAttackCollisionSerial")
                        .getReturnType() == int.class,
                "outgoing attack receipt channel changed shape");
        require(declaredMethodInHierarchy(character, "doDeferredMovement")
                        .getReturnType() == void.class
                && method(character, "isBeingGrappled").getReturnType() == boolean.class
                && method(character, "isGrappling").getReturnType() == boolean.class,
                "root-motion and grapple-pair accessors used by the owner view changed");
        Class<?> person = Class.forName("zombie.characters.IsoPlayer", false, companion.getClassLoader());
        require(method(person, "isSeeEveryone").getReturnType() == boolean.class
                && method(person, "setAlphaAndTarget", int.class, float.class).getReturnType() == void.class
                && method(person, "renderShadow", float.class, float.class, float.class).getReturnType() == void.class
                && method(Class.forName("zombie.iso.IsoGridSquare", false, companion.getClassLoader()),
                        "isCouldSee", int.class).getReturnType() == boolean.class,
                "drawing people behind walls changed shape");

        System.out.println("NATIVE_API_SIGNATURE_PASS IsoSurvivor-final=true IsoCompanion=true"
                + " IsoPlayer-NPC-constructor=true AttackType=true room-facing=true"
                + " player-accessors=true descriptor=true direct-native=true removal=true vitals=true interior-stats=true"
                + " needs=true water-source=true emote=true fatal-injury=true deferred-spawn=true"
                + " faction-life=true world-map-rumours=true world-map-streets=true world-map-fishing=true"
                + " readable-speech=true"
                + " reflection-contract=true cleanup-retry=true"
                + " reaction-states=" + reactionStates.length + " movement-owner=true"
                 + " attack-continuation=true outgoing-receipts=true door-guard=true swing-sound=true aim-steadying=true"
                 + " camera-offset=true view-release-refresh=true local-save-id=true window-success=true"
                 + " timed-path=true");
    }
}
