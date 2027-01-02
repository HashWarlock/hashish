module roomfiles

// One I/O worker per active query. A slow native open or index call
// never blocks the caller beyond the deadline. The worker retains its
// slot until the I/O has returned, including after caller cancellation.
import hashish.internal.contracts
import hashish.internal.nativefs
import time

struct LookupRead {
	path    string
	indexed bool
	step    bool
	max     int
}

struct LookupPage {
	rows        []Entry
	links       []FileIndexLink
	scanned     int
	truncated   bool
	unsupported bool
	failed      bool
	progress    bool
}

struct LookupReader {
	root      string
	request   Request
	index     ?fn (FileIndexRequest) !FileIndexResult
	timer     time.StopWatch
	slots     chan bool
	queue     chan LookupRead = chan LookupRead{cap: 1}
	responses chan LookupPage = chan LookupPage{cap: 21}
	drained   chan bool       = chan bool{cap: 1}
	halt      chan bool       = chan bool{cap: 1}
}

fn (w Workspace) lookup_reader(lease Lease) !LookupReader {
	root := w.scope.mounts[lease.request.machine] or { return error(unavailable) }
	reader := LookupReader{
		root:    root
		request: lease.request
		index:   w.index
		timer:   time.new_stopwatch()
		slots:   w.lookups
	}
	select {
		reader.slots <- true {
		}
		else {
			return error(unavailable)
		}
	}
	spawn reader.serve()
	return reader
}

fn (r LookupReader) stop() {
	r.halt <- true
	// Reuse a slot synchronously on the hot path. A stalled operation
	// keeps its own slot until its native handle or host call returns.
	select {
		_ := <-r.drained {
		}
		10 * time.millisecond {
		}
	}
}

fn (r LookupReader) read(path string, indexed bool, step bool, remaining int, cancelled fn () bool) !LookupPage {
	if remaining <= 0 || remaining > contracts.lookup_remaining(step, 0) {
		return error(unavailable)
	}
	r.queue <- LookupRead{path, indexed, step, remaining}
	mut earlier_rows := []Entry{}
	mut scanned := 0
	for {
		if cancelled() { return error(unavailable) }
		ms := 2000 - r.timer.elapsed().milliseconds()
		if ms <= 0 { return LookupPage{ rows: earlier_rows, scanned: scanned, truncated: true } }
		wait := int_min(int(ms), 10)
		select {
			value := <-r.responses {
				if cancelled() { return error(unavailable) }
				if r.timer.elapsed().milliseconds() >= 2000 {
					return LookupPage{ rows: earlier_rows, scanned: scanned, truncated: true }
				}
				if value.progress {
					earlier_rows << value.rows
					scanned = value.scanned
				} else {
					if earlier_rows.len == 0 || value.failed { return value }
					earlier_rows << value.rows
					return LookupPage{ ...value, rows: earlier_rows }
				}
			}
			wait * time.millisecond {
			}
		}
	}
}

fn (r LookupReader) serve() {
	defer {
		_ := <-r.slots
		r.drained <- true
	}
	for {
		select {
			_ := <-r.halt {
				return
			}
			req := <-r.queue {
				if r.halt.len > 0 || r.timer.elapsed().milliseconds() >= 2000 { return }
				page := r.page(req) or { LookupPage{ failed: true } }
				if r.halt.len > 0 { return }
				r.responses <- page
			}
		}
	}
}

struct LookupCounter {
mut:
	scanned int
	cut     bool
	rows    []Entry
}

// Keep completed batches if a later read stalls. At most twenty
// 1,000-entry batches and the final response fit in a search, even
// when the caller leaves before the worker observes cancellation.
fn (mut count LookupCounter) record(name string, folder bool, responses chan LookupPage) {
	if name != '' { count.rows << Entry{ path: name, folder: folder } }
	if count.scanned % 1000 != 0 { return }
	responses <- LookupPage{ rows: count.rows.clone(), scanned: count.scanned, progress: true }
	count.rows.clear()
}

fn (r LookupReader) page(req LookupRead) !LookupPage {
	if req.indexed {
		query := r.index or { return error(unavailable) }
		exclude := if req.step { []string{} } else { ['node_modules'] }
		listed := query(FileIndexRequest{r.request, req.max, 2000, exclude, req.step})!
		if !contracts.lookup_index(req.step, req.max, listed.entries.len, listed.links.len,
			listed.truncated, listed.unsupported) {
			return error(unavailable)
		}
		return LookupPage{
			rows:        listed.entries
			links:       listed.links
			scanned:     listed.entries.len + listed.links.len
			truncated:   listed.truncated
			unsupported: listed.unsupported
		}
	}
	mut count := &LookupCounter{}
	nativefs.scan_under(r.root, parts(req.path)!, component, req.max,
		fn [mut count, r, req] () bool {
			if count.scanned >= req.max || r.halt.len > 0 || r.timer.elapsed().milliseconds() >= 2000 {
				count.cut = true
				return false
			}
			count.scanned++
			return true
		}, fn [mut count, r] (name string, folder bool) {
			count.record(name, folder, r.responses)
		})!
	return LookupPage{ rows: count.rows, scanned: count.scanned, truncated: count.cut }
}
