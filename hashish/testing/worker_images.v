module testing

import hashish.internal.contracts
import hashish.internal.roomimages
import json2
import sync

pub type ImageLimits = roomimages.Limits

@[heap]
struct ProcessorLease {
mut:
	gate    &sync.Mutex = sync.new_mutex()
	retired bool
}

// The caller supplies only image bytes and limits. No file paths, worker
// credentials, model calls or executables are needed to use this handle.
@[noinit]
pub struct WorkerImages {
	lease      &ProcessorLease
	generation int
	current    fn () int @[required]
}

fn (processor WorkerImages) end() {
	mut state := processor.lease
	state.gate.lock()
	state.retired = true
	state.gate.unlock()
}

fn (processor WorkerImages) active() bool {
	// Release the worker lock before taking the lease lock. The worker
	// may need to invalidate this handle while publishing a replacement.
	current := processor.current()
	mut state := processor.lease
	state.gate.lock()
	defer { state.gate.unlock() }
	return contracts.fixture_model_current(processor.generation, current, !state.retired)
}

// A damaged or unrepresentable image produces null, as for Pi's missing
// PreparedImage. A stale processor or an invalid policy rejects the call.
pub fn (processor WorkerImages) prepare(bytes []u8, mime string, limits ImageLimits) !json2.Any {
	if !processor.active() || !roomimages.Limits(limits).valid() { return error(unavailable) }
	result := roomimages.process(bytes, mime, roomimages.Limits(limits))
	if !processor.active() { return error(unavailable) }
	return result
}

pub fn (processor WorkerImages) after_tool(result json2.Any, nested bool, limits ImageLimits) !json2.Any {
	if !processor.active() || !roomimages.Limits(limits).valid() { return error(unavailable) }
	fitted := roomimages.after_tool(result, nested, roomimages.Limits(limits)) or { return error(unavailable) }
	if !processor.active() { return error(unavailable) }
	return fitted
}

fn isolated_images(s &Instance) WorkerImages {
	return WorkerImages{&ProcessorLease{}, 1, fn [s] () int {
		return if s.live() { 1 } else { 0 }
	}}
}

fn image_generation(w &Worker, loading bool) int {
	w.gate.lock()
	defer { w.gate.unlock() }
	return contracts.fixture_processor_generation(!w.closing && w.server.live(), w.turn != none,
		w.flight != none, loading, w.generation)
}

fn worker_images(w &Worker, loading bool) !WorkerImages {
	generation := image_generation(w, loading)
	if generation == 0 { return error(unavailable) }
	return WorkerImages{&ProcessorLease{}, generation, fn [w, loading] () int {
		return image_generation(w, loading)
	}}
}

pub fn (h Harness) images() !WorkerImages {
	return worker_images(h.worker, false)!
}
