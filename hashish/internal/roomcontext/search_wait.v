module roomcontext

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.roomplugins
import hashish.internal.roomsearch
import json2
import time

const search_wait_ms = i64(5000)

fn monotonic_ms() i64 {
	return i64(time.sys_mono_now() / 1000000)
}

// The registry lookup is a nonblocking snapshot. The host owns the
// borrowed worker and must keep its generation current until release.
struct IndexSource {
	lookup    fn () ?roomsearch.HistoryWorker @[required]
	cancelled fn () bool                      @[required]
	now       fn () i64 = monotonic_ms
	pause     fn (int)  = fn (ms int) { time.sleep(ms * time.millisecond) }
}

pub fn open_waiting(offer roomplugins.ToolOffer, session durable.ConversationSession, room i64,
	lookup fn () ?roomsearch.HistoryWorker, cancelled fn () bool) !Tools {
	base := open(offer, session, room, none)!
	return Tools{ ...base, pending: IndexSource{ lookup: lookup, cancelled: cancelled } }
}

fn (source IndexSource) remaining(start i64) !int {
	if source.cancelled() { return error(refused) }
	now := source.now()
	if start < 0 || now < start { return error(refused) }
	elapsed := now - start
	if !contracts.service_wait(elapsed, search_wait_ms, false) { return 0 }
	return int(search_wait_ms - elapsed)
}

fn (t Tools) unavailable() !json2.Any {
	t.offer.check(roomplugins.context_search)!
	return {
		'output':  json2.Any(text_block(search_off))
		'isError': json2.Any(true)
	}
}

// Get a fresh deadline after the Durable read on every call. Keep the
// original bounds through discovery. A late response cannot be used, even
// if an in-progress native SQLite call finishes after the budget.
fn (t Tools) wait_for_search(source IndexSource, args Search, bounds durable.HistoryBounds) !json2.Any {
	start := source.now()
	for source.remaining(start)! > 0 {
		if w := source.lookup() {
			t.offer.check(roomplugins.context_search)!
			if source.remaining(start)! == 0 { break }
			result := t.query_worker(w, args, bounds)!
			if source.remaining(start)! == 0 { break }
			return result
		}
		left := source.remaining(start)!
		if left == 0 { break }
		source.pause(if left < 25 { left } else { 25 })
		t.offer.check(roomplugins.context_search)!
	}
	t.session.history_bounds(t.room, args.before) or { return error(refused) }
	offline := t.unavailable()!
	if source.cancelled() { return error(refused) }
	return offline
}
