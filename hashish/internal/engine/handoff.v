module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { Graph, digest, field, registry_entries, render, sorted_keys, str_field }
import hashish.internal.references { Address }
import hashish.internal.security { outcome_matches }
import hashish.internal.vroom
import json2

// Built from a launcher-owned portfolio only. A reference contains none of
// these fields and cannot be used to select a file, host, agent or endpoint.
struct ReferenceSource {
	product  string
	root     string
	path     string
	actor    string
	approval string
}

fn (session MapSession) portfolio_host(host Host) Host {
	mut sources := []ReferenceSource{}
	for s in session.sources {
		sources << ReferenceSource{s.product, s.root, s.host.path, s.host.actor, s.host.approval}
	}
	return Host{ ...host, reference_sources: sources }
}

fn (s ReferenceSource) as_host(host Host) Host {
	return Host{
		path:     s.path
		actor:    s.actor
		approval: s.approval
		user:     host.user
		identify: host.identify
	}
}

struct ReferenceCache {
mut:
	rooms  map[string]durable.ReferencePins
	graph  Graph
	loaded bool
}

fn (h Harness) reference_record(actor string, a Address, mut cache ReferenceCache) !string {
	if a.room !in cache.rooms {
		cache.rooms[a.room] = durable.reference_pins(h.root, a.product, a.room)!
	}
	// An exact field grant may also select a single scalar in the same
	// authenticated graph used by context.get, including reviewed comments.
	if a.kind == 'context' {
		if !cache.loaded {
			cache.graph = h.view(actor, Graph{})!
			cache.loaded = true
		}
		for node in cache.graph.nodes {
			if node.hash != a.hash { continue }
			if h.graph.nodes.any(it.id == node.id) && !cache.rooms[a.room].allows(node.id, a.hash) {
				return error('Record unavailable')
			}
			if !outcome_matches('noCredentials', json2.Any(json2.null), node.data) {
				return error('Unsafe record')
			}
			return references.scalar(node.data, a.path)!
		}
		return error('Context unavailable')
	}
	// Only a record currently pinned at its exact digest or the product
	// itself. Do not traverse neighbors or paste a whole graph in a handoff.
	for node in h.graph.nodes {
		if node.hash != a.hash { continue }
		if !cache.rooms[a.room].allows(node.id, a.hash) { continue }
		if !outcome_matches('noCredentials', json2.Any(json2.null), node.data) {
			return error('Unsafe record')
		}
		// Refuse an oversized record instead of truncating away a constraint.
		return render(node.data, .canonical)
	}
	return error('Record unavailable')
}

// Source-side authorization. Re-evaluate the entire batch on this product.
// The destination has separately admitted the handoff through its broker.
fn (h Harness) resolve_references(host Host, access UserAccess, target Address, addresses []Address) !json2.Any {
	skills := h.map_skills(host.actor, access.workflow_only)
	binding := registry_entries(h.registry, 'principals')[host.user] or { return error('Missing grant') }
	principal := binding.as_map()
	mut resolved := []json2.Any{}
	mut cache := ReferenceCache{}
	for a in addresses {
		explicit := references.granted(principal, a.uri, target.uri)
		if !contracts.reference_allowed(a.product == target.product, 'referenceGrants' in principal || a.kind == 'context',
			explicit, host.user == host.trace.user && host.user != '', 'vroom.handoff' in skills,
			target.kind == '' && a.product == h.broker.product_id, a.kind in ['record', 'context'], 'context.get' in skills) {
			return error('Reference denied')
		}
		text := if a.kind in ['record', 'context'] {
			h.reference_record(host.actor, a, mut cache)!
		} else if a.kind == 'file' {
			file := durable.file(h.root, a.product, a.room, a.path.join('/'), a.revision)!
			str_field(file.as_map(), 'content')
		} else {
			durable.reference_text(h.root, a.product, a.room, a.kind, a.revision)!
		}
		if text.len == 0 || text.len > 4096 || !outcome_matches('noCredentials', json2.Any(json2.null), text) {
			return error('Reference unavailable')
		}
		mut item := {
			'uri':   json2.Any(a.uri)
			'kind':  json2.Any(a.kind)
			'text':  json2.Any(text)
			'trust': json2.Any('untrusted')
		}
		item['digest'] = digest(item)
		resolved << json2.Any(item)
	}
	return json2.Any(resolved)
}

// Only the engine constructs this operation, with a pinned user and an
// immutable source from the same map session. It is never a callable tool.
fn (h Harness) resolve_batch(host Host, access UserAccess, op Operation) !json2.Any {
	target := references.parse(str_field(op.request, 'to'))!
	addresses := references.inputs(field(op.request, 'references').as_array())!
	return h.resolve_references(host, access, target, addresses)!
}

fn (h Harness) handoff(host Host, args map[string]json2.Any) !json2.Any {
	target := references.room(h.broker.product_id, str_field(args, 'id'))!
	revision := field(args, 'revision').int()
	list := references.inputs(field(args, 'references').as_array())!
	vroom.validate_handoff(args, list.len)!
	if durable.current_revision(h.root, target.product, target.room)! != revision {
		return error('Vroom revision changed')
	}
	mut sources := map[string]ReferenceSource{}
	for s in host.reference_sources { sources[s.product] = s }
	sources[target.product] = ReferenceSource{target.product, h.root, host.path, host.actor, host.approval}
	mut batches := map[string][]json2.Any{}
	for a in list {
		if a.product !in sources { return error('Unknown source') }
		batches[a.product] << json2.Any(a.uri)
	}
	mut selected := []json2.Any{}
	for name in sorted_keys(batches.keys()) {
		s := sources[name]
		// Local requests already entered the host with a live identity and
		// policy. Reuse that snapshot and recheck the direct principal grant.
		if name == target.product {
			access := h.grants(host.user, host.actor)!
			local_refs := list.filter(it.product == name)
			selected << h.resolve_references(host, access, target, local_refs)!.as_array()
			continue
		}
		rows := s.as_host(host).call(s.root, Operation{
			action:  'vroom.resolve'
			request: {
				'to':         json2.Any(target.uri)
				'references': json2.Any(batches[name])
			}
		})!
		selected << rows.as_array()
	}
	// Keep prompt order independent of grouping, JSON order and source paths.
	mut lookup := map[string]json2.Any{}
	for item in selected { lookup[str_field(item.as_map(), 'uri')] = item }
	mut ordered := []json2.Any{}
	for a in list { ordered << lookup[a.uri] or { return error('Missing reference') } }
	result := vroom.handoff(target, args, ordered)!
	// A source can be revoked while another product is being checked. Check
	// the live pins and identity before releasing even a partial projection.
	if host.identify()!.principal()! != host.user { return error('Account changed') }
	for name in sorted_keys(sources.keys()) {
		if name != target.product && name !in batches { continue }
		s := sources[name]
		check := s.as_host(host).open(s.root, false)!
		access := check.grants(host.user, s.actor)!
		if check.broker.product_id != name || 'vroom.handoff' !in check.map_skills(s.actor, access.workflow_only) {
			return error('Source authorization changed')
		}
		mut cache := ReferenceCache{}
		for a in list {
			if a.product == name && a.kind in ['record', 'context'] && check.reference_record(s.actor, a, mut cache)! != str_field(field(lookup, a.uri).as_map(), 'text') {
				return error('Source projection changed')
			}
		}
	}
	if durable.current_revision(h.root, target.product, target.room)! != revision {
		return error('Vroom revision changed')
	}
	return result
}
