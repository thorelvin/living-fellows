// SPDX-License-Identifier: MIT
package zombie.iso.objects;
import zombie.iso.IsoObject;
import zombie.characters.IsoGameCharacter;
public class IsoWindow extends IsoObject {
    public int getObjectIndex() { return -1; }
    public boolean IsOpen() { return false; }
    public boolean isDestroyed() { return false; }
    public boolean isGlassRemoved() { return false; }
    public boolean canClimbThrough(IsoGameCharacter character) { return false; }
    public static boolean isTopOfSheetRopeHere(zombie.iso.IsoGridSquare square) { return false; }
    public void ToggleWindow(IsoGameCharacter character) {}
}
