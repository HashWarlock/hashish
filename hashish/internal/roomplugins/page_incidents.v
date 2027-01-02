module roomplugins

// One store per server. Call under the host's serialization lock.
// The ordered keys are also the global insertion order for the owner view.
import hashish.internal.contracts
import hashish.internal.model { strings_any }
import json2

pub struct IncidentReporter {
pub:
	person string
	name   string
	owner  bool
}

struct IncidentRate {
	start   i64
	reports int
}

@[heap]
struct Incident {
	id       i64
	first    i64
	reporter IncidentReporter
	fault    LocatedFault
mut:
	last    i64
	count   i64
	pages   map[string]bool
	aliases []string
}

pub struct PageIncidents {
mut:
	rows    map[string]&Incident
	aliases map[string]string
	index   map[string][]string
	order   []string
	rates   map[string]IncidentRate
	next    i64 = 1
	lost    i64
	version i64
}

pub fn (book &PageIncidents) revision() i64 {
	return book.version
}

fn optional_incident_text(value string) json2.Any {
	if value == '' { return json2.null }
	return json2.Any(value)
}

fn (e &Incident) value() json2.Any {
	return json2.Any({
		'id':        json2.Any(e.id)
		'plugin':    optional_incident_text(e.fault.plugin)
		'kind':      e.fault.kind
		'message':   e.fault.message
		'where':     optional_incident_text(e.fault.place)
		'component': optional_incident_text(e.fault.component)
		'stack':     strings_any(e.fault.stack)
		'count':     e.count
		'pages':     e.pages.len
		'first':     e.first
		'last':      e.last
		'by':        {
			'kind':   json2.Any('person')
			'person': e.reporter.person
		}
		'name':      e.reporter.name
		'owner':     e.reporter.owner
	})
}

pub fn (book &PageIncidents) snapshot() json2.Any {
	mut rows := []json2.Any{cap: book.order.len}
	for key in book.order {
		row := book.rows[key] or { continue }
		rows << row.value()
	}
	return json2.Any({
		'errors':  json2.Any(rows)
		'dropped': book.lost
	})
}

fn (e &Incident) line() string {
	f := e.fault
	where := if f.place == '' { '' } else { ' at ' + f.place }
	component := if f.component == '' { '' } else { f.component + ' ' }
	from := if e.reporter.name == '' { 'person' } else { e.reporter.name }
	return 'page error: ${f.label}: ${component}(${f.kind}) ${f.message.all_before('\n')}${where}, from ${from}'
}

fn (mut book PageIncidents) forget(key string) {
	row := book.rows[key] or { return }
	for alias in row.aliases {
		if book.aliases[alias] == key { book.aliases.delete(alias) }
	}
	book.rows.delete(key)
}

pub fn (mut book PageIncidents) published(changes PublishedScripts) {
	mut updated := changes.added.clone()
	updated << changes.changed
	updated << changes.removed
	before := book.rows.len
	for plugin in updated {
		if plugin == '' { continue }
		for key in book.index[plugin] {
			row := book.rows[key] or { continue }
			if !contracts.page_incident_keep(0, row.fault.plugin == plugin) { book.forget(key) }
		}
		book.index.delete(plugin)
	}
	if book.rows.len != before {
		book.order = book.order.filter(it in book.rows)
		book.version++
	}
}

fn (mut row Incident) hit(page string, count i64, now i64) {
	if contracts.page_incident_track(page in row.pages, row.pages.len) { row.pages[page] = true }
	row.count = contracts.page_incident_sum(row.count, count)
	row.last = now
}

fn (mut book PageIncidents) alias(mut row Incident, raw string) {
	// Bound even aliases that are deliberately varied on every report.
	if raw !in row.aliases {
		if row.aliases.len == 100 {
			old := row.aliases[0]
			row.aliases.delete(0)
			if book.aliases[old] == row.fault.key { book.aliases.delete(old) }
		}
		row.aliases << raw
	}
	book.aliases[raw] = row.fault.key
}

fn (mut book PageIncidents) take(who IncidentReporter, page string, fault LocatedFault, now i64) ?string {
	if mut prior := book.rows[fault.key] {
		book.alias(mut prior, fault.raw)
		prior.hit(page, fault.count, now)
		return none
	}
	mut row := &Incident{ id: book.next, first: now, reporter: who, fault: fault }
	book.next++
	book.alias(mut row, fault.raw)
	row.hit(page, fault.count, now)
	book.rows[fault.key] = row
	book.order << fault.key
	mut bucket := book.index[fault.plugin].clone()
	if !contracts.page_incident_keep(bucket.len, false) {
		evicted := bucket[0]
		bucket.delete(0)
		book.forget(evicted)
		book.order.delete(book.order.index(evicted))
	}
	bucket << fault.key
	book.index[fault.plugin] = bucket
	return row.line()
}

fn (book &PageIncidents) quota(person string, now i64) int {
	rate := book.rates[person]
	return contracts.page_incident_quota(rate.reports, now - rate.start)
}

// A full allowance needs no lookup. Admission is checked again on commit.
pub fn (book &PageIncidents) limited(person string, now i64) bool {
	return book.quota(person, now) == 0
}

fn (mut book PageIncidents) dropped(dropped i64, extra int) bool {
	before := book.lost
	book.lost = contracts.page_incident_sum(before, contracts.page_incident_sum(dropped, extra))
	return before != book.lost
}

pub fn (mut book PageIncidents) reject(batch IncidentBatch) {
	if book.dropped(batch.dropped, contracts.page_incident_lost(false, batch.errors.len, batch.counts.len)) {
		book.version++
	}
}

pub fn (mut book PageIncidents) report(who IncidentReporter, batch LocatedBatch, now i64) []string {
	mut lines := []string{}
	next := book.quota(who.person, now)
	mut changed := book.dropped(batch.dropped, contracts.page_incident_lost(next > 0, batch.errors.len, batch.counts.len))
	if next > 0 {
		start := if next == 1 { now } else { book.rates[who.person].start }
		book.rates[who.person] = IncidentRate{start, next}
		for fault in batch.errors {
			if line := book.take(who, batch.page, fault, now) { lines << line }
			changed = true
		}
		for more in batch.counts {
			key := book.aliases[more.raw] or { continue }
			mut row := book.rows[key] or { continue }
			row.hit(batch.page, more.count, now)
			changed = true
		}
	}
	if changed { book.version++ }
	return lines
}
