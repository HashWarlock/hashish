module testing

// The reporting capability is write-only. Only the trusted server
// receives snapshots. Its existing live owner policy gates revision hints.
import context
import hashish.internal.contracts
import hashish.internal.model { encode, sha, str_field }
import hashish.internal.roomplugins
import json2

pub type WebPosition = roomplugins.PageLocation
pub type WebLookup = fn (url string, line i64, column i64, name string) ?WebPosition

const incident_reports_name = 'pi.page-errors'
const incident_observe_name = 'hashish.testing.page-error-revision'

fn incident_fingerprint() string {
	return sha(incident_reports_name + '/1;params:empty;report:page,errors,counts,dropped')[7..23]
}

// A resolver must be a local, read-only lookup against the host's build
// metadata. Its results are pinned to the approved plugin and script digest.
pub fn (t TestPagePlugins) map_page_errors(lookup WebLookup) ! {
	mut h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	if h.edition == 9007199254740991 { return error(unavailable) }
	h.symbols = fn [lookup] (url string, line i64, column i64, name string) ?roomplugins.PageLocation {
		mapped := lookup(url, line, column, name) or { return none }
		return roomplugins.PageLocation(mapped)
	}
	h.edition++
}

pub fn (t TestPagePlugins) page_errors() !json2.Any {
	h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	return h.incidents.snapshot()
}

pub fn (t TestPagePlugins) page_error_revision() !i64 {
	h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	return h.incidents.revision()
}

fn (h &PageReports) notify_incidents(previous i64) ! {
	version := h.incidents.revision()
	if version != previous { h.incident_counter.set(json2.Any(version))! }
}

fn (h &PageReports) incident_directory(actor Actor) !&PeopleDirectory {
	if !h.host.instance.signed_person(actor) { return error(unavailable) }
	things := h.host.things_store(context.background())!
	return things.service.directory or { return error(unavailable) }
}

// Called with the directory gate held. Read the live row, including
// promotions and removals that happened after binding.
fn (d &PeopleDirectory) page_reporter_identity(actor Actor) !(roomplugins.IncidentReporter, i64) {
	if !d.delivery_live(context.background()) || !d.host.signed_person(actor) {
		return error(unavailable)
	}
	v := d.question_snapshot()!
	person := v.row('person/' + actor.id)!
	if str_field(person, 'person') != actor.id { return error(unavailable) }
	return roomplugins.IncidentReporter{actor.id, str_field(person, 'name'), v.owner_flag(actor.id)}, v.now
}

fn (h &PageReports) current_incident_person(actor Actor) ! {
	mut s := h.host.instance
	s.enter()!
	defer { s.work.done() }
	d := h.incident_directory(actor)!
	d.gate.lock()
	defer { d.gate.unlock() }
	d.page_reporter_identity(actor)!
}

fn (h &PageReports) issued_tokens() []string {
	s := h.host.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.issued.keys()
}

// Check the quota before invoking trusted host code. Resolve without
// either lock. Publication, role changes or sign-out may race the lookup.
fn (mut h PageReports) begin_report(d &PeopleDirectory, actor Actor, batch roomplugins.IncidentBatch) !(i64, roomplugins.PageSymbols) {
	d.gate.lock()
	defer { d.gate.unlock() }
	_, now := d.page_reporter_identity(actor)!
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	if h.incidents.limited(actor.id, now) {
		previous := h.incidents.revision()
		h.incidents.reject(batch)
		h.notify_incidents(previous)!
		return -1, roomplugins.PageSymbols{}
	}
	mut scripts := map[string]string{}
	for script in h.surface.scripts() { scripts[script.plugin] = script.digest }
	return h.edition, roomplugins.PageSymbols{ scripts: scripts, resolve: h.symbols }
}

fn (mut h PageReports) record_incidents(actor Actor, input json2.Any) !json2.Any {
	mut s := h.host.instance
	s.enter()!
	defer { s.work.done() }
	d := h.incident_directory(actor)!
	batch := roomplugins.read_incidents(input) or { return error(unavailable) }
	if !public_text(encode(input), h.issued_tokens()) { return error(unavailable) }
	edition, symbols := h.begin_report(d, actor, batch)!
	if edition < 0 { return json2.null }
	located := batch.locate(symbols)
	keys := h.issued_tokens()
	if !located.public_mapping(fn [keys] (text string) bool { return public_text(text, keys) }) {
		return error(unavailable)
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	who, now := d.page_reporter_identity(actor)!
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	if !contracts.page_incident_authorized(actor.kind == 'person', s.signed_person(actor),
		who.person == actor.id, h.edition == edition) || !public_text(who.name, keys) {
		return error(unavailable)
	}
	previous := h.incidents.revision()
	lines := h.incidents.report(who, located, now)
	for line in lines {
		// Journal lines have their own size and control-character limits.
		// A rejected log line must never turn a committed report into a retry.
		text := page_line(line)
		if text.bytes().any(it < 32 || it == 127) || !public_text(text, keys) {
			h.host.report(ServerIssue{'page_error', 'Page error (details withheld)'}) or {}
		} else {
			h.host.report(ServerIssue{'page_error', text}) or {}
		}
	}
	h.notify_incidents(previous)!
	return json2.null
}

fn (t TestPagePlugins) incident_endpoint() TestObject {
	mut hub := t.hub
	return TestObject{
		name:        incident_reports_name
		version:     1
		fingerprint: incident_fingerprint()
		admit:       fn [mut hub] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 0 {
				return error(unavailable)
			}
			hub.current_incident_person(actor)!
			return ObjectBinding{
				methods: [0]
				live:    fn [hub, actor] () bool { return hub.host.instance.signed_person(actor) }
				invoke:  fn [mut hub, actor] (method int, input json2.Any) !json2.Any {
					if method != 0 { return error(unavailable) }
					return hub.record_incidents(actor, input)!
				}
				close:   fn () ! {}
			}
		}
	}
}

pub fn (client LocalClient) page_error_reporter() !ClientObject {
	return client.hold(incident_reports_name, 1, incident_fingerprint(), map[string]json2.Any{})!
}

pub fn (client LocalClient) follow_page_errors() !ClientObject {
	return client.hold_following(incident_observe_name, 1, reports_key(incident_observe_name),
		map[string]json2.Any{}, [0])!
}
