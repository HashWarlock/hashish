module testing

import context
import hashish.internal.model
import json2
import os

@[heap]
struct SwapControl {
mut:
	holders map[string]HotSwapLifetime
	leaks   []HotSwapLifetime
	fail    string
	broken  bool
	change  bool
	lose    bool
	leak    bool
	same    bool = true
	tours   int
	ends    int
}

fn (mut c SwapControl) apply(step HotSwapStep) ![]HotSwapFailure {
	mut issues := []HotSwapFailure{}
	if c.broken && step.name == 'first load' { return [HotSwapFailure{'server', ''}] }
	if c.change && step.name != 'first load' { c.same = false }
	for key in c.holders.keys() {
		if key.all_before('/') in step.remove { c.holders.delete(key) }
	}
	for offer in step.edits {
		f := offer.facet
		if f.kind == c.fail && f.plugin != 'board' && offer.version() == 1 {
			issues << HotSwapFailure{f.host(), f.plugin}
			issues << HotSwapFailure{f.host(), f.plugin}
			continue
		}
		if c.lose && offer.version() == 1 { continue }
		ptr := offer.retain()!
		c.holders[f.key()] = ptr
		if c.leak { c.leaks << ptr }
	}
	return issues
}

fn (mut c SwapControl) driver() HotSwapDriver {
	return HotSwapDriver{
		apply: fn [mut c] (step HotSwapStep) ![]HotSwapFailure { return c.apply(step)! }
		tour: fn [mut c] (turn int) ! {
			c.tours++
			if turn != c.tours { return error(unavailable) }
		}
		same_document: fn [c] () bool { return c.same }
		close: fn [mut c] () ! {
			c.holders = map[string]HotSwapLifetime{}
			c.leaks = []HotSwapLifetime{}
			c.ends++
		}
	}
}

fn test_hot_swap_minimum_and_document_change() ! {
	for count in [0, 1] {
		mut c := &SwapControl{}
		if _ := hot_swap_probe(HotSwapOptions{applies: count, facets: [HotSwapFacet{'demo','web'}]},
			c.driver(), context.background()) { assert false }
		assert c.ends == 1 && c.tours == 0
	}
	mut c := &SwapControl{same: false}
	if _ := hot_swap_probe(HotSwapOptions{facets: [HotSwapFacet{'demo','web'}]},
		c.driver(), context.background()) { assert false }
	assert c.ends == 1
}

fn test_hot_swap_stops_on_cancel_invalid_transfer_and_unclaimed_factory() ! {
	mut state := &SwapControl{}
	mut bg := context.background()
	ctx, cancel := context.with_cancel(mut bg)
	cancel()
	opts := HotSwapOptions{facets: [HotSwapFacet{'catalog', 'server'}]}
	if _ := hot_swap_probe(opts, state.driver(), ctx) { assert false }
	assert state.ends == 1 && state.tours == 0
	driver := state.driver()
	broken := HotSwapDriver{
		...driver
		close: fn () ! { return error('private cleanup error') }
	}
	if _ := hot_swap_probe(opts, broken, ctx) {
		assert false
	} else {
		assert err.msg() == 'Hot swap cleanup failed'
	}
	$if gcboehm ? && !gcboehm_leak ? {
		never := HotSwapDriver{
			...driver
			apply: fn (step HotSwapStep) ![]HotSwapFailure {
				offer := step.edits[0]
				offer.worker_factory(fn (_ Runtime) !WorkerFacet { return error('unused') }) or {
					offer.server_factory(fn (_ Runtime) !ServerFacet { return error('unused') })!
					return []HotSwapFailure{}
				}
				return error(unavailable)
			}
		}
		if _ := hot_swap_probe(opts, never, context.background()) {
			assert false
		} else {
			assert err.msg().contains('gone after collecting')
		}
		assert state.ends == 2 && state.tours == 0
	}
}

fn swap_test_plugin(factory ServerFactory) Plugin {
	return Plugin{
		name: 'catalog'
		declarations: [Declaration{kind: .server_commands, items: [Item{key: 'inspect', reference: 'view'}]}]
		server: factory
	}
}

fn swap_service(version string, closes chan string, waiting chan bool, resume chan bool) ServerFactory {
	return fn [version, closes, waiting, resume] (rt Runtime) !ServerFacet {
		if rt.kind != 'server' || version == 'bad' { return error('synthetic private error') }
		return ServerFacet{
			command: fn [version, waiting, resume] (person Actor, key string, args json2.Any) !json2.Any {
				if person.id != 'owner' || person.kind != 'person' || key != 'view' {
					return error(unavailable)
				}
				if args.str() == 'hold' {
					waiting <- true
					_ := <-resume
				}
				return json2.Any(version)
			}
			close: fn [closes, version] () ! { closes <- version }
		}
	}
}

fn test_live_server_drains_before_disposal_and_reopens_latest_version() ! {
	waiting := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	closes := chan string{cap: 12}
	one := swap_service('one', closes, waiting, resume)
	two := swap_service('two', closes, waiting, resume)
	bad := swap_service('bad', closes, waiting, resume)
	host := test_server(Options{plugins: [swap_test_plugin(one)]})!
	defer { host.close() or {} }
	root := host.runtime.dirs.root
	auth := 'Bearer ' + host.token('person', 'owner')!
	other := 'Bearer ' + host.token('worker', 'owner')!
	if _ := host.command(other, 'inspect', json2.null) { assert false }
	if _ := host.apply_server('missing', 1, two) { assert false }
	if _ := host.apply_server('catalog', 2, two) { assert false }
	if _ := host.apply_server('catalog', 1, bad) {
		assert false
	} else {
		assert !err.msg().contains('private')
	}
	assert host.server_revision('catalog')! == 1
	assert host.command(auth, 'inspect', json2.null)!.str() == 'one'
	slot := host.instance.command_slot('catalog')!
	previous := slot.current
	task := spawn host.command(auth, 'inspect', json2.Any('hold'))
	_ := <-waiting
	next := host.apply_server('catalog', 1, two) or {
		resume <- true
		return err
	}
	prior := closes.len
	draining := previous.retired && previous.facet != none && !previous.closed
	resume <- true
	if _ := task.wait() { assert false }
	assert draining
	assert previous.closed && previous.facet == none
	assert slot.current.facet != none
	assert next == 2 && prior == 0 && closes.len == 1
	released := <-closes
	assert released == 'one'
	assert host.command(auth, 'inspect', json2.null)!.str() == 'two'
	new_host := host.restart()!
	defer { new_host.close() or {} }
	assert slot.current.closed && slot.current.facet == none
	assert closes.len == 1
	stopped := <-closes
	assert stopped == 'two'
	if _ := new_host.command(auth, 'inspect', json2.null) { assert false }
	assert new_host.server_revision('catalog')! == 2
	second := 'Bearer ' + new_host.token('person', 'owner')!
	assert new_host.command(second, 'inspect', json2.null)!.str() == 'two'
	new_host.close()!
	assert closes.len == 1
	last := <-closes
	assert last == 'two'
	assert !os.exists(root)
}

fn test_command_disposal_detaches_callbacks_even_when_cleanup_fails() ! {
	disposals := chan bool{cap: 2}
	facet := ServerFacet{
		command: fn (_ Actor, _ string, _ json2.Any) !json2.Any { return json2.null }
		close: fn [disposals] () ! {
			disposals <- true
			return error('private cleanup error')
		}
	}
	mut slot := &CommandSlot{
		factory: fn [facet] (_ Runtime) !ServerFacet { return facet }
		current: &CommandEdition{facet: facet, version: 1}
	}
	retired := slot.current
	for _ in 0 .. 2 {
		if _ := slot.end() {
			assert false
		} else {
			assert err.msg() == failed_stop
		}
		assert retired.closed && retired.retired && retired.facet == none
	}
	assert disposals.len == 1
	if _ := slot.call(Actor{'person', 'owner', ''}, 'view', json2.null) { assert false }
}

fn test_live_server_suppresses_reply_after_sign_out() ! {
	waiting := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	closes := chan string{cap: 1}
	host := test_server(Options{plugins: [swap_test_plugin(swap_service('one', closes, waiting, resume))]})!
	defer { host.close() or {} }
	client := host.loopback(ListenerOptions{})!.client('person', 'owner')!
	auth := 'Bearer ' + client.state.token
	pending := spawn host.command(auth, 'inspect', json2.Any('hold'))
	_ := <-waiting
	client.close()
	resume <- true
	if _ := pending.wait() { assert false }
	assert host.authenticate(auth) == none
	assert host.server_revision('catalog')! == 1
	host.close()!
	assert closes.len == 1
}

fn test_live_server_rejects_racing_edits_and_changed_compiler_inputs() ! {
	waiting := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	closes := chan string{cap: 12}
	base := chan bool{cap: 1}
	host := test_server(Options{
		plugins: [swap_test_plugin(swap_service('one', closes, waiting, resume))]
		base_reader: fn [base] () !BaseInputs {
			return BaseInputs{server: model.sha(base.len.str()), worker: model.sha('stable')}
		}
	})!
	defer { host.close() or {} }
	loser := fn [closes, waiting, resume] (rt Runtime) !ServerFacet {
		waiting <- true
		_ := <-resume
		build := swap_service('loser', closes, waiting, resume)
		return build(rt)!
	}
	racing := spawn host.apply_server('catalog', 1, loser)
	_ := <-waiting
	winner := host.apply_server('catalog', 1, swap_service('two', closes, waiting, resume)) or {
		resume <- true
		return err
	}
	resume <- true
	if _ := racing.wait() { assert false }
	assert winner == 2 && closes.len == 2
	old := <-closes
	rejected := <-closes
	assert old == 'one' && rejected == 'loser'
	delayed := spawn host.apply_server('catalog', 2, loser)
	_ := <-waiting
	base <- true
	resume <- true
	if _ := delayed.wait() { assert false }
	assert closes.len == 1
	changed := <-closes
	assert changed == 'loser'
	assert host.server_revision('catalog')! == 2
	assert host.command('Bearer ' + host.token('person', 'owner')!, 'inspect', json2.null)!.str() == 'two'
	host.close()!
	assert closes.len == 1
	last := <-closes
	assert last == 'two'
}

fn test_hot_swap_releases_an_old_and_a_rejected_page_generation() ! {
	$if gcboehm ? && !gcboehm_leak ? {
		mut c := &SwapControl{fail: 'web'}
		report := hot_swap_probe(HotSwapOptions{facets: [HotSwapFacet{'demo','web'}]},
			c.driver(), context.background())!
		assert report.apply_failures == ['apply 1: page: demo']
		assert report.retained.len == 0, report.retained.str()
		assert c.ends == 1 && c.tours == 4
	}
}

// Each test plugin has one actual command, prompt section or page for
// each of the kinds in the supplied inventory. These are lifecycle
// controls, not substitutes for individual plugin action tests.
struct ProbePlugin {
	name   string
	facets []string
}

struct ProbeManifest {
	revision string
	plugins  []ProbePlugin
}

struct ProbeLane {
	lane    string
	applies int
	steps   []string
	tours   int
}

@[heap]
struct SwapCatalog {
	sample []ProbePlugin
	refuse bool
mut:
	visits []string
	roots  []string
}

fn (mut c SwapCatalog) link(item ProbePlugin) HotSwapPlugin {
	name := item.name.all_after('pi.')
	refuse := c.refuse
	mut linked := HotSwapPlugin{plugin: Plugin{name: name}}
	if 'server' in item.facets {
		plugin := Plugin{
			name: name
			declarations: [Declaration{kind: .server_commands, items: [Item{key: name, reference: 'view'}]}]
		}
		linked = HotSwapPlugin{
			...linked
			plugin: plugin
			server: fn [name, refuse, mut c] (version int) !ServerFactory {
				return fn [name, version, refuse, mut c] (rt Runtime) !ServerFacet {
					if refuse && version == 1 { return error('private server error') }
					if rt.dirs.root !in c.roots { c.roots << rt.dirs.root }
					return ServerFacet{
						command: fn [name, version] (person Actor, key string, _ json2.Any) !json2.Any {
							if person.id != 'owner' || person.kind != 'person' || key != 'view' {
								return error(unavailable)
							}
							return json2.Any(name + '-' + version.str())
						}
						close: fn () ! {}
					}
				}
			}
		}
	}
	if 'worker' in item.facets {
		linked = HotSwapPlugin{
			...linked
			worker: fn [name, refuse, mut c] (version int) !WorkerFactory {
				return fn [name, refuse, version, mut c] (rt Runtime) !WorkerFacet {
					if refuse && version == 2 { return error('private worker error') }
					if rt.dirs.root !in c.roots { c.roots << rt.dirs.root }
					return WorkerFacet{sections: {name: version.str()}, close: fn () ! {}}
				}
			}
		}
	}
	if 'web' in item.facets {
		linked = HotSwapPlugin{
			...linked
			web: fn [name, refuse] (version int) !HotSwapScript {
				return HotSwapScript{
					digest: model.sha(name + '-' + version.str())
					load: fn [name, refuse, version] (_ Actor, _ WebScript) WebSetup {
						if refuse && version == 3 { return WebSetup{failed: ['Update refused']} }
						return WebSetup{component: WebComponent{
							view: fn [name, version] () !ComponentContent {
								return ComponentContent{title: name, lines: [version.str()]}
							}
							close: fn () {}
						}}
					}
				}
			}
		}
	}
	return linked
}

fn (mut c SwapCatalog) suite(lane string) HotSwapSuite {
	mut plugins := []HotSwapPlugin{}
	for item in c.sample { plugins << c.link(item) }
	return HotSwapSuite{
		person: 'owner'
		plugins: plugins
		owner: fn (a Actor) i64 { return if a.id == 'owner' { i64(1) } else { i64(0) } }
		access: fn (a Actor, _ WebScript) i64 { return if a.id == 'owner' { i64(1) } else { i64(0) } }
		approve: fn (s WebScript) bool {
			for i in 0 .. 5 {
				if s.digest == model.sha(s.plugin + '-' + i.str()) { return true }
			}
			return false
		}
		tour: fn [mut c, lane] (turn int, client LocalClient, worker Harness, frame WebFrame) ! {
			if turn != c.visits.len + 1 { return error(unavailable) }
			// Submit a new durable turn only when a worker changed. The
			// next visit still checks its last input on unchanged turns.
			if lane != 'alone' || turn == 1 || 'worker' in c.sample[(turn - 2) / 2].facets {
				worker.respond(['Ready'])!
				if worker.ask('Inspect catalog')! != 'Ready' { return error(unavailable) }
			}
			sections := worker.sections()!
			mut versions := []string{}
			for i, item in c.sample {
				name := item.name.all_after('pi.')
				mut expected := turn - 1
				if lane == 'alone' {
					expected = if turn <= 2 * i + 1 { 0 } else if turn == 2 * i + 2 { 1 } else { 2 }
				}
				for kind in item.facets {
					// A private Chord connection admits at most 256 requests.
					// In the independent lane inspect every server at startup
					// and each changed command on both of its updates.
					if kind == 'server' && lane == 'alone' && turn > 1 && (turn - 2) / 2 != i {
						continue
					}
					value := match kind {
						'server' { client.command(name, json2.null)!.str().all_after_last('-') }
						'worker' { sections[name] or { return error(unavailable) } }
						'web' { frame.markup.all_after('<h2>' + name + '</h2><p>').all_before('</p>') }
						else { return error(unavailable) }
					}
					if !c.refuse && value != expected.str() { return error(unavailable) }
					versions << value
				}
			}
			c.visits << versions.join('/')
		}
	}
}

fn test_hot_swap_across_signed_server_worker_and_page() ! {
	$if gcboehm ? && !gcboehm_leak ? {
		mut catalog := &SwapCatalog{sample: [ProbePlugin{'pi.catalog', ['server', 'worker', 'web']}], refuse: true}
		report := hot_swap_linked(catalog.suite('together'), HotSwapSequence{applies: 4}, context.background())!
		assert catalog.roots.len == 2 && !catalog.roots.any(os.exists(it))
		assert report.apply_failures == ['apply 1: server: catalog', 'apply 2: worker: catalog', 'apply 3: page: catalog']
		assert report.retained.len == 0, report.retained.str()
		assert catalog.visits == ['0/0/0', '0/1/1', '2/1/2', '3/3/2', '4/4/4'], catalog.visits.str()
		println('Signed server/worker/page visits ' + catalog.visits.join(' -> '))
	}
}

fn test_hot_swap_all_bundled_facet_layouts() ! {
	ref := json2.decode[SwapExamples]($embed_file('@VMODROOT/hashish/testing/testdata/pi-hot-swap.json').to_string())!
	manifest := json2.decode[ProbeManifest]($embed_file('@VMODROOT/hashish/internal/roomplugins/catalog.json').to_string())!
	assert ref.revision == manifest.revision && manifest.plugins.len == 44 && ref.lanes.len == 3
	$if gcboehm ? && !gcboehm_leak ? {
		for trace in ref.lanes {
			mut catalog := &SwapCatalog{sample: manifest.plugins}
			sequence := HotSwapSequence{lane: trace.lane, applies: trace.applies}
			report := hot_swap_linked(catalog.suite(trace.lane), sequence, context.background())!
			assert report.clean(), report.retained.str() + report.apply_failures.str()
			assert report.marked.len == 109 && report.steps == trace.steps
			assert report.tours == trace.tours && catalog.visits.len == trace.tours
			assert catalog.roots.len == 2 && !catalog.roots.any(os.exists(it))
			println('Bundled ' + trace.lane + ' | 109 facets, ' + report.steps.len.str() + ' steps, ' + report.tours.str() + ' visits')
		}
	}
}

struct SwapSpec {
	plugins  []string
	lane     string
	applies  int
	subset   bool
	alone    []string
	remove   []string
	fail     string
	leak     bool
	lost     bool
	document bool
	first    bool
}

struct SwapExample {
	spec     SwapSpec
	refused  bool
	marked   []string
	steps    []string
	tours    int
	failures []string
	retained []string
}

struct SwapExamples {
	revision string
	cases    []SwapExample
	lanes    []ProbeLane
}

fn test_hot_swap_against_pinned_pi() ! {
	ref := json2.decode[SwapExamples]($embed_file('@VMODROOT/hashish/testing/testdata/pi-hot-swap.json').to_string())!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 19
	$if gcboehm ? && !gcboehm_leak ? {
		mut total := 0
		mut stops := 0
		for i, sample in ref.cases {
			spec := sample.spec
			mut facets := []HotSwapFacet{}
			for plugin in spec.plugins {
				for kind in ['server', 'worker', 'web'] { facets << HotSwapFacet{plugin, kind} }
			}
			mut c := &SwapControl{fail: spec.fail, leak: spec.leak, lose: spec.lost,
				change: spec.document, broken: spec.first}
			options := HotSwapOptions{
				facets: facets
				lane: spec.lane
				applies: spec.applies
				alone: if spec.subset { ?[]string(spec.alone) } else { none }
				remove: spec.remove
			}
			report := hot_swap_probe(options, c.driver(), context.background()) or {
				assert sample.refused, 'unexpected stop in case ' + i.str() + ' ' + err.msg()
				if spec.lost { assert err.msg().contains('gone after collecting') }
				if spec.document { assert err.msg().contains('Page replaced') }
				if spec.first { assert err.msg().contains('first load') }
				assert c.ends == 1 && c.holders.len == 0
				stops++
				continue
			}
			assert !sample.refused, 'unexpected success in case ' + i.str()
			assert report.steps == sample.steps
			assert report.marked == sample.marked
			assert report.tours == sample.tours && report.tours == c.tours
			assert report.apply_failures == sample.failures
			assert report.retained.sorted() == sample.retained
			assert report.clean() == (sample.failures.len == 0 && sample.retained.len == 0)
			assert c.ends == 1 && c.holders.len == 0 && c.leaks.len == 0
			total += report.steps.len
		}
		assert total == 28 && stops == 10
		println('Matched 19 Pi probe cases, 28 applies, 10 stops and 9 deliberate retentions on three hosts.')
	} $else {
		mut c := &SwapControl{}
		if _ := hot_swap_probe(HotSwapOptions{facets: [HotSwapFacet{'demo', 'web'}]},
			c.driver(), context.background()) { assert false }
		assert c.ends == 1
	}
}
