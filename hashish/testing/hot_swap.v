module testing

// Port of Pi Roam's testing/hot-swap/probe.ts (MIT, docs/vroom/PI-LICENSE).
// A driver binds reviewed native implementations. No source rewriting,
// process memory dumps or paths supplied by the plugin under test.
import context
import hashish.internal.contracts
import hashish.internal.nativeprocess
import time

pub struct HotSwapFacet {
pub:
	plugin string
	kind   string
}

fn (f HotSwapFacet) key() string {
	return f.plugin + '/' + f.kind
}

fn (f HotSwapFacet) host() string {
	return if f.kind == 'web' { 'page' } else { f.kind }
}

pub struct HotSwapOptions {
pub:
	lane    string = 'together'
	facets  []HotSwapFacet
	applies int = 3
	alone   ?[]string
	remove  []string
}

// An edit request can be cached. It may only transfer its marker once.
// Only the installed instance, never the request, should retain it.
@[noinit]
pub struct HotSwapOffer {
	number int
	receipt &SwapTransfer
pub:
	facet HotSwapFacet
}

pub fn (offer HotSwapOffer) version() int {
	return offer.number
}

@[noinit]
pub struct HotSwapLifetime {
	mark &contracts.GenerationMark
}

// Custom hosts store this value with their resource. The linked server,
// worker and page adapters perform the transfer on behalf of their hosts.
pub fn (offer HotSwapOffer) retain() !HotSwapLifetime {
	mut receipt := offer.receipt
	mark := receipt.take() or { return error(unavailable) }
	return HotSwapLifetime{mark}
}

pub struct HotSwapStep {
pub:
	name    string
	edits   []HotSwapOffer
	remove  []string
}

// The empty plugin names a whole-host failure. Only declared names and
// generation numbers enter the report, never arbitrary exception text.
pub struct HotSwapFailure {
pub:
	host   string
	plugin string
}

pub struct HotSwapDriver {
pub:
	apply         fn (HotSwapStep) ![]HotSwapFailure @[required]
	tour          fn (int) !                         @[required]
	same_document fn () bool                         @[required]
	close         Cleanup                            @[required]
}

pub struct HotSwapReport {
pub mut:
	marked         []string
	steps          []string
	tours          int
	retained       []string
	apply_failures []string
}

pub fn (r HotSwapReport) clean() bool {
	return r.marked.len > 0 && r.steps.len >= 2 && r.retained.len == 0 && r.apply_failures.len == 0
}

struct SwapPlan {
	lane   int
	facets []HotSwapFacet
	groups []string
	remove []string
}

fn swap_schedule(opts HotSwapOptions) !SwapPlan {
	lane := ['together', 'idle', 'alone'].index(opts.lane)
	if opts.facets.len > 192 || opts.remove.len > 64 { return error(unavailable) }
	mut names := []string{}
	mut keys := []string{}
	mut left := 0
	for f in opts.facets {
		if !label(f.plugin) || f.plugin.contains(':') || f.plugin != f.plugin.to_lower()
			|| f.kind !in ['server', 'worker', 'web'] || f.key() in keys {
			return error(unavailable)
		}
		if f.plugin !in names { names << f.plugin }
		keys << f.key()
		if f.plugin !in opts.remove { left++ }
	}
	if names.len > 64 { return error(unavailable) }
	mut groups := ['']
	if lane == 2 {
		groups = names.clone()
		if only := opts.alone {
			if only.len > 64 { return error(unavailable) }
			groups = only.clone()
		}
		for i, name in groups {
			if name !in names || name in groups[..i] { return error(unavailable) }
		}
	}
	for i, name in opts.remove {
		if name !in names || name in opts.remove[..i] { return error(unavailable) }
	}
	if !contracts.swap_plan(lane, keys.len, groups.len, opts.applies, left) {
		return error('Invalid hot swap plan')
	}
	return SwapPlan{lane, opts.facets.clone(), groups, opts.remove.clone()}
}

struct SwapRequest {
	facet HotSwapFacet
	gen   int
}

struct SwapRead {
	request SwapRequest
	weak    GCWeakReference
mut:
	retired int = -1
	since   i64
}

struct SwapBatch {
	offers []HotSwapOffer
	reads  []SwapRead
}

// No strong pointer reaches the measuring stack or the stack starting
// a listener. Only the per-facet handoff survives this allocation pass.
fn swap_batch(requests []SwapRequest) !SwapBatch {
	mut offers := []HotSwapOffer{}
	mut reads := []SwapRead{}
	for request in requests {
		mark, weak := nativeprocess.generation_mark(request.gen)!
		offers << HotSwapOffer{request.gen, &SwapTransfer{pending: [mark]}, request.facet}
		reads << SwapRead{request: request, weak: weak}
	}
	return SwapBatch{offers, reads}
}

fn swap_dispatch(driver HotSwapDriver, name string, requests []SwapRequest, remove []string) !SwapResult {
	task := spawn swap_batch(requests)
	batch := task.wait()!
	defer {
		// A queued but never called factory must not look like a running
		// instance when the first collection starts.
		for offer in batch.offers {
			mut receipt := offer.receipt
			receipt.take() or { continue }
		}
	}
	issues := driver.apply(HotSwapStep{name, batch.offers, remove.clone()}) or {
		return error('Hot swap stopped at ' + name)
	}
	if issues.len > 512 { return error(unavailable) }
	return SwapResult{batch.reads, issues.clone()}
}

struct SwapResult {
	reads  []SwapRead
	issues []HotSwapFailure
}

struct SwapRun {
	plan   SwapPlan
	driver HotSwapDriver
	ctx    context.Context
mut:
	report  HotSwapReport
	written map[string]int
	current map[string]int
	reads   []SwapRead
	clock   time.StopWatch = time.new_stopwatch()
}

fn (mut r SwapRun) active() ! {
	mut ctx := r.ctx
	if ctx.err() !is none { return error('Hot swap cancelled') }
	if !r.driver.same_document() { return error('Page replaced during hot swap') }
}

fn (mut r SwapRun) visit() ! {
	r.active()!
	r.report.tours++
	r.driver.tour(r.report.tours) or { return error('Hot swap tour ' + r.report.tours.str() + ' failed') }
	r.active()!
}

fn (mut r SwapRun) update(name string, group string, removing bool, after bool) ! {
	r.active()!
	mut requests := []SwapRequest{}
	for f in r.plan.facets {
		if removing || (after && f.plugin in r.plan.remove) || (group != '' && f.plugin != group) {
			continue
		}
		gen := (r.written[f.key()] or { -1 }) + 1
		if gen > 65 { return error(unavailable) }
		r.written[f.key()] = gen
		requests << SwapRequest{f, gen}
	}
	remove := if removing { r.plan.remove.clone() } else { []string{} }
	task := spawn swap_dispatch(r.driver, name, requests, remove)
	result := task.wait()!
	r.active()!
	first := name == 'first load'
	step := if first { 0 } else { r.report.steps.len + 1 }
	mut failures := map[string]bool{}
	for issue in result.issues {
		if !r.plan.facets.any(it.host() == issue.host && (issue.plugin == '' || it.plugin == issue.plugin)) {
			return error('Unknown hot swap host or plugin')
		}
		id := issue.host + '/' + issue.plugin
		if id in failures { continue }
		failures[id] = true
		what := if issue.plugin == '' { 'the whole host' } else { issue.plugin }
		r.report.apply_failures << name + ': ' + issue.host + ': ' + what
	}
	if first && failures.len > 0 { return error('Hot swap failed on first load') }
	r.reads << result.reads
	for f in r.plan.facets {
		old := r.current[f.key()] or { -1 }
		edited := requests.any(it.facet == f)
		failed := f.host() + '/' in failures || f.host() + '/' + f.plugin in failures
		gone := (removing || after) && f.plugin in r.plan.remove
		r.current[f.key()] = contracts.swap_current(old, r.written[f.key()], edited, failed, gone)
	}
	now := r.clock.elapsed().milliseconds()
	for mut row in r.reads {
		if row.retired < 0 && r.current[row.request.facet.key()] != row.request.gen {
			row.retired = step
			row.since = now
		}
	}
	r.check(name, step)!
	if !first { r.report.steps << name }
}

// Read and discard strong pointers on a different stack from the next
// collection. A previous check must never be the reason a marker survives.
fn swap_read(reads []SwapRead, step int, now i64) []int {
	mut states := []int{cap: reads.len}
	for row in reads {
		states << contracts.swap_observation(row.retired < 0, !isnil(row.weak.get()), row.retired,
			step, now - row.since)
	}
	return states
}

fn (mut r SwapRun) check(name string, step int) ! {
	mut settled := false
	for {
		r.active()!
		gc_collect()
		task := spawn swap_read(r.reads, step, r.clock.elapsed().milliseconds())
		states := task.wait()
		mut kept := []string{}
		for i, state in states {
			if state !in [1, 3] { continue }
			req := r.reads[i].request
			id := name + ': ' + req.facet.host() + ' ' + req.facet.key() + '#' + req.gen.str()
			if state == 1 { return error(id + ', gone after collecting') }
			kept << id
		}
		if 2 in states {
			time.sleep(25 * time.millisecond)
			continue
		}
		if kept.len > 0 && !settled {
			settled = true
			continue
		}
		r.report.retained << kept
		return
	}
}

fn (mut r SwapRun) execute(applies int) ! {
	for f in r.plan.facets { r.report.marked << f.key() }
	r.update('first load', '', false, false)!
	r.visit()!
	for group in r.plan.groups {
		prefix := if group == '' { '' } else { group + ' ' }
		for number in 1 .. applies + 1 {
			r.update(prefix + 'apply ' + number.str(), group, false, false)!
			if r.plan.lane != 1 { r.visit()! }
		}
	}
	if r.plan.remove.len > 0 {
		r.update('removal', '', true, false)!
		r.update('after the removal', '', false, true)!
	}
	r.active()!
}

// The probe owns its driver. Close exactly once on success, invalid
// options, cancellation, setup error, or a failed liveness check.
pub fn hot_swap_probe(options HotSwapOptions, driver HotSwapDriver, ctx context.Context) !HotSwapReport {
	result := run_swap(options, driver, ctx) or {
		failure := err
		driver.close() or { return error('Hot swap cleanup failed') }
		return failure
	}
	driver.close() or { return error('Hot swap cleanup failed') }
	return result
}

fn run_swap(options HotSwapOptions, driver HotSwapDriver, ctx context.Context) !HotSwapReport {
	mut run := SwapRun{plan: swap_schedule(options)!, driver: driver, ctx: ctx}
	run.execute(options.applies)!
	return run.report
}
