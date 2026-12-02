// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.lang.reflect.Array;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.Map;
import java.util.Set;
import java.util.function.Consumer;
import java.util.zip.CRC32;

import se.krka.kahlua.vm.KahluaTable;

import zombie.characters.IsoPlayer;
import zombie.MainThread;
import zombie.core.Core;
import zombie.characters.SurvivorDesc;
import zombie.characters.SurvivorFactory;
import zombie.iso.IsoCell;
import zombie.iso.IsoChunk;
import zombie.iso.IsoChunkMap;
import zombie.iso.IsoCamera;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoWorld;
import zombie.iso.ChunkSaveWorker;
import zombie.iso.LosUtil;
import zombie.iso.fboRenderChunk.FBORenderChunk;
import zombie.iso.fboRenderChunk.FBORenderCell;
import zombie.iso.fboRenderChunk.FBORenderCutaways;
import zombie.iso.fboRenderChunk.FBORenderLevels;
import zombie.iso.objects.IsoDeadBody;
import zombie.network.GameClient;
import zombie.network.GameServer;
import zombie.radio.ZomboidRadio;
import zombie.savefile.PlayerDB;
import zombie.util.AddCoopPlayer;
import zombie.world.moddata.GlobalModData;

/** Owned companion view lifecycle and guarded private co-op diagnostics. */
public final class SCSplitScreenProbe {
    private static volatile SCNativeCompanion leader;
    private static volatile SCNativeCompanion coldProbe;
    private static final ArrayList<IsoChunk> retainedCorpseChunks = new ArrayList<>();
    private static final ArrayList<SCNativeCompanion> retainedCorpseActors = new ArrayList<>();
    private static IsoChunkMap retainedCorpseOwner;
    private static long primaryRestoreGeneration;
    private static PrimaryViewRestore primaryViewRestore;
    private static String primaryRestoreMode = "B";
    private static String primaryRestoreStatus = "cancelled";
    private static String primaryRestoreReason = "idle";
    private static String lastPrimaryRestoreMode = "B";
    private static int primaryRestoreFrames;
    private static int primaryRestoreLightingChunks;
    private static String secondaryLightingRetirement = "none";
    private static final int PRIMARY_RESTORE_FRAME_LIMIT = 60;
    private static final long LIGHTING_DRAIN_LIMIT_NANOS = 1_000_000_000L;
    private static long lightingDrainMicros, lightingResizeMicros, lightingRestartMicros, primaryCacheMicros;
    private static PromotionLighting promotionLighting;
    private static long promotionDrainMicros, promotionResizeMicros, promotionRestartMicros;
    private static SCLightingSlotRetirement.ResizeTiming promotionResizeTiming;
    private static StockObserverProbe stockObserverProbe;
    private static String stockObserverIssue = "idle";
    private static SCRemoteArrival.Lease remoteArrival;
    private static long remoteArrivalSequence;
    private static String remoteArrivalFailure = "";

    private static final class StockObserverProbe {
        final IsoPlayer actor;
        final IsoPlayer primary;
        final IsoCell cell;
        final AddCoopPlayer loader;
        final IdentityHashMap<IsoPlayer, Integer> protectedSqlIds;
        boolean teardownStarted;

        StockObserverProbe(IsoPlayer actor, IsoPlayer primary, IsoCell cell,
                IdentityHashMap<IsoPlayer, Integer> protectedSqlIds, AddCoopPlayer loader) {
            this.actor = actor;
            this.primary = primary;
            this.cell = cell;
            this.loader = loader;
            this.protectedSqlIds = protectedSqlIds;
        }
    }

    private static final class PrimaryViewRestore {
        final IsoPlayer primary;
        final IsoWorld world;
        final IsoCell cell;
        final long generation;
        final String mode;
        final int releaseFrame;
        final IsoChunkMap secondaryMap;
        final SecondaryLightingRelease lightingRelease;
        SCLightingWorkerPause.Request lightingDrain;
        long drainStartedAt;
        String drainCancellation;

        PrimaryViewRestore(IsoPlayer primary, IsoCell cell, long generation, String mode,
                SecondaryLightingRelease lightingRelease) {
            this.primary = primary;
            this.world = IsoWorld.instance;
            this.cell = cell;
            this.generation = generation;
            this.mode = mode;
            this.releaseFrame = IsoCamera.frameState.frameCount;
            this.secondaryMap = lightingRelease == null || cell == null ? null : cell.getChunkMap(1);
            this.lightingRelease = lightingRelease;
        }
    }

    private static final class PromotionLighting {
        final SCNativeCompanion actor;
        final int slotId;
        final IsoWorld world = IsoWorld.instance;
        final IsoCell cell = world.getCell();
        final IsoChunkMap primaryMap = cell.getChunkMap(0);
        final IsoChunkMap secondaryMap = cell.getChunkMap(1);
        final IsoPlayer primary = IsoPlayer.players[0];
        final int primarySqlId = primary.sqlId;
        final int gridWidth = IsoChunkMap.chunkGridWidth;
        final long startedAt = System.nanoTime();
        SCLightingWorkerPause.Request drain;
        String status = "waiting";
        String cancellation;

        PromotionLighting(SCNativeCompanion actor, int slotId) {
            this.actor = actor;
            this.slotId = slotId;
        }

        boolean matches(SCNativeCompanion candidate, int slot) {
            return actor == candidate && slotId == slot;
        }

        boolean sameWorld() {
            return IsoWorld.instance == world && world.getCell() == cell;
        }

        boolean sameLayout() {
            return sameWorld() && promotionLayoutBlocker(actor, slotId) == null
                    && IsoPlayer.players[0] == primary && IsoPlayer.getInstance() == primary
                    && primary.sqlId == primarySqlId && IsoChunkMap.chunkGridWidth == gridWidth
                    && cell.getChunkMap(0) == primaryMap && cell.getChunkMap(1) == secondaryMap;
        }
    }

    private static final class SecondaryLightingRelease {
        final int originX;
        final int originY;

        SecondaryLightingRelease(IsoChunkMap map) {
            if (map == null || map.playerId != 1 || map.ignore) {
                throw new IllegalStateException("active owned secondary lighting map is unavailable");
            }
            originX = map.getWorldXMin();
            originY = map.getWorldYMin();
        }

        SecondaryLightingRelease(int originX, int originY) {
            this.originX = originX;
            this.originY = originY;
        }
    }

    private static final class CorpseChunkSnapshot {
        final IsoChunk chunk;
        final int wx;
        final int wy;
        final byte[] bytes;

        CorpseChunkSnapshot(IsoChunk chunk, byte[] bytes) {
            this.chunk = chunk;
            this.wx = chunk.wx;
            this.wy = chunk.wy;
            this.bytes = bytes;
        }
    }

    private SCSplitScreenProbe() {}

    /** Read-only counters for the disposable W09 cost probe. */
    public static long monotonicNanos() { return System.nanoTime(); }

    public static long heapUsedBytes() {
        Runtime runtime = Runtime.getRuntime();
        return runtime.totalMemory() - runtime.freeMemory();
    }

    public static int loadedChunkCount(int slot) {
        IsoWorld world = IsoWorld.instance;
        IsoCell cell = world == null ? null : world.getCell();
        IsoChunkMap map = cell == null || slot < 0 || slot > 1
                ? null : cell.getChunkMap(slot);
        if (map == null || map.getChunks() == null) return -1;
        int count = 0;
        for (Object chunk : map.getChunks()) if (chunk != null) count++;
        return count;
    }

    public static int pendingCoopCount() {
        IsoWorld world = IsoWorld.instance;
        return world == null || world.addCoopPlayers == null
                ? -1 : world.addCoopPlayers.size();
    }

    public static int nativeZombieCount() {
        IsoWorld world = IsoWorld.instance;
        IsoCell cell = world == null ? null : world.getCell();
        return cell == null || cell.getZombieList() == null
                ? -1 : cell.getZombieList().size();
    }

    public static boolean isLeader(IsoPlayer candidate) {
        return candidate != null && candidate == leader;
    }

    /** Distinguish the hidden map loader from a registered expedition member. */
    public static boolean isColdProbe(IsoPlayer candidate) {
        return candidate != null && candidate == coldProbe && candidate == leader;
    }

    /** Persist the temporary row at the exact pre-handoff crash boundary. */
    public static int saveColdProbeSlotForTest() {
        SCNativeCompanion temporary = coldProbe;
        IsoPlayer[] slots = IsoPlayer.players;
        if (temporary == null || leader != temporary || slots == null
                || slots.length != 4 || slots[0] == null
                || slots[1] != temporary || IsoPlayer.numPlayers != 2
                || temporary.getCurrentSquare() == null
                || temporary.sqlId < 2 || temporary.sqlId == slots[0].sqlId) {
            throw new IllegalStateException("cold loader is not ready for the save boundary");
        }
        PlayerDB db = PlayerDB.getInstance();
        if (db == null) {
            throw new IllegalStateException("native local-player database is unavailable");
        }
        db.saveLocalPlayersForce();
        return temporary.sqlId;
    }

    /** Flush LF's global ModData without also saving the native player row. */
    public static boolean saveGlobalModDataAfterHandoffForTest() {
        SCNativeCompanion current = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        if (current == null || current == coldProbe || coldProbe != null
                || slots == null || slots.length != 4
                || slots[0] == null || slots[1] != current
                || IsoPlayer.numPlayers != 2 || current.sqlId < 2) {
            throw new IllegalStateException("restored leader is not ready for LF-first save");
        }
        GlobalModData store = GlobalModData.instance;
        if (store == null) {
            throw new IllegalStateException("native global ModData store is unavailable");
        }
        try {
            store.save();
        } catch (IOException failure) {
            throw new IllegalStateException("native global ModData save failed", failure);
        }
        return true;
    }

    /** Lua-visible read of the native slot identity; Kahlua hides Java fields. */
    public static int leaderSqlId() {
        SCNativeCompanion current = leader;
        return current != null && SCBridge.isCompanion(current)
                && IsoPlayer.players != null && IsoPlayer.players[1] == current
                ? current.sqlId : -1;
    }

    public static boolean isLeaderRadioTextContextActive() {
        return leader != null && leader.isCompanionRadioTextContextActive()
                && IsoPlayer.players != null && IsoPlayer.players[1] == leader;
    }

    /** Private proof: pass one transmission through native radio text dispatch. */
    public static void sendTestRadioWithLeaderText(int x, int y, int channel,
            String text, String guid, String codes, float red, float green,
            float blue, int range, boolean television) {
        SCNativeCompanion current = leader;
        if (!acceptsCurrentLayout(IsoPlayer.players)
                || current.isDead() || current.getCurrentSquare() == null
                || text == null || text.isEmpty() || range <= 0) {
            throw new IllegalStateException("native companion radio text probe is unavailable");
        }
        current.beginCompanionRadioTextContext();
        try {
            ZomboidRadio.getInstance().SendTransmission(x, y, channel,
                    text, guid, codes, red, green, blue, range, television);
        } finally {
            current.endCompanionRadioTextContext();
        }
    }

    static boolean acceptsCurrentLayout(IsoPlayer[] slots) {
        SCNativeCompanion current = leader;
        return current != null && slots != null && slots.length == 4
                && IsoPlayer.numPlayers == 2 && slots[0] != null
                && (slots[1] == null || slots[1] == current)
                && slots[2] == null && slots[3] == null
                && current.getPlayerNum() == 1
                && (IsoPlayer.getInstance() == slots[0]
                    || IsoPlayer.getInstance() == current);
    }

    /** Only the explicitly tracked private comparator may use a plain slot 1. */
    static boolean acceptsDebugStockObserverLayout(IsoPlayer[] slots) {
        StockObserverProbe probe = stockObserverProbe;
        IsoWorld world = IsoWorld.instance;
        if (!Core.debug || Thread.currentThread() != MainThread.mainThread || probe == null
                || probe.teardownStarted || leader != null || coldProbe != null
                || slots == null || slots != IsoPlayer.players || slots.length != 4
                || IsoPlayer.numPlayers != 2 || slots[0] != probe.primary
                || slots[2] != null || slots[3] != null || probe.primary.getPlayerNum() != 0
                || probe.actor.getClass() != IsoPlayer.class || probe.actor.getPlayerNum() != 1
                || world == null || world.getCell() != probe.cell || world.addCoopPlayers == null
                || (IsoPlayer.getInstance() != probe.primary && IsoPlayer.getInstance() != probe.actor)) {
            return false;
        }
        boolean joining = world.addCoopPlayers.size() == 1
                && world.addCoopPlayers.get(0) == probe.loader;
        return slots[1] == null ? joining : slots[1] == probe.actor
                && (world.addCoopPlayers.isEmpty() || joining);
    }

    static boolean isDebugStockObserver(IsoPlayer candidate) {
        StockObserverProbe probe = stockObserverProbe;
        return candidate != null && probe != null && candidate == probe.actor
                && acceptsDebugStockObserverLayout(IsoPlayer.players);
    }

    public static SCNativeCompanion promote(SCNativeCompanion actor) {
        return promote(actor, -1);
    }

    /** Expected load-time refusals can be checked without throwing across Lua. */
    public static String promotionBlocker(SCNativeCompanion actor, int savedSlotSqlId) {
        if (lightingTransitionPending()) return "companion_promotion_lighting_pending";
        return promotionLayoutBlocker(actor, savedSlotSqlId);
    }

    private static String promotionLayoutBlocker(SCNativeCompanion actor, int savedSlotSqlId) {
        if (actor == null || !SCBridge.isCompanion(actor) || !actor.isBridgeHealthy() || actor.isDead()) {
            return "companion_promotion_leader_unavailable";
        }
        IsoPlayer[] slots = IsoPlayer.players;
        if (slots == null || slots.length != 4 || slots[0] == null) {
            return "companion_promotion_primary_unavailable";
        }
        if (leader != null || slots[1] != null || slots[2] != null || slots[3] != null)
            return "companion_promotion_view_in_use";
        if (IsoPlayer.numPlayers != 1) return "companion_promotion_player_count";
        if (actor.getPlayerNum() != SCNativeCompanion.RESERVED_NON_LOCAL_PLAYER_INDEX) {
            return "companion_promotion_actor_index";
        }
        if (savedSlotSqlId != -1 && savedSlotSqlId < 2) return "companion_promotion_invalid_slot";
        if (savedSlotSqlId == slots[0].sqlId || actor.sqlId == slots[0].sqlId) {
            return "companion_promotion_primary_identity";
        }
        if (savedSlotSqlId >= 2 && actor.sqlId != -1 && actor.sqlId != savedSlotSqlId) {
            return "companion_promotion_saved_identity";
        }
        IsoWorld world = IsoWorld.instance;
        if (world == null || world.getCell() == null || world.addCoopPlayers == null
                || actor.getCurrentSquare() == null) return "companion_promotion_world_loading";
        return world.addCoopPlayers.isEmpty() ? null : "companion_promotion_view_in_use";
    }

    private static boolean promotionOwnsLighting() {
        return promotionLighting != null && promotionLighting.drain != null && promotionLighting.sameWorld();
    }

    /** A cold loader can retry without classifying a temporarily draining worker as failed. */
    public static boolean lightingTransitionPending() {
        return retirementOwnsLighting() || promotionOwnsLighting();
    }

    /** Prepare only an empty slot 1; Lua has not yet published a mission or claimed the view. */
    public static String requestPromotionLighting(SCNativeCompanion actor, int slotId) {
        if (Thread.currentThread() != MainThread.mainThread) return "companion_promotion_wrong_thread";
        if (primaryViewRestore != null && sameRestoreWorld(primaryViewRestore))
            return "companion_promotion_lighting_pending";
        if (promotionLighting != null && promotionLighting.sameWorld()) {
            if (!promotionLighting.matches(actor, slotId)) return "companion_promotion_view_in_use";
            return pollPromotionLighting(actor, slotId);
        }
        String issue = promotionLayoutBlocker(actor, slotId);
        if (issue != null) return issue;
        PromotionLighting pending = new PromotionLighting(actor, slotId);
        promotionLighting = pending;
        promotionDrainMicros = promotionResizeMicros = promotionRestartMicros = 0;
        promotionResizeTiming = new SCLightingSlotRetirement.ResizeTiming();
        try {
            pending.drain = SCLightingSlotRetirement.beginDrain();
            if (pending.drain == null) pending.status = "ready";
            return pollPromotionLighting(actor, slotId);
        } catch (RuntimeException | LinkageError failure) {
            return failPromotionLighting(pending, failure);
        }
    }

    public static String pollPromotionLighting(SCNativeCompanion actor, int slotId) {
        if (Thread.currentThread() != MainThread.mainThread) return "companion_promotion_wrong_thread";
        PromotionLighting pending = promotionLighting;
        if (pending == null || !pending.matches(actor, slotId)) return "companion_promotion_lighting_cancelled";
        if (!pending.sameWorld()) {
            // The old worker belongs to engine world teardown.
            promotionLighting = null;
            return "companion_promotion_lighting_cancelled";
        }
        if (pending.drain == null) {
            if ("ready".equals(pending.status) && !pending.sameLayout())
                pending.status = "companion_promotion_lighting_cancelled";
            return pending.status;
        }
        try {
            if (pending.cancellation == null) {
                try {
                    if (!pending.sameLayout()) pending.cancellation = "companion_promotion_lighting_cancelled";
                } catch (RuntimeException | LinkageError failure) {
                    pending.cancellation = "companion_promotion_lighting_failed";
                }
            }
            promotionDrainMicros = elapsedMicros(pending.startedAt);
            if (pending.drain.waiting()) {
                if (pending.cancellation == null
                        && System.nanoTime() - pending.startedAt >= LIGHTING_DRAIN_LIMIT_NANOS)
                    pending.cancellation = "companion_promotion_lighting_timeout";
                return "waiting";
            }
            try {
                if (pending.cancellation == null) {
                    long resizeAt = System.nanoTime();
                    try {
                        SCLightingSlotRetirement.prepareDrained(pending.cell, pending.drain, promotionResizeTiming);
                    } finally {
                        promotionResizeMicros = elapsedMicros(resizeAt);
                    }
                }
            } finally {
                long restartAt = System.nanoTime();
                try {
                    pending.drain.close();
                } finally {
                    promotionRestartMicros = elapsedMicros(restartAt);
                    pending.drain = null;
                }
            }
            pending.status = pending.cancellation == null ? "ready" : pending.cancellation;
            System.out.println("[LivingFellowsBridge] companion view lighting " + pending.status
                    + promotionLightingTimings());
            return pending.status;
        } catch (RuntimeException | LinkageError failure) {
            return failPromotionLighting(pending, failure);
        }
    }

    private static String failPromotionLighting(PromotionLighting pending, Throwable failure) {
        pending.drain = null;
        pending.status = "companion_promotion_lighting_failed";
        System.err.println("[LivingFellowsBridge] companion view lighting failed: " + failure
                + promotionLightingTimings());
        return pending.status;
    }

    public static String cancelPromotionLighting(SCNativeCompanion actor, int slotId) {
        PromotionLighting pending = promotionLighting;
        if (pending == null || !pending.matches(actor, slotId)) return "cancelled";
        if (pending.drain == null || !pending.sameWorld()) {
            promotionLighting = null;
            return "cancelled";
        }
        pending.cancellation = "companion_promotion_lighting_cancelled";
        String result = pollPromotionLighting(actor, slotId);
        if (!"waiting".equals(result) && promotionLighting == pending && pending.drain == null)
            promotionLighting = null;
        return result;
    }

    private static boolean consumePreparedLighting(SCNativeCompanion actor, int slotId) {
        PromotionLighting pending = promotionLighting;
        promotionLighting = null;
        return pending != null && pending.matches(actor, slotId)
                && "ready".equals(pending.status) && pending.sameLayout();
    }

    private static void prepareUnstagedLighting(IsoCell cell) {
        if (lightingTransitionPending()) throw new IllegalStateException("companion_promotion_lighting_pending");
        promotionLighting = null;
        SCLightingSlotRetirement.prepare(cell);
    }

    /** Reuse only a slot identity retained from a prior LF-owned view. */
    public static SCNativeCompanion promote(SCNativeCompanion actor, int savedSlotSqlId) {
        return promoteOwned(actor, savedSlotSqlId, false);
    }

    public static SCNativeCompanion promotePrepared(SCNativeCompanion actor, int savedSlotSqlId) {
        return promoteOwned(actor, savedSlotSqlId, true);
    }

    private static SCNativeCompanion promoteOwned(SCNativeCompanion actor, int savedSlotSqlId,
            boolean requirePreparation) {
        String blocker = promotionBlocker(actor, savedSlotSqlId);
        if (blocker != null) throw new IllegalStateException(blocker);
        IsoPlayer original = IsoPlayer.players[0];
        IsoWorld world = IsoWorld.instance;
        int previousSqlId = actor.sqlId;
        boolean prepared = consumePreparedLighting(actor, savedSlotSqlId);
        if (!prepared && requirePreparation)
            throw new IllegalStateException("companion_promotion_lighting_cancelled");
        try {
            if (!prepared) prepareUnstagedLighting(world.getCell());
            cancelPrimaryViewRestore("new_view");
            if (savedSlotSqlId >= 2 && actor.sqlId == -1) {
                actor.sqlId = savedSlotSqlId;
            }
            leader = actor;
            actor.markCoopLeaderForProbe();
            IsoPlayer.numPlayers = 2;
            world.addCoopPlayers.add(new AddCoopPlayer(actor, false));
            IsoPlayer.setInstance(original);
            return actor;
        } catch (RuntimeException | LinkageError failure) {
            IsoPlayer.numPlayers = 1;
            actor.sqlId = previousSqlId;
            actor.unmarkCoopLeaderForProbe();
            leader = null;
            IsoPlayer.setInstance(original);
            throw failure;
        }
    }

    /** Finish a joined trip with a durable identity for the next expedition. */
    public static int persistJoinedLeaderSlotForReuse() {
        if (remoteArrival != null && remoteArrival.acknowledged()) {
            throw remoteArrivalRefusal("acknowledged remote arrival must finish its owned teardown");
        }
        String issue = joinedReleaseIssue();
        if (issue != null) throw new IllegalStateException(issue);
        return persistJoinedSlot();
    }

    public static int persistCampLeaderSlotForReuse(KahluaTable roster, int x, int y, int z) {
        String issue = campReleaseIssue(roster, x, y, z);
        if (issue != null) throw new IllegalStateException(issue);
        return persistJoinedSlot();
    }

    private static int persistJoinedSlot() {
        SCNativeCompanion current = leader;
        IsoPlayer primary = IsoPlayer.players[0];
        if (current.sqlId == primary.sqlId) {
            throw new IllegalStateException("companion save identity overlaps the primary player");
        }
        PlayerDB db = PlayerDB.getInstance();
        if (db == null) {
            throw new IllegalStateException("native local-player database is unavailable");
        }
        db.saveLocalPlayersForce();
        if (current.sqlId < 2 || current.sqlId == primary.sqlId) {
            throw new IllegalStateException("native save did not retain a companion slot ID");
        }
        return current.sqlId;
    }

    /** Save the terminal slot while it still belongs to the dead actor. */
    public static int persistDeadLeaderSlotForReuse() {
        SCNativeCompanion current = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        if (current == null || !current.isDead() || primary == null
                || slots[1] != current || IsoPlayer.numPlayers != 2
                || slots[2] != null || slots[3] != null
                || current.sqlId == primary.sqlId) {
            throw new IllegalStateException("dead companion slot is not ready for save");
        }
        PlayerDB db = PlayerDB.getInstance();
        if (db == null) {
            throw new IllegalStateException("native local-player database is unavailable");
        }
        db.saveLocalPlayersForce();
        if (current.sqlId < 2 || current.sqlId == primary.sqlId) {
            throw new IllegalStateException("dead companion save did not retain a slot ID");
        }
        return current.sqlId;
    }

    /** Repoint the already loaded second local view at a surviving team member. */
    public static SCNativeCompanion handoff(SCNativeCompanion successor) {
        SCNativeCompanion previous = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        if (previous == null || !previous.isDead() || successor == null
                || successor == previous || !SCBridge.isCompanion(successor)
                || !successor.isBridgeHealthy() || successor.isDead()
                || successor.getCurrentSquare() == null || primary == null
                || IsoPlayer.numPlayers != 2
                || (slots[1] != previous && slots[1] != null)
                || slots[2] != null || slots[3] != null) {
            throw new IllegalStateException("local companion view is not ready for handoff");
        }
        // PlayerDB saves every occupied local slot. A fresh companion normally
        // has sqlId -1, so handing slot 1 to it would allocate one more local
        // player row at the next save. Reuse the existing slot-1 row when the
        // successor has no row of its own. Never let either actor inherit the
        // primary player's save identity.
        if ((previous.sqlId != -1 && previous.sqlId == primary.sqlId)
                || (successor.sqlId != -1 && successor.sqlId == primary.sqlId)) {
            throw new IllegalStateException("companion save identity overlaps the primary player");
        }
        if (successor.sqlId == -1 && previous.sqlId >= 2) {
            successor.sqlId = previous.sqlId;
        }
        previous.unmarkCoopLeaderForProbe();
        successor.markCoopLeaderForProbe();
        leader = successor;
        slots[1] = successor;
        IsoPlayer.setInstance(primary);
        return successor;
    }

    /** Keep the watched area loaded when a living base leader must retreat. */
    public static SCNativeCompanion handoffLiving(SCNativeCompanion successor) {
        SCNativeCompanion previous = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        if (previous == null || previous.isDead() || successor == null
                || successor == previous || !SCBridge.isCompanion(successor)
                || !successor.isBridgeHealthy() || successor.isDead()
                || successor.getCurrentSquare() == null || primary == null
                || IsoPlayer.numPlayers != 2 || slots[1] != previous
                || slots[2] != null || slots[3] != null
                || previous.getZ() != successor.getZ()
                || Math.abs(previous.getX() - successor.getX()) > 16.0f
                || Math.abs(previous.getY() - successor.getY()) > 16.0f
                || (previous.sqlId != -1 && previous.sqlId == primary.sqlId)
                || (successor.sqlId != -1 && successor.sqlId == primary.sqlId)
                || (successor.sqlId >= 2 && successor.sqlId != previous.sqlId)) {
            throw new IllegalStateException("living companion view handoff is unavailable");
        }
        // LF persists the former leader as a companion. Only slot 1 may retain
        // the game's local-player row; otherwise a later native save can grow
        // duplicate local rows when this view changes hands repeatedly.
        int slotSqlId = previous.sqlId;
        previous.unmarkCoopLeaderForProbe();
        previous.sqlId = -1;
        successor.sqlId = slotSqlId;
        successor.markCoopLeaderForProbe();
        leader = successor;
        slots[1] = successor;
        IsoPlayer.setInstance(primary);
        return successor;
    }

    /** Replace the temporary remote loader with the exact restored LF actor. */
    public static boolean replaceColdProbeWithRestoredLeader(
            SCNativeCompanion restored, int savedSlotSqlId) {
        SCNativeCompanion temporary = coldProbe;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        if (temporary == null || leader != temporary || restored == null
                || restored == temporary || !SCBridge.isCompanion(restored)
                || !restored.isBridgeHealthy() || restored.isDead()
                || restored.getCurrentSquare() == null || primary == null
                || IsoPlayer.numPlayers != 2 || slots[1] != temporary
                || slots[2] != null || slots[3] != null
                || Math.abs(restored.getX() - temporary.getX()) > 16.0f
                || Math.abs(restored.getY() - temporary.getY()) > 16.0f
                || restored.getZ() != temporary.getZ()
                || savedSlotSqlId < -1
                || savedSlotSqlId == primary.sqlId
                || (savedSlotSqlId >= 2 && restored.sqlId != -1
                    && restored.sqlId != savedSlotSqlId)
                || restored.sqlId == primary.sqlId
                || temporary.sqlId == primary.sqlId) {
            throw new IllegalStateException("restored leader cannot take the cold co-op view");
        }
        if (restored.sqlId == -1) {
            if (savedSlotSqlId >= 2) restored.sqlId = savedSlotSqlId;
            else if (temporary.sqlId >= 2) restored.sqlId = temporary.sqlId;
        }
        temporary.unmarkCoopLeaderForProbe();
        restored.markCoopLeaderForProbe();
        slots[1] = restored;
        leader = restored;
        IsoPlayer.setInstance(primary);
        if (!SCBridge.disposeColdProbeActor(temporary)) {
            throw new IllegalStateException("cold co-op actor cleanup is pending: "
                    + SCBridge.getLastFailure());
        }
        coldProbe = null;
        if (restored.sqlId == -1) {
            PlayerDB db = PlayerDB.getInstance();
            if (db == null) {
                throw new IllegalStateException("native local-player database is unavailable");
            }
            db.saveLocalPlayersForce();
            if (restored.sqlId < 2) {
                throw new IllegalStateException("native save did not assign the restored leader an SQL ID");
            }
        }
        return true;
    }

    /** Keep a bounded native corpse chunk alive through ordinary map shifts. */
    public static boolean stageDeadCorpseChunk(SCNativeCompanion actor) {
        if (actor == null || !actor.isDead() || !actor.isCorpseReady()
                || leader == null || IsoPlayer.numPlayers != 2) {
            throw new IllegalStateException("dead companion corpse is not ready for chunk save");
        }
        // The engine may reanimate and detach this exact corpse after the
        // chunk is retained. Its native outcome is still owned by that chunk.
        if (retainedCorpseActors.contains(actor)) return true;
        IsoDeadBody body = actor.getCompanionCorpse();
        IsoGridSquare square = body == null ? null : body.getSquare();
        IsoChunk chunk = square == null ? null : square.getChunk();
        if (chunk == null || !square.getStaticMovingObjects().contains(body)) {
            throw new IllegalStateException("native corpse is not on a loaded square");
        }
        if (retainedCorpseChunks.contains(chunk)) {
            retainedCorpseActors.add(actor);
            return true;
        }
        if (retainedCorpseChunks.size() >= 8) {
            throw new IllegalStateException("corpse chunk retention limit reached");
        }
        IsoWorld world = IsoWorld.instance;
        IsoCell cell = world == null ? null : world.getCell();
        if (cell == null || IsoChunkMap.SharedChunks.get((chunk.wx << 16) + chunk.wy) != chunk) {
            throw new IllegalStateException("corpse chunk is not shared by the live world");
        }
        if (retainedCorpseOwner == null) retainedCorpseOwner = new IsoChunkMap(cell);
        chunk.refs.add(retainedCorpseOwner);
        retainedCorpseChunks.add(chunk);
        retainedCorpseActors.add(actor);
        return true;
    }

    public static int retainedCorpseChunkCount() { return retainedCorpseChunks.size(); }

    /** Primary succession shares the same bounded native corpse save owner. */
    static void retainPrimaryCorpse(IsoDeadBody body) throws IOException {
        IsoGridSquare square = body == null ? null : body.getSquare();
        IsoChunk chunk = square == null ? null : square.getChunk();
        if (chunk == null || !square.getStaticMovingObjects().contains(body))
            throw new IllegalStateException("primary corpse is not on its native square");
        if (retainedCorpseChunks.contains(chunk)) return;
        releaseRetainedCorpseChunks(true);
        if (retainedCorpseChunks.size() >= 8) throw new IllegalStateException("corpse chunk retention limit reached");
        IsoCell cell = IsoWorld.instance == null ? null : IsoWorld.instance.getCell();
        if (cell == null || IsoChunkMap.SharedChunks.get((chunk.wx << 16) + chunk.wy) != chunk)
            throw new IllegalStateException("primary corpse chunk is not shared by the live world");
        if (retainedCorpseOwner == null) retainedCorpseOwner = new IsoChunkMap(cell);
        chunk.refs.add(retainedCorpseOwner);
        retainedCorpseChunks.add(chunk);
    }

    /** Write the latest native chunk at the game's save boundary. */
    public static boolean saveRetainedCorpseChunksNow() {
        ArrayList<IsoChunk> chunks = new ArrayList<>();
        ArrayList<CorpseChunkSnapshot> snapshots = new ArrayList<>();
        try {
            for (IsoChunk chunk : retainedCorpseChunks) {
                int key = (chunk.wx << 16) + chunk.wy;
                if (!chunk.refs.contains(retainedCorpseOwner)
                        || IsoChunkMap.SharedChunks.get(key) != chunk) {
                    throw new IllegalStateException("retained corpse chunk changed identity");
                }
                ByteBuffer buffer = chunk.Save(ByteBuffer.allocate(65536),
                        new CRC32(), false);
                snapshots.add(new CorpseChunkSnapshot(chunk,
                        Arrays.copyOf(buffer.array(), buffer.position())));
                chunks.add(chunk);
            }
            if (!chunks.isEmpty()) ChunkSaveWorker.instance.SaveNow(chunks);
            for (CorpseChunkSnapshot snapshot : snapshots) {
                ByteBuffer buffer = ByteBuffer.wrap(snapshot.bytes);
                buffer.position(snapshot.bytes.length);
                IsoChunk.SafeWrite(snapshot.wx, snapshot.wy, buffer);
            }
            return true;
        } catch (IOException failure) {
            throw new IllegalStateException("native corpse chunk save failed", failure);
        }
    }

    /** Save chunks whose final real view has gone; defer chunks still viewed. */
    private static void releaseRetainedCorpseChunks(boolean deferShared) throws IOException {
        ArrayList<IsoChunk> queued = new ArrayList<>();
        ArrayList<CorpseChunkSnapshot> snapshots = new ArrayList<>();
        ArrayList<IsoChunk> deferred = new ArrayList<>();
        for (IsoChunk chunk : retainedCorpseChunks) {
            if (!chunk.refs.contains(retainedCorpseOwner)) {
                throw new IllegalStateException("retained corpse chunk lost its owner");
            }
            if (chunk.refs.size() != 1) {
                if (deferShared) {
                    deferred.add(chunk);
                    continue;
                }
                throw new IllegalStateException("native player map still owns corpse chunk");
            }
            ByteBuffer buffer = chunk.Save(ByteBuffer.allocate(65536), new CRC32(), false);
            snapshots.add(new CorpseChunkSnapshot(chunk,
                    Arrays.copyOf(buffer.array(), buffer.position())));
        }
        for (IsoChunk chunk : retainedCorpseChunks) {
            if (deferred.contains(chunk)) continue;
            chunk.refs.remove(retainedCorpseOwner);
            if (!chunk.refs.isEmpty()) {
                throw new IllegalStateException("retained corpse chunk gained a view during release");
            }
            int key = (chunk.wx << 16) + chunk.wy;
            if (IsoChunkMap.SharedChunks.get(key) != chunk) {
                throw new IllegalStateException("retained corpse chunk changed identity");
            }
            IsoChunkMap.SharedChunks.remove(key);
            chunk.removeFromWorld();
            ChunkSaveWorker.instance.Add(chunk);
            queued.add(chunk);
        }
        if (!queued.isEmpty()) ChunkSaveWorker.instance.SaveNow(queued);
        for (CorpseChunkSnapshot snapshot : snapshots) {
            ByteBuffer buffer = ByteBuffer.wrap(snapshot.bytes);
            buffer.position(snapshot.bytes.length);
            IsoChunk.SafeWrite(snapshot.wx, snapshot.wy, buffer);
        }
        retainedCorpseChunks.clear();
        retainedCorpseChunks.addAll(deferred);
        if (retainedCorpseChunks.isEmpty()) {
            retainedCorpseActors.clear();
            retainedCorpseOwner = null;
        }
    }

    /** Called after ordinary slot-0 world teardown has released its map. */
    public static boolean finalizeCorpseChunksAfterWorldExit() {
        if (leader != null || remoteArrival != null || SCBridge.getOwnedCount() != 0) {
            throw new IllegalStateException("native world teardown still owns companion actors or an arrival lease");
        }
        try {
            releaseRetainedCorpseChunks(false);
            SCVehicleSaveBarrier.clearAfterWorldExit();
            return true;
        } catch (IOException failure) {
            throw new IllegalStateException("native corpse chunk restore failed", failure);
        }
    }

    /** Close only the owned second view after every mission member has died. */
    public static boolean releaseDeadLeader() {
        SCNativeCompanion current = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        IsoWorld world = IsoWorld.instance;
        if (current == null || !current.isDead() || primary == null
                || IsoPlayer.numPlayers != 2 || slots[1] != current
                || slots[2] != null || slots[3] != null
                || world == null || world.getCell() == null
                || world.addCoopPlayers == null || !world.addCoopPlayers.isEmpty()) {
            throw new IllegalStateException("dead companion view is not ready for release");
        }
        IsoChunkMap map = world.getCell().getChunkMap(1);
        if (map == null || map.playerId != 1 || retainedCorpseChunks.isEmpty()) {
            throw new IllegalStateException("owned second chunk map is unavailable");
        }
        runDeadArrivalTeardown(current, () -> saveRetainedCorpseChunksNow(), closingArrival -> {
            SecondaryLightingRelease lightingRelease = closingArrival != null
                    && closingArrival.deadTeardownStarted()
                    ? new SecondaryLightingRelease(closingArrival.deadLightingX(), closingArrival.deadLightingY())
                    : new SecondaryLightingRelease(map);
            if (closingArrival != null) {
                closingArrival.beginDeadTeardown(lightingRelease.originX, lightingRelease.originY);
            }
            // Native Unload releases only this map's chunk references, queues
            // unshared chunks for save and clears pending loads and physics state.
            // Ignore late worker completions before invoking it.
            map.ignore = true;
            map.Unload();
            try {
                releaseRetainedCorpseChunks(true);
            } catch (IOException failure) {
                throw new IllegalStateException("native corpse chunk restore failed", failure);
            }
            current.unmarkCoopLeaderForProbe();
            slots[1] = null;
            IsoPlayer.numPlayers = 1;
            IsoPlayer.setInstance(primary);
            leader = null;
            armPrimaryViewRestore(primary, world.getCell(), lightingRelease);
            restoreZoomAfterRelease();
        });
        return true;
    }

    /** Package-only operation seam; production always supplies its native corpse/write teardown. */
    static void runDeadArrivalTeardown(SCNativeCompanion current, Runnable corpseBarrier,
                                      Consumer<SCRemoteArrival.Lease> teardown) {
        SCRemoteArrival.Lease closingArrival = remoteArrival;
        if (closingArrival != null) {
            closingArrival.requireDeadTeardown(current, retainedCorpseActors);
            // Persist every retained corpse, including chunks still held by
            // the primary map, before replacing a prepared living-crew lease.
            corpseBarrier.run();
        }
        teardown.accept(closingArrival);
        if (closingArrival != null) {
            closingArrival.finishDeadTeardown();
            remoteArrival = null;
        }
    }

    /** Main-menu teardown: unload only LF's second map before actor disposal. */
    public static boolean releaseForWorldExit() {
        // Active prepare requests have not installed a native co-op slot.
        // Let engine world teardown own their worker and any empty allocation.
        promotionLighting = null;
        cancelPrimaryViewRestore("world_exit");
        SCRemoteArrival.Lease closingArrival = remoteArrival;
        // A plain stock observer belongs to vanilla full-world teardown. It
        // has no retained LF actor; never carry this debug authority to a reload.
        stockObserverProbe = null;
        stockObserverIssue = "world_exit";
        SCNativeCompanion current = leader;
        if (current == null) {
            if (coldProbe != null) {
                if (!SCBridge.disposeColdProbeActor(coldProbe)) {
                    throw new IllegalStateException("cold co-op actor cleanup is pending: "
                            + SCBridge.getLastFailure());
                }
                coldProbe = null;
            }
            if (closingArrival != null) closingArrival.finishRetirement();
            remoteArrival = null;
            restoreZoomAfterRelease();
            return true;
        }
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        IsoWorld world = IsoWorld.instance;
        if (primary == null || IsoPlayer.numPlayers != 2
                || slots[1] != current || slots[2] != null || slots[3] != null
                || current.sqlId == primary.sqlId || world == null
                || world.getCell() == null || world.addCoopPlayers == null
                || !world.addCoopPlayers.isEmpty()) {
            throw new IllegalStateException("companion view is not ready for world exit");
        }
        IsoChunkMap map = world.getCell().getChunkMap(1);
        if (map == null || map.playerId != 1 || map.ignore) {
            throw new IllegalStateException("owned second chunk map is unavailable");
        }
        // A cold loader must not overwrite the real saved leader's row.
        if (current != coldProbe) {
            PlayerDB db = PlayerDB.getInstance();
            if (db == null) {
                throw new IllegalStateException("native local-player database is unavailable");
            }
            db.saveLocalPlayersForce();
            if (current.sqlId < 2 || current.sqlId == primary.sqlId) {
                throw new IllegalStateException("companion save did not retain a slot ID");
            }
        }
        map.ignore = true;
        map.Unload();
        try {
            releaseRetainedCorpseChunks(true);
        } catch (IOException failure) {
            throw new IllegalStateException("native corpse chunk restore failed", failure);
        }
        current.unmarkCoopLeaderForProbe();
        slots[1] = null;
        IsoPlayer.numPlayers = 1;
        IsoPlayer.setInstance(primary);
        leader = null;
        if (closingArrival != null) closingArrival.finishRetirement();
        remoteArrival = null;
        restoreZoomAfterRelease();
        if (current == coldProbe) {
            if (!SCBridge.disposeColdProbeActor(current)) {
                throw new IllegalStateException("cold co-op actor cleanup is pending: "
                        + SCBridge.getLastFailure());
            }
            coldProbe = null;
        }
        return true;
    }

    /** A durably retained rescue crew may release a distant view during play. */
    public static boolean releaseHandoverView() {
        if (leader == null && lightingTransitionPending()) return false;
        IsoWorld world=IsoWorld.instance;
        IsoPlayer primary=IsoPlayer.players==null ? null : IsoPlayer.players[0];
        IsoCell cell=world==null ? null : world.getCell();
        IsoChunkMap map=cell==null ? null : cell.getChunkMap(1);
        SecondaryLightingRelease lighting=leader!=null && map!=null ? new SecondaryLightingRelease(map) : null;
        boolean released=releaseForWorldExit();
        if (released && primary!=null && !primary.isDead() && lighting!=null)
            armPrimaryViewRestore(primary,cell,lighting);
        return released;
    }

    /** Flush an active or idle LF descriptor before menu teardown. */
    public static boolean flushGlobalModDataForWorldExit() {
        GlobalModData store = GlobalModData.instance;
        if (store == null) {
            throw new IllegalStateException("native global ModData store is unavailable");
        }
        try {
            store.save();
        } catch (IOException failure) {
            throw new IllegalStateException("native global ModData save failed", failure);
        }
        return true;
    }

    /** Additive API presence; callers must also own a complete LF snapshot transaction. */
    public static boolean remoteArrivalCapability() { return true; }

    public static boolean pickupJourneyCapability() { return true; }

    /** Close only the unregistered loader; never a recruited companion. */
    public static boolean cancelColdCompanionProbe() {
        if (coldProbe == null) return leader == null;
        if (leader != coldProbe || remoteArrival != null) return false;
        IsoPlayer primary = IsoPlayer.players == null ? null : IsoPlayer.players[0];
        IsoWorld world = IsoWorld.instance;
        IsoCell cell = world == null ? null : world.getCell();
        if (primary == null || cell == null) return false;
        SecondaryLightingRelease lighting = new SecondaryLightingRelease(cell.getChunkMap(1));
        if (!releaseForWorldExit()) return false;
        armPrimaryViewRestore(primary, cell, lighting);
        return true;
    }

    public static String remoteArrivalFailure() { return remoteArrivalFailure; }

    /** Drive-only capability: walking arrivals do not depend on vehicle SQL APIs. */
    public static boolean homeVehicleSaveCapability() { return SCVehicleSaveBarrier.capable(); }

    public static long requestHomeVehicleSave(zombie.vehicles.BaseVehicle car) { return SCVehicleSaveBarrier.request(car); }

    public static String pollHomeVehicleSave(long ticket) { return SCVehicleSaveBarrier.poll(ticket); }

    public static String homeVehicleSaveFailure(long ticket) { return SCVehicleSaveBarrier.failure(ticket); }

    /** Safe near recall only: the exact stopped car remains in the real primary map. */
    public static boolean primaryRetainsHomeVehicle(zombie.vehicles.BaseVehicle car, int expectedSqlId) {
        return remoteArrival == null && SCVehicleSaveBarrier.primaryRetains(car,expectedSqlId);
    }

    public static boolean primaryRetainsPickupVehicle(zombie.vehicles.BaseVehicle car,
            int expectedSqlId, SCNativeCompanion driver) {
        return remoteArrival == null && driver != null && SCBridge.isCompanion(driver)
                && driver.isBridgeHealthy() && !driver.isDead() && car != null
                && driver.getVehicle() == car && car.getDriver() == driver
                && SCVehicleSaveBarrier.primaryRetainsPickup(car, expectedSqlId);
    }

    public static KahluaTable homeVehicleSaveReceipt(long ticket) { return SCVehicleSaveBarrier.receipt(ticket); }

    public static long restoreHomeVehicleSave(KahluaTable receipt) { return SCVehicleSaveBarrier.restore(receipt); }

    public static boolean cancelHomeVehicleSave(long ticket) { return SCVehicleSaveBarrier.cancel(ticket); }

    public static String vehicleRetirementStatus(KahluaTable receipt) { return SCVehicleSaveBarrier.retirementStatus(receipt); }

    public static boolean attachRemoteArrivalVehicleSave(long leaseToken, long ticket) {
        SCRemoteArrival.Lease lease = requireRemoteArrival(leaseToken);
        lease.requireContext(leader);
        lease.attachVehicleSave(ticket);
        return true;
    }

    /**
     * Dormant arrivals restore only after the primary map really owns their
     * saved square. Read the map directly: the cell cache can briefly retain a
     * secondary-only square after its view has unloaded.
     */
    public static boolean primaryAreaContains(int x, int y, int z) {
        return ownedAreaContains(0, x, y, z);
    }

    public static boolean secondaryAreaContains(int x, int y, int z) {
        return leader != null && ownedAreaContains(1, x, y, z);
    }

    private static boolean ownedAreaContains(int slot, int x, int y, int z) {
        if (Thread.currentThread() != MainThread.mainThread || z < -32 || z > 31) return false;
        try {
            IsoPlayer[] slots = IsoPlayer.players;
            IsoWorld world = IsoWorld.instance;
            IsoCell cell = world == null ? null : world.getCell();
            IsoChunkMap map = cell == null ? null : cell.getChunkMap(slot);
            if (slots == null || slots.length != 4 || slots[0] == null
                    || slots[0].isDead() || map == null || map.ignore || map.playerId != slot
                    || x < map.getWorldXMinTiles() || x > map.getWorldXMaxTiles()
                    || y < map.getWorldYMinTiles() || y > map.getWorldYMaxTiles()) return false;
            IsoChunk chunk = map.getChunkForGridSquare(x, y);
            IsoGridSquare square = map.getGridSquare(x, y, z);
            return chunk != null && square != null && square.getChunk() == chunk
                    && square.getCell() == cell && square.getX() == x
                    && square.getY() == y && square.getZ() == z
                    && chunk.refs != null && chunk.refs.contains(map)
                    && IsoChunkMap.SharedChunks.get((chunk.wx << 16) + chunk.wy) == chunk;
        } catch (RuntimeException | LinkageError failure) {
            return false;
        }
    }

    /**
     * Capture the exact crew physically standing at camp. This grants no right
     * to unload their map: acknowledgement and verified detachment follow.
     */
    public static long prepareRemoteArrival(KahluaTable roster,
            int minX, int minY, int maxX, int maxY, int z) {
        if (remoteArrival != null) {
            throw remoteArrivalRefusal("a remote arrival transaction is already prepared");
        }
        String readiness = SCBridge.checkReady();
        if (!readiness.isEmpty()) throw remoteArrivalRefusal(readiness);
        try {
            SCRemoteArrival.Lease prepared = SCRemoteArrival.prepare(
                    ++remoteArrivalSequence, leader, roster, minX, minY, maxX, maxY, z);
            remoteArrival = prepared;
            remoteArrivalFailure = "";
            return prepared.token;
        } catch (RuntimeException | LinkageError failure) {
            remoteArrivalFailure = "remote arrival preparation failed: " + failure.getMessage();
            throw failure;
        }
    }

    public static long preparePickupArrival(String requestId, KahluaTable roster,
            int minX, int minY, int maxX, int maxY, int z) {
        if (requestId == null || requestId.isBlank() || requestId.length() > 128) {
            throw remoteArrivalRefusal("pickup request identity is invalid");
        }
        if (roster == null || roster.rawget(1.0) == null || roster.rawget(2.0) != null
                || roster.rawget(3.0) != null || roster.rawget(4.0) != null || roster.rawget(5.0) != null) {
            throw remoteArrivalRefusal("pickup arrival requires its sole driver");
        }
        long token = prepareRemoteArrival(roster, minX, minY, maxX, maxY, z);
        remoteArrival.pickupRequestId = requestId;
        return token;
    }

    /** The already reserved slot row may be reused by the next owned view. */
    public static int remoteArrivalSlotSqlId(long token) {
        SCRemoteArrival.Lease lease = requireRemoteArrival(token);
        lease.requireContext(leader);
        return lease.slotSqlId;
    }

    /**
     * Explicit Lua-to-native save acknowledgement. A caller cannot substitute a
     * boolean for the installed full-roster document or skip the native write.
     */
    public static boolean acknowledgeRemoteArrival(long token,
            String storeKey, KahluaTable document) {
        SCRemoteArrival.Lease lease = requireRemoteArrival(token);
        try {
            lease.requireContext(leader);
            if (Core.getInstance().isNoSave()) {
                throw new IllegalStateException("remote arrival requires enabled native saving");
            }
            // Preserve physical death outcomes before the LF document can
            // declare the survivors' mission complete. This existing native
            // snapshot/worker/SafeWrite barrier may fail while slot 1 is still
            // intact. Retained owner refs remain bounded and intentionally
            // survive Unload; no fallible corpse I/O follows the view commit.
            if (!saveRetainedCorpseChunksNow()) {
                throw new IllegalStateException("remote arrival corpse chunk save did not complete");
            }
            lease.acknowledge(storeKey, document);
            remoteArrivalFailure = "";
            return true;
        } catch (IOException | RuntimeException | LinkageError failure) {
            throw remoteArrivalRefusal("remote arrival save acknowledgement failed: " + failure.getMessage());
        }
    }

    /** Read-only readiness; an incomplete cleanup leaves the second map intact. */
    public static boolean canReleaseRemoteArrival(long token) {
        try {
            SCRemoteArrival.Lease lease = requireRemoteArrival(token);
            lease.requireContext(leader);
            lease.requireDetachedMembers();
            remoteArrivalFailure = "";
            return true;
        } catch (RuntimeException | LinkageError failure) {
            remoteArrivalFailure = String.valueOf(failure.getMessage());
            return false;
        }
    }

    /**
     * Close an explicitly acknowledged remote arrival after Lua has removed and
     * unregistered every captured native actor. The normal joined-release
     * ownership/distance guard below remains a separate, unchanged path.
     */
    public static boolean releaseRemoteArrival(long token) {
        SCRemoteArrival.Lease lease = requireRemoteArrival(token);
        lease.requireContext(leader);
        lease.requireDetachedMembers();
        SecondaryLightingRelease lightingRelease = new SecondaryLightingRelease(lease.companionMap);
        lease.companionMap.ignore = true;
        lease.companionMap.Unload();
        lease.leader.unmarkCoopLeaderForProbe();
        lease.slots[1] = null;
        IsoPlayer.numPlayers = 1;
        IsoPlayer.setInstance(lease.primary);
        leader = null;
        lease.finishRetirement();
        remoteArrival = null;
        remoteArrivalFailure = "";
        armPrimaryViewRestore(lease.primary, lease.cell, lightingRelease);
        restoreZoomAfterRelease();
        return true;
    }

    /** Abort with fully attached survivors and exact retained casualties. */
    public static boolean cancelRemoteArrival(long token) {
        SCRemoteArrival.Lease lease = requireRemoteArrival(token);
        lease.requireContext(leader);
        lease.requireCancelable(retainedCorpseActors);
        remoteArrival = null;
        remoteArrivalFailure = "";
        return true;
    }

    private static SCRemoteArrival.Lease requireRemoteArrival(long token) {
        if (remoteArrival == null || token <= 0 || remoteArrival.token != token) {
            throw remoteArrivalRefusal("remote arrival transaction token is stale or unavailable");
        }
        return remoteArrival;
    }

    private static IllegalStateException remoteArrivalRefusal(String reason) {
        remoteArrivalFailure = reason;
        return new IllegalStateException(reason);
    }

    /** Return handoff: the primary player's own map already owns this area. */
    public static boolean canReleaseJoinedLeader() {
        return (remoteArrival == null || !remoteArrival.acknowledged()) && joinedReleaseIssue() == null;
    }

    private static String joinedReleaseIssue() {
        return joinedReleaseIssue(true);
    }

    private static String joinedReleaseIssue(boolean requirePlayerNearby) {
        SCNativeCompanion current = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots == null || slots.length != 4 ? null : slots[0];
        IsoWorld world = IsoWorld.instance;
        if (current == null || current.isDead() || current.getCurrentSquare() == null
                || primary == null || primary.isDead() || primary.getCurrentSquare() == null
                || IsoPlayer.numPlayers != 2 || slots[1] != current
                || slots[2] != null || slots[3] != null
                || world == null || world.getCell() == null
                || world.addCoopPlayers == null || !world.addCoopPlayers.isEmpty()) {
            return "local companion view is not ready for joined release";
        }
        IsoChunkMap primaryMap = world.getCell().getChunkMap(0);
        IsoChunkMap companionMap = world.getCell().getChunkMap(1);
        int x = (int) Math.floor(current.getX());
        int y = (int) Math.floor(current.getY());
        if (primaryMap == null || companionMap == null
                || primaryMap == companionMap || primaryMap.ignore
                || companionMap.ignore || primaryMap.playerId != 0
                || companionMap.playerId != 1
                || x < primaryMap.getWorldXMinTiles()
                || x > primaryMap.getWorldXMaxTiles()
                || y < primaryMap.getWorldYMinTiles()
                || y > primaryMap.getWorldYMaxTiles()
                || (requirePlayerNearby && (Math.abs(primary.getX() - current.getX()) > 16.0f
                    || Math.abs(primary.getY() - current.getY()) > 16.0f))) {
            return "primary player does not own the companion's loaded area";
        }
        return null;
    }

    /** Keep the live crew only when slot zero owns the arrival and every current square. */
    public static boolean canReleaseJoinedLeaderAtCamp(KahluaTable roster, int x, int y, int z) {
        return campReleaseIssue(roster, x, y, z) == null;
    }

    private static String campReleaseIssue(KahluaTable roster, int x, int y, int z) {
        if (Thread.currentThread() != MainThread.mainThread || GameClient.client || GameServer.server
                || remoteArrival != null || coldProbe != null || roster == null) {
            return "camp release requires an ordinary local companion view";
        }
        String viewIssue = joinedReleaseIssue(false);
        if (viewIssue != null) return viewIssue;
        if (!primaryAreaContains(x, y, z)) return "arrival square is outside the primary map";
        IsoCell cell = IsoWorld.instance.getCell();
        IsoChunkMap map = cell.getChunkMap(0);
        HashSet<String> ids = new HashSet<>();
        boolean hasLeader = false;
        for (int index = 1; index <= 4; index++) {
            Object value = roster.rawget((double) index);
            if (value == null) continue;
            if (index != ids.size() + 1 || !(value instanceof SCNativeCompanion actor)
                    || !SCBridge.isCompanion(actor) || !actor.isBridgeHealthy()
                    || actor.isDead() || actor.getVehicle() != null || !actor.isScheduled()
                    || !actor.isExistInTheWorld()) {
                return "camp release requires a dense roster of living unseated companions";
            }
            IsoGridSquare square = actor.getCurrentSquare();
            if (square == null || square.getCell() != cell || square.getZ() != z
                    || !Float.isFinite(actor.getX()) || !Float.isFinite(actor.getY())
                    || !Float.isFinite(actor.getZ()) || Math.abs(actor.getZ() - z) > 0.2f
                    || square.getX() != (int) Math.floor(actor.getX())
                    || square.getY() != (int) Math.floor(actor.getY())
                    || !primaryAreaContains(square.getX(), square.getY(), z)
                    || map.getGridSquare(square.getX(), square.getY(), z) != square) {
                return "companion square is outside the primary map";
            }
            KahluaTable data = actor.getModData();
            Object identity = data == null ? null : data.rawget("SC_Id");
            if (!(identity instanceof String id) || !id.startsWith("sc-")
                    || id.length() < 4 || id.length() > 80 || !ids.add(id)) {
                return "camp release roster has an invalid or duplicate identity";
            }
            if (actor == leader) hasLeader = true;
        }
        if (!hasLeader || roster.rawget(5.0) != null) return "camp release roster is incomplete";
        return null;
    }

    public static boolean releaseJoinedLeaderAtCamp(KahluaTable roster, int x, int y, int z) {
        String issue = campReleaseIssue(roster, x, y, z);
        if (issue != null) throw new IllegalStateException(issue);
        return unloadJoinedView();
    }

    public static boolean releaseJoinedLeader() {
        if (remoteArrival != null && remoteArrival.acknowledged()) {
            throw remoteArrivalRefusal("acknowledged remote arrival must finish its owned teardown");
        }
        String issue = joinedReleaseIssue();
        if (issue != null) throw new IllegalStateException(issue);
        return unloadJoinedView();
    }

    private static boolean unloadJoinedView() {
        SCNativeCompanion current = leader;
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots[0];
        IsoChunkMap map = IsoWorld.instance.getCell().getChunkMap(1);
        SecondaryLightingRelease lightingRelease = new SecondaryLightingRelease(map);
        map.ignore = true;
        map.Unload();
        try {
            releaseRetainedCorpseChunks(true);
        } catch (IOException failure) {
            throw new IllegalStateException("native corpse chunk restore failed", failure);
        }
        current.unmarkCoopLeaderForProbe();
        slots[1] = null;
        IsoPlayer.numPlayers = 1;
        IsoPlayer.setInstance(primary);
        leader = null;
        remoteArrival = null;
        armPrimaryViewRestore(primary, IsoWorld.instance.getCell(), lightingRelease);
        restoreZoomAfterRelease();
        return true;
    }

    /** Retain the prior refresh exactly for the debug-only observe baseline. */
    static void restorePrimaryViewAfterRelease(IsoPlayer primary, IsoCell cell) {
        // Slot teardown has already committed. A render cleanup failure must
        // not report a failed release and leave Lua trying to close slot 1 again.
        try {
            IsoCamera.setCameraCharacter(primary);
            LosUtil.cachecleared[0] = true;
            primary.dirtyRecalcGridStack = true;
            primary.dirtyRecalcGridStackTime = 0.0f;
            cell.invalidatePeekedRoom(0);
            cell.playerCutawaysDirty[0] = true;
            IsoChunkMap map = cell.getChunkMap(0);
            if (map == null || map.getChunks() == null) return;
            for (IsoChunk chunk : map.getChunks()) {
                // Match the native FBORenderCell.invalidateAll(int) path:
                // untouched chunks have no primary-view rendering to refresh.
                if (chunk != null && !chunk.lightingNeverDone[0]) {
                    chunk.getRenderLevels(0).invalidateAll(FBORenderChunk.DIRTY_CUTAWAYS);
                }
            }
        } catch (RuntimeException | LinkageError failure) {
            System.err.println("[LivingFellowsBridge] primary view refresh after release failed: "
                    + failure.getClass().getSimpleName() + ": "
                    + String.valueOf(failure.getMessage()));
        }
    }

    /** Arm after committed slot teardown; no render cache work belongs here. */
    static void armPrimaryViewRestore(IsoPlayer primary, IsoCell cell) {
        armPrimaryViewRestore(primary, cell, null);
    }

    private static void armPrimaryViewRestore(IsoPlayer primary, IsoCell cell,
            SecondaryLightingRelease lightingRelease) {
        primaryViewRestore = new PrimaryViewRestore(primary, cell,
                ++primaryRestoreGeneration, primaryRestoreMode, lightingRelease);
        primaryRestoreFrames = 0;
        primaryRestoreLightingChunks = 0;
        lightingDrainMicros = lightingResizeMicros = lightingRestartMicros = primaryCacheMicros = 0;
        secondaryLightingRetirement = lightingRelease == null ? "none" : "pending";
        primaryRestoreStatus = "waiting";
        primaryRestoreReason = "primary_frame";
        lastPrimaryRestoreMode = primaryRestoreMode;
        System.out.println("[LivingFellowsBridge] primary view restore armed generation="
                + primaryRestoreGeneration + " mode=" + primaryRestoreMode);
        // The old release refreshed immediately. Observe retains that exact
        // behavior, including its zero grid timer, to make baseline A useful.
        try {
            if ("observe".equals(primaryRestoreMode)) {
                restorePrimaryViewAfterRelease(primary, cell);
            } else {
                IsoCamera.setCameraCharacter(primary);
            }
        } catch (RuntimeException | LinkageError failure) {
            failPrimaryViewRestore(failure.getClass().getSimpleName());
        }
    }

    private static boolean sameRestoreWorld(PrimaryViewRestore pending) {
        return pending.world != null && IsoWorld.instance == pending.world
                && pending.world.getCell() == pending.cell;
    }

    private static boolean retirementOwnsLighting() {
        return primaryViewRestore != null && primaryViewRestore.lightingDrain != null
                && sameRestoreWorld(primaryViewRestore);
    }

    private static void cancelPrimaryViewRestore(String reason) {
        PrimaryViewRestore pending = primaryViewRestore;
        if (pending != null && pending.lightingDrain != null && sameRestoreWorld(pending)
                && !"world_exit".equals(reason)) {
            // Keep the render callback until our worker exits. Clearing the
            // stop flag now would race a worker already returning from its loop.
            if (pending.drainCancellation == null) pending.drainCancellation = reason;
            primaryRestoreReason = pending.drainCancellation;
            return;
        }
        // Stock teardown owns stopping an old world's worker and freeing its JNI state.
        finishPrimaryViewCancellation(reason);
    }

    private static void finishPrimaryViewCancellation(String reason) {
        if (primaryViewRestore != null && primaryViewRestore.lightingRelease != null) {
            secondaryLightingRetirement = "cancelled";
        }
        primaryViewRestore = null;
        primaryRestoreGeneration++;
        primaryRestoreStatus = "cancelled";
        primaryRestoreReason = reason;
    }

    /** Cancel this live view repair, including any still-draining owned worker. */
    public static String cancelPrimaryRestoreRequest() {
        cancelPrimaryViewRestore("lua_reset");
        return primaryViewRestore == null ? primaryRestoreStatus : "waiting";
    }

    /** Explicit live-test selection; ordinary gameplay always starts with B. */
    public static boolean debugSetPrimaryViewRestoreMode(String mode) {
        if (!Core.debug || primaryViewRestore != null || mode == null) return false;
        if ("observe".equalsIgnoreCase(mode)) primaryRestoreMode = "observe";
        else if ("B".equalsIgnoreCase(mode)) primaryRestoreMode = "B";
        else if ("C".equalsIgnoreCase(mode)) primaryRestoreMode = "C";
        else return false;
        return true;
    }

    /**
     * Called once by OnPostRender. A later completed primary frame with the
     * native solo viewport/zoom consumes this one-shot record.
     * Retires the owned secondary native lighting context and invalidates
     * primary CPU caches; the engine performs the next lighting/render pass.
     */
    public static String pollPrimaryViewRestore() {
        PrimaryViewRestore pending = primaryViewRestore;
        if (pending == null) return primaryRestoreStatus;
        if (Thread.currentThread() != MainThread.mainThread) {
            return pending.lightingDrain == null ? failPrimaryViewRestore("wrong_thread") : "waiting";
        }
        if (!sameRestoreWorld(pending) || pending.generation != primaryRestoreGeneration) {
            finishPrimaryViewCancellation("world_changed");
            return primaryRestoreStatus;
        }
        IsoPlayer[] slots = IsoPlayer.players;
        boolean solo = slots != null && slots.length == 4 && slots[0] == pending.primary
                && slots[1] == null && slots[2] == null && slots[3] == null
                && IsoPlayer.numPlayers == 1 && leader == null
                && pending.world.addCoopPlayers != null && pending.world.addCoopPlayers.isEmpty()
                && (pending.lightingRelease == null || pending.secondaryMap != null
                    && pending.cell.getChunkMap(1) == pending.secondaryMap
                    && pending.secondaryMap.playerId == 1 && pending.secondaryMap.ignore);
        if (!solo) {
            cancelPrimaryViewRestore("layout_changed");
            if (primaryViewRestore == null) return primaryRestoreStatus;
        }

        primaryRestoreFrames++;
        boolean valid = solo && primaryFrameMatches(pending);
        if (pending.lightingDrain == null && !valid) {
            primaryRestoreReason = "primary_frame";
            return primaryRestoreFrames >= PRIMARY_RESTORE_FRAME_LIMIT
                    ? failPrimaryViewRestore("primary_frame_timeout") : "waiting";
        }
        try {
            if (pending.lightingRelease != null && !"observe".equals(pending.mode)) {
                if (!pollLightingRetirement(pending, valid)) return "waiting";
                if (pending.drainCancellation != null) {
                    if ("lighting_drain_timeout".equals(pending.drainCancellation)
                            || "primary_frame_lost".equals(pending.drainCancellation)) {
                        return failPrimaryViewRestore(pending.drainCancellation);
                    }
                    finishPrimaryViewCancellation(pending.drainCancellation);
                    return primaryRestoreStatus;
                }
            } else if (pending.lightingRelease != null) {
                secondaryLightingRetirement = "observe";
            }
            // Never reapply partially-mutated primary caches after a failure.
            primaryViewRestore = null;
            long cacheAt = System.nanoTime();
            try {
                if (!"observe".equals(pending.mode)) applyPrimaryViewRestore(pending);
            } finally {
                primaryCacheMicros = elapsedMicros(cacheAt);
            }
            primaryRestoreStatus = "applied";
            primaryRestoreReason = "observe".equals(pending.mode) ? "observed" : "complete";
            System.out.println("[LivingFellowsBridge] primary view restore applied generation="
                    + pending.generation + " mode=" + pending.mode
                    + " lightingChunks=" + primaryRestoreLightingChunks
                    + " frames=" + primaryRestoreFrames + lightingTimings());
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            return failPrimaryViewRestore(failure.getClass().getSimpleName());
        }
        return primaryRestoreStatus;
    }

    private static boolean primaryFrameMatches(PrimaryViewRestore pending) {
        IsoCamera.FrameState frame = IsoCamera.frameState;
        Core core = Core.getInstance();
        return frame.playerIndex == 0 && frame.frameCount != pending.releaseFrame
                && IsoPlayer.getInstance() == pending.primary
                && IsoCamera.getCameraCharacter() == pending.primary
                && frame.camCharacter == pending.primary
                && frame.camCharacterSquare != null
                && frame.camCharacterSquare == pending.primary.getCurrentSquare()
                && frame.camCharacterSquare.getCell() == pending.cell
                && frame.offscreenWidth > 0 && frame.offscreenHeight > 0
                && Float.isFinite(frame.zoom) && frame.zoom > 0.0f
                && core != null && frame.offscreenWidth == core.getOffscreenWidth(0)
                && frame.offscreenHeight == core.getOffscreenHeight(0)
                && Float.compare(frame.zoom, core.getZoom(0)) == 0;
    }

    private static boolean pollLightingRetirement(PrimaryViewRestore pending, boolean validFrame) {
        if (pending.lightingDrain == null) {
            pending.drainStartedAt = System.nanoTime();
            pending.lightingDrain = SCLightingSlotRetirement.beginDrain();
            if (pending.lightingDrain == null) {
                secondaryLightingRetirement = "offline";
                return true;
            }
            secondaryLightingRetirement = "draining";
        }
        lightingDrainMicros = elapsedMicros(pending.drainStartedAt);
        if (pending.lightingDrain.waiting()) {
            if (pending.drainCancellation == null
                    && System.nanoTime() - pending.drainStartedAt >= LIGHTING_DRAIN_LIMIT_NANOS) {
                pending.drainCancellation = "lighting_drain_timeout";
            }
            primaryRestoreReason = pending.drainCancellation == null
                    ? "lighting_drain" : pending.drainCancellation;
            return false;
        }
        if (pending.drainCancellation == null && !validFrame) {
            pending.drainCancellation = "primary_frame_lost";
        }
        try {
            if (pending.drainCancellation == null) {
                secondaryLightingRetirement = "attempted";
                long resizeAt = System.nanoTime();
                try {
                    boolean retired = SCLightingSlotRetirement.retireDrained(
                            pending.lightingRelease.originX, pending.lightingRelease.originY,
                            pending.lightingDrain);
                    secondaryLightingRetirement = retired ? "retired" : "offline";
                } finally {
                    lightingResizeMicros = elapsedMicros(resizeAt);
                }
            }
        } finally {
            long restartAt = System.nanoTime();
            try {
                pending.lightingDrain.close();
            } finally {
                lightingRestartMicros = elapsedMicros(restartAt);
                pending.lightingDrain = null;
            }
        }
        return true;
    }

    private static long elapsedMicros(long beganAt) {
        return (System.nanoTime() - beganAt) / 1_000L;
    }

    private static String lightingTimings() {
        return " lightingDrainUs=" + lightingDrainMicros + " lightingResizeUs=" + lightingResizeMicros
                + " lightingRestartUs=" + lightingRestartMicros + " primaryCacheUs=" + primaryCacheMicros;
    }

    private static String promotionLightingTimings() {
        SCLightingSlotRetirement.ResizeTiming nativeTiming = promotionResizeTiming;
        return " promotionDrainUs=" + promotionDrainMicros + " promotionResizeUs=" + promotionResizeMicros
                + " promotionRestartUs=" + promotionRestartMicros
                + (nativeTiming == null ? "" : " promotionWidth=" + nativeTiming.width
                        + " promotionBeginUs=" + nativeTiming.beginMicros
                        + " promotionEndUs=" + nativeTiming.endMicros);
    }

    private static String failPrimaryViewRestore(String reason) {
        if ("attempted".equals(secondaryLightingRetirement) || "draining".equals(secondaryLightingRetirement)) {
            secondaryLightingRetirement = "failed";
        } else if ("pending".equals(secondaryLightingRetirement)) {
            secondaryLightingRetirement = "not_retired";
        }
        primaryViewRestore = null;
        primaryRestoreStatus = "failed";
        primaryRestoreReason = reason;
        System.err.println("[LivingFellowsBridge] primary view restore failed generation="
                + primaryRestoreGeneration + " reason=" + reason + lightingTimings());
        return "failed";
    }

    private static void applyPrimaryViewRestore(PrimaryViewRestore pending)
            throws ReflectiveOperationException {
        IsoPlayer primary = pending.primary;
        IsoCell cell = pending.cell;
        IsoCamera.setCameraCharacter(primary);
        LosUtil.cachecleared[0] = true;
        primary.dirtyRecalcGridStack = true;
        primary.dirtyRecalcGridStackTime = Math.max(primary.dirtyRecalcGridStackTime, 20.0f);
        cell.invalidatePeekedRoom(0);
        cell.playerCutawaysDirty[0] = true;
        if ("C".equals(pending.mode)) FBORenderCell.instance.Reset();
        // numPlayers is verified as one, so this invalidates only checkSquare0.
        FBORenderCutaways.getInstance().squareChanged(null);
        IsoChunkMap map = cell.getChunkMap(0);
        if (map == null || map.getChunks() == null) return;
        for (IsoChunk chunk : map.getChunks()) {
            if (chunk == null) continue;
            // Native shared-chunk attachment queues the same all-level work.
            // Cutaway invalidation alone does not resend primary visibility
            // geometry; cars and overhead names both depend on that sight data.
            chunk.checkLightingLater_OnePlayer_AllLevels(0);
            primaryRestoreLightingChunks++;
            if (chunk.lightingNeverDone[0]) continue;
            FBORenderLevels levels = existingRenderLevels(chunk, 0);
            if (levels != null) levels.invalidateAll(FBORenderChunk.DIRTY_CUTAWAYS);
        }
    }

    private static FBORenderLevels existingRenderLevels(IsoChunk chunk, int slot)
            throws ReflectiveOperationException {
        Object levels = readField(chunk, "renderLevels");
        return levels == null ? null : (FBORenderLevels) Array.get(levels, slot);
    }

    private static Object readField(Object target, String name)
            throws ReflectiveOperationException {
        Field field = target.getClass().getDeclaredField(name);
        field.setAccessible(true);
        return field.get(target);
    }

    private static String squareLabel(IsoGridSquare square) {
        return square == null ? "nil" : square.getX() + ":" + square.getY() + ":" + square.getZ();
    }

    /** Bounded read-only renderer facts for the explicit private live probe. */
    public static String debugPrimaryCutawaySample(int x, int y, int z) {
        if (!Core.debug) return "debug=disabled";
        if (z < -32 || z > 31) return "debug=enabled;sample=invalid_z";
        IsoPlayer[] slots = IsoPlayer.players;
        IsoPlayer primary = slots != null && slots.length == 4 ? slots[0] : null;
        IsoWorld world = IsoWorld.instance;
        IsoCell cell = world == null ? null : world.getCell();
        IsoCamera.FrameState frame = IsoCamera.frameState;
        String prefix = "debug=enabled;numPlayers=" + IsoPlayer.numPlayers
                + ";instancePrimary=" + (primary != null && IsoPlayer.getInstance() == primary)
                + ";cameraPrimary=" + (primary != null && IsoCamera.getCameraCharacter() == primary)
                + ";framePrimary=" + (primary != null && frame.camCharacter == primary)
                + ";frameIndex=" + frame.playerIndex + ";frameCount=" + frame.frameCount
                + ";frameSquare=" + squareLabel(frame.camCharacterSquare)
                + ";primarySquare=" + squareLabel(primary == null ? null : primary.getCurrentSquare())
                + ";frameRoom=" + roomLabel(frame.camCharacterRoom)
                + ";primaryRoom=" + roomLabel(primary == null || primary.getCurrentSquare() == null
                        ? null : primary.getCurrentSquare().getRoom())
                + ";viewport=" + frame.offscreenWidth + "x" + frame.offscreenHeight
                + ";zoom=" + frame.zoom
                + ";primaryZoom=" + (Core.getInstance() == null ? "nil" : Core.getInstance().getZoom(0))
                + ";gridDirty=" + (primary != null && primary.dirtyRecalcGridStack)
                + ";gridDirtyTime=" + (primary == null ? "nil" : primary.dirtyRecalcGridStackTime)
                + ";cellCutawaysDirty=" + (cell != null && cell.playerCutawaysDirty[0])
                + ";restoreStatus=" + primaryRestoreStatus + ";restoreMode=" + lastPrimaryRestoreMode;
        if (cell == null) return prefix + ";sample=world_unavailable";
        IsoGridSquare square = cell.getGridSquare(x, y, z);
        if (square == null) return prefix + ";sample=unloaded";
        // Capture Java's cached sight before any lighting visibility getter can
        // refresh it. Keep this independent of the cutaway diagnostic so an
        // unavailable JNI library never discards the existing renderer facts.
        prefix += debugPrimaryVisibilityFacts(square, x, y, z);
        prefix += debugPrimaryLightingFacts(cell);
        try {
            Class<?> performance = Class.forName("zombie.core.PerformanceSettings");
            boolean fbo = performance.getField("fboRenderChunk").getBoolean(null);
            Field singleton = FBORenderCutaways.class.getDeclaredField("instance");
            singleton.setAccessible(true);
            Object cutaways = singleton.get(null);
            Object data = cutaways == null ? null : Array.get(readField(cutaways, "perPlayerData"), 0);
            IsoChunk chunk = square.getChunk();
            FBORenderLevels primaryLevels = chunk == null ? null : existingRenderLevels(chunk, 0);
            Object level = null;
            if (chunk != null) {
                Object levels = readField(chunk, "cutawayData");
                Object levelMap = levels == null ? null : readField(levels, "levelData");
                if (levelMap != null) level = levelMap.getClass().getMethod("get", int.class).invoke(levelMap, z + 32);
            }
            java.util.List<?> walls = level == null ? null
                    : (java.util.List<?>) readField(level, "allWalls");
            int count = walls == null ? 0 : walls.size();
            int scanned = Math.min(count, 256);
            int matched = 0;
            StringBuilder facts = new StringBuilder();
            for (int index = 0; index < scanned && matched < 8; index++) {
                Object wall = walls.get(index);
                int x1 = (Integer) readField(wall, "x1");
                int x2 = (Integer) readField(wall, "x2");
                int y1 = (Integer) readField(wall, "y1");
                int y2 = (Integer) readField(wall, "y2");
                boolean north = y1 == y2;
                if (north ? y != y1 || x < x1 || x >= x2 : x != x1 || y < y1 || y >= y2) continue;
                if (matched++ > 0) facts.append('|');
                facts.append(north ? 'N' : 'W').append(',')
                        .append(Array.get(readField(wall, "playerInRange"), 0)).append(',')
                        .append(Array.getInt(readField(wall, "occludedSquaresMaskForSeenRooms"), 0));
            }
            return prefix + ";sample=loaded;fbo=" + fbo
                    + ";targetBits=" + square.getPlayerCutawayFlag(0, System.currentTimeMillis())
                    + ";cutawayCheckSquare=" + squareLabel(data == null ? null
                            : (IsoGridSquare) readField(data, "checkSquare"))
                    + ";lastPlayerRoomId=" + (data == null ? "nil" : readField(data, "lastPlayerRoomId"))
                    + ";primaryLevels=" + (primaryLevels != null)
                    + ";cutawaysDirty=" + (primaryLevels != null && primaryLevels.isDirty(z,
                            FBORenderChunk.DIRTY_CUTAWAYS, Core.getInstance().getZoom(0)))
                    + ";wallsTotal=" + count + ";wallsScanned=" + scanned
                    + ";wallsMatched=" + matched + ";walls=" + facts;
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            return prefix + ";sample=unavailable;error=" + failure.getClass().getSimpleName();
        }
    }

    private static String debugPrimaryVisibilityFacts(IsoGridSquare square,
            int x, int y, int z) {
        StringBuilder facts = new StringBuilder();
        try {
            Object lighting = Array.get(readField(square, "lighting"), 0);
            facts.append(";visibilityCachedClass=")
                    .append(lighting == null ? "nil" : lighting.getClass().getSimpleName());
            if (lighting != null) {
                int vis = ((Number) readField(lighting, "vis")).intValue();
                facts.append(";visibilityCachedSlot=").append(readField(lighting, "playerIndex"))
                        .append(";visibilityCachedTick=").append(readField(lighting, "updateTick"))
                        .append(";visibilityCachedVis=").append(vis)
                        .append(";visibilityCachedSeen=").append((vis & 1) != 0)
                        .append(";visibilityCachedCanSee=").append((vis & 2) != 0)
                        .append(";visibilityCachedCouldSee=").append((vis & 4) != 0);
            }
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            facts.append(";visibilityCached=unavailable:")
                    .append(failure.getClass().getSimpleName());
        }
        try {
            Class<?> lightingJNI = Class.forName("zombie.iso.LightingJNI");
            boolean initialized = lightingJNI.getField("init").getBoolean(null);
            facts.append(";visibilityJNIInit=").append(initialized)
                    .append(";visibilityNativeCounter0=")
                    .append(lightingJNI.getMethod("getUpdateCounter", int.class).invoke(null, 0));
            if (!initialized) return facts.append(";visibilityRaw=unavailable:not_initialized").toString();
            Class<?>[] signature = { int.class, int.class, int.class, int.class };
            facts.append(";visibilityRawSeen=")
                    .append(lightingJNI.getMethod("getSeen", signature).invoke(null, 0, x, y, z + 32))
                    .append(";visibilityRawCanSee=")
                    .append(lightingJNI.getMethod("getCanSee", signature).invoke(null, 0, x, y, z + 32))
                    .append(";visibilityRawCouldSee=")
                    .append(lightingJNI.getMethod("getCouldSee", signature).invoke(null, 0, x, y, z + 32));
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            Throwable cause = failure.getCause() == null ? failure : failure.getCause();
            facts.append(";visibilityRaw=unavailable:").append(cause.getClass().getSimpleName());
        }
        return facts.toString();
    }

    /** Debug-only observations; never submits or consumes native lighting work. */
    private static String debugPrimaryLightingFacts(IsoCell cell) {
        StringBuilder facts = new StringBuilder();
        for (int slot = 0; slot < 2; slot++) {
            IsoChunkMap map = cell.getChunkMap(slot);
            facts.append(";lightingMap").append(slot).append('=');
            if (map == null) {
                facts.append("nil");
            } else {
                facts.append(Integer.toHexString(System.identityHashCode(map)))
                        .append(",ignore:").append(map.ignore)
                        .append(",playerId:").append(map.playerId)
                        .append(",chunks:").append(map.getChunks() == null ? -1 : map.getChunks().length);
            }
            facts.append(";losCleared").append(slot).append('=').append(LosUtil.cachecleared[slot]);
        }
        try {
            Class<?> type = Class.forName("zombie.iso.LightingThread");
            Object worker = type.getField("instance").get(null);
            Object value = type.getField("lightingThread").get(worker);
            Thread thread = value instanceof Thread ? (Thread) value : null;
            facts.append(";lightingFinished=").append(type.getField("finished").get(worker))
                    .append(";lightingInterrupted=").append(type.getField("interrupted").get(worker))
                    .append(";lightingThread=").append(thread == null ? "nil" : thread.getState())
                    .append(";lightingThreadAlive=").append(thread != null && thread.isAlive());
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            facts.append(";lightingWorker=unavailable:").append(failure.getClass().getSimpleName());
        }
        try {
            Class<?> type = Class.forName("zombie.iso.LightingJNI");
            facts.append(";lightingJavaCounter0=").append(type.getMethod("getUpdateCounter", int.class).invoke(null, 0))
                    .append(";lightingJavaCounter1=").append(type.getMethod("getUpdateCounter", int.class).invoke(null, 1));
            if (type.getField("init").getBoolean(null)) {
                facts.append(";lightingRawCounter0=").append(type.getMethod("stateUpdateCounter", int.class).invoke(null, 0))
                        .append(";lightingRawCounter1=").append(type.getMethod("stateUpdateCounter", int.class).invoke(null, 1))
                        .append(";lightingWaitingForMain=").append(type.getMethod("WaitingForMain").invoke(null));
            }
            Field field = type.getDeclaredField("checkLightsFuture");
            field.setAccessible(true);
            Object future = field.get(null);
            facts.append(";lightingFuture=").append(future == null ? "nil"
                    : ((java.util.concurrent.CompletableFuture<?>) future).isDone() ? "done" : "pending");
        } catch (ReflectiveOperationException | RuntimeException | LinkageError failure) {
            facts.append(";lightingNative=unavailable:").append(failure.getClass().getSimpleName());
        }
        return facts.toString();
    }

    private static String roomLabel(Object room) {
        return room == null ? "nil" : Integer.toHexString(System.identityHashCode(room));
    }

    private static void restoreZoomAfterRelease() {
        // Lua normally restores on ViewSession.released(). Also do it here so
        // a teardown interrupted between native release and Lua bookkeeping
        // cannot leave slot 1's auto-zoom option temporarily disabled.
        if (!SCBridge.restoreExpeditionZoom()) {
            System.err.println("[LivingFellowsBridge] expedition zoom restore pending: "
                    + SCBridge.getLastFailure());
        }
    }

    public static boolean isReleased() {
        IsoPlayer[] slots = IsoPlayer.players;
        IsoWorld world = IsoWorld.instance;
        IsoChunkMap map = world == null || world.getCell() == null
                ? null : world.getCell().getChunkMap(1);
        return leader == null && slots != null && slots.length == 4
                && slots[0] != null && slots[1] == null
                && slots[2] == null && slots[3] == null
                && IsoPlayer.numPlayers == 1
                && IsoPlayer.getInstance() == slots[0]
                && map != null && map.ignore
                && chunksReleased(map);
    }

    private static boolean chunksReleased(IsoChunkMap map) {
        if (map == null || map.getChunks() == null) return false;
        for (Object chunk : map.getChunks()) {
            if (chunk != null) return false;
        }
        return true;
    }

    public static String releaseDiagnostics() {
        IsoPlayer[] slots = IsoPlayer.players;
        IsoWorld world = IsoWorld.instance;
        IsoChunkMap map = world == null || world.getCell() == null
                ? null : world.getCell().getChunkMap(1);
        return "leader=" + (leader == null ? "nil" : "present")
                + " numPlayers=" + IsoPlayer.numPlayers
                + " slot0=" + (slots == null ? "no-array" : slots[0])
                + " slot1=" + (slots == null ? "no-array" : slots[1])
                + " instanceIsPrimary=" + (slots != null && IsoPlayer.getInstance() == slots[0])
                + " map=" + (map == null ? "nil" : "present")
                + " mapIgnore=" + (map != null && map.ignore)
                + " mapPlayerId=" + (map == null ? "nil" : map.playerId)
                + " chunksReleased=" + chunksReleased(map)
                + " cameraIsPrimary=" + (slots != null && slots.length == 4
                        && IsoCamera.getCameraCharacter() == slots[0])
                + " frameIndex=" + IsoCamera.frameState.playerIndex
                + " frameIsPrimary=" + (slots != null && slots.length == 4
                        && IsoCamera.frameState.camCharacter == slots[0])
                + " frameSquare=" + squareLabel(IsoCamera.frameState.camCharacterSquare)
                + " frameRoom=" + (IsoCamera.frameState.camCharacterRoom == null ? "nil"
                        : Integer.toHexString(System.identityHashCode(IsoCamera.frameState.camCharacterRoom)))
                + " restoreStatus=" + primaryRestoreStatus + " restoreMode=" + lastPrimaryRestoreMode
                + " restoreReason=" + primaryRestoreReason + " restoreGeneration=" + primaryRestoreGeneration
                + " restoreFrames=" + primaryRestoreFrames
                + " lightingChunks=" + primaryRestoreLightingChunks
                + " secondaryLighting=" + secondaryLightingRetirement + lightingTimings()
                + promotionLightingTimings()
                + " stockObserver=" + (stockObserverProbe == null ? "nil" : "present")
                + " retainedCorpseChunks=" + retainedCorpseChunks.size()
                + " stockTeardown=" + (stockObserverProbe != null && stockObserverProbe.teardownStarted ? "started" : "idle")
                + " stockIssue=" + stockObserverIssue;
    }

    /** Debug-only read; Kahlua does not expose IsoPlayer.sqlId as a field. */
    public static int debugPlayerSqlId(IsoPlayer actor) {
        return !Core.debug || actor == null ? Integer.MIN_VALUE : actor.sqlId;
    }

    private static IdentityHashMap<IsoPlayer, Integer> captureProtectedSqlIds(IsoPlayer primary)
            throws ReflectiveOperationException {
        IdentityHashMap<IsoPlayer, Integer> identities = new IdentityHashMap<>();
        identities.put(primary, primary.sqlId);
        Field field = SCBridge.class.getDeclaredField("OWNED");
        field.setAccessible(true);
        Set<?> owned = (Set<?>) field.get(null);
        synchronized (owned) {
            if (owned.size() > 128) throw new IllegalStateException("too many companion SQL identities");
            for (Object candidate : owned) {
                IsoPlayer companion = (IsoPlayer) candidate;
                identities.put(companion, companion.sqlId);
            }
        }
        // A stock actor starts with INVALID_ID. Verify every retained positive
        // identity is already reserved in the native allocator so even an
        // intervening vanilla autosave cannot assign that row to this observer.
        Field databaseField = PlayerDB.class.getDeclaredField("instance");
        databaseField.setAccessible(true);
        Object database = databaseField.get(null);
        Object used = database == null ? null : readField(database, "usedIds");
        for (int id : identities.values()) {
            if (id >= 1 && (used == null || !Boolean.TRUE.equals(used.getClass()
                    .getMethod("contains", int.class).invoke(used, id)))) {
                throw new IllegalStateException("stock observer SQL identity is not reserved: " + id);
            }
        }
        return identities;
    }

    private static String stockObserverReleaseIssue(IsoPlayer actor) {
        if (!Core.debug) return "debug_disabled";
        if (Thread.currentThread() != MainThread.mainThread) return "wrong_thread";
        StockObserverProbe probe = stockObserverProbe;
        if (probe == null || actor == null || actor != probe.actor
                || actor == probe.primary || actor.getClass() != IsoPlayer.class) return "untracked_stock_actor";
        if (probe.teardownStarted) return "teardown_already_started";
        IsoPlayer[] slots = IsoPlayer.players;
        IsoWorld world = IsoWorld.instance;
        if (leader != null || coldProbe != null || slots == null || slots.length != 4
                || slots[0] != probe.primary || slots[1] != actor
                || slots[2] != null || slots[3] != null || IsoPlayer.numPlayers != 2
                || actor.getPlayerNum() != 1 || world == null || world.getCell() != probe.cell
                || world.addCoopPlayers == null || !world.addCoopPlayers.isEmpty()
                || (IsoPlayer.getInstance() != probe.primary && IsoPlayer.getInstance() != actor)) {
            return "layout_changed";
        }
        if (probe.primary.isDead() || actor.isDead() || probe.primary.getCurrentSquare() == null
                || actor.getCurrentSquare() == null || actor.getVehicle() != null) return "actor_unavailable";
        for (Map.Entry<IsoPlayer, Integer> entry : probe.protectedSqlIds.entrySet()) {
            if (entry.getKey().sqlId != entry.getValue()) return "protected_sql_changed";
            if (actor.sqlId >= 0 && actor.sqlId == entry.getValue()) return "stock_sql_collision";
        }
        IsoChunkMap primaryMap = probe.cell.getChunkMap(0);
        IsoChunkMap secondMap = probe.cell.getChunkMap(1);
        int x = (int) Math.floor(actor.getX()), y = (int) Math.floor(actor.getY());
        if (primaryMap == null || secondMap == null || primaryMap == secondMap
                || primaryMap.ignore || secondMap.ignore || primaryMap.playerId != 0
                || secondMap.playerId != 1 || x < primaryMap.getWorldXMinTiles()
                || x > primaryMap.getWorldXMaxTiles() || y < primaryMap.getWorldYMinTiles()
                || y > primaryMap.getWorldYMaxTiles()
                || Math.abs(actor.getX() - probe.primary.getX()) > 16.0f
                || Math.abs(actor.getY() - probe.primary.getY()) > 16.0f) return "primary_area_unavailable";
        return null;
    }

    /**
     * Custom diagnostic teardown, NOT a vanilla leave-player API. It removes
     * only the exact plain actor created by start(), then uses the same selected
     * primary reconciliation as LF release. No player database writes occur.
     */
    public static boolean debugReleaseStockObserver(IsoPlayer actor) {
        String issue = stockObserverReleaseIssue(actor);
        if (issue != null) {
            stockObserverIssue = issue;
            return false;
        }
        StockObserverProbe probe = stockObserverProbe;
        SecondaryLightingRelease lightingRelease = new SecondaryLightingRelease(
                probe.cell.getChunkMap(1));
        // A failed native step requires aborting this diagnostic, not repeating
        // possibly partial actor/map teardown against the running world.
        probe.teardownStarted = true;
        stockObserverIssue = "teardown_started";
        try {
            IsoChunkMap map = probe.cell.getChunkMap(1);
            map.ignore = true;
            map.Unload();
            actor.setSceneCulled(true);
            actor.removeFromWorld();
            actor.removeFromSquare();
            actor.setCurrentSquare(null);
            actor.setSquare(null);
            actor.setMovingSquare(null);
            probe.cell.getAddList().remove(actor);
            probe.cell.getObjectList().remove(actor);
        } catch (RuntimeException | LinkageError failure) {
            stockObserverIssue = "teardown_failed_" + failure.getClass().getSimpleName();
            // This entry is debug-only and latches after one failure. Preserve
            // the native cause when a new game build changes observer cleanup.
            failure.printStackTrace(System.err);
            return false;
        }
        IsoPlayer.players[1] = null;
        IsoPlayer.numPlayers = 1;
        IsoPlayer.setInstance(probe.primary);
        stockObserverProbe = null;
        stockObserverIssue = "released_custom_stock_teardown";
        armPrimaryViewRestore(probe.primary, probe.cell, lightingRelease);
        restoreZoomAfterRelease();
        return true;
    }

    public static IsoPlayer start(int x, int y, int z) {
        if (!Core.debug || Thread.currentThread() != MainThread.mainThread) {
            throw new IllegalStateException("stock observer requires a debug main-thread session");
        }
        IsoPlayer original = IsoPlayer.getInstance();
        if (original == null || IsoPlayer.players == null || IsoPlayer.players.length != 4
                || IsoPlayer.players[0] != original || IsoPlayer.players[1] != null
                || IsoPlayer.players[2] != null || IsoPlayer.players[3] != null
                || IsoPlayer.numPlayers != 1 || leader != null || coldProbe != null
                || stockObserverProbe != null) {
            throw new IllegalStateException("expected one original local player in slot 0");
        }
        IsoWorld world = IsoWorld.instance;
        if (world == null || world.getCell() == null || world.addCoopPlayers == null) {
            throw new IllegalStateException("co-op world loader is unavailable");
        }
        IsoCell cell = world.getCell();
        IdentityHashMap<IsoPlayer, Integer> protectedSqlIds;
        try {
            protectedSqlIds = captureProtectedSqlIds(original);
        } catch (ReflectiveOperationException failure) {
            throw new IllegalStateException("stock observer SQL snapshot is unavailable", failure);
        }
        prepareUnstagedLighting(cell);
        cancelPrimaryViewRestore("new_view");
        SurvivorDesc descriptor = SurvivorFactory.CreateSurvivor();
        if (descriptor == null) throw new IllegalStateException("survivor factory returned null");

        // This mirrors the stock addPlayerToWorld preparation without assigning
        // a nonexistent physical joypad. AddCoopPlayer initializes the second
        // native chunk map and publishes slot 1 after its distant square loads.
        IsoPlayer observer = new IsoPlayer(cell, descriptor, x, y, z, false);
        IsoPlayer.setInstance(original);
        cell.getAddList().remove(observer);
        cell.getObjectList().remove(observer);
        if (observer.sqlId != -1) throw new IllegalStateException("stock observer already has a SQL identity");
        observer.playerIndex = 1;
        AddCoopPlayer loader = new AddCoopPlayer(observer, false);
        stockObserverProbe = new StockObserverProbe(observer, original, cell, protectedSqlIds, loader);
        stockObserverIssue = "joining";
        IsoPlayer.numPlayers = 2;
        world.addCoopPlayers.add(loader);
        IsoPlayer.setInstance(original);
        return observer;
    }

    /**
     * Disposable feasibility probe: can the stock co-op loader stream a remote
     * area around an SCNativeCompanion constructed before its square exists?
     * This actor is deliberately not registered as an LF survivor. It must
     * never be used as proof that a saved mission has restored its leader.
     */
    public static SCNativeCompanion startColdCompanionProbe(
            int x, int y, int z, int savedSlotSqlId) {
        IsoPlayer original = IsoPlayer.getInstance();
        if (original == null || IsoPlayer.players == null
                || IsoPlayer.players.length != 4 || IsoPlayer.players[0] != original
                || IsoPlayer.players[1] != null || IsoPlayer.players[2] != null
                || IsoPlayer.players[3] != null || IsoPlayer.numPlayers != 1
                || leader != null || savedSlotSqlId < -1
                || (savedSlotSqlId >= 2 && savedSlotSqlId == original.sqlId)) {
            throw new IllegalStateException("expected one original local player in slot 0");
        }
        IsoWorld world = IsoWorld.instance;
        if (world == null || world.getCell() == null || world.addCoopPlayers == null) {
            throw new IllegalStateException("co-op world loader is unavailable");
        }
        IsoCell cell = world.getCell();
        if (cell.getGridSquare(x, y, z) != null) {
            throw new IllegalStateException("cold companion probe requires an unloaded square");
        }
        prepareUnstagedLighting(cell);
        cancelPrimaryViewRestore("new_view");
        SurvivorDesc descriptor = SurvivorFactory.CreateSurvivor();
        if (descriptor == null) throw new IllegalStateException("survivor factory returned null");
        SCNativeCompanion actor = null;
        try {
            // The constructor can fire OnCreateLivingCharacter. Use the same
            // event mute as the production provider to avoid re-entering Lua
            // while this Lua-to-Java probe call owns Kahlua's return frame.
            actor = SCBridge.constructCompanion(descriptor, cell, x, y, z);
            IsoPlayer.setInstance(original);
            cell.getAddList().remove(actor);
            cell.getObjectList().remove(actor);
            if (actor.getCurrentSquare() != null) {
                throw new IllegalStateException("cold companion already has a square");
            }
            actor.setX(x + 0.5f);
            actor.setY(y + 0.5f);
            actor.setZ(z);
            if (savedSlotSqlId >= 2) actor.sqlId = savedSlotSqlId;
            // The loader is a disposable placeholder, not a saved teammate.
            // Keep its factory underwear out of the second viewport until the
            // exact restored leader takes this slot.
            actor.hideColdBootstrapForProbe();
            actor.markCoopLeaderForProbe();
            leader = actor;
            coldProbe = actor;
            IsoPlayer.numPlayers = 2;
            world.addCoopPlayers.add(new AddCoopPlayer(actor, false));
            IsoPlayer.setInstance(original);
            return actor;
        } catch (RuntimeException | LinkageError failure) {
            if (actor != null) {
                cell.getAddList().remove(actor);
                cell.getObjectList().remove(actor);
                actor.unmarkCoopLeaderForProbe();
            }
            leader = null;
            coldProbe = null;
            IsoPlayer.numPlayers = 1;
            IsoPlayer.setInstance(original);
            throw failure;
        }
    }
}
