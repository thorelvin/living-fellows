// SPDX-License-Identifier: MIT
package zombie.core;

import java.util.function.Consumer;

/** Compile-only signatures from the stock translation loader. */
public final class Translator {
    public static Language getLanguage() { return null; }
    public static Language getDefaultLanguage() { return null; }
    public static void forLanguageStack(Consumer<Language> visitor) {}
}
