module testing

import context

// Factories are linked by the test author. A reload has no opportunity to
// expand the declaration table, bring new tools or choose a different user.
pub struct HotSwapPlugin {
pub:
	plugin Plugin
	server ?fn (int) !ServerFactory
	worker ?fn (int) !WorkerFactory
	web    ?fn (int) !HotSwapScript
}

pub struct HotSwapScript {
pub:
	digest string
	load   WebLoader @[required]
}

// The testing caller owns the sign-in and policies. The plugin under test
// sees only the ordinary Runtime or the viewer of its own component.
pub struct HotSwapSuite {
pub:
	plugins []HotSwapPlugin
	person  string
	owner   WebPolicy @[required]
	access  WebAccess @[required]
	approve fn (WebScript) bool @[required]
	tour    fn (int, LocalClient, Harness, WebFrame) ! @[required]
}

pub struct HotSwapSequence {
pub:
	lane string = 'together'
	applies int = 3
	alone ?[]string
}

struct SwapWorld {
	host   Host
	worker Harness
	pages  TestPagePlugins
	client LocalClient
	page   MountedWeb
	owner  Actor
}

@[heap]
struct LinkedProbe {
	suite HotSwapSuite
mut:
	world ?SwapWorld
	frame WebFrame
	builds map[string]HotSwapScript
}

fn (p &LinkedProbe) lookup(actor Actor, script WebScript) WebSetup {
	build := p.builds[script.plugin] or { return WebSetup{failed: ['Missing build']} }
	if build.digest != script.digest { return WebSetup{failed: ['Unapproved build']} }
	return build.load(actor, script)
}

fn (mut p LinkedProbe) open(plugins []Plugin) ! {
	host := test_server(Options{built_in: plugins, plugins: [test_model_provider()]})!
	defer { if p.world == none { host.close() or {} } }
	names := plugins.filter(it.worker != none).map(it.name)
	worker := test_harness(host, HarnessOptions{plugins: names})!
	pages := host.page_plugins(p.suite.owner)!
	site := host.probe_loopback(ListenerOptions{objects: pages.objects()}, true)!
	client := site.client('person', p.suite.person)!
	actor := client.principal()!
	if actor.kind != 'person' || actor.id != p.suite.person || actor.sign_in == '' {
		return error(unavailable)
	}
	page := pages.mount(client, p.suite.access, p.lookup)!
	p.world = SwapWorld{host, worker, pages, client, page, actor}
}

fn (mut p LinkedProbe) publish(step HotSwapStep) ![]HotSwapFailure {
	first := step.name == 'first load'
	mut pending := map[string]int{}
	for i, offer in step.edits { pending[offer.facet.key()] = i }
	mut initial := []Plugin{}
	mut services := map[string]ServerFactory{}
	mut workers := []WorkerEdit{}
	mut changed := []string{}
	for linked in p.suite.plugins {
		name := linked.plugin.name
		mut plugin := linked.plugin
		if i := pending[name + '/server'] {
			offer := step.edits[i]
			build := linked.server or { return error(unavailable) }
			service := offer.server_factory(build(offer.version())!)!
			if first {
				plugin = Plugin{ ...plugin, server: service }
			} else {
				services[name] = service
			}
		}
		if i := pending[name + '/worker'] {
			offer := step.edits[i]
			build := linked.worker or { return error(unavailable) }
			load := offer.worker_factory(build(offer.version())!)!
			if first {
				plugin = Plugin{ ...plugin, worker: load }
			} else {
				workers << WorkerEdit{name, load}
			}
		}
		if i := pending[name + '/web'] {
			offer := step.edits[i]
			build := linked.web or { return error(unavailable) }
			next := build(offer.version())!
			if old := p.builds[name] {
				if old.digest == next.digest { return error(unavailable) }
			}
			p.builds[name] = HotSwapScript{next.digest, offer.web_loader(next.digest, next.load)!}
			changed << name
		}
		if first { initial << plugin }
	}
	if first { p.open(initial)! }
	world := p.world or { return error(unavailable) }
	host := world.host
	mut issues := []HotSwapFailure{}
	for name, factory in services {
		revision := host.server_revision(name)!
		host.apply_server(name, revision, factory) or {
			if host.server_revision(name)! != revision { return error(failed_stop) }
			issues << HotSwapFailure{'server', name}
		}
	}
	if workers.len > 0 {
		host.apply_workers(host.worker_revision()!, workers)!
		world.worker.reload_workers() or {
			if err is WorkerFailure {
				for name in err.plugins { issues << HotSwapFailure{'worker', name} }
			} else {
				return err
			}
		}
	}
	if first || changed.len > 0 {
		mut desired := []WebBuild{}
		for name, build in p.builds { desired << WebBuild{plugin: name, digest: build.digest} }
		world.pages.apply_web(desired, p.suite.approve)!
		active := world.pages.scripts()!
		if active.len != desired.len { return error(unavailable) }
		for script in active {
			build := p.builds[script.plugin] or { return error(unavailable) }
			if build.digest != script.digest { return error(unavailable) }
		}
	}
	p.frame = world.page.refresh()!
	for name in changed {
		if name !in p.frame.attempts { return error(unavailable) }
	}
	for issue in p.frame.failed { issues << HotSwapFailure{'page', issue.plugin} }
	return issues
}

fn (p &LinkedProbe) visit(turn int) ! {
	world := p.world or { return error(unavailable) }
	if world.client.principal()! != world.owner { return error(unavailable) }
	p.suite.tour(turn, world.client, world.worker, p.frame)!
}

fn (p &LinkedProbe) same() bool {
	if world := p.world {
		return world.page.lease.current() && mounted_user(world.client, world.owner)
	}
	return true
}

fn (mut p LinkedProbe) finish() ! {
	if world := p.world {
		p.world = none
		world.client.close()
		world.host.close()!
	}
	p.builds = map[string]HotSwapScript{}
}

// Start a private server, session worker and single page, and own all of
// them through cleanup. For removal or a custom host use hot_swap_probe.
pub fn hot_swap_linked(suite HotSwapSuite, sequence HotSwapSequence, ctx context.Context) !HotSwapReport {
	if !label(suite.person) || suite.plugins.len !in 1 .. 64 { return error(unavailable) }
	mut facets := []HotSwapFacet{}
	mut names := []string{}
	for item in suite.plugins {
		plugin := item.plugin
		name := plugin.name
		if name in names || plugin.provider || plugin.server != none || plugin.worker != none
			|| plugin.web != none || plugin.compiled_server != none || plugin.start != none
			|| plugin.command != none || plugin.approved != none || plugin.things != none
			|| plugin.people != none || plugin.compiled_worker != none
			|| (item.server == none && item.worker == none && item.web == none)
			|| (item.worker == none && plugin.tools.len > 0) { return error(unavailable) }
		names << name
		if item.server != none { facets << HotSwapFacet{name, 'server'} }
		if item.worker != none { facets << HotSwapFacet{name, 'worker'} }
		if item.web != none { facets << HotSwapFacet{name, 'web'} }
	}
	mut p := &LinkedProbe{suite: suite}
	options := HotSwapOptions{lane: sequence.lane, applies: sequence.applies, alone: sequence.alone, facets: facets}
	driver := HotSwapDriver{
		apply: fn [mut p] (step HotSwapStep) ![]HotSwapFailure { return p.publish(step)! }
		tour: p.visit
		same_document: p.same
		close: fn [mut p] () ! { p.finish()! }
	}
	return hot_swap_probe(options, driver, ctx)!
}
