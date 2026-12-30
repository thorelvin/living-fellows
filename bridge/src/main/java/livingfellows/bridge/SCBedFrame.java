// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import zombie.characters.IsoPlayer;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.sprite.IsoSpriteGrid;
import zombie.seating.SeatingManager;

/** A single verified east-side patient post alongside a south-facing double bed.
 * Keep the four actual objects. A replacement must not inherit the patient. */
final class SCBedFrame {
    private final IsoObject[] parts = new IsoObject[4];
    private final int[] surfaces = new int[4];
    private final IsoPlayer patient;
    private final IsoGridSquare post;
    private final IsoSpriteGrid grid;
    private final float x, y;
    final SCBedRest pose;

    private SCBedFrame(IsoPlayer actor, IsoObject foot, IsoSpriteGrid grid) {
        patient = actor;
        this.grid = grid;
        post = actor.getCurrentSquare();
        x = actor.getX();
        y = actor.getY();
        float top = Math.max(.11f, Math.min(48, foot.getProperties().getSurface()) / 96f);
        pose = new SCBedRest(post.getX() - .5f - x, post.getY() - y, top);
    }

    static SCBedFrame at(SCNativeCompanion actor, IsoObject foot) {
        return at(actor, foot, SeatingManager.getInstance());
    }

    // Geometry only. The production entry owns patient eligibility.
    static SCBedFrame at(IsoPlayer actor, IsoObject foot, SeatingManager manager) {
        if (actor == null || manager == null) return null;
        IsoGridSquare here = actor.getCurrentSquare();
        if (here == null || here.getRoom() == null || here.getZ() != actor.getZ()
                || foot == null || foot.getSquare() == null || foot.getSprite() == null
                || foot.getProperties() == null || !foot.getProperties().has(IsoFlagType.bed)
                || foot.getSquare().getX() != here.getX() - 1 || foot.getSquare().getY() != here.getY()
                || foot.getSquare().getZ() != here.getZ()
                || !(Math.abs(actor.getX() - here.getX() - .5f) <= .19f)
                || !(Math.abs(actor.getY() - here.getY() - .5f) <= .19f)) return null;
        IsoSpriteGrid g = foot.getSprite().getSpriteGrid();
        if (g == null || here.getCell() == null) return null;
        SCBedFrame frame = new SCBedFrame(actor, foot, g);
        return frame.check(actor, manager, true) && frame.parts[3] == foot ? frame : null;
    }

    private IsoGridSquare tile(int i) {
        return post.getCell().getGridSquare(post.getX()-2+i%2, post.getY()-1+i/2, post.getZ());
    }

    // Repeat the bounded identity scan. A still-present piece could now
    // share its tile with another bed or a new obstacle. Leave decals alone.
    private IsoObject piece(IsoGridSquare tile, int index) {
        var objects = tile.getObjects();
        if (objects == null || objects.size() > 64) return null;
        IsoObject found = null;
        for (int i=0; i<objects.size(); ++i) {
            IsoObject o = objects.get(i);
            if (o == null) return null;
            var p = o.getProperties();
            if (p != null && p.has(IsoFlagType.bed)) {
                var sprite = o.getSprite();
                if (found != null || o.getSquare() != tile || !"S".equals(p.get("Facing"))
                        || sprite == null || sprite.getSpriteGrid() != grid
                        || grid.getSpriteGridPosX(sprite) != index%2
                        || grid.getSpriteGridPosY(sprite) != index/2) return null;
                found = o;
            } else if (o.isMovedThumpable() || o.getSurfaceOffset() > 0 || o.getContainer() != null
                    || p != null && (p.getSurface() > 0 || p.has(IsoFlagType.solid)
                    || p.has(IsoFlagType.solidtrans))) return null;
        }
        return found;
    }

    private static boolean safe(IsoGridSquare tile, IsoGridSquare post) {
        return tile != null && tile.getCell() == post.getCell() && tile.getChunk() != null
            && tile.getRoom() == post.getRoom() && tile.getVehicleContainer() == null
            && tile.TreatAsSolidFloor() && !tile.HasStairs() && !tile.hasSlopedSurface()
            && !tile.haveFire() && tile.getBrokenGlass() == null && !tile.isVehicleIntersecting()
            && tile.getStaticMovingObjects() != null && tile.getStaticMovingObjects().isEmpty();
    }

    private static boolean barrier(IsoGridSquare a, IsoGridSquare b) {
        return a.isWallTo(b) || a.isWindowTo(b) || a.isDoorTo(b) || a.isHoppableTo(b)
            || b.isWallTo(a) || b.isWindowTo(a) || b.isDoorTo(a) || b.isHoppableTo(a);
    }

    boolean intact(SCNativeCompanion actor) {
        return intact(actor, SeatingManager.getInstance());
    }

    boolean intact(IsoPlayer actor, SeatingManager manager) {
        return check(actor, manager, false);
    }

    private boolean check(IsoPlayer actor, SeatingManager manager, boolean bind) {
        if (actor != patient || manager == null || grid.getWidth() != 2 || grid.getHeight() != 2
                || post != actor.getCurrentSquare() || post != actor.getMovingSquare()
                || post.getRoom() == null || post.getCell() == null || post.getCell() != actor.getCell()
                || post != post.getCell().getGridSquare(post.getX(),post.getY(),post.getZ())
                || actor.getX() != x || actor.getY() != y || actor.getZ() != post.getZ()
                || !safe(post,post) || post.isSolid() || post.isSolidTrans()) return false;
        IsoGridSquare aisle = post.getCell().getGridSquare(post.getX(), post.getY()-1, post.getZ());
        if (!safe(aisle, post) || aisle.isSolid() || aisle.isSolidTrans()
                || post.isBlockedTo(aisle) || aisle.isBlockedTo(post)) return false;
        for (int i=0; i<4; ++i) {
            IsoGridSquare square = tile(i);
            if (!safe(square, post) || square.getMovingObjects() == null
                    || !square.getMovingObjects().isEmpty()) return false;
            IsoObject part = piece(square, i);
            if (part == null) return false;
            int height = part.getProperties().getSurface();
            if (bind) {
                parts[i] = part;
                surfaces[i] = height;
            } else if (parts[i] != part || surfaces[i] != height) return false;
        }
        // Facing describes the full mattress. Some south-facing double
        // beds have side-entry seats along both columns instead of a foot
        // seat. Verify the complete pair of sides before accepting that layout.
        String foot = manager.getFacingDirection(parts[3]);
        boolean sideEntry = "E".equals(foot) && "E".equals(manager.getFacingDirection(parts[1]))
            && "W".equals(manager.getFacingDirection(parts[0])) && "W".equals(manager.getFacingDirection(parts[2]));
        return ("S".equals(foot) || sideEntry)
            && !barrier(post,tile(3)) && !barrier(aisle,tile(1)) && !barrier(tile(1),tile(3));
    }
}
