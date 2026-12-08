// SPDX-License-Identifier: MIT
package zombie.iso;

import java.util.ArrayList;
import zombie.characters.IsoSurvivor;
import zombie.characters.IsoZombie;

public class IsoCell {
    public final boolean[] playerCutawaysDirty = new boolean[4];
    public IsoCell(int width, int height) {}
    public IsoGridSquare getGridSquare(double x, double y, double z) { return null; }
    public IsoGridSquare getGridSquare(int x, int y, int z) { return null; }
    public IsoGridSquare getGridSquare(Double x, Double y, Double z) { return null; }
    public IsoChunkMap getChunkMap(int playerIndex) { return null; }
    public IsoChunk getChunkForGridSquare(int x, int y, int z) { return null; }
    public void invalidatePeekedRoom(int playerIndex) {}
    public ArrayList<IsoSurvivor> getSurvivorList() { return null; }
    public ArrayList<IsoZombie> getZombieList() { return null; }
    public java.util.Set<IsoMovingObject> getObjectList() { return null; }
    public java.util.Set<IsoMovingObject> getAddList() { return null; }
}
