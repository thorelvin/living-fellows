// SPDX-License-Identifier: MIT

import com.sun.management.ThreadMXBean;
import java.io.Reader;
import java.io.StringReader;
import java.lang.management.ManagementFactory;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.function.LongSupplier;
import java.util.regex.Pattern;

/** Runs clean-room Lua sources with the Kahlua compiler bundled by the game. */
public final class KahluaTestRunner {
    private static final ClassLoader LOADER = KahluaTestRunner.class.getClassLoader();

    public static void main(String[] args) throws Exception {
        if (args.length == 0) {
            throw new IllegalArgumentException("Pass Lua files in execution order");
        }

        if (args[0].equals("--groups")) {
            boolean benchmark = args.length == 3 && args[2].equals("--benchmark-golden");
            boolean record = (args.length == 4 || args.length == 5) && args[2].equals("--record-golden");
            if (args.length != 2 && !benchmark && !record
                    || args.length == 5 && !args[4].equals("--expand-golden")) {
                throw new IllegalArgumentException(
                    "Usage: --groups list [--benchmark-golden | --record-golden output [--expand-golden]]");
            }
            Path recording = record ? Path.of(args[3]) : null;
            boolean expand = args.length == 5;
            String name = null;
            Path golden = null;
            List<String> files = new ArrayList<>();
            int groups = 0;
            for (String line : Files.readAllLines(Path.of(args[1]), StandardCharsets.UTF_8)) {
                if (line.isBlank()) continue;
                if (line.startsWith("--group ")) {
                    if (name != null) {
                        if (record) throw new IllegalArgumentException("Select one golden group to record");
                        runGroup(name, files, golden, null, false, benchmark);
                        groups++;
                    }
                    name = line.substring(8).trim();
                    golden = null;
                    files = new ArrayList<>();
                } else if (line.startsWith("--golden ")) {
                    if (name == null || golden != null || !files.isEmpty()) {
                        throw new IllegalArgumentException("A golden path belongs directly after its group");
                    }
                    golden = Path.of(line.substring(9));
                } else {
                    if (name == null) throw new IllegalArgumentException("A file precedes its group");
                    files.add(line);
                }
            }
            if (name == null) throw new IllegalArgumentException("No Lua groups were supplied");
            runGroup(name, files, golden, recording, expand, benchmark);
            System.out.println("Kahlua groups PASS count=" + (groups + 1));
        } else {
            runGroup("files", List.of(args), null, null, false, false);
        }
    }

    private static void runGroup(String name, List<String> files, Path golden,
                                 Path recording, boolean expand, boolean benchmark) throws Exception {
        if (name.isBlank() || files.isEmpty()) {
            throw new IllegalArgumentException("A Lua group requires a name and files");
        }
        if (benchmark && golden == null) {
            throw new IllegalArgumentException("Timing requires a golden test group");
        }
        // Production modules and their fixture share a world within a scenario;
        // the next group gets a new environment and thread, even in this JVM.
        Class<?> platformType = Class.forName("se.krka.kahlua.j2se.J2SEPlatform", true, LOADER);
        Class<?> platformInterface = Class.forName("se.krka.kahlua.vm.Platform", true, LOADER);
        Class<?> tableType = Class.forName("se.krka.kahlua.vm.KahluaTable", true, LOADER);
        Class<?> compilerType = Class.forName("se.krka.kahlua.luaj.compiler.LuaCompiler", true, LOADER);
        Class<?> threadType = Class.forName("se.krka.kahlua.vm.KahluaThread", true, LOADER);

        Object platform = platformType.getMethod("getInstance").invoke(null);
        Object environment = platformType.getMethod("newEnvironment").invoke(platform);
        // Real Java values as game code leaves them in Lua tables: a boxed
        // Float (not a Lua number) and an arbitrary object, both userdata.
        var rawset = tableType.getMethod("rawset", Object.class, Object.class);
        rawset.invoke(environment, "SC_TEST", true);
        rawset.invoke(environment, "SC_TEST_GROUP", name);
        rawset.invoke(environment, "SC_TEST_BOXED_FLOAT", Float.valueOf(0.75f));
        rawset.invoke(environment, "SC_TEST_JAVA_OBJECT", new Object());
        if (expand) rawset.invoke(environment, "SC_TEST_MATRIX_RAW", true);
        if (benchmark && (name.equals("camp-worker-loop") || name.equals("work-steps")
                || name.equals("target-rule-budget"))) {
            long epoch = System.nanoTime();
            rawset.invoke(environment, "SC_TEST_NANO_TIME", benchmarkCounter(() -> System.nanoTime() - epoch));
            if (!(ManagementFactory.getThreadMXBean() instanceof ThreadMXBean allocation)
                    || !allocation.isThreadAllocatedMemorySupported()) {
                throw new IllegalStateException("Worker benchmark requires thread allocation accounting");
            }
            if (!allocation.isThreadAllocatedMemoryEnabled()) allocation.setThreadAllocatedMemoryEnabled(true);
            rawset.invoke(environment, "SC_TEST_THREAD_ALLOCATED_BYTES",
                benchmarkCounter(allocation::getCurrentThreadAllocatedBytes));
        }
        Object thread = threadType.getConstructor(platformInterface, tableType).newInstance(platform, environment);
        var ownerField = threadType.getDeclaredField("debugOwnerThread");
        ownerField.setAccessible(true);
        ownerField.set(thread, Thread.currentThread());
        var load = compilerType.getMethod("loadis", Reader.class, String.class, tableType);
        var pcall = threadType.getMethod("pcall", Object.class, Object[].class);

        var rawget = tableType.getMethod("rawget", Object.class);
        List<String> completed = new ArrayList<>();
        long luaNanos = 0;
        for (String argument : files) {
            Path file = Path.of(argument).toAbsolutePath().normalize();
            Object closure;
            Object captures = rawget.invoke(environment, "SC_TEST_LOCAL_CAPTURES");
            String fileName = file.getFileName().toString();
            Object captureNames = captures == null ? null : rawget.invoke(captures, fileName);
            Object wrappers = rawget.invoke(environment, "SC_TEST_LOCAL_WRAPPERS");
            Object wrapperNames = wrappers == null ? null : rawget.invoke(wrappers, fileName);
            Object probes = rawget.invoke(environment, "SC_TEST_LOCAL_PROBES");
            Object probeRows = probes == null ? null : rawget.invoke(probes, fileName);
            try (Reader reader = openLuaSource(file, captureNames, wrapperNames, probeRows, rawget)) {
                closure = load.invoke(null, reader, file.toString(), environment);
            }
            long started = benchmark ? System.nanoTime() : 0;
            Object[] result = (Object[]) pcall.invoke(thread, closure, new Object[0]);
            if (benchmark) luaNanos += System.nanoTime() - started;
            if (result.length == 0 || !Boolean.TRUE.equals(result[0])) {
                String detail = result.length > 1 ? String.valueOf(result[1]) : "unknown Kahlua failure";
                if (result.length > 2) {
                    StringBuilder diagnostic = new StringBuilder(detail);
                    for (int index = 2; index < result.length; index++) {
                        diagnostic.append(System.lineSeparator()).append(String.valueOf(result[index]));
                    }
                    detail = diagnostic.toString();
                }
                throw new AssertionError("[" + name + "] " + file + ": " + detail);
            }
            completed.add(file.getFileName().toString());
        }
        Object report = rawget.invoke(environment, "SC_TEST_REPORT");
        if (report != null) {
            System.out.println(String.valueOf(report));
        }
        Object observations = rawget.invoke(environment, "SC_TEST_GOLDEN");
        if (golden != null || recording != null || observations != null) {
            if (golden == null || !(observations instanceof String rows) || rows.isEmpty()) {
                throw new AssertionError("[" + name + "] golden scenario requires a path and non-empty observations");
            }
            checkGolden(name, golden, recording, rows.endsWith("\n") ? rows : rows + "\n");
        }
        if (benchmark) {
            System.out.printf(Locale.ROOT, "GOLDEN_TIMING group=%s lua_ms=%.3f%n", name, luaNanos * 1e-6);
            Object timings = rawget.invoke(environment, "SC_TEST_TIMINGS");
            if (timings != null) benchmarkCustody(tableType, rawget, pcall, thread, timings);
        }
        System.out.println("Kahlua PASS [" + name + "]: "
            + (name.equals("files") ? String.join(", ", completed) : completed.size() + " files"));
    }


    private static Object benchmarkCounter(LongSupplier counter) throws Exception {
        Class<?> function = Class.forName("se.krka.kahlua.vm.JavaFunction", true, LOADER);
        Class<?> frame = Class.forName("se.krka.kahlua.vm.LuaCallFrame", true, LOADER);
        Method push = frame.getMethod("push", Object.class);
        return Proxy.newProxyInstance(LOADER, new Class<?>[] { function },
            (proxy, method, arguments) -> switch (method.getName()) {
                case "call" -> push.invoke(arguments[0], (double) counter.getAsLong());
                case "toString" -> "Worker benchmark counter";
                case "hashCode" -> System.identityHashCode(proxy);
                case "equals" -> proxy == arguments[0];
                default -> throw new UnsupportedOperationException(method.getName());
            });
    }

    private static Reader openLuaSource(Path file, Object requestedCaptures, Object requestedWrappers,
                                        Object probeRows, Method rawget) throws Exception {
        if (requestedCaptures == null && requestedWrappers == null && probeRows == null) {
            return Files.newBufferedReader(file, StandardCharsets.UTF_8);
        }

        // Fixtures may inspect lexical functions or wrap the production body
        // for call counts without distributing test hooks in the mod.
        String fileName = file.getFileName().toString();
        if (!fileName.matches("[A-Za-z_]\\w*\\.lua")) {
            throw new IllegalArgumentException("Invalid Lua test instrumentation for " + fileName);
        }
        String module = fileName.substring(0, fileName.length() - 4);
        String[] captures = testLocalNames(fileName, requestedCaptures);
        String[] wrappers = testLocalNames(fileName, requestedWrappers);
        String source = Files.readString(file, StandardCharsets.UTF_8);
        if (probeRows != null) source = applyLocalProbes(fileName, source, probeRows, rawget);
        var end = Pattern.compile("(?m)^return [A-Za-z_]\\w*\\s*\\z").matcher(source);
        int insertion = end.find() ? end.start() : source.length();

        var setup = new StringBuilder();
        for (String name : wrappers) {
            setup.append(name).append(" = SC_TEST_WRAP_LOCAL(\"").append(module)
                    .append("\", \"").append(name).append("\", ").append(name).append(")\n");
        }
        if (captures.length > 0) {
            setup.append("SC_TEST_CAPTURED_LOCALS = SC_TEST_CAPTURED_LOCALS or {}\n")
                    .append("SC_TEST_CAPTURED_LOCALS.").append(module).append(" = {");
            for (String name : captures) setup.append(name).append(" = ").append(name).append(",");
            setup.append("}\n");
        }
        return new StringReader(source.substring(0, insertion) + "\n" + setup + source.substring(insertion));
    }

    // Some values (such as the ordered additions to a running score) never
    // leave their function. Probe exact source in the isolated test load so
    // their observation cannot add work to the shipped combat loop.
    private static String applyLocalProbes(String fileName, String source,
                                            Object rows, Method rawget) throws Exception {
        for (int index = 1; ; index++) {
            Object row = rawget.invoke(rows, (double) index);
            if (row == null) return source;
            Object match = rawget.invoke(row, 1.0);
            Object replacement = rawget.invoke(row, 2.0);
            if (!(match instanceof String needle) || needle.isEmpty()
                    || !(replacement instanceof String code)) {
                throw new IllegalArgumentException("Invalid Lua probe " + fileName + " #" + index);
            }
            int offset = source.indexOf(needle);
            if (offset < 0 || source.indexOf(needle, offset + 1) >= 0) {
                throw new IllegalArgumentException("Lua probe must match once: "
                    + fileName + " #" + index + " (" + needle + ")");
            }
            source = source.substring(0, offset) + code + source.substring(offset + needle.length());
        }
    }


    private static String[] testLocalNames(String fileName, Object requested) {
        if (requested == null) return new String[0];
        String names = requested.toString();
        if (!names.matches("[A-Za-z_]\\w*( [A-Za-z_]\\w*)*")) {
            throw new IllegalArgumentException("Invalid Lua test local names for " + fileName);
        }
        return names.split(" ");
    }


    private static void checkGolden(String name, Path golden, Path recording, String actual) throws Exception {
        if (recording != null) {
            Files.writeString(recording, actual, StandardCharsets.UTF_8);
            System.out.println("Recorded " + name + " observations to " + recording);
            return;
        }
        String expected = Files.readString(golden, StandardCharsets.UTF_8);
        if (expected.equals(actual)) return;

        String[] oldRows = expected.split("\n");
        String[] newRows = actual.split("\n");
        int oldIndex = 0;
        int newIndex = 0;
        int differences = 0;
        System.err.println("First 20 differences for " + golden);
        while (differences < 20 && (oldIndex < oldRows.length || newIndex < newRows.length)) {
            if (oldIndex == oldRows.length) {
                System.err.println("+ " + newRows[newIndex++]);
            } else if (newIndex == newRows.length) {
                System.err.println("- " + oldRows[oldIndex++]);
            } else {
                String oldRow = oldRows[oldIndex];
                String newRow = newRows[newIndex];
                if (oldRow.equals(newRow)) {
                    oldIndex++;
                    newIndex++;
                    continue;
                }
                int order = observationKey(oldRow).compareTo(observationKey(newRow));
                if (order <= 0) System.err.println("- " + oldRows[oldIndex++]);
                if (order >= 0) System.err.println("+ " + newRows[newIndex++]);
            }
            differences++;
        }
        throw new AssertionError("[" + name + "] observations differ from " + golden
            + " (" + oldRows.length + " expected rows, " + newRows.length + " actual)");
    }

    private static void benchmarkCustody(Class<?> tableType, java.lang.reflect.Method rawget,
                                         java.lang.reflect.Method pcall, Object thread,
                                         Object timings) throws Exception {
        if (!tableType.isInstance(timings)) throw new AssertionError("Invalid custody timing probes");
        String[] checks = { "chore", "cargo", "personal", "foreign" };
        Object[] callbacks = new Object[checks.length];
        Object[] warmCounts = new Object[checks.length];
        long[][] samples = new long[checks.length][7];
        for (int index = 0; index < checks.length; index++) {
            callbacks[index] = rawget.invoke(timings, checks[index]);
            if (callbacks[index] == null) throw new AssertionError("Missing timing probe " + checks[index]);
        }
        Object[] noArgs = new Object[0];
        for (int round = -2; round < samples[0].length; round++) {
            for (int phase = 0; phase < checks.length; phase++) {
                int index = Math.floorMod(phase + round, checks.length);
                long start = System.nanoTime();
                Object[] result = (Object[]) pcall.invoke(thread, callbacks[index], noArgs);
                long elapsed = System.nanoTime() - start;
                if (result.length != 2 || !Boolean.TRUE.equals(result[0]) || !(result[1] instanceof Number)) {
                    throw new AssertionError("Timing probe " + checks[index] + " failed: " + Arrays.toString(result));
                }
                if (warmCounts[index] == null) warmCounts[index] = result[1];
                if (!warmCounts[index].equals(result[1])) throw new AssertionError("Probe state drift " + checks[index]);
                if (round >= 0) samples[index][round] = elapsed;
            }
        }
        for (int index = 0; index < checks.length; index++) {
            long[] sorted = samples[index].clone();
            Arrays.sort(sorted);
            System.out.printf(Locale.ROOT,
                "CUSTODY_TIMING check=%s calls=100000 median_ms=%.3f held=%s samples_ns=%s%n",
                checks[index], sorted[sorted.length / 2] * 1e-6, warmCounts[index], Arrays.toString(samples[index]));
        }
    }

    private static String observationKey(String row) {
        int separator = row.indexOf(" -> ");
        return separator < 0 ? row : row.substring(0, separator);
    }
}
