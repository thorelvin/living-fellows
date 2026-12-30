// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.ArrayList;
import java.util.List;
import zombie.characters.IsoPlayer;
import zombie.core.properties.PropertyContainer;
import zombie.iso.IsoCell;
import zombie.iso.IsoChunk;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoMovingObject;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.areas.IsoRoom;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteGrid;
import zombie.seating.SeatingManager;

/** A six-square bedroom using the compile-only engine shapes. */
public final class SCBedFrameTest {
    private static final class Room extends IsoCell {
        final IsoRoom bedroom = new IsoRoom();
        final Tile[] tiles = new Tile[6];
        Room() {
            super(3,2);
            for (int i=0; i<6; ++i) tiles[i] = new Tile(this, i%3, i/3);
        }
        @Override public IsoGridSquare getGridSquare(int x,int y,int z) {
            return x>=0 && y>=0 && x<3 && y<2 && z==1 ? tiles[3*y+x] : null;
        }
    }

    private static final class Tile extends IsoGridSquare {
        final Room cell;
        final int x,y;
        final List<IsoObject> objects = new ArrayList<>();
        final ArrayList<IsoMovingObject> moving = new ArrayList<>(), bodies = new ArrayList<>();
        IsoChunk chunk;
        IsoRoom room;
        boolean blocked, wall, fire;
        Tile(Room cell,int x,int y) {
            super(cell,null,x,y,1);
            this.cell=cell;
            this.x=x;
            this.y=y;
            room=cell.bedroom;
            chunk=new IsoChunk(cell);
            objects.add(new IsoObject()); // floor decoration
        }
        @Override public IsoCell getCell() { return cell; }
        @Override public IsoChunk getChunk() { return chunk; }
        @Override public IsoRoom getRoom() { return room; }
        @Override public int getX() { return x; }
        @Override public int getY() { return y; }
        @Override public int getZ() { return 1; }
        @Override public boolean TreatAsSolidFloor() { return true; }
        @Override public boolean isSolidTrans() { return x<2; } // the bed itself
        @Override public boolean isWallTo(IsoGridSquare other) { return wall; }
        @Override public boolean isBlockedTo(IsoGridSquare other) { return blocked; }
        @Override public boolean haveFire() { return fire; }
        @Override public List<IsoObject> getObjects() { return objects; }
        @Override public ArrayList<IsoMovingObject> getMovingObjects() { return moving; }
        @Override public ArrayList<IsoMovingObject> getStaticMovingObjects() { return bodies; }
    }

    private static final class Patient extends IsoPlayer {
        final Tile post;
        float x=2.5f;
        Patient(Tile post) {
            super(post.cell,null,2,1,1,false);
            this.post=post;
        }
        @Override public IsoCell getCell() { return post.cell; }
        @Override public IsoGridSquare getCurrentSquare() { return post; }
        @Override public IsoGridSquare getMovingSquare() { return post; }
        @Override public float getX() { return x; }
        @Override public float getY() { return 1.5f; }
        @Override public float getZ() { return 1; }
    }

    private static final class Manager extends SeatingManager {
        String facing="S";
        IsoObject mismatched;
        @Override public String getFacingDirection(IsoObject part) {
            if (part == mismatched) return "N";
            if ("side".equals(facing)) return part.getSquare().getX() == 0 ? "W" : "E";
            return facing;
        }
    }

    private static final class Grid extends IsoSpriteGrid {
        int height=2;
        @Override public int getWidth() { return 2; }
        @Override public int getHeight() { return height; }
        @Override public int getSpriteGridPosX(IsoSprite s) { return ((Sprite)s).slot%2; }
        @Override public int getSpriteGridPosY(IsoSprite s) { return ((Sprite)s).slot/2; }
    }

    private static final class Sprite extends IsoSprite {
        Grid grid;
        final int slot;
        Sprite(Grid grid, int slot) { this.grid=grid; this.slot=slot; }
        @Override public IsoSpriteGrid getSpriteGrid() { return grid; }
    }

    private static final class Props extends PropertyContainer {
        int surface=16;
        String facing="S";
        IsoFlagType kind=IsoFlagType.bed;
        @Override public int getSurface() { return surface; }
        @Override public boolean has(IsoFlagType flag) { return kind==flag; }
        @Override public String get(String key) { return key.equals("Facing") ? facing : null; }
    }

    private static final class Part extends IsoObject {
        final Sprite sprite;
        final Props props = new Props();
        Part(Grid grid, Tile tile) {
            square=tile;
            sprite=new Sprite(grid, tile.x+2*tile.y);
        }
        @Override public IsoGridSquare getSquare() { return square; }
        @Override public IsoSprite getSprite() { return sprite; }
        @Override public PropertyContainer getProperties() { return props; }
    }

    private static int checks;
    private static void check(boolean ok, String label) {
        ++checks;
        if (!ok) throw new AssertionError(label);
    }

    public static void main(String[] args) {
        Room room=new Room();
        Manager manager=new Manager();
        Tile pillow=room.tiles[1], foot=room.tiles[4], aisle=room.tiles[2], post=room.tiles[5];
        Patient actor=new Patient(post);
        Grid grid=new Grid();
        for (Tile t : room.tiles) if (t.x<2) t.objects.add(new Part(grid,t));
        Part piece=(Part)pillow.objects.get(1), end=(Part)foot.objects.get(1);
        SCBedFrame frame=SCBedFrame.at(actor,end,manager);
        check(frame!=null && frame.intact(actor,manager), "complete south bed");
        var pose=frame.pose.frame(0f);
        check(pose.x()==-1f && pose.z()==.620f && Math.abs(pose.y()-(.122+Math.sqrt(6)/6))<.00001,
                "surface and correct lane");
        check(SCBedFrame.at(actor,piece,manager)==null, "pillow is not foot");
        check(SCBedFrame.at(actor,new Part(grid,foot),manager)==null, "unplaced foot");
        check(!frame.intact(new Patient(post),manager), "another patient at same post");
        actor.x=2.501f;
        check(!frame.intact(actor,manager), "displaced patient");
        actor.x=2.8f;
        check(SCBedFrame.at(actor,end,manager)==null, "off-centre post");
        actor.x=2.5f;
        pillow.objects.remove(piece);
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "missing pillow");
        Part copy=new Part(grid,pillow);
        pillow.objects.add(copy);
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)!=null, "replaced in same slot");
        pillow.objects.add(piece);
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "duplicate pillow");
        pillow.objects.remove(copy);
        piece.props.surface++;
        check(!frame.intact(actor,manager), "changed pillow height");
        piece.props.surface--;
        end.props.surface++;
        check(!frame.intact(actor,manager), "changed foot height");
        end.props.surface--;
        piece.props.facing="W";
        check(!frame.intact(actor,manager), "rotated pillow");
        piece.props.facing="S";
        manager.facing="E";
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "wrong seating direction");
        manager.facing="side";
        SCBedFrame lateral=SCBedFrame.at(actor,end,manager);
        check(lateral!=null && lateral.intact(actor,manager), "paired side seats on south bed");
        manager.mismatched=piece;
        check(!lateral.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "mismatched side seat");
        manager.mismatched=null;
        manager.facing="S";
        grid.height=1;
        check(!frame.intact(actor,manager), "changed dimensions");
        grid.height=2;
        piece.sprite.grid=new Grid();
        check(!frame.intact(actor,manager), "unrelated furniture grid");
        piece.sprite.grid=grid;
        copy.props.kind=null;
        copy.props.surface=0;
        pillow.objects.add(copy);
        check(frame.intact(actor,manager), "harmless decoration");
        for (var flag : new IsoFlagType[]{IsoFlagType.solid,IsoFlagType.solidtrans}) {
            copy.props.kind=flag;
            check(!frame.intact(actor,manager), "obstructing solid");
        }
        copy.props.kind=null;
        copy.props.surface=8;
        check(!frame.intact(actor,manager), "raised obstacle");
        pillow.objects.remove(copy);
        foot.moving.add(new IsoMovingObject());
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "occupied mattress");
        foot.moving.clear();
        pillow.bodies.add(new IsoMovingObject());
        check(!frame.intact(actor,manager), "remains");
        pillow.bodies.clear();
        foot.wall=true;
        check(!frame.intact(actor,manager), "barrier from bed side");
        foot.wall=false;
        aisle.blocked=true;
        check(!frame.intact(actor,manager) && SCBedFrame.at(actor,end,manager)==null, "blocked aisle");
        aisle.blocked=false;
        aisle.fire=true;
        check(!frame.intact(actor,manager), "fire on approach");
        aisle.fire=false;
        pillow.room=new IsoRoom();
        check(!frame.intact(actor,manager), "unrelated room");
        pillow.room=room.bedroom;
        pillow.chunk=null;
        check(!frame.intact(actor,manager), "unloaded square");
        pillow.chunk=new IsoChunk(room);
        check(frame.intact(actor,manager), "all fixture changes reversed");
        while (foot.objects.size()<64) foot.objects.add(new IsoObject());
        check(frame.intact(actor,manager), "bounded decoration");
        foot.objects.add(new IsoObject());
        check(!frame.intact(actor,manager), "object overrun");
        System.out.println("BED_FRAME_PASS checks=" + checks);
    }
}
