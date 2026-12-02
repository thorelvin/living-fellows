// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.ArrayDeque;
import java.util.Deque;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** Game-thread-owned preparation with one bounded worker for copied street data. */
final class SCRoadPlanQueue {
    private static final int CAPTURE_OPERATIONS = 512;
    private static final long CAPTURE_NANOS = 1_000_000L;
    private static final ThreadPoolExecutor WORKER = new ThreadPoolExecutor(1, 1, 10,
            TimeUnit.SECONDS, new ArrayBlockingQueue<>(1), task -> {
                Thread thread = new Thread(task, "LivingFellows-RoadPlanning");
                thread.setDaemon(true);
                thread.setPriority(Thread.MIN_PRIORITY);
                return thread;
            });
    static { WORKER.allowCoreThreadTimeOut(true); }

    record Request(double sx, double sy, double tx, double ty, String avoidances) {}
    record Warm(SCRoadRouter.StreetStamp stamp, Request request,
                SCRoadRouter.Result answer, long at) {}

    private static final int MAX_RECENT_ANSWERS = 8;
    private static final long ANSWER_NANOS = TimeUnit.SECONDS.toNanos(12);
    private static final Deque<Warm> recent = new ArrayDeque<>();
    private static long serial;
    private static Session active;

    private static final class Session {
        final long id;
        final Object api;
        final SCRoadRouter.StreetCapture capture;
        List<SCRoadRouter.StreetLine> snapshot;
        SCRoadRouter.StreetStamp stamp;
        Request request;
        Future<SCRoadRouter.Result> result;

        Session(long id, Object api) {
            this.id = id;
            this.api = api;
            capture = new SCRoadRouter.StreetCapture(api);
        }
    }

    private SCRoadPlanQueue() {}

    static Warm recent(Object api, Request request) {
        long now = System.nanoTime();
        for (var entries = recent.descendingIterator(); entries.hasNext();) {
            Warm item = entries.next();
            if (now - item.at() > ANSWER_NANOS || item.stamp().api() != api) entries.remove();
            else if (item.request().equals(request)) {
                if (item.stamp().isCurrent(true)) return item;
                entries.remove();
            }
        }
        return null;
    }

    static void remember(SCRoadRouter.StreetStamp stamp, Request request,
                         SCRoadRouter.Result answer) {
        if (!"READY".equals(answer.status()) || !stamp.isCurrent(true)) return;
        if (recent.size() >= MAX_RECENT_ANSWERS) recent.removeFirst();
        recent.addLast(new Warm(stamp, request, answer, System.nanoTime()));
    }

    static long begin(Object api) {
        if (api == null) return 0;
        if (active != null) end(active.id);
        active = new Session(++serial, api);
        return active.id;
    }

    static void end(long id) {
        if (active == null || active.id != id) return;
        if (active.result != null) {
            active.result.cancel(true);
            WORKER.purge();
        }
        active = null;
    }

    static boolean isCurrent(long id, Object api) {
        return active != null && active.id == id && active.api == api
                && active.stamp != null && active.stamp.isCurrent(true);
    }

    // Null is the pending state. This method is called at most once per UI pulse.
    static SCRoadRouter.Result poll(long id, Object api, Request request) {
        Session session = active;
        if (session == null || session.id != id || session.api != api)
            return SCRoadRouter.Result.failure("DATA_NOT_READY", "street_source_changed");
        if (session.stamp != null && !session.stamp.isCurrent(true)) {
            end(id);
            return SCRoadRouter.Result.failure("DATA_NOT_READY", "street_source_changed");
        }
        if (session.result == null) {
            Warm warm = recent(api, request);
            if (warm != null) {
                session.stamp = warm.stamp();
                return warm.answer();
            }
        }
        if (session.snapshot == null) {
            if (!session.capture.advance(CAPTURE_OPERATIONS, System.nanoTime() + CAPTURE_NANOS)) return null;
            if (session.capture.failure() != null) return session.capture.failure();
            session.stamp = session.capture.stamp();
            if (!session.stamp.isCurrent(true)) {
                end(id);
                return SCRoadRouter.Result.failure("DATA_NOT_READY", "street_source_changed");
            }
            session.snapshot = session.capture.snapshot();
        }
        if (session.result == null) {
            List<SCRoadRouter.StreetLine> snapshot = session.snapshot;
            try {
                session.result = WORKER.submit(() -> SCRoadRouter.routeLinesAvoidingAll(
                        snapshot, request.sx(), request.sy(), request.tx(), request.ty(), request.avoidances()));
                session.request = request;
            } catch (RejectedExecutionException busy) {
                // A cancelled calculation may still be completing. Try on a later pulse.
            }
            return null;
        }
        if (!Objects.equals(session.request, request))
            return SCRoadRouter.Result.failure("INVALID_REQUEST", "road_request_changed");
        if (!session.result.isDone()) return null;
        try {
            SCRoadRouter.Result answer = session.result.get();
            remember(session.stamp, request, answer);
            return answer;
        } catch (ExecutionException error) {
            return SCRoadRouter.Result.failure("DATA_NOT_READY", "street_read_failed");
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            return SCRoadRouter.Result.failure("DATA_NOT_READY", "street_read_failed");
        } finally {
            session.request = null;
            session.result = null;
        }
    }
}
