module roomplugins

import hashish.internal.contracts

// Only the trusted catalog may supply shipped rows. These observations
// contain no executable entry point, source URI, credentials or grant.
struct Folder {
	name             string
	layer            string
	layout           string
	provenance       PackageProvenance
	manifest         string
	manifest_problem string
	maker            string
	maker_problem    string
	facets           []string
	readme           bool
	changelog        bool
	last_claim       string
}

struct Verdict {
	kind   string
	claim  string
	reason string
	other  int = -1
}

struct Candidate {
	folder   Folder
	manifest Manifest
	maker    Maker
}

fn observe(folder Folder) Candidate {
	manifest := if folder.manifest_problem == '' {
		read_manifest(folder.manifest, folder.layer == 'shipped')
	} else {
		Manifest{}
	}
	maker := if folder.maker_problem == '' {
		maker_name(folder.maker)
	} else {
		Maker{ declined: true }
	}
	return Candidate{folder, manifest, maker}
}

// Chord stack shadowing is by folder identity. It happens before Roam's
// name rules. A shared folder hidden here makes no claim at all.
fn stacked(folders []Folder) map[int]int {
	mut local := map[string]int{}
	mut hidden := map[int]int{}
	mut broken := map[string]int{}
	for i, folder in folders {
		if folder.layer != 'own' { continue }
		local[folder.name] = i
		// A broken repository also blocks lower-priority nested listings.
		if folder.facets.len == 0 { broken[folder.name] = i }
	}
	for i, folder in folders {
		if folder.layer != 'shared' { continue }
		if folder.name in local {
			hidden[i] = local[folder.name]
			continue
		}
		mut prefix := ''
		for part in folder.name.split('/') {
			prefix = if prefix == '' { part } else { prefix + '/' + part }
			if prefix in broken {
				hidden[i] = broken[prefix]
				break
			}
		}
	}
	return hidden
}

// The first pass reserves readable names, even on otherwise invalid
// manifests. Never let a refused reserved name displace a shipped plugin.
// A missing name may only retain the same folder's previous claim.
fn judge_folders(candidates []Candidate, hidden map[int]int) []Verdict {
	mut claims := []string{len: candidates.len}
	mut reserved := []bool{len: candidates.len}
	mut own := map[string]int{}
	for i, c in candidates {
		if i in hidden { continue }
		claim := if c.manifest.name != '' { c.manifest.name } else { c.folder.last_claim }
		if claim == '' { continue }
		if c.folder.layer != 'shipped' && reserved_name(claim) {
			reserved[i] = true
			continue
		}
		claims[i] = claim
		if c.folder.layer == 'own' && claim !in own { own[claim] = i }
	}
	mut shadows := hidden.clone()
	mut contenders := map[string][]int{}
	for i, claim in claims {
		if claim == '' { continue }
		if candidates[i].folder.layer == 'shared' && claim in own {
			shadows[i] = own[claim]
		} else {
			contenders[claim] << i
		}
	}
	mut verdicts := []Verdict{cap: candidates.len}
	for i, c in candidates {
		if i in hidden {
			verdicts << Verdict{ kind: 'shadowed', other: hidden[i] }
			continue
		}
		claim := claims[i]
		folder := c.folder
		peers := contenders[claim]
		step := contracts.plugin_verdict(folder.layout == 'file', folder.manifest_problem != '',
			c.manifest.name == '', reserved[i], i in shadows, peers.len > 1,
			folder.maker_problem == 'too_large', !c.maker.declined && c.maker.name != claim,
			c.manifest.problem != '')
		if step == 0 {
			verdicts << Verdict{ kind: 'chosen', claim: claim }
		} else if step == 5 {
			verdicts << Verdict{ kind: 'shadowed', claim: claim, other: shadows[i] }
		} else {
			reason := match step {
				1 { 'file' }
				2 { folder.manifest_problem }
				3, 9 { c.manifest.problem }
				4 { 'reserved' }
				6 { 'duplicate' }
				7 { 'maker_too_large' }
				8 { 'mismatch' }
				else { 'invalid' }
			}
			other := if step != 6 {
				-1
			} else if peers[0] == i {
				peers[1]
			} else {
				peers[0]
			}
			verdicts << Verdict{ kind: 'refused', claim: claim, reason: reason, other: other }
		}
	}
	return verdicts
}
