module chord

import hashish.internal.contracts
import hashish.internal.sqlite

// A local side effect belongs to a particular immutable commit. Its
// reservation and acknowledgement must never advance the object revision
// or leak into a document, delta, replica or exported transcript.
@[params]
pub struct DeliveryIntent {
pub:
	owner   string
	binding string
	item    string
}

pub struct Delivery {
pub:
	object_id string
	item      string
	revision  int
	fence     i64
}

const delivery_schema = "
CREATE TABLE IF NOT EXISTS chord_deliveries (
 scope TEXT NOT NULL, object_id TEXT NOT NULL, item TEXT NOT NULL,
 owner TEXT NOT NULL, binding TEXT NOT NULL, revision INTEGER NOT NULL,
 due INTEGER NOT NULL DEFAULT 0 CHECK (typeof(due) = 'integer' AND due BETWEEN 0 AND 9007199254740991),
 PRIMARY KEY(scope,object_id,item),
 FOREIGN KEY(scope,object_id,revision) REFERENCES chord_commits(scope,object_id,revision)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS chord_delivery_due
 ON chord_deliveries(scope,owner,binding,due,object_id,item);
CREATE INDEX IF NOT EXISTS chord_delivery_room
 ON chord_deliveries(scope,owner,binding,object_id,due,item);"

fn stage_delivery(db &sqlite.Connection, scope string, id string, revision int, intent DeliveryIntent) ! {
	if intent.item == '' && intent.owner == '' && intent.binding == '' { return }
	key(intent.owner)!
	key(intent.binding)!
	key(intent.item)!
	db.exec(delivery_schema)!
	stmt := db.prepare('INSERT INTO chord_deliveries
		(scope,object_id,item,owner,binding,revision) VALUES(?,?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([scope, id, intent.item, intent.owner, intent.binding, revision.str()],
		'Missing Chord delivery')!
}

// Legacy stores need no write or migration for an empty scan.
fn has_deliveries(db &sqlite.Connection) !bool {
	return db.query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='chord_deliveries'", [])!.len == 1
}

fn delivery_time(value string) !i64 {
	ms := value.i64()
	if ms.str() != value || ms < 0 || ms > 9007199254740991 {
		return error('Invalid delivery time')
	}
	return ms
}

// Bound each discovery to one item. Room-specific workers never see
// candidates from another object. Discovery grants no execution rights.
pub fn due_delivery(root string, scope string, owner string, binding string, room string,
	now i64) !Delivery {
	key(scope)!
	key(owner)!
	key(binding)!
	if room != '' { key(room)! }
	mut view := read_view(root)!
	defer { view.close() }
	if !view.ready || !has_deliveries(view.db)! { return Delivery{} }
	mut args := [scope, owner, binding, now.str()]
	if room != '' { args << room }
	filter := if room == '' { '' } else { ' AND object_id=?' }
	rows := view.db.query_limited('SELECT object_id,item,revision,due FROM chord_deliveries
		WHERE scope=? AND owner=? AND binding=? AND due<=?' + filter +
		' ORDER BY due,object_id,item LIMIT 1', args, 1, 1024)!
	if rows.len == 0 { return Delivery{} }
	row := rows[0]
	if contracts.delivery_fence(delivery_time(row[3])!, now) == 0 { return Delivery{} }
	return Delivery{row[0], row[1], number(row[2])!, 0}
}

fn delivery_row(db &sqlite.Connection, args []string) !(int, i64) {
	rows := db.query_limited('SELECT revision,due FROM chord_deliveries
		WHERE scope=? AND object_id=? AND item=? AND owner=? AND binding=?', args, 1, 64)!
	if rows.len == 0 { return 0, i64(0) }
	return number(rows[0][0])!, delivery_time(rows[0][1])!
}

// The reservation is committed before invoking an adapter. No transaction
// spans the provider call. A crashed owner leaves an expiring reservation.
pub fn claim_delivery(root string, scope string, id string, intent DeliveryIntent,
	clock fn () i64) !Delivery {
	address(scope, id)!
	key(intent.item)!
	key(intent.owner)!
	key(intent.binding)!
	mut db := begin_write(root)!
	defer { db.close() }
	if !has_deliveries(db)! { return Delivery{} }
	args := [scope, id, intent.item, intent.owner, intent.binding]
	revision, prior := delivery_row(db, args)!
	if revision == 0 { return Delivery{} }
	fence := contracts.delivery_fence(prior, clock())
	if fence == 0 { return Delivery{} }
	stmt := db.prepare('UPDATE chord_deliveries SET due=? WHERE scope=? AND object_id=?
		AND item=? AND owner=? AND binding=? AND revision=? AND due=?')!
	defer { stmt.close() }
	stmt.insert_one([fence.str(), scope, id, intent.item, intent.owner, intent.binding, revision.str(),
		prior.str()], 'Lost delivery reservation')!
	db.commit()!
	return Delivery{id, intent.item, revision, fence}
}

pub fn acknowledge_delivery(root string, scope string, intent DeliveryIntent, ticket Delivery,
	accepted bool, clock fn () i64) !bool {
	if !accepted || ticket.item != intent.item || ticket.fence <= 0 { return false }
	mut db := begin_write(root)!
	defer { db.close() }
	args := [scope, ticket.object_id, intent.item, intent.owner, intent.binding]
	revision, current := delivery_row(db, args)!
	if revision != ticket.revision || !contracts.delivery_ack(current, ticket.fence, clock(), accepted) {
		return false
	}
	stmt := db.prepare('DELETE FROM chord_deliveries WHERE scope=? AND object_id=?
		AND item=? AND owner=? AND binding=? AND revision=? AND due=?')!
	defer { stmt.close() }
	stmt.insert_one([scope, ticket.object_id, intent.item, intent.owner, intent.binding,
		revision.str(), ticket.fence.str()], 'Lost delivery acknowledgement')!
	db.commit()!
	return true
}
