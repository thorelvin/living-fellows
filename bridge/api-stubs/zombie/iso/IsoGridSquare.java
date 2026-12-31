// SPDX-License-Identifier: MIT
package zombie.iso;

import java.util.ArrayList;
import zombie.iso.objects.IsoBrokenGlass;
import zombie.iso.objects.GridSquareEdge;
import zombie.iso.objects.IsoThumpable;
import zombie.iso.objects.IsoTree;
import zombie.iso.objects.IsoWindow;
import zombie.iso.objects.IsoWindowFrame;
import zombie.vehicles.BaseVehicle;
import zombie.iso.areas.IsoRoom;

public class IsoGridSquare {
    public zombie.core.properties.PropertyContainer getProperties() { return null; }
    public IsoGridSquare(IsoCell cell, SliceY slice, int x, int y, int z) {}
    public boolean TreatAsSolidFloor() { return false; }
    public IsoCell getCell() { return null; }
    public IsoGridSquare getAdjacentSquare(IsoDirections direction) { return null; }
    public IsoChunk getChunk() { return null; }
    public int getX() { return 0; }
    public int getY() { return 0; }
    public int getZ() { return 0; }
    public int getPlayerCutawayFlag(int playerIndex, long timeMs) { return 0; }
    public ArrayList<IsoMovingObject> getMovingObjects() { return null; }
    public java.util.List<IsoObject> getObjects() { return null; }
    public IsoRoom getRoom() { return null; }
    public boolean isOutside() { return false; }
    public boolean isCouldSee(int playerIndex) { return false; }
    public ArrayList<IsoMovingObject> getStaticMovingObjects() { return null; }
    public java.util.List<IsoObject> getSpecialObjects() { return null; }
    public boolean isBlockedTo(IsoGridSquare other) { return false; }
    public boolean isSomethingTo(IsoGridSquare other) { return false; }
    public boolean isFree(boolean ignoreMovingObjects) { return false; }
    public boolean isSafeToSpawn() { return false; }
    public boolean isSolid() { return false; }
    public boolean isSolidTrans() { return false; }
    public boolean testCollideAdjacent(IsoMovingObject actor, int dx, int dy, int dz) { return false; }
    public boolean testPathFindAdjacent(IsoMovingObject actor, int dx, int dy, int dz) { return false; }
    public boolean HasStairs() { return false; }
    public zombie.iso.SpriteDetails.IsoObjectType getStairs() { return null; }
    public float getApparentZ(float dx, float dy) { return 0; }
    public boolean isVehicleIntersecting() { return false; }
    public boolean HasTree() { return false; }
    public boolean hasBush() { return false; }
    public IsoTree getTree() { return null; }
    public boolean hasWater() { return false; }
    public boolean haveFire() { return false; }
    public boolean hasSlopedSurface() { return false; }
    public IsoBrokenGlass getBrokenGlass() { return null; }
    public BaseVehicle getVehicleContainer() { return null; }
    public IsoWindow getWindowTo(IsoGridSquare other) { return null; }
    public IsoThumpable getWindowThumpableTo(IsoGridSquare other) { return null; }
    public IsoWindowFrame getWindowFrameTo(IsoGridSquare other) { return null; }
    public IsoObject getDoorTo(IsoGridSquare other) { return null; }
    public IsoObject getGarageDoor(boolean north) { return null; }
    public IsoObject getDoorOrWindow(boolean north) { return null; }
    public boolean isDoorTo(IsoGridSquare other) { return false; }
    public boolean isWallTo(IsoGridSquare other) { return false; }
    public boolean isWall(GridSquareEdge edge) { return false; }
    public boolean isHoppable(GridSquareEdge edge) { return false; }
    public boolean isWindowTo(IsoGridSquare other) { return false; }
    public IsoObject getDoor(GridSquareEdge edge) { return null; }
    public IsoWindow getWindow(GridSquareEdge edge) { return null; }
    public IsoThumpable getThumpableWindow(GridSquareEdge edge) { return null; }
    public IsoWindowFrame getWindowFrame(GridSquareEdge edge) { return null; }
    public IsoThumpable getHoppableThumpableTo(IsoGridSquare other) { return null; }
    public IsoObject getHoppableTo(IsoGridSquare other) { return null; }
    public IsoObject getWallHoppableTo(IsoGridSquare other) { return null; }
    public boolean isHoppableTo(IsoGridSquare other) { return false; }
    public boolean isPlayerAbleToHopWallTo(IsoDirections direction, IsoGridSquare other) { return false; }
}
