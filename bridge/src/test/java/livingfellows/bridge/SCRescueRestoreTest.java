// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.ArrayList;
import zombie.iso.IsoCell;
import zombie.iso.IsoChunk;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoMovingObject;
import zombie.iso.objects.IsoBrokenGlass;
import zombie.vehicles.BaseVehicle;

/** In-memory grid exercising the actual last admission check on a hidden patient. */
public final class SCRescueRestoreTest {
    private static final class Room extends IsoCell {
        final Tile[][] tiles = new Tile[3][3];

        Room() {
            super(3, 3);
            for (int x = 0; x < 3; x++) for (int y = 0; y < 3; y++)
                tiles[x][y] = new Tile(this, x, y);
        }

        @Override public IsoGridSquare getGridSquare(int x, int y, int z) {
            return z == 1 && x >= 0 && x < 3 && y >= 0 && y < 3 ? tiles[x][y] : null;
        }
    }

    private static final class Tile extends IsoGridSquare {
        private final Room room;
        private final int x, y;
        private final ArrayList<IsoMovingObject> moving = new ArrayList<>(), bodies = new ArrayList<>();
        IsoChunk chunk;
        IsoBrokenGlass glass;
        BaseVehicle vehicle;
        boolean fire, intersect, slope, stairs, unsafe, blocked;

        Tile(Room room, int x, int y) {
            super(room, null, x, y, 1);
            this.room = room;
            this.x = x;
            this.y = y;
            chunk = new IsoChunk(room);
        }
        @Override public IsoCell getCell() { return room; }
        @Override public IsoChunk getChunk() { return chunk; }
        @Override public int getX() { return x; }
        @Override public int getY() { return y; }
        @Override public int getZ() { return 1; }
        @Override public boolean TreatAsSolidFloor() { return true; }
        @Override public boolean isSafeToSpawn() { return !unsafe; }
        @Override public boolean HasStairs() { return stairs; }
        @Override public boolean hasSlopedSurface() { return slope; }
        @Override public boolean haveFire() { return fire; }
        @Override public IsoBrokenGlass getBrokenGlass() { return glass; }
        @Override public BaseVehicle getVehicleContainer() { return vehicle; }
        @Override public boolean isVehicleIntersecting() { return intersect; }
        @Override public ArrayList<IsoMovingObject> getMovingObjects() { return moving; }
        @Override public ArrayList<IsoMovingObject> getStaticMovingObjects() { return bodies; }
        @Override public boolean isBlockedTo(IsoGridSquare other) { return blocked; }
    }

    private static int checks;

    private static void check(boolean ok, String label) {
        checks++;
        if (!ok) throw new AssertionError(label);
    }

    // No patient object is required for the grid queries in the compile-only runtime.
    private static boolean accepts(Tile tile, float x) {
        return SCRescueRest.canRestore(null, tile, 1.5f, 1.5f, x, 1.5f, 1f);
    }

    public static void main(String[] args) {
        Room room = new Room();
        Tile seat = room.tiles[1][1];
        check(accepts(seat, 1.5f), "open seat");
        check(!accepts(seat, Float.NaN) && !accepts(seat, 2f), "wrong coordinate");
        check(!SCRescueRest.canRestore(null, seat, 1.5f, 1.5f, 1.5f, 1.5f, 0f), "wrong floor");
        check(!SCRescueRest.canRestore(null, seat, 0.5f, 1.5f, 1.5f, 1.5f, 1f), "start in another tile");
        check(!accepts(new Tile(room, 1, 1), 1.5f), "stale square");
        seat.unsafe = true;
        check(!accepts(seat, 1.5f), "spawn veto");
        seat.unsafe = false;
        seat.glass = new IsoBrokenGlass();
        check(seat.isSafeToSpawn() && !accepts(seat, 1.5f), "glass despite a clear spawn test");
        seat.glass = null;
        seat.slope = true;
        check(!accepts(seat, 1.5f), "slope");
        seat.slope = false;
        seat.stairs = true;
        check(!accepts(seat, 1.5f), "tread");
        seat.stairs = false;
        seat.fire = true;
        check(!accepts(seat, 1.5f), "fire");
        seat.fire = false;
        seat.vehicle = new BaseVehicle();
        check(!accepts(seat, 1.5f), "vehicle");
        seat.vehicle = null;
        seat.intersect = true;
        check(!accepts(seat, 1.5f), "vehicle overlap");
        seat.intersect = false;
        seat.bodies.add(new IsoMovingObject());
        check(!accepts(seat, 1.5f), "body");
        seat.bodies.clear();
        seat.moving.add(new IsoMovingObject() {
            @Override public float getX() { return 1.6f; }
            @Override public float getY() { return 1.6f; }
        });
        check(!accepts(seat, 1.5f), "another mover");
        seat.moving.clear();

        for (Tile[] row : room.tiles) for (Tile q : row) if (q != seat) q.glass = new IsoBrokenGlass();
        check(!accepts(seat, 1.5f), "all heel positions obstructed");
        room.tiles[2][1].glass = null;
        check(accepts(seat, 1.5f), "one safe orientation");
        check(!accepts(seat, 1.23f), "back hand would land on glass");
        room.tiles[0][1].glass = null;
        check(accepts(seat, 1.23f), "same sub-tile seat safe after removal");
        seat.blocked = true;
        check(!accepts(seat, 1.23f), "cannot reach through a wall");
        seat.blocked = false;
        seat.chunk = null;
        check(!accepts(seat, 1.23f), "unloaded");
        System.out.println("RESCUE_RESTORE_PASS checks=" + checks);
    }
}
