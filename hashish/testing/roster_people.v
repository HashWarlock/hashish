module testing

import hashish.internal.contracts
import hashish.internal.model { field, sha, sorted_keys, str_field }
import json2

fn enrollment_key(source RosterScope, subject string) !string {
	return 'enrollment/' + source.key()! + '/' + sha(subject)
}

fn (v &PeopleView) validate_enrollment(key string, row map[string]json2.Any) ! {
	person := str_field(row, 'person')
	source := RosterScope{str_field(row, 'plugin'), str_field(row, 'provider'), str_field(row, 'scope')}
	subject := str_field(row, 'subject')
	if row.len != 5 || !thing_text(subject) || key != enrollment_key(source, subject)!
		|| !contracts.plugin_roster_map('person/' + person in v.docs, person == v.machine) {
		return error(unavailable)
	}
}

// The same provider can enroll one subject into several scopes. A
// different provider's identical subject is a different identity.
fn (mut v PeopleView) enroll(source RosterScope, members []RosterPerson, exclude string) ![]Enrolled {
	if members.len > 256 { return error(unavailable) }
	scope_key := source.key()!
	maker := roster_source('enrollment/' + source.plugin)
	mut existing := map[string]string{}
	mut fallback := map[string]string{}
	for key in sorted_keys(v.docs.keys()) {
		if !key.starts_with('enrollment/') { continue }
		row := v.row(key)!
		if str_field(row, 'plugin') != source.plugin || str_field(row, 'provider') != source.provider {
			continue
		}
		subject := str_field(row, 'subject')
		person := str_field(row, 'person')
		if str_field(row, 'scope') == source.scope { existing[subject] = person }
		if subject !in fallback { fallback[subject] = person }
	}
	mut seen := map[string]bool{}
	mut retired := map[string]bool{}
	mut placed := []Enrolled{}
	for member in members {
		if !thing_text(member.subject) || !directory_name(member.name) { return error(unavailable) }
		if member.subject == exclude || member.subject in seen { continue }
		seen[member.subject] = true
		old := existing[member.subject]
		mut id := if contracts.plugin_roster_map('person/' + member.person in v.docs, member.person == v.machine) {
			member.person
		} else if old != '' {
			old
		} else {
			fallback[member.subject]
		}
		if id == '' {
			id = v.change('createPerson', {
				'name':   json2.Any(member.name)
				'madeBy': maker
			}, Actor{ kind: 'server' })!.str()
		} else {
			row := v.row('person/' + id)!
			if !v.owner_flag(id) && field(row, 'madeBy') == maker && str_field(row, 'name') != member.name {
				v.change('renamePerson', {
					'person': json2.Any(id)
					'name':   member.name
				}, Actor{ kind: 'server' })!
			}
		}
		if old != '' && old != id { retired[old] = true }
		v.docs[enrollment_key(source, member.subject)!] = json2.Any({
			'plugin':   json2.Any(source.plugin)
			'provider': source.provider
			'scope':    source.scope
			'subject':  member.subject
			'person':   id
		})
		placed << Enrolled{member.subject, id}
	}
	for subject, id in existing {
		if subject == exclude || subject in seen { continue }
		v.docs.delete('enrollment/' + scope_key + '/' + sha(subject))
		retired[id] = true
	}
	mut retained := map[string]bool{}
	for key, doc in v.docs {
		if key.starts_with('enrollment/') { retained[str_field(doc.as_map(), 'person')] = true }
	}
	for id, _ in retired {
		person := v.row('person/' + id)!
		if contracts.plugin_roster_retire(id == v.machine, v.owner_flag(id), field(person, 'madeBy') == maker, id in retained) {
			v.retire_person(id)!
		}
	}
	return placed
}

fn (mut v PeopleView) retire_person(id string) ! {
	key := 'person/' + id
	for name in v.docs.keys() {
		if name.starts_with('invite/') && field(v.row(name)!, 'by') == directory_party(id) {
			v.docs.delete(name)
		} else if (name.starts_with('member/') || name.starts_with('enrollment/') || name.starts_with('mark/'))
			&& str_field(v.row(name)!, 'person') == id {
			v.docs.delete(name)
		} else if name.starts_with('role/') || name.starts_with('elevation/') {
			if thing_key(field(v.row(name)!, 'party'), true)! == key { v.docs.delete(name) }
		}
	}
	v.docs.delete(key)
	v.retired << id
}

fn (mut s Instance) revoke_retired(people []string) {
	s.gate.lock()
	defer { s.gate.unlock() }
	for token in s.issued.keys() {
		person := s.issued[token]
		if person.kind == 'person' && person.id in people { s.issued.delete(token) }
	}
}
