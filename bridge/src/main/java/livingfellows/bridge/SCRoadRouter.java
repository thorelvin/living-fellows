// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.PriorityQueue;
import java.util.Set;
import java.util.TreeMap;
import zombie.worldMap.streets.WorldMapStreet;
import zombie.worldMap.streets.WorldMapStreets;
import zombie.worldMap.streets.WorldMapStreetsV1;

/** A bounded, immutable road graph for one expedition's map region. */
final class SCRoadRouter {
    private static final int MAX_FILES = 128;
    private static final int MAX_STREETS_PER_FILE = 65536;
    private static final int MAX_POINTS_PER_STREET = 4096;
    private static final int MAX_TOTAL_POINTS = 100000;
    private static final int MAX_SEGMENTS = 4096;
    private static final int MAX_NODES = 8192;
    private static final int MAX_RESULT_POINTS = 512;
    private static final double REGION_MARGIN = 160.0;
    // Off-road access at either end: the leader walks it in loaded local legs.
    // Connector length costs more than road length, so the route keeps to the
    // streets as long as it can and leaves them as close to the goal as it can.
    private static final double MAX_CONNECTOR = 100.0;
    private static final double OFFROAD_WEIGHT = 3.0;
    // Map streets end at the edge of the road they join, half that road's
    // width short of its centre line. Join such an end across the gap.
    private static final double JUNCTION_SLACK = 1.5;
    private static final double MAX_JUNCTION_GAP = 12.0;
    private static final double MAX_STREET_WIDTH = 64.0;
    private static final double EPSILON = 0.0001;
    private static final double MAX_LOCAL_REENTRY = 12.0;
    private static final double[] REENTRY_OFFSETS = { 0.5, 1, 2, 4, 6, 8, 12 };
    private static final int MAX_REENTRY_PROBES = 64;
    static final int MAX_AVOIDANCES = 8;
    private static final int MAX_AVOIDANCE_TEXT = 1024;

    private static final long UNKNOWN_REVISION = Long.MIN_VALUE;
    private static final Field STREET_CHANGE_COUNT = findStreetChangeCount();

    private SCRoadRouter() {}

    private static Field findStreetChangeCount() {
        try {
            Field field = WorldMapStreets.class.getDeclaredField("changeCount");
            return field.getType() == long.class && field.trySetAccessible() ? field : null;
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            return null;
        }
    }

    private static long streetRevision(WorldMapStreets data) {
        if (data == null) return 0;
        if (STREET_CHANGE_COUNT == null) return UNKNOWN_REVISION;
        try {
            return STREET_CHANGE_COUNT.getLong(data);
        } catch (IllegalAccessException unavailable) {
            return UNKNOWN_REVISION;
        }
    }

    record Point(double x, double y) {}
    record StreetLine(String name, List<Point> points, double width) {
        StreetLine(String name, List<Point> points) { this(name, points, 0); }
    }
    record Step(double x, double y, String street, double width,
                boolean junction) {}
    record Result(String status, String reason, List<Step> points,
                  double roadLength, double entryX, double entryY,
                  double exitX, double exitY, int inferredJunctions,
                  int expandedNodes, String fingerprint) {
        static Result failure(String status, String reason) {
            return new Result(status, reason, List.of(), 0, 0, 0, 0, 0, 0, 0, "");
        }
    }
    private record Segment(int id, Point a, Point b, String name, int line,
                           double width, boolean startsLine, boolean endsLine) {}
    private record Junction(Point from, Point to, int segment, double t, String name) {}
    private record Edge(int id, int from, int to, double length, String name,
                        double width, boolean inferred) {}
    private record Link(int to, int edgeId, double length) {}
    private record Attachment(int edgeId, double t, Point point, double connector,
                              boolean localReentry) {}
    private record Intersection(double firstT, double secondT, Point point,
                                boolean inferred) {}
    private record QueueEntry(int node, double cost) {}
    private record Avoidance(Point center, double radius) {}
    private record Avoidances(List<Avoidance> circles, String failure) {}

    private static final class Graph {
        final List<Point> nodes = new ArrayList<>();
        final List<Edge> edges = new ArrayList<>();
        final List<List<Link>> links = new ArrayList<>();
        final Map<String, Integer> nodeIds = new HashMap<>();
        final String fingerprint;
        int inferredJunctions;
        int avoidedEdges;
        final List<Avoidance> avoidances;

        Graph(String fingerprint, List<Avoidance> avoidances) {
            this.fingerprint = fingerprint;
            this.avoidances = avoidances;
        }

        int node(Point point) {
            String key = Math.round(point.x * 1000) + ":" + Math.round(point.y * 1000);
            Integer existing = nodeIds.get(key);
            if (existing != null) return existing;
            int id = nodes.size();
            nodes.add(point);
            links.add(new ArrayList<>());
            nodeIds.put(key, id);
            return id;
        }

        void edge(Point a, Point b, String name, double width, boolean inferred) {
            double length = distance(a, b);
            if (length <= EPSILON) return;
            for (Avoidance avoidance : avoidances) {
                if (segmentDistance(avoidance.center, a, b) < avoidance.radius - EPSILON) {
                    avoidedEdges++;
                    return;
                }
            }
            int from = node(a), to = node(b);
            if (from == to) return;
            int id = edges.size();
            edges.add(new Edge(id, from, to, length, name, width, inferred));
            links.get(from).add(new Link(to, id, length));
            links.get(to).add(new Link(from, id, length));
        }
    }

    private static double distance(Point a, Point b) {
        return Math.hypot(a.x - b.x, a.y - b.y);
    }

    private static double segmentDistance(Point point, Point a, Point b) {
        double t = project(point, a, b);
        return distance(point, new Point(a.x + (b.x - a.x) * t,
                a.y + (b.y - a.y) * t));
    }

    private static void splitAvoidance(Segment segment, Avoidance avoidance,
                                       TreeMap<Double, Point> splits) {
        if (avoidance == null || segmentDistance(avoidance.center,
                segment.a, segment.b) > avoidance.radius) return;
        double dx = segment.b.x - segment.a.x;
        double dy = segment.b.y - segment.a.y;
        double fx = segment.a.x - avoidance.center.x;
        double fy = segment.a.y - avoidance.center.y;
        double a = dx * dx + dy * dy;
        double b = 2 * (fx * dx + fy * dy);
        double c = fx * fx + fy * fy
                - avoidance.radius * avoidance.radius;
        double discriminant = b * b - 4 * a * c;
        if (a <= EPSILON || discriminant <= EPSILON) return;
        double root = Math.sqrt(discriminant);
        double first = (-b - root) / (2 * a);
        double last = (-b + root) / (2 * a);
        if (first > EPSILON && first < 1 - EPSILON)
            splits.put(first, interpolate(segment, first));
        if (last > EPSILON && last < 1 - EPSILON)
            splits.put(last, interpolate(segment, last));
    }

    private static boolean finite(Point point) {
        return point != null && Double.isFinite(point.x) && Double.isFinite(point.y)
                && point.x >= 0 && point.y >= 0 && point.x <= 30000 && point.y <= 30000;
    }

    /** Validate the complete request before looking at any street data. */
    private static Avoidances parseAvoidances(String text) {
        if (text == null || text.length() > MAX_AVOIDANCE_TEXT)
            return new Avoidances(List.of(), "invalid_avoidance");
        if (text.isBlank()) return new Avoidances(List.of(), "");
        String[] entries = text.split(";", -1);
        if (entries.length > MAX_AVOIDANCES)
            return new Avoidances(List.of(), "avoidance_limit");
        List<Avoidance> circles = new ArrayList<>(entries.length);
        try {
            for (String entry : entries) {
                String[] fields = entry.split(",", -1);
                if (fields.length != 3) return new Avoidances(List.of(), "invalid_avoidance");
                Point center = new Point(Double.parseDouble(fields[0].trim()),
                        Double.parseDouble(fields[1].trim()));
                double radius = Double.parseDouble(fields[2].trim());
                if (!finite(center) || !Double.isFinite(radius) || radius < 4 || radius > 32)
                    return new Avoidances(List.of(), "invalid_avoidance");
                circles.add(new Avoidance(center, radius));
            }
        } catch (NumberFormatException failure) {
            return new Avoidances(List.of(), "invalid_avoidance");
        }
        return new Avoidances(List.copyOf(circles), "");
    }

    private static Point interpolate(Segment segment, double t) {
        return new Point(segment.a.x + (segment.b.x - segment.a.x) * t,
                segment.a.y + (segment.b.y - segment.a.y) * t);
    }

    private static double project(Point point, Point a, Point b) {
        double dx = b.x - a.x, dy = b.y - a.y;
        double lengthSq = dx * dx + dy * dy;
        if (lengthSq <= EPSILON) return 0;
        return Math.max(0, Math.min(1,
                ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSq));
    }

    private static Intersection intersection(Segment first, Segment second) {
        double rx = first.b.x - first.a.x, ry = first.b.y - first.a.y;
        double sx = second.b.x - second.a.x, sy = second.b.y - second.a.y;
        double denominator = rx * sy - ry * sx;
        if (Math.abs(denominator) <= EPSILON) return null;
        double qx = second.a.x - first.a.x, qy = second.a.y - first.a.y;
        double t = (qx * sy - qy * sx) / denominator;
        double u = (qx * ry - qy * rx) / denominator;
        if (t < -EPSILON || t > 1 + EPSILON
                || u < -EPSILON || u > 1 + EPSILON) return null;
        t = Math.max(0, Math.min(1, t));
        u = Math.max(0, Math.min(1, u));
        boolean endpoint = t < EPSILON || t > 1 - EPSILON
                || u < EPSILON || u > 1 - EPSILON;
        return new Intersection(t, u, interpolate(first, t), !endpoint);
    }

    private static List<Segment> segments(List<StreetLine> lines,
                                           Point source, Point target) {
        double minX = Math.min(source.x, target.x) - REGION_MARGIN;
        double minY = Math.min(source.y, target.y) - REGION_MARGIN;
        double maxX = Math.max(source.x, target.x) + REGION_MARGIN;
        double maxY = Math.max(source.y, target.y) + REGION_MARGIN;
        List<Segment> result = new ArrayList<>();
        for (int lineId = 0; lineId < lines.size(); lineId++) {
            if (Thread.currentThread().isInterrupted()) return null;
            StreetLine line = lines.get(lineId);
            if (line == null || line.points == null) continue;
            double width = Double.isFinite(line.width)
                    ? Math.max(0, Math.min(MAX_STREET_WIDTH, line.width)) : 0;
            int last = line.points.size() - 1;
            Point previous = null;
            for (int index = 0; index <= last; index++) {
                Point point = line.points.get(index);
                if (!finite(point)) { previous = null; continue; }
                if (previous != null && distance(previous, point) > EPSILON
                        && Math.min(previous.x, point.x) <= maxX
                        && Math.max(previous.x, point.x) >= minX
                        && Math.min(previous.y, point.y) <= maxY
                        && Math.max(previous.y, point.y) >= minY) {
                    result.add(new Segment(result.size(), previous, point,
                            line.name == null ? "" : line.name, lineId, width,
                            previous == line.points.get(0), index == last));
                    if (result.size() > MAX_SEGMENTS) return null;
                }
                previous = point;
            }
        }
        return result;
    }

    private static boolean bin(Map<Long, List<Integer>> bins, Segment segment) {
        int minX = (int) Math.floor(Math.min(segment.a.x, segment.b.x) / 32);
        int maxX = (int) Math.floor(Math.max(segment.a.x, segment.b.x) / 32);
        int minY = (int) Math.floor(Math.min(segment.a.y, segment.b.y) / 32);
        int maxY = (int) Math.floor(Math.max(segment.a.y, segment.b.y) / 32);
        if ((long) (maxX - minX + 1) * (maxY - minY + 1) > 4096) return false;
        for (int bx = minX; bx <= maxX; bx++) {
            for (int by = minY; by <= maxY; by++) {
                long cell = ((long) bx << 32) ^ (by & 0xffffffffL);
                bins.computeIfAbsent(cell, ignored -> new ArrayList<>()).add(segment.id);
            }
        }
        return true;
    }

    // A street end within the joined road's half-width (plus slack) of another
    // street is a T-junction the map drew to the road edge. An end that already
    // touches another street is left to the ordinary intersection pass.
    private static List<Junction> junctions(List<Segment> segments) {
        Map<Long, List<Integer>> bins = new HashMap<>();
        for (Segment segment : segments) {
            if (Thread.currentThread().isInterrupted() || !bin(bins, segment)) return null;
        }
        List<Junction> result = new ArrayList<>();
        for (Segment segment : segments) {
            if (Thread.currentThread().isInterrupted()) return null;
            if (segment.startsLine) join(segments, bins, segment, segment.a, result);
            if (segment.endsLine) join(segments, bins, segment, segment.b, result);
        }
        return result;
    }

    private static void join(List<Segment> segments, Map<Long, List<Integer>> bins,
                             Segment own, Point end, List<Junction> result) {
        Segment best = null;
        double bestGap = Double.POSITIVE_INFINITY;
        Set<Integer> seen = new HashSet<>();
        for (int bx = (int) Math.floor((end.x - MAX_JUNCTION_GAP) / 32);
                bx <= (int) Math.floor((end.x + MAX_JUNCTION_GAP) / 32); bx++) {
            for (int by = (int) Math.floor((end.y - MAX_JUNCTION_GAP) / 32);
                    by <= (int) Math.floor((end.y + MAX_JUNCTION_GAP) / 32); by++) {
                List<Integer> ids = bins.get(((long) bx << 32) ^ (by & 0xffffffffL));
                if (ids == null) continue;
                for (int id : ids) {
                    Segment other = segments.get(id);
                    if (other.line == own.line || !seen.add(id)) continue;
                    double gap = segmentDistance(end, other.a, other.b);
                    if (gap <= EPSILON) return;
                    double tolerance = Math.min(MAX_JUNCTION_GAP,
                            other.width * 0.5 + JUNCTION_SLACK);
                    if (gap <= tolerance && gap < bestGap) {
                        best = other;
                        bestGap = gap;
                    }
                }
            }
        }
        if (best == null) return;
        double t = project(end, best.a, best.b);
        result.add(new Junction(end, interpolate(best, t), best.id, t, own.name));
    }

    private static Graph graph(List<Segment> segments, List<Junction> junctions,
                               String fingerprint, List<Avoidance> avoidances) {
        List<TreeMap<Double, Point>> splits = new ArrayList<>();
        for (Segment segment : segments) {
            TreeMap<Double, Point> points = new TreeMap<>();
            points.put(0.0, segment.a);
            points.put(1.0, segment.b);
            for (Avoidance avoidance : avoidances) splitAvoidance(segment, avoidance, points);
            splits.add(points);
        }
        Map<Long, List<Integer>> bins = new HashMap<>();
        Set<Long> compared = new HashSet<>();
        Graph graph = new Graph(fingerprint, avoidances);
        for (Segment segment : segments) {
            int minX = (int) Math.floor(Math.min(segment.a.x, segment.b.x) / 32);
            int maxX = (int) Math.floor(Math.max(segment.a.x, segment.b.x) / 32);
            int minY = (int) Math.floor(Math.min(segment.a.y, segment.b.y) / 32);
            int maxY = (int) Math.floor(Math.max(segment.a.y, segment.b.y) / 32);
            if ((long) (maxX - minX + 1) * (maxY - minY + 1) > 4096) return null;
            for (int bx = minX; bx <= maxX; bx++) {
                for (int by = minY; by <= maxY; by++) {
                    if (Thread.currentThread().isInterrupted()) return null;
                    long cell = ((long) bx << 32) ^ (by & 0xffffffffL);
                    List<Integer> prior = bins.computeIfAbsent(cell, ignored -> new ArrayList<>());
                    for (int otherId : prior) {
                        long pair = ((long) otherId << 32) | segment.id;
                        if (!compared.add(pair)) continue;
                        Intersection crossing = intersection(segments.get(otherId), segment);
                        if (crossing != null) {
                            splits.get(otherId).put(crossing.firstT, crossing.point);
                            splits.get(segment.id).put(crossing.secondT, crossing.point);
                            if (crossing.inferred) graph.inferredJunctions++;
                        }
                    }
                    prior.add(segment.id);
                }
            }
        }
        // Split the joined road at the exact point the junction reaches, so
        // both share one node rather than two nearly equal ones.
        for (Junction junction : junctions) {
            splits.get(junction.segment).put(junction.t, junction.to);
        }
        for (Segment segment : segments) {
            Point previous = null;
            for (Point point : splits.get(segment.id).values()) {
                if (previous != null)
                    graph.edge(previous, point, segment.name, segment.width, false);
                previous = point;
            }
        }
        for (Junction junction : junctions) {
            graph.edge(junction.from, junction.to, junction.name,
                    segments.get(junction.segment).width, false);
        }
        return graph.nodes.size() > MAX_NODES ? null : graph;
    }

    private static Segment attachedRoad(List<Segment> segments, Point point) {
        double nearest = Double.POSITIVE_INFINITY;
        Segment road = null;
        for (Segment segment : segments) {
            double gap = segmentDistance(point, segment.a, segment.b);
            if (gap < nearest) {
                nearest = gap;
                road = segment;
            }
        }
        // Passing may put the car on the checked verge. It still belongs to
        // this street; that is not permission to cut across the next building.
        return road != null && nearest <= road.width * 0.5 + SCRoadFollower.SHOULDER + EPSILON
                ? road : null;
    }

    private static double attachmentLimit(Segment road, Point point) {
        return road == null ? MAX_CONNECTOR : segmentDistance(point, road.a, road.b) + EPSILON;
    }

    // An off-road connector is a straight line walked in local legs. Around an
    // observed horde it may be long, but it must not pass through the horde.
    private static List<Attachment> attachments(Graph graph, Point point, boolean source,
                                                 double maxConnector, Segment attachedRoad) {
        List<Attachment> all = new ArrayList<>();
        for (Edge edge : graph.edges) {
            Point a = graph.nodes.get(edge.from), b = graph.nodes.get(edge.to);
            double t = project(point, a, b);
            Point projected = new Point(a.x + (b.x - a.x) * t,
                    a.y + (b.y - a.y) * t);
            if (attachedRoad != null
                    && segmentDistance(projected, attachedRoad.a, attachedRoad.b) > EPSILON) continue;
            double connector = distance(point, projected);
            if (connector <= maxConnector && connectorSafe(graph, point, projected, source)) {
                all.add(new Attachment(edge.id, t, projected, connector, false));
            }
        }
        // A parked vehicle can cover the nearest projection while a short
        // connection farther along this very street remains clear. Only retry
        // source admission; never relocate a destination or join another road.
        if (all.isEmpty() && source && attachedRoad != null && !graph.avoidances.isEmpty())
            localReentries(graph, point, attachedRoad, all);
        all.sort(Comparator.comparingDouble(Attachment::connector));
        return all.size() <= 8 ? all : new ArrayList<>(all.subList(0, 8));
    }

    private static boolean connectorSafe(Graph graph, Point point, Point projected, boolean source) {
        for (Avoidance avoidance : graph.avoidances) {
            double fromCenter = distance(avoidance.center, point);
            if (source && fromCenter <= avoidance.radius + EPSILON) {
                // Preserve the stopped-inside-buffer escape rule: travel must
                // start outward and finish outside this circle.
                double outward = (point.x - avoidance.center.x) * (projected.x - point.x)
                        + (point.y - avoidance.center.y) * (projected.y - point.y);
                if (outward < -EPSILON
                        || distance(avoidance.center, projected) < avoidance.radius - EPSILON)
                    return false;
            } else if (segmentDistance(avoidance.center, point, projected) <= avoidance.radius)
                return false;
        }
        return true;
    }

    private static void localReentries(Graph graph, Point source, Segment road, List<Attachment> out) {
        int probes = 0;
        for (Edge edge : graph.edges) {
            Point a = graph.nodes.get(edge.from), b = graph.nodes.get(edge.to);
            if (segmentDistance(source, a, b) > MAX_LOCAL_REENTRY
                    || segmentDistance(a, road.a, road.b) > EPSILON
                    || segmentDistance(b, road.a, road.b) > EPSILON) continue;
            double nearest = project(source, a, b);
            for (double offset : REENTRY_OFFSETS) {
                for (int direction = -1; direction <= 1; direction += 2) {
                    if (++probes > MAX_REENTRY_PROBES) return;
                    double t = Math.max(0, Math.min(1, nearest + direction * offset / edge.length));
                    if (Math.abs(t - nearest) <= EPSILON) continue;
                    Point candidate = new Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
                    double connector = distance(source, candidate);
                    if (connector <= MAX_LOCAL_REENTRY && connectorSafe(graph, source, candidate, true))
                        out.add(new Attachment(edge.id, t, candidate, connector, true));
                }
            }
        }
    }

    private static boolean likelyMissingConnector(List<Segment> segments) {
        for (int i = 0; i < segments.size(); i++) {
            Segment first = segments.get(i);
            if (first.name.isBlank()) continue;
            for (int j = i + 1; j < segments.size(); j++) {
                Segment second = segments.get(j);
                if (!first.name.equals(second.name)) continue;
                double gap = Math.min(Math.min(distance(first.a, second.a),
                        distance(first.a, second.b)),
                        Math.min(distance(first.b, second.a),
                                distance(first.b, second.b)));
                if (gap > EPSILON && gap <= 24) return true;
            }
        }
        return false;
    }

    static Result routeLines(List<StreetLine> lines, double sx, double sy,
                             double tx, double ty) {
        return routeLines(lines, sx, sy, tx, ty, List.of());
    }

    static Result routeLinesAvoiding(List<StreetLine> lines, double sx, double sy,
                                     double tx, double ty, double avoidX,
                                     double avoidY, double avoidRadius) {
        return routeLinesAvoidingAll(lines, sx, sy, tx, ty,
                avoidX + "," + avoidY + "," + avoidRadius);
    }

    static Result routeLinesAvoidingAll(List<StreetLine> lines, double sx, double sy,
                                        double tx, double ty, String text) {
        Avoidances parsed = parseAvoidances(text);
        if (!parsed.failure.isEmpty()) return Result.failure("INVALID_REQUEST", parsed.failure);
        return routeLines(lines, sx, sy, tx, ty, parsed.circles);
    }

    private static Result routeLines(List<StreetLine> lines, double sx, double sy,
                             double tx, double ty, List<Avoidance> avoidances) {
        Point source = new Point(sx, sy), target = new Point(tx, ty);
        if (!finite(source) || !finite(target))
            return Result.failure("INVALID_REQUEST", "invalid_coordinates");
        List<Segment> raw = segments(lines, source, target);
        if (raw == null) return Result.failure("BUDGET_EXCEEDED", "segment_limit");
        if (raw.isEmpty()) return Result.failure("NO_ROAD_DATA", "no_street_segments");
        long hash = 1469598103934665603L;
        for (Segment segment : raw) {
            hash = (hash ^ Double.doubleToLongBits(segment.a.x)) * 1099511628211L;
            hash = (hash ^ Double.doubleToLongBits(segment.a.y)) * 1099511628211L;
            hash = (hash ^ Double.doubleToLongBits(segment.b.x)) * 1099511628211L;
            hash = (hash ^ Double.doubleToLongBits(segment.b.y)) * 1099511628211L;
        }
        List<Junction> junctions = junctions(raw);
        if (junctions == null) return Result.failure("BUDGET_EXCEEDED", "graph_limit");
        Graph graph = graph(raw, junctions, Long.toUnsignedString(hash, 16), avoidances);
        if (graph == null) return Result.failure("BUDGET_EXCEEDED", "graph_limit");
        if (graph.edges.isEmpty() && !avoidances.isEmpty())
            return Result.failure("NO_SAFE_ROAD_DETOUR", "horde_avoidance_blocked");
        // A car already on a mapped road must join that road, and an approved
        // road stop must remain on its road. A cheaper walking connector to a
        // different street is not a valid shortcut for either driving endpoint.
        // Escape along the attached street when a stopped car is inside a new
        // buffer. A longer escape connector must not jump to an unrelated road.
        Segment sourceRoad = attachedRoad(raw, source), targetRoad = attachedRoad(raw, target);
        boolean escaping = avoidances.stream().anyMatch(avoidance ->
                distance(source, avoidance.center) <= avoidance.radius + EPSILON);
        List<Attachment> entries = attachments(graph, source, true,
                escaping ? MAX_CONNECTOR : attachmentLimit(sourceRoad, source), sourceRoad);
        List<Attachment> exits = attachments(graph, target, false,
                attachmentLimit(targetRoad, target), targetRoad);
        if (entries.isEmpty()) return Result.failure(avoidances.isEmpty()
                ? "NO_ENTRY_CANDIDATE" : "NO_SAFE_ROAD_DETOUR", "road_too_far");
        if (exits.isEmpty()) return Result.failure(avoidances.isEmpty()
                ? "NO_EXIT_CANDIDATE" : "NO_SAFE_ROAD_DETOUR", "road_too_far");

        int count = graph.nodes.size();
        double[] cost = new double[count];
        int[] previous = new int[count], previousEdge = new int[count], entry = new int[count];
        Arrays.fill(cost, Double.POSITIVE_INFINITY);
        Arrays.fill(previous, -1);
        Arrays.fill(previousEdge, -1);
        Arrays.fill(entry, -1);
        PriorityQueue<QueueEntry> queue = new PriorityQueue<>(
                Comparator.comparingDouble(QueueEntry::cost));
        for (int i = 0; i < entries.size(); i++) {
            Attachment candidate = entries.get(i);
            Edge edge = graph.edges.get(candidate.edgeId);
            int[] ends = { edge.from, edge.to };
            double[] lengths = { candidate.t * edge.length,
                    (1 - candidate.t) * edge.length };
            for (int side = 0; side < 2; side++) {
                double next = candidate.connector * OFFROAD_WEIGHT + lengths[side];
                if (next < cost[ends[side]]) {
                    cost[ends[side]] = next;
                    entry[ends[side]] = i;
                    queue.add(new QueueEntry(ends[side], next));
                }
            }
        }
        int expanded = 0;
        while (!queue.isEmpty()) {
            if (Thread.currentThread().isInterrupted())
                return Result.failure("DATA_NOT_READY", "road_plan_cancelled");
            QueueEntry current = queue.poll();
            if (current.cost > cost[current.node] + EPSILON) continue;
            if (++expanded > MAX_NODES) return Result.failure("BUDGET_EXCEEDED", "search_limit");
            for (Link link : graph.links.get(current.node)) {
                double next = current.cost + link.length;
                if (next + EPSILON < cost[link.to]) {
                    cost[link.to] = next;
                    previous[link.to] = current.node;
                    previousEdge[link.to] = link.edgeId;
                    entry[link.to] = entry[current.node];
                    queue.add(new QueueEntry(link.to, next));
                }
            }
        }
        double best = Double.POSITIVE_INFINITY;
        int bestNode = -1, bestEntry = -1, bestExit = -1;
        boolean direct = false;
        for (int j = 0; j < exits.size(); j++) {
            Attachment exit = exits.get(j);
            Edge edge = graph.edges.get(exit.edgeId);
            int[] ends = { edge.from, edge.to };
            double[] lengths = { exit.t * edge.length,
                    (1 - exit.t) * edge.length };
            for (int side = 0; side < 2; side++) {
                double total = cost[ends[side]] + lengths[side]
                        + exit.connector * OFFROAD_WEIGHT;
                if (total < best) {
                    best = total; bestNode = ends[side]; bestEntry = entry[bestNode];
                    bestExit = j; direct = false;
                }
            }
            for (int i = 0; i < entries.size(); i++) {
                Attachment start = entries.get(i);
                if (start.edgeId != exit.edgeId) continue;
                double total = (start.connector + exit.connector) * OFFROAD_WEIGHT
                        + Math.abs(start.t - exit.t) * edge.length;
                if (total < best) {
                    best = total; bestNode = -1; bestEntry = i;
                    bestExit = j; direct = true;
                }
            }
        }
        if (bestEntry < 0 || bestExit < 0) {
            if (!avoidances.isEmpty())
                return Result.failure("NO_SAFE_ROAD_DETOUR", "horde_avoidance_blocked");
            if (likelyMissingConnector(raw))
                return Result.failure("INCOMPLETE_MAP_DATA", "unnamed_or_missing_connector");
            return Result.failure("NO_CONNECTED_ROUTE", "disconnected_street_geometry");
        }
        Attachment start = entries.get(bestEntry), finish = exits.get(bestExit);
        List<Step> path = new ArrayList<>();
        Edge startEdge = graph.edges.get(start.edgeId);
        boolean sourceEgress = start.localReentry || (start.connector > EPSILON && avoidances.stream()
                .anyMatch(circle -> distance(source, circle.center) <= circle.radius + EPSILON));
        if (sourceEgress) {
            // Keep the approved escape direction explicit in the driving path.
            path.add(new Step(source.x, source.y, startEdge.name, start.localReentry ? 5 : startEdge.width, false));
        }
        path.add(new Step(start.point.x, start.point.y,
                startEdge.name, start.localReentry ? 5 : startEdge.width, false));
        if (!direct) {
            List<Integer> reversed = new ArrayList<>();
            int cursor = bestNode;
            while (cursor >= 0 && reversed.size() <= MAX_RESULT_POINTS) {
                reversed.add(cursor);
                cursor = previous[cursor];
            }
            for (int index = reversed.size() - 1; index >= 0; index--) {
                int nodeId = reversed.get(index);
                Point point = graph.nodes.get(nodeId);
                int edgeId = previousEdge[nodeId];
                Edge arrivedOn = edgeId < 0 ? startEdge : graph.edges.get(edgeId);
                path.add(new Step(point.x, point.y, arrivedOn.name,
                        arrivedOn.width, graph.links.get(nodeId).size() >= 3));
            }
        }
        Edge finishEdge = graph.edges.get(finish.edgeId);
        path.add(new Step(finish.point.x, finish.point.y,
                finishEdge.name, finishEdge.width, false));
        if (path.size() > MAX_RESULT_POINTS)
            return Result.failure("BUDGET_EXCEEDED", "route_payload_limit");
        return new Result("READY", "", List.copyOf(path),
                best - (start.connector + finish.connector) * OFFROAD_WEIGHT
                        + (sourceEgress ? start.connector : 0),
                start.point.x, start.point.y, finish.point.x, finish.point.y,
                graph.inferredJunctions, expanded, graph.fingerprint);
    }

    static Result routeNative(Object api, double sx, double sy, double tx, double ty) {
        return routeNative(api, sx, sy, tx, ty, List.of(), "");
    }

    static Result routeNativeAvoiding(Object api, double sx, double sy,
                                      double tx, double ty, double avoidX,
                                      double avoidY, double avoidRadius) {
        return routeNativeAvoidingAll(api, sx, sy, tx, ty,
                avoidX + "," + avoidY + "," + avoidRadius);
    }

    static Result routeNativeAvoidingAll(Object api, double sx, double sy,
                                         double tx, double ty, String text) {
        Avoidances parsed = parseAvoidances(text);
        if (!parsed.failure.isEmpty()) return Result.failure("INVALID_REQUEST", parsed.failure);
        return routeNative(api, sx, sy, tx, ty, parsed.circles, text == null ? "" : text);
    }

    private static Result routeNative(Object api, double sx, double sy,
            double tx, double ty, List<Avoidance> avoidances, String avoidanceKey) {
        var request = new SCRoadPlanQueue.Request(sx, sy, tx, ty, avoidanceKey);
        var warm = SCRoadPlanQueue.recent(api, request);
        if (warm != null) return warm.answer();
        StreetCapture capture = new StreetCapture(api);
        capture.advance(Integer.MAX_VALUE, Long.MAX_VALUE);
        if (capture.failure != null) return capture.failure;
        Result answer = routeLines(capture.lines, sx, sy, tx, ty, avoidances);
        SCRoadPlanQueue.remember(capture.stamp(), request, answer);
        return answer;
    }

    record StreetStamp(WorldMapStreetsV1 api, int size, WorldMapStreets[] data,
                       int[] counts, long[] revisions) {
        boolean isCurrent(boolean requireRevision) {
            try {
                if (api == null || size < 1 || size != api.getStreetDataCount()) return false;
                for (int index = 0; index < size; index++) {
                    WorldMapStreets now = api.getStreetDataByIndex(index);
                    if (now != data[index]) return false;
                    if (now != null && now.getStreetCount() != counts[index]) return false;
                    long before = revisions[index], revision = streetRevision(now);
                    if (before != revision || requireRevision && revision == UNKNOWN_REVISION) return false;
                }
                return true;
            } catch (RuntimeException | LinkageError readError) {
                return false;
            }
        }
    }

    // All engine reads stay on the thread that created the capture. Only the
    // copied street records are passed to a worker after the capture completes.
    static final class StreetCapture {
        private final WorldMapStreetsV1 api;
        private final List<StreetLine> lines = new ArrayList<>();
        private final WorldMapStreets[] data = new WorldMapStreets[MAX_FILES];
        private final int[] counts = new int[MAX_FILES];
        private final long[] revisions = new long[MAX_FILES];
        private Result failure;
        private int fileCount = -1, file, street, point, totalPoints;
        private WorldMapStreet current;
        private List<Point> polyline;
        private int points;
        private boolean loadedFile;

        StreetCapture(Object api) {
            this.api = api instanceof WorldMapStreetsV1 streets ? streets : null;
        }

        private boolean fail(String status, String reason) {
            failure = Result.failure(status, reason);
            return true;
        }

        boolean advance(int operations, long deadline) {
            if (failure != null) return true;
            if (api == null) return fail("DATA_NOT_READY", "street_api_unavailable");
            try {
                if (fileCount < 0) {
                    fileCount = api.getStreetDataCount();
                    if (fileCount <= 0) return fail("DATA_NOT_READY", "street_data_pending");
                    if (fileCount > MAX_FILES) return fail("BUDGET_EXCEEDED", "street_file_limit");
                }
                for (int count = 0; file < fileCount && count < operations; count++) {
                    if (deadline != Long.MAX_VALUE && count > 0 && System.nanoTime() >= deadline) break;
                    if (!loadedFile) {
                        data[file] = api.getStreetDataByIndex(file);
                        counts[file] = data[file] == null ? 0 : data[file].getStreetCount();
                        revisions[file] = streetRevision(data[file]);
                        if (counts[file] > MAX_STREETS_PER_FILE)
                            return fail("BUDGET_EXCEEDED", "street_count_limit");
                        loadedFile = true;
                    } else if (street >= counts[file]) {
                        file++;
                        street = 0;
                        loadedFile = false;
                    } else if (current == null) {
                        current = data[file].getStreetByIndex(street);
                        if (current == null) {
                            street++;
                            continue;
                        }
                        points = current.getNumPoints();
                        if (points > MAX_POINTS_PER_STREET)
                            return fail("BUDGET_EXCEEDED", "street_point_limit");
                        totalPoints += Math.max(0, points);
                        if (totalPoints > MAX_TOTAL_POINTS)
                            return fail("BUDGET_EXCEEDED", "street_data_limit");
                        point = 0;
                        polyline = new ArrayList<>(Math.max(0, points));
                    } else if (point < points) {
                        polyline.add(new Point(current.getPointX(point), current.getPointY(point)));
                        point++;
                    } else {
                        // These records cannot produce a segment. Skipping them
                        // keeps the copied dataset bounded by MAX_TOTAL_POINTS.
                        if (points > 1) lines.add(new StreetLine(current.getUntranslatedText(),
                                List.copyOf(polyline), current.getWidth()));
                        current = null;
                        polyline = null;
                        street++;
                    }
                }
                if (file != fileCount) return false;
                return stamp().isCurrent(false) || fail("DATA_NOT_READY", "street_source_changed");
            } catch (RuntimeException | LinkageError readError) {
                return fail("DATA_NOT_READY", "street_read_failed");
            }
        }

        StreetStamp stamp() {
            // The private metadata arrays are only populated during advance.
            return new StreetStamp(api, fileCount, data, counts, revisions);
        }

        Result failure() { return failure; }

        // Advance is finished before publication. The worker receives no engine
        // objects and the private capture never mutates the published lines.
        List<StreetLine> snapshot() { return Collections.unmodifiableList(lines); }
    }

}
