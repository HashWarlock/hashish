module dashboard

import hashish.internal.contracts
import hashish.internal.model { sha, valid_principal }
import hashish.internal.storage { private_sqlite_writer }

const tour_db = '.hashstack/owner-tour.sqlite'
const tour_table = "CREATE TABLE progress (person TEXT PRIMARY KEY, workspace TEXT NOT NULL, step TEXT NOT NULL, finished INTEGER NOT NULL CHECK(finished IN (0,1))) WITHOUT ROWID"
const tour_error = 'Tour unavailable'

pub struct TourGrant {
pub:
	principal string
	owner bool
	approved bool
}

// All callbacks belong to the trusted product host. Resolve session ids
// inside this owner and product only. Creation must honor the retry key,
// including when a previous operation succeeded but lost its response.
pub struct TourHost {
pub:
	authorize fn (op string) TourGrant @[required]
	status fn (workspace string) !string @[required]
	create fn (key string) !string @[required]
}

pub struct TourProgress {
pub:
	begun bool
	workspace string
	step string
	finished bool
}

fn tour_session_id(value string) bool {
	return value.len in 1 .. 129 && value.bytes().all(it.is_alnum() || it in [`-`,`_`,`.`])
}

// One private database per product root. An immediate transaction serializes
// creation even across processes. Host callbacks use a separate session store
// and must not reenter the tour. The tour has a single track, coding.
pub fn owner_tour(root string, principal string, host TourHost, op string, step string) !TourProgress {
	known := if op == 'reach' { step in coding_steps } else { op in ['open','read','finish'] && step == '' }
	before := host.authorize(op)
	if !valid_principal(principal) ||
		!contracts.tour_admit(before.owner,before.approved,before.principal == principal,known) {
		return error(tour_error)
	}
	mut db := private_sqlite_writer(root,tour_db)!
	defer { db.close() }
	db.exec(pragmas + 'PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	schema := db.query("SELECT CASE WHEN sql=? THEN 'ok' ELSE 'bad' END FROM sqlite_master WHERE sql IS NOT NULL LIMIT 2",[tour_table])!
	version := db.query('PRAGMA user_version',[])!
	if schema.len == 0 && version == [['0']] {
		db.exec(tour_table + '; PRAGMA user_version=1;')!
	} else if schema != [['ok']] || version != [['1']] { return error(tour_error) }
	rows := db.query_limited('SELECT workspace,step,finished FROM progress WHERE person=?',[principal],1,256)!
	mut workspace := ''
	mut at := coding_steps[0]
	mut finished := false
	if rows.len == 1 {
		row := rows[0]
		if row.len != 3 || (row[0] != '' && !tour_session_id(row[0])) || row[1] !in coding_steps ||
			row[2] !in ['0','1'] { return error(tour_error) }
		workspace = row[0]
		at = row[1]
		finished = row[2] == '1'
	}
	if host.authorize(op) != before { return error(tour_error) }
	match op {
		'open' {
			state := if workspace == '' { '' } else { host.status(workspace) or { return error(tour_error) } }
			decision := contracts.tour_open(true,workspace != '',state in ['live','archived','removed'],state == 'live')
			if decision == 0 { return error(tour_error) }
			if decision == 2 {
				if host.authorize(op) != before { return error(tour_error) }
				key := sha('vroom/coding/' + principal + '/' + workspace)
				id := host.create(key) or { return error(tour_error) }
				if !tour_session_id(id) || id == workspace { return error(tour_error) }
				workspace = id
			}
		}
		'reach' { at = step }
		'finish' { finished = true }
		else {}
	}
	if op != 'read' {
		stmt := db.prepare('INSERT OR REPLACE INTO progress(person,workspace,step,finished) VALUES(?,?,?,?)')!
		defer { stmt.close() }
		stmt.insert_one([principal,workspace,at,if finished { '1' } else { '0' }],tour_error)!
	}
	if host.authorize(op) != before { return error(tour_error) }
	db.commit()!
	return TourProgress{op != 'read' || rows.len == 1,workspace,at,finished}
}
