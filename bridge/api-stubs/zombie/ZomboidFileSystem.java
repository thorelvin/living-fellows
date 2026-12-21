// SPDX-License-Identifier: MIT
package zombie;

import java.io.File;
import java.util.List;

/** Compile-only path resolver for game and mod map data. */
public class ZomboidFileSystem {
    public static final ZomboidFileSystem instance = new ZomboidFileSystem();
    public String getString(String relativePath) { return relativePath; }
    public List<String> getModIDs() { return List.of(); }
    public static boolean isPlainFolderName(String name) { return false; }
    public void walkGameAndModFiles(String folder, boolean recursive, IWalkFilesVisitor visitor) {}

    public interface IWalkFilesVisitor {
        void visit(File file, String folder);
    }
}
