module testing

// This opt-in module serves linked test callbacks and reviewed V facets. It never
// imports the CLI, launches a service or authenticates a real user.
import crypto.rand as cryptorand
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.roomregistry
import json2
import os
import rand
import sync

const unavailable = 'Vroom test fixture unavailable'
const failed_stop = 'Vroom test cleanup failed'

pub struct Directories {
pub:
	root    string
	home    string
	data    string
	config  string
	state   string
	cache   string
	plugins string
}

struct Tree {
	dirs       Directories
	identities map[string]nativefs.LocalIdentity
}

fn make_tree() !Tree {
	temp := os.real_path(os.temp_dir())
	root := os.join_path(temp, 'vroom-test-' + cryptorand.bytes(16)!.hex())
	os.mkdir(root, mode: 0o700)!
	mut ready := false
	defer {
		if !ready { os.rmdir_all(root) or {} }
	}
	data := os.join_path(root, 'data')
	dirs := Directories{root, os.join_path(root, 'home'), data, data, os.join_path(root, 'state'), os.join_path(root, 'cache'), os.join_path(data, 'plugins')}
	mut ids := map[string]nativefs.LocalIdentity{}
	ids[root] = nativefs.environment_directory(root)!
	for path in [dirs.data, dirs.home, dirs.cache, dirs.state, dirs.plugins] {
		os.mkdir(path, mode: 0o700)!
		ids[path] = nativefs.environment_directory(path)!
	}
	ready = true
	return Tree{dirs, ids}
}

fn (t Tree) intact() bool {
	for path, id in t.identities {
		now := nativefs.environment_directory(path) or { return false }
		if id != now { return false }
	}
	return true
}

fn (t Tree) remove() ! {
	id := nativefs.environment_directory(t.dirs.root) or { return error(failed_stop) }
	if id != t.identities[t.dirs.root] { return error(failed_stop) }
	os.rmdir_all(t.dirs.root) or { return error(failed_stop) }
}

pub type Kind = roomregistry.Kind
pub type Item = roomregistry.Item
pub type View = roomregistry.View

pub struct Declaration {
pub:
	kind        Kind
	object_type string
	items       []Item
}

pub struct Runtime {
pub:
	kind    string
	session string
	idle_ms int
	dirs    Directories
	images  ?WorkerImages
}

pub type Cleanup = fn () !

pub struct Plugin {
	web      ?WebImage
	compiled_worker ?CompiledImage
	provider bool
	people ?PeopleConfig
	compiled_server ?CompiledServer
	approved ?fn () bool
pub:
	name         string
	repository   string
	start        ?fn (Runtime) !Cleanup
	server       ?ServerFactory
	worker       ?WorkerFactory
	things       ?ThingFactory
	declarations []Declaration
	command      ?fn (Actor, string, json2.Any) !json2.Any
	tools        []Tool
}

// Explicit opt-in. A plugin with just the same name cannot supply a model.
pub fn test_model_provider() Plugin {
	return Plugin{ name: 'pi.test-model-provider', provider: true }
}

pub struct Options {
pub:
	plugins   []Plugin
	built_in  []Plugin
	leave_out []string
	recording bool
	idle_ms   int = -1
	machines  ?SessionMachines
	providers ?SessionProviders
	bases BaseMode
	base_reader ?BaseReader
}

pub struct Facet {
pub:
	kind    string = 'server'
	session string
	idle_ms int = -1
	stubs   []Plugin
	server  []Plugin
	on_idle ?fn ()
}

fn label(value string) bool {
	return value.len in 1 .. 129 && value.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

// Repository selectors are logical names. They never become paths.
fn repository_name(value string) bool {
	if label(value) && value !in ['.', '..'] { return true }
	if value.len !in 1 .. 513 { return false }
	parts := value.split('/')
	if parts.len < 2 || parts.len > 10 { return false }
	for i, item in parts {
		name := if i == 0 { item.trim_string_left('@') } else { item }
		if !label(name) || name in ['.', '..'] || name.contains(':') { return false }
	}
	return true
}

fn selected(options Options) ![]Plugin {
	mut names := map[string]bool{}
	mut built := map[string]bool{}
	mut result := []Plugin{}
	for group in [true, false] {
		source := if group { options.built_in } else { options.plugins }
		for plugin in source {
			name := plugin.name
			if group {
				if name in built { return error(unavailable) }
				built[name] = true
			}
			valid := label(name) && name == name.to_lower() && !name.contains(':')
				&& (plugin.server == none || (plugin.compiled_server == none && plugin.command == none
				&& plugin.start == none && plugin.approved == none && plugin.declarations.any(it.kind == .server_commands)))
				&& (plugin.compiled_server == none || (plugin.command == none && plugin.start == none
				&& plugin.approved != none && plugin.declarations.any(it.kind == .server_commands)))
				&& (plugin.repository == '' || repository_name(plugin.repository))
				&& (plugin.provider == (name == 'pi.test-model-provider'))
				&& (plugin.things == none || name == 'pi.things')
				&& (plugin.people == none || (name == 'pi.things' && plugin.things == none))
				&& plugin.tools.len <= 32 && plugin.declarations.len <= 64
			match contracts.fixture_select(valid, group, group && name in options.leave_out,
				name in names, result.len) {
				1 { continue }
				2 {
					names[name] = true
					mut declarations := []Declaration{}
					for row in plugin.declarations {
						if row.items.len > 64 { return error(unavailable) }
						declarations << Declaration{ ...row, items: row.items.map(Item{ ...it, keys: it.keys.clone() }) }
					}
					result << Plugin{ ...plugin, tools: plugin.tools.clone(), declarations: declarations }
				}
				else { return error(unavailable) }
			}
		}
	}
	if options.leave_out.any(it !in built) { return error(unavailable) }
	return result
}

struct Plan {
	tier      int
	session   string
	idle_ms   int
	recording bool
	plugins   []Plugin
	machines  ?SessionMachines
	providers ?SessionProviders
	bases BaseMode
	base_reader ?BaseReader
}

@[heap]
struct Instance {
	tree      Tree
	plan      Plan
	identity  string
	on_idle   ?fn ()
	gate      &sync.Mutex = sync.new_mutex()
	lifecycle &sync.Mutex = sync.new_mutex()
	binding   &sync.Mutex = sync.new_mutex()
mut:
	revision int = 1
	base_record ?BaseInputs
	reading_bases bool
	sources  map[string]Source
	commands map[string]&CommandSlot
	runner   chord.RunnerIdle
	file_queue &FileQueue = &FileQueue{}
	isolated map[string]IsolatedAction
	prompt   map[string]string
	things   ?BoundThings
	retirements ?ThingJobs
	policies &PolicyPulse = &PolicyPulse{}
	thing_activity &RunningCalls = &RunningCalls{}
	listener ?thread
	hold_failed bool
	journal &ServerJournal = &ServerJournal{}
	work     &sync.WaitGroup = sync.new_waitgroup()
	cancel_sessions ?fn ()
	active   bool
	ended    bool
	failed   bool
	handed   bool
	removed  bool
	tables   map[string]roomregistry.Registry
	cleanups []Cleanup
	clients  []Cleanup
	handlers map[string]Handler
	issued   map[string]Actor
	counters map[string]int
}

@[noinit]
pub struct Host {
	instance &Instance
pub:
	runtime Runtime
}

pub fn test_server(options Options) !Host {
	idle := contracts.fixture_runtime(3, false, options.idle_ms)
	if idle == 0 { return error(unavailable) }
	plugins := selected(options)!
	return start(Plan{
		tier: 3
		idle_ms: idle
		recording: options.recording
		plugins: plugins
		machines: options.machines
		providers: options.providers
		bases: options.bases
		base_reader: options.base_reader
	}, none)!
}

pub fn test_plugin(plugin Plugin, facet Facet) !Host {
	tier := match facet.kind {
		'server' { 1 }
		'worker' { 2 }
		else { return error(unavailable) }
	}
	idle := contracts.fixture_runtime(tier, facet.session != '', facet.idle_ms)
	if idle == 0 || (tier == 2 && !label(facet.session)) || (tier != 2 && (facet.server.len > 0 || facet.on_idle != none)) {
		return error(unavailable)
	}
	mut inputs := facet.stubs.clone()
	inputs << plugin
	plugins := selected(Options{ plugins: inputs })!
	// A worker's optional stand-ins retain server ownership of commands.
	// The host below gives them the server runtime, never a worker lease.
	if facet.server.len > 0 {
		for other in facet.server {
			if other.declarations.any(it.kind !in [.server_commands, .config_files]) || other.tools.len != 0 {
				return error(unavailable)
			}
		}
	}
	return start(Plan{tier: tier, session: facet.session, idle_ms: idle, plugins: plugins}, none, standins: facet.server, on_idle: facet.on_idle)!
}

@[params]
struct Standins {
	standins []Plugin
	on_idle ?fn ()
}

fn start(plan Plan, prior ?Tree, opts Standins) !Host {
	tree := prior or { make_tree()! }
	mut s := &Instance{ tree: tree, plan: plan, identity: rand.uuid_v4(), active: true, on_idle: opts.on_idle }
	s.work.add(1)
	runtime := Runtime{if plan.tier == 2 { 'worker' } else { 'server' }, plan.session, plan.idle_ms, tree.dirs,
		if plan.tier == 2 { isolated_images(s) } else { none }}
	host := Host{s, runtime}
	mut loaded := false
	defer {
		if !loaded {
			host.stop() or {}
			if prior == none { tree.remove() or {} }
		}
	}
	if !tree.intact() { return error(unavailable) }
	if opts.standins.len > 0 {
		for stub in selected(Options{ plugins: opts.standins })! {
			s.attach(stub, Runtime{'server', '', 300000, tree.dirs, none})!
		}
	}
	for plugin in plan.plugins {
		if factory := plugin.worker {
			if plugin.provider || plan.tier == 1 { return error(unavailable) }
			if plan.tier == 2 {
				s.bind_isolated(plugin, factory(runtime)!)!
			} else {
				s.sources[plugin.name] = Source{plugin.name, 1, factory}
			}
		}
		s.attach(plugin, runtime)!
	}
	if opts.on_idle != none {
		busy := s.table(.worker_busy)!.read()!.busy
		s.runner = chord.runner_idle(plan.idle_ms, busy) or { return error(unavailable) }
	}
	loaded = true
	return host
}

fn (mut s Instance) table(kind Kind) !roomregistry.Registry {
	id := kind.str()
	if current := s.tables[id] { return current }
	table := roomregistry.open(model.sha(s.identity), 'fixture', s.identity,
		roomregistry.Kind(kind), fn (_ roomregistry.Check) roomregistry.Grant {
			// The only callers are the test host and its fixed declarations.
			return roomregistry.Grant{true, true, true, 1, 4102444800000}
		})!
	s.tables[id] = table
	return table
}

fn (mut s Instance) attach(plugin Plugin, runtime Runtime) ! {
	mut command := plugin.command
	if plugin.server != none || plugin.compiled_server != none {
		if runtime.kind != 'server' || (plugin.server != none && s.plan.tier != 3) { return error(unavailable) }
		load := if binary := plugin.compiled_server {
			ServerFactory(binary.start)
		} else {
			plugin.server or { return error(unavailable) }
		}
		mut slot := start_commands(load, runtime, plugin.compiled_server)!
		s.commands[plugin.name] = slot
		s.cleanups << fn [mut slot] () ! { slot.end()! }
		command = fn [mut slot] (actor Actor, name string, value json2.Any) !json2.Any {
			return slot.call(actor, name, value)!
		}
	}
	if setup := plugin.start {
		end := setup(runtime) or { return error(unavailable) }
		s.cleanups << end
	}
	for row in plugin.declarations {
		worker := row.kind in [.worker_busy, .worker_runtime]
		if worker != (runtime.kind == 'worker') { return error(unavailable) }
		if row.kind == .server_commands {
			if callback := command {
				s.handlers[plugin.name + '/' + row.object_type] = callback
			} else {
				return error(unavailable)
			}
		}
		table := s.table(row.kind)!
		table.register(roomregistry.Owner{plugin.name, row.object_type},
			row.items.map(roomregistry.Item(it))) or { return error(unavailable) }
	}
}

// Tests that exercise configuration declarations start with two absent
// layers. No system policy file or personal configuration is consulted.
pub struct Config {
pub:
	generation int
}

pub fn stand_in_config() Config {
	return Config{1}
}

pub fn (cfg Config) state(name string) json2.Any {
	return {
		'name':       json2.Any(name)
		'generation': cfg.generation
		'layers':     {
			'admin': json2.Any({
				'kind': json2.Any('absent')
			})
			'pi':    json2.Any({
				'kind': json2.Any('absent')
			})
		}
		'problems':   []json2.Any{}
	}
}

pub fn (cfg Config) current(generation int) bool {
	return cfg.generation == generation
}
