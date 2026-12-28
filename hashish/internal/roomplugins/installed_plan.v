module roomplugins

import hashish.internal.contracts
import hashish.internal.model { digest, parse_json, sha, strings_any }
import json2
import os

// A running copy and a requested pin are independent. In particular a
// pending removal still knows the exact artifact that must be recovered.
struct InstalledRecord {
	layer    int
	pin      SourcePin
	running  SourcePin
	copy     string
	stamp    string
	excluded string
	pending  string
	failure  string
}

struct InstalledSnapshot {
	revision int
	records  []InstalledRecord
}

struct SourceChoice {
	key       string
	request   Effective
	old       InstalledRecord
	excluded  string
	candidate InspectedCopy
	wanted    SourcePin
	step      int
	visible   bool
}

struct SourcePlan {
	review  string
	rows    []json2.Any
	prepare []InstalledRecord
	finish  []InstalledRecord
	refused bool
}

fn (mut idx CopyIndex) choice(key string, request Effective, old InstalledRecord) SourceChoice {
	layer := request.layer
	if layer == 0 { return SourceChoice{ key: key, old: old } }
	pin := request.pin
	active := if old.copy != '' {
		idx.choose(old.running, old.copy, true, '')
	} else {
		InspectedCopy{}
	}
	complete := active.id != '' && active.stamp == old.stamp
	exact := old.running.artifact == pin.artifact
	target := old.pin == pin && (old.pending != '' || old.failure != '')
	step := contracts.source_case(layer, old.layer, request.approval.source != '', target, old.running.request == pin.request, complete)
	promoted := layer == 3 && old.layer != 3
	may_run := contracts.source_running(request.admitted, complete, promoted, step == 4, old.running.artifact == request.approval.artifact)
	// Reusing an existing file copy is safe only for an identical approval.
	preferred := if may_run && exact { old.copy } else { '' }
	// The former owner's copy stays excluded even after a failed admin
	// promotion and a restart. Clearing running must not erase this fence.
	excluded := if promoted {
		old.copy
	} else if layer == 3 {
		old.excluded
	} else {
		''
	}
	candidate := if !request.admitted {
		InspectedCopy{ failure: 'denied' }
	} else {
		idx.choose(pin, preferred, false, excluded)
	}
	wanted := match step {
		4 { request.approval }
		2 {
			if target { old.pin } else { old.running }
		}
		else { SourcePin{} }
	}
	return SourceChoice{key, request, old, excluded, candidate, wanted, step, may_run}
}

fn artifact_value(pin SourcePin) json2.Any {
	if pin.artifact == '' { return json2.null }
	return parse_json(pin.artifact) or { json2.Any(json2.null) }
}

// Reserve already effective plugins first. A new conflicting source fails
// without displacing the working installation. Ties between newcomers
// refuse both, independent of the source listing order.
fn refused_names(choices []SourceChoice) map[string]bool {
	mut held := map[string]string{}
	mut counts := map[string]int{}
	mut refused := map[string]bool{}
	for c in choices {
		for name in c.candidate.names {
			counts[name]++
			if c.visible && c.candidate.id == c.old.copy { held[name] = c.key }
		}
	}
	for c in choices {
		for name in c.candidate.names {
			if counts[name] > 1 && held[name] != c.key { refused[c.key] = true }
		}
	}
	return refused
}

// The database stores intents before it changes the visible mapping.
// Restart re-evaluates every pending intent against current inputs.
fn (c SourceChoice) transition(conflict bool) (int, InstalledRecord, InstalledRecord) {
	layer := c.request.layer
	old := c.old
	pin := c.request.pin
	whole := c.candidate.id != '' && c.candidate.stamp != ''
	exact := c.candidate.pin.source == c.key && c.candidate.pin.artifact == pin.artifact
	eligible := contracts.source_candidate(c.request.admitted, exact, whole,
		!conflict, c.candidate.failure == '' && c.candidate.names.len > 0)
	linked := c.visible && c.candidate.id == old.copy
	action := contracts.source_action(layer, eligible, linked, layer == old.layer, pin == old.running)
	if action == 0 {
		return action, InstalledRecord{ layer: old.layer, pin: old.pin, pending: 'remove' }, InstalledRecord{}
	}
	if action == 1 {
		reason := if conflict { 'duplicate' } else { c.candidate.failure }
		row := InstalledRecord{ layer: layer, pin: pin, failure: reason, excluded: c.excluded }
		return action, InstalledRecord{ ...row, pending: 'remove' }, row
	}
	row := InstalledRecord{
		layer:    layer
		pin:      pin
		excluded: c.excluded
		running:  pin
		copy:     c.candidate.id
		stamp:    c.candidate.stamp
	}
	if old == row { return action, row, row }
	fallback := contracts.source_fallback(layer, old.layer, c.visible, old.running == pin)
	intent := InstalledRecord{
		layer:    layer
		pin:      pin
		excluded: c.excluded
		running:  if fallback { old.running } else { SourcePin{} }
		copy:     if fallback { old.copy } else { '' }
		stamp:    if fallback { old.stamp } else { '' }
		pending:  'install'
	}
	return action, intent, row
}

fn (c SourceChoice) report(action int, row InstalledRecord) json2.Any {
	old := c.old
	wanted := artifact_value(c.wanted)
	running := if c.visible { artifact_value(old.running) } else { json2.Any(json2.null) }
	return {
		'source':     json2.Any(c.key)
		'repository': json2.Any(source_repository(c.key))
		'origin':     json2.Any('installed')
		'layer':      json2.Any(layer_names[c.request.layer])
		'shadows':    json2.Any(strings_any(c.request.shadows))
		'admitted':   json2.Any(c.request.admitted)
		'case':       json2.Any(source_cases[c.step])
		'wanted':     wanted
		'running':    running
		'pending':    json2.Any(old.pending)
		'action':     json2.Any(source_actions[action])
		'failure':    json2.Any(row.failure)
		'selected':   artifact_value(row.running)
		'copy':       json2.Any(row.copy)
		'plugins':    json2.Any(strings_any(if row.copy == '' {
			[]string{}
		} else {
			c.candidate.names
		}))
	}
}

fn plan_sources(root string, snapshot InstalledSnapshot) !SourcePlan {
	raw := source_file(root, 'sources.json', 65536)!
	sources := source_declarations(raw)!
	mut idx := index_copies(root)!
	mut previous := map[string]InstalledRecord{}
	mut keys := map[string]bool{}
	for record in snapshot.records {
		previous[record.pin.source] = record
		keys[record.pin.source] = true
	}
	for layer in sources.layers {
		for key, _ in layer { keys[key] = true }
	}
	mut choices := []SourceChoice{}
	for key in keys.keys().sorted() {
		choices << idx.choice(key, sources.effective(key), previous[key] or { InstalledRecord{} })
	}
	conflicts := refused_names(choices)
	mut prepare := []InstalledRecord{}
	mut finish := []InstalledRecord{}
	mut rows := []json2.Any{}
	mut refused := false
	for choice in choices {
		action, intent, row := choice.transition(choice.key in conflicts)
		if action == 1 { refused = true }
		prepare << if choice.old == row { row } else { intent }
		if action != 0 { finish << row }
		rows << choice.report(action, row)
	}
	review := digest({
		'installation': json2.Any(sha(os.real_path(root)))
		'declarations': json2.Any(sha(raw))
		'previous':     json2.Any(sha(json2.encode(snapshot)))
		'projection':   json2.Any(sha(json2.encode(finish)))
		'rows':         json2.Any(rows)
	})
	return SourcePlan{review, rows, prepare, finish, refused}
}
