module chord

// One plugin serves a registry. The trusted host assigns names and
// versions. Contributions are data, never grants or executable tools.
import hashish.internal.contracts
import hashish.internal.model { sorted_keys }
import json2

type RegistryAdapter = fn (json2.Any) !json2.Any

struct RegistryEntry {
	owner       i64
	plugin      string
	object_type string
	version     i64
	source      i64
mut:
	raw             string
	out             string
	from            string
	adapted         string
	adapted_origins map[i64]bool
}

@[heap]
struct RegistryRecord {
	name string
	id   i64
mut:
	provider   string
	lifetime   i64
	version    i64
	compose    ?LiveCompute
	keys       string
	items      string
	order      string
	up         map[i64]RegistryAdapter
	down       map[i64]RegistryAdapter
	views      map[i64]i64
	entries    map[string]&RegistryEntry
	conflicts  map[string]bool
	signature  []string
	attempt    map[i64]bool
	undeclared []string
}

@[noinit]
pub struct LiveRegistry {
	graph &LiveGraph
	id    i64
}

@[noinit]
pub struct LiveContribution {
	registry LiveRegistry
	key      string
	owner    i64
}

fn registry_name(name string) bool {
	return name.len in 1 .. 257 && name.bytes().all(it.is_digit()
		|| (it >= 97 && it <= 122) || it in [45, 46, 47, 64, 95])
}

fn registry_number(version i64) bool {
	return contracts.registry_version(version, version, false) == 1
}

// Looking up the same name returns the same registry on this host.
pub fn (s LiveState) registry(name string) !LiveRegistry {
	if !registry_name(name) { return error(live_invalid) }
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	if id := g.registries[name] { return LiveRegistry{s.graph, id} }
	id := g.ticket()
	record := &RegistryRecord{ name: name, id: id }
	g.insert(&LiveNode{ id: id, kind: .registry, record: record })!
	g.registries[name] = id
	return LiveRegistry{s.graph, id}
}

fn (r LiveRegistry) record() !&RegistryRecord {
	n := r.graph.nodes[r.id] or { return error(live_closed) }
	return n.record or { return error(live_invalid) }
}

// Install provider-owned adapters before serving. Upgrading input does
// not implicitly let a reader of that version see the output.
pub fn (r LiveRegistry) accept_input(version i64, convert fn (json2.Any) !json2.Any) ! {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	mut rec := r.record()!
	if rec.version != 0 || !registry_number(version) || version in rec.up {
		return error(live_invalid)
	}
	rec.up[version] = convert
}

pub fn (r LiveRegistry) accept_reader(version i64, convert fn (json2.Any) !json2.Any) ! {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	mut rec := r.record()!
	if rec.version != 0 || !registry_number(version) || version in rec.down {
		return error(live_invalid)
	}
	rec.down[version] = convert
}

pub fn (r LiveRegistry) serve(plugin string, version i64, compose fn ([]json2.Any) !json2.Any) ! {
	r.provide(plugin, version, compose, '', '', '')!
}

// Standard keyed and ordered entry helpers. An empty rank field
// preserves table order. All results include contributor provenance.
pub fn (r LiveRegistry) serve_index(plugin string, version i64, keys string, items string, order string) ! {
	if keys == '' && items == '' { return error(live_invalid) }
	r.provide(plugin, version, none, keys, items, order)!
}

fn (r LiveRegistry) provide(plugin string, version i64, compose ?LiveCompute, keys string,
	items string, order string) ! {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	mut rec := r.record()!
	if !registry_name(plugin) || !registry_number(version) || rec.version != 0 {
		return error(live_invalid)
	}
	rec.provider = plugin
	rec.version = version
	rec.lifetime = g.ticket()
	rec.compose = compose
	rec.keys = keys
	rec.items = items
	rec.order = order
	rec.undeclared.clear()
	g.invalidate([r.id], 0)
	// Chord composes once on setup, even with an empty table.
	g.resolve(r.id, 0)!
	g.flush()
}

pub fn (r LiveRegistry) unserve(plugin string) ! {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	mut rec := r.record()!
	if rec.provider == '' || rec.provider != plugin { return error(live_invalid) }
	retired := rec.lifetime
	rec.version = 0
	rec.provider = ''
	rec.compose = none
	rec.up.clear()
	rec.down.clear()
	rec.conflicts.clear()
	rec.signature.clear()
	rec.attempt.clear()
	for _, mut entry in rec.entries {
		entry.from = ''
		entry.adapted = ''
		entry.adapted_origins.clear()
		entry.out = ''
	}
	mut n := g.nodes[r.id]!
	n.reported = false
	g.invalidate([r.id], retired)
	g.flush()
}

pub fn (r LiveRegistry) view(version i64) !LiveSignal {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	if !registry_number(version) { return error(live_invalid) }
	mut rec := r.record()!
	if id := rec.views[version] { return LiveSignal{r.graph, id} }
	id := g.ticket()
	g.insert(&LiveNode{ id: id, kind: .mapping, version: version, inputs: [r.id], record: rec })!
	rec.views[version] = id
	return LiveSignal{r.graph, id}
}

pub fn (r LiveRegistry) contribute(plugin string, object_type string, version i64, value json2.Any) !LiveContribution {
	return r.add(plugin, object_type, version, live_json(value)!, 0)!
}

pub fn (r LiveRegistry) follow(plugin string, object_type string, version i64, source LiveSignal) !LiveContribution {
	if source.graph != r.graph { return error(live_invalid) }
	return r.add(plugin, object_type, version, '', source.id)!
}

fn (g &LiveGraph) reaches(start i64, target i64) bool {
	mut queue := [start]
	mut seen := map[i64]bool{}
	for pos := 0; pos < queue.len; pos++ {
		id := queue[pos]
		if id == target { return true }
		if id in seen { continue }
		seen[id] = true
		node := g.nodes[id] or { continue }
		for child, _ in node.dependents { queue << child }
	}
	return false
}

fn (r LiveRegistry) add(plugin string, object_type string, version i64, raw string, source i64) !LiveContribution {
	mut g := r.graph
	g.enter()!
	defer { g.leave() }
	mut rec := r.record()!
	// Names exclude NUL. Sorting the pair puts a shorter plugin prefix
	// first and puts the facet before all object types of that plugin.
	identity := plugin + '\x00' + object_type
	if !registry_name(plugin) || (object_type != '' && !registry_name(object_type))
		|| !registry_number(version) || identity in rec.entries || rec.entries.len >= 256 {
		return error(live_invalid)
	}
	if source != 0 {
		if g.reaches(r.id, source) { return error('Vroom registry cycle') }
		mut input := g.nodes[source] or { return error(live_invalid) }
		input.dependents[r.id] = true
	}
	owner := g.ticket()
	rec.entries[identity] = &RegistryEntry{
		owner:       owner
		plugin:      plugin
		object_type: object_type
		version:     version
		source:      source
		raw:         raw
	}
	g.invalidate([r.id], 0)
	g.flush()
	return LiveContribution{r, identity, owner}
}

// A released handle cannot modify or remove a newer entry of the same name.
pub fn (c LiveContribution) set(value json2.Any) ! {
	mut g := c.registry.graph
	g.enter()!
	defer { g.leave() }
	rec := c.registry.record()!
	mut entry := rec.entries[c.key] or { return error(live_invalid) }
	if entry.source != 0 || entry.owner != c.owner { return error(live_invalid) }
	raw := live_json(value)!
	if entry.raw == raw { return }
	entry.raw = raw
	g.invalidate([rec.id], 0)
	g.flush()
}

pub fn (c LiveContribution) remove() ! {
	mut g := c.registry.graph
	g.enter()!
	defer { g.leave() }
	mut rec := c.registry.record()!
	entry := rec.entries[c.key] or { return }
	if !contracts.registry_remove(entry.owner, c.owner, g.closed) { return }
	rec.entries.delete(c.key)
	if entry.source != 0 && !rec.entries.values().any(it.source == entry.source) {
		mut source := g.nodes[entry.source]!
		source.dependents.delete(rec.id)
	}
	g.invalidate([rec.id], entry.owner)
	g.flush()
}

// Report unserved registries at publication, once per contributor set.
pub fn (s LiveState) publish() ! {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	for name, id in g.registries {
		node := g.nodes[id]!
		mut rec := node.record or { continue }
		if rec.version > 0 || rec.entries.len == 0 { continue }
		mut plugins := []string{}
		for identity in sorted_keys(rec.entries.keys()) {
			plugin := rec.entries[identity]!.plugin
			if plugin !in plugins { plugins << plugin }
		}
		if rec.undeclared == plugins { continue }
		rec.undeclared = plugins.clone()
		g.report({
			'kind':     json2.Any('registry_undeclared')
			'registry': name
			'plugins':  plugins.map(json2.Any(it))
		})
	}
}
