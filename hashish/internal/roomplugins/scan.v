module roomplugins

import hashish.internal.model { encode, sha, strings_any }
import hashish.internal.storage
import json2
import os
import time

// A process keeps names from its last accepted discovery, never arbitrary
// file contents. Roots are fixed for its lifetime. Deleting a folder in
// an accepted snapshot removes its claim.
struct Scanner {
	root   string
	own    string
	path   string
	shared string
	base   Catalog
mut:
	claims map[string]string
}

fn new_scanner(root string, args []string) !Scanner {
	if args.len !in 1 .. 4 || args.any(it == '') {
		return error('Expected a local plugin folder, optional plan and optional shared folder')
	}
	return Scanner{
		root:   os.abs_path(root)
		own:    args[0]
		path:   args[1] or { '' }
		shared: args[2] or { '' }
		base:   bundled()!
	}
}

fn slot(f Folder) string {
	return f.layer + '/' + f.name
}

// Compare directory identities component by component. Host filesystems
// can resolve case variants and short names to the same directory.
fn includes_root(root string, inner string, outer string) bool {
	mut current := root
	for part in inner.split('/') {
		current = os.join_path(current, part)
		if os.same_file(outer, current) or { true } { return true }
	}
	return false
}

fn (s Scanner) collect() ![]Folder {
	mut folders := read_folders(s.root, s.own, 'own')!
	if s.shared != '' {
		shared := read_folders(s.root, s.shared, 'shared')!
		a := storage.local(s.root, s.own) or { return error(folder_input_error) }
		b := storage.local(s.root, s.shared) or { return error(folder_input_error) }
		if includes_root(s.root, s.own, b) || includes_root(s.root, s.shared, a) {
			return error('Plugin roots cannot overlap')
		}
		folders << shared
	}
	return folders
}

// Local discovery is stricter about filesystem hazards than an abstract
// folder judgement. A declined literal is a tokenizer observation. It
// never authorizes the code it describes.
fn local_verdict(f Folder, verdict Verdict) Verdict {
	if verdict.kind != 'chosen' { return verdict }
	reason := if f.facets.len == 0 {
		'no_facets'
	} else if f.maker_problem !in ['', 'missing'] {
		'maker_' + f.maker_problem
	} else {
		return verdict
	}
	return Verdict{ kind: 'refused', claim: verdict.claim, reason: reason }
}

fn folder_row(c Candidate, v Verdict, folders []Folder) json2.Any {
	f := c.folder
	mut row := {
		'layer':     json2.Any(f.layer)
		'folder':    json2.Any(f.name)
		'claim':     json2.Any(v.claim)
		'verdict':   json2.Any(v.kind)
		'reason':    json2.Any(v.reason)
		'facets':    json2.Any(strings_any(f.facets))
		'readme':    json2.Any(f.readme)
		'changelog': json2.Any(f.changelog)
		'warnings':  json2.Any(strings_any(c.manifest.warnings))
	}
	if f.provenance.digest != '' {
		row['package'] = {
			'dir':             json2.Any(f.provenance.dir)
			'top':             json2.Any(f.provenance.top)
			'digest':          json2.Any(f.provenance.digest)
			'dependencyCount': json2.Any(f.provenance.dependencies)
			'externalCount':   json2.Any(f.provenance.external)
		}
	}
	if v.other >= 0 { row['other'] = slot(folders[v.other]) }
	if f.manifest_problem == '' { row['manifestDigest'] = sha(f.manifest) }
	if f.maker_problem == '' {
		row['maker'] = if c.maker.declined {
			'declined'
		} else if c.maker.name == c.manifest.name {
			'matched'
		} else {
			'mismatch'
		}
	} else {
		row['maker'] = f.maker_problem
	}
	return row
}

fn (mut s Scanner) scan() !map[string]json2.Any {
	folders := s.collect()!
	mut candidates := []Candidate{cap: folders.len}
	for f in folders {
		candidates << observe(Folder{ ...f, last_claim: s.claims[slot(f)] })
	}
	verdicts := judge_folders(candidates, stacked(folders))
	mut plugins := s.base.plugins.clone()
	mut rows := []json2.Any{cap: folders.len}
	mut claims := map[string]string{}
	mut refused := false
	for i, candidate in candidates {
		f := candidate.folder
		v := local_verdict(f, verdicts[i])
		rows << folder_row(candidate, v, folders)
		if v.claim != '' { claims[slot(f)] = v.claim }
		if v.kind == 'refused' { refused = true }
		if v.kind != 'chosen' { continue }
		plugins << Plugin{
			name:       v.claim
			requires:   candidate.manifest.requires
			facets:     f.facets
			default_on: candidate.manifest.default_on
			layer:      f.layer
		}
	}
	catalog := Catalog{ ...s.base, plugins: plugins, local: true }
	plan := plan_file(s.root, s.path, catalog)!
	result := preview(catalog.plugins, plan)
	mut output := report_plan(catalog, plan, result)
	output['mode'] = 'localPreview'
	output['folders'] = rows
	if refused {
		output['status'] = 'refused'
	} else if !result.problems.any(it.kind == 'discovery') {
		s.claims = claims.move()
	}
	return output
}

// Each event is a self-contained, diagnostic-only snapshot. Drop stale
// output on a failed rescan, preserving the last accepted name ownership
// until a complete reread succeeds. No file paths from an OS error escape.
fn (mut s Scanner) event() string {
	snapshot := s.scan() or {
		return '{"mode":"localPreview","applied":false,"status":"unavailable","folders":[],"states":[]}'
	}
	return encode(snapshot)
}

pub fn local_report(root string, args []string, watch bool) !json2.Any {
	mut scanner := new_scanner(root, args)!
	result := scanner.scan()!
	if !watch { return result }
	mut previous := encode(result)
	println(previous)
	os.flush()
	for {
		time.sleep(time.second)
		next := scanner.event()
		if next == previous { continue }
		println(next)
		os.flush()
		previous = next
	}
}
