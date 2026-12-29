module testing

import encoding.utf16
import hashish.internal.nativeicu
import hashish.internal.roomroles

// Presentation data only. These flags never authorize a write.
pub struct ShareParty {
pub:
	party_key string
	name      string
	role      string
	owner     bool
	unnamed   bool
}

struct OrderedParty {
	entry ShareParty
	here  bool
	rank  int
	name  []u16
	key   []u16
}

fn compare_party_text(a []u16, b []u16) int {
	for i in 0 .. int_min(a.len, b.len) {
		if a[i] != b[i] { return int(a[i]) - int(b[i]) }
	}
	return a.len - b.len
}

fn compare_party(a &OrderedParty, b &OrderedParty) int {
	if a.here != b.here { return if a.here { -1 } else { 1 } }
	if a.entry.owner != b.entry.owner { return if a.entry.owner { -1 } else { 1 } }
	if a.rank != b.rank { return b.rank - a.rank }
	if a.entry.unnamed != b.entry.unnamed { return if a.entry.unnamed { 1 } else { -1 } }
	name := compare_party_text(a.name, b.name)
	if name != 0 { return name }
	return compare_party_text(a.key, b.key)
}

// Here is a list of person IDs. A group or agent with the same ID does
// not count as a person who has the workspace open.
pub fn order_share(rows []ShareParty, here []string) ![]ShareParty {
	if rows.len > 4096 || here.len > 4096 { return error(unavailable) }
	mut present := map[string]bool{}
	for id in here {
		if !thing_text(id) { return error(unavailable) }
		present['person/' + id] = true
	}
	mut seen := map[string]bool{}
	mut prepared := []OrderedParty{cap: rows.len}
	for row in rows {
		key := row.party_key
		if key in seen || key.all_before('/') !in ['group', 'person', 'agent'] || !key.contains('/')
			|| !thing_text(key.all_after('/')) || row.role !in roomroles.ranks
			|| (!row.unnamed && !directory_name(row.name)) {
			return error(unavailable)
		}
		seen[key] = true
		prepared << OrderedParty{row, key in present, roomroles.ranks.index(row.role), nativeicu.folded_name(row.name)!, utf16.encode(key)}
	}
	prepared.sort_with_compare(compare_party)
	return prepared.map(it.entry)
}
