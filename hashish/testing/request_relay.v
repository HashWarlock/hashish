module testing

import context
import hashish.internal.contracts
import time

const bridge_parallelism = 8

struct DeliveryAttempt {
	key  string
	done bool
}

struct DeliveryRetry {
	delay int
	at    i64
}

// A notification is a hint to scan the committed references, never
// a second queue. Coalescing several notifications cannot lose a job.
fn (s &RowSettings) wake_request_bridge() {
	if !s.request_running { return }
	select {
		s.request_wake <- true {
		}
		else {
		}
	}
}

fn (d &PeopleDirectory) start_request_bridge(ctx context.Context) !chan bool {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	if settings.request_running || !d.delivery_live(ctx) { return error(unavailable) }
	settings.request_running = true
	return settings.request_wake
}

fn (d &PeopleDirectory) bridge_active() bool {
	d.gate.lock()
	defer { d.gate.unlock() }
	return !d.registry.closed && d.host.live()
}

fn send_reference(t TestThings, job RequestDelivery, route RequestRoute, ctx context.Context, finished chan DeliveryAttempt) {
	done := t.deliver_request(job, route, ctx) or { false }
	finished <- DeliveryAttempt{job.key, done}
}

// Run one trusted bridge until cancellation or shutdown. A card and
// its reply have distinct keys, so a slow card cannot block its reply.
// The route must honor cancellation and deduplicate repeated deliveries.
// The first scan recovers work even if the process died before notification.
pub fn (t TestThings) run_request_bridge(route RequestRoute, parent context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	wake := d.start_request_bridge(parent)!
	mut inherited := parent
	ctx, cancel := context.with_cancel(mut inherited)
	mut busy := map[string]bool{}
	mut retry := map[string]DeliveryRetry{}
	finished := chan DeliveryAttempt{cap: bridge_parallelism}
	defer {
		// Shutdown waits for active deliveries. Cancel their child context
		// before draining so a route waiting for cancellation can release.
		cancel()
		for busy.len > 0 {
			completed := <-finished
			busy.delete(completed.key)
		}
		d.gate.lock()
		mut settings := d.settings
		settings.request_running = false
		d.gate.unlock()
	}
	clock := time.new_stopwatch()
	mut dirty := true
	mut next := i64(0)
	for !thing_cancelled(ctx) && d.bridge_active() {
		now := clock.elapsed().milliseconds()
		if busy.len < bridge_parallelism && (dirty || (next != 0 && next <= now)) {
			pending := t.pending_request_deliveries(ctx) or {
				if thing_cancelled(ctx) || !d.bridge_active() { return }
				return err
			}
			dirty = false
			next = 0
			mut kept := map[string]DeliveryRetry{}
			for job in pending {
				if prior := retry[job.key] {
					kept[job.key] = prior
					if prior.at > now {
						if next == 0 || prior.at < next { next = prior.at }
						continue
					}
				}
				if job.key in busy || busy.len >= bridge_parallelism { continue }
				busy[job.key] = true
				spawn send_reference(t, job, route, ctx, finished)
			}
			retry = kept.move()
		}
		select {
			completed := <-finished {
				busy.delete(completed.key)
				if completed.done {
					retry.delete(completed.key)
				} else {
					delay := contracts.thing_retry_delay(retry[completed.key].delay)
					retry[completed.key] = DeliveryRetry{delay, clock.elapsed().milliseconds() + delay}
				}
				dirty = true
			}
			_ := <-wake {
				dirty = true
			}
			50 * time.millisecond {
			}
		}
	}
}
