module roomroles

import hashish.internal.contracts

// The walk is supplied by the authorized store, from the target up to
// the root. A row and a live elevation at the same key form one grant.
pub struct Step {
pub:
	at         string
	is_private bool
}

pub struct Grant {
pub:
	at       string
	party    string
	role     string
	extras   []string
	elevated bool
}

pub struct Answer {
pub:
	role   string = 'none'
	at     string
	party  string
	extras []string
}

pub const ranks = ['none', 'viewer', 'participant', 'editor', 'admin']
const invalid = 'Invalid workspace role projection'

fn valid(s string) bool {
	return s.len in 1 .. 513 && !s.contains('\x00')
}

fn unique(list []string) bool {
	mut seen := map[string]bool{}
	for value in list {
		if !valid(value) || value in seen { return false }
		seen[value] = true
	}
	return true
}

fn extend(mut extras []string, additions []string) {
	for name in additions {
		if name !in extras { extras << name }
	}
}

// The party list comes from the same revision as the grant rows.
// Ties preserve the first deciding party. Extras retain encounter order.
pub fn decide(own string, groups []string, walk []Step, grants []Grant) !Answer {
	if groups.len > 4096 || walk.len !in 1 .. 130 || grants.len > 4096 { return error(invalid) }
	mut parties := [own]
	parties << groups
	if !unique(parties) || !unique(walk.map(it.at)) { return error(invalid) }
	mut entries := map[string]Grant{}
	for grant in grants {
		key := grant.at + '\x00' + grant.party
		if !valid(grant.at) || !valid(grant.party) || grant.role !in ranks || key in entries
			|| grant.extras.len > 128 || !unique(grant.extras) {
			return error(invalid)
		}
		entries[key] = grant
	}
	for step in walk {
		for party in parties {
			row := entries[step.at + '\x00' + party] or { continue }
			if contracts.workspace_admin(ranks.index(row.role), row.elevated) {
				return Answer{ role: 'admin', at: step.at, party: party }
			}
		}
	}
	mut best := Grant{}
	mut direct := Grant{}
	mut closest := -1
	mut extras := []string{}
	mut seen := map[string]bool{}
	for index, step in walk {
		prefix := step.at + '\x00'
		own_here := prefix + own in entries
		if own_here {
			direct = entries[prefix + own]
			break
		}
		for party in groups {
			row := entries[prefix + party] or { continue }
			rank := ranks.index(row.role)
			if contracts.workspace_group(index, closest, own_here, party in seen, rank) {
				closest = index
				extend(mut extras, row.extras)
				if rank > ranks.index(best.role) { best = row }
			}
			seen[party] = true
		}
		if step.is_private { break }
	}
	choice := contracts.workspace_choice(ranks.index(direct.role), ranks.index(best.role))
	if choice == 0 { return Answer{} }
	decided := if choice == 1 { direct } else { best }
	mut all := direct.extras.clone()
	extend(mut all, extras)
	return Answer{decided.role, decided.at, decided.party, all}
}

// A provider manages its own group. An owner's right to inspect it
// does not grant the right to edit a membership supplied by the provider.
pub fn group_access(found bool, manager string, owner bool, admin bool, member bool, together bool) string {
	code := match manager {
		'people' { 1 }
		'workspace' { 2 }
		'plugin' { 3 }
		else { 0 }
	}
	return ['none', 'see', 'change'][contracts.workspace_group_access(found, code, owner, admin, member, together)]
}
