module testing

// A fixture server keeps load failures and runtime errors separately.
// pi.page-plugins is owner-only. Signed people may report runtime
// errors to pi.page-errors. Both observers require a live owner grant.
import hashish.internal.chord
import hashish.internal.model
import hashish.internal.roomplugins
import json2
import sync

pub type WebBuild = roomplugins.PageBuild
pub type WebScript = roomplugins.PageScript
pub type PluginIssue = roomplugins.FailedPlugin
pub type PluginProblems = roomplugins.FailureView
pub type WebPublication = roomplugins.PublishedScripts
pub type WebPolicy = fn (Actor) i64

const page_reports_name = 'pi.page-plugins'
const page_observe_name = 'hashish.testing.plugin-health'

fn reports_key(name string) string {
	return model.sha(name + '/1;params:empty;failed:plugin,lines')[7..23]
}

@[heap]
struct PageReports {
	host    Host
	owner   WebPolicy @[required]
	gate    &sync.Mutex = sync.new_mutex()
	events  chord.LiveState
	counter chord.LiveSource
	incident_counter chord.LiveSource
mut:
	book    roomplugins.PluginFailures = roomplugins.plugin_failures()
	incidents roomplugins.PageIncidents
	symbols ?roomplugins.PageLookup
	surface roomplugins.PageSet
	edition i64
	active  bool = true
}

@[noinit]
pub struct TestPagePlugins {
	hub &PageReports
}

// A positive value is a live owner grant. Change the number on every
// role change, including a grant restored after a revocation. Use a
// read-only policy lookup. It must not call back into this object.
pub fn (h Host) page_plugins(owner WebPolicy) !TestPagePlugins {
	mut instance := h.instance
	instance.enter()!
	defer { instance.work.done() }
	if instance.plan.tier != 3 || !instance.tree.intact() { return error(unavailable) }
	events := chord.new_live_state()
	counter := events.writable(json2.Any(0))!
	incident_counter := events.writable(json2.Any(0))!
	mut hub := &PageReports{ host: h, owner: owner, events: events, counter: counter, incident_counter: incident_counter }
	h.on_close(fn [mut hub] () ! {
		hub.gate.lock()
		defer { hub.gate.unlock() }
		hub.active = false
		hub.book = roomplugins.plugin_failures()
		hub.incidents = roomplugins.PageIncidents{}
		hub.symbols = none
		hub.surface = roomplugins.PageSet{}
		hub.events.close()!
	}) or {
		events.close() or {}
		return err
	}
	return TestPagePlugins{hub}
}

fn (h &PageReports) access(actor Actor) roomplugins.ReportAccess {
	if actor.kind != 'person' || actor.sign_in == '' { return roomplugins.ReportAccess{} }
	generation := h.owner(actor)
	s := h.host.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.active && s.tree.intact() {
		for _, known in s.issued {
			if known == actor {
				return roomplugins.ReportAccess{true, true, generation > 0, generation}
			}
		}
	}
	return roomplugins.ReportAccess{}
}

fn (h &PageReports) check() ! {
	if !h.active || !h.host.instance.live() || !h.host.instance.tree.intact() {
		return error(unavailable)
	}
}

fn (h &PageReports) notify(prior_version i64) ! {
	revision := h.book.snapshot().revision
	if revision != prior_version { h.counter.set(json2.Any(revision))! }
}

pub fn (t TestPagePlugins) failures() !PluginProblems {
	h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	return PluginProblems(h.book.snapshot())
}

pub fn (t TestPagePlugins) scripts() ![]WebScript {
	h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	return h.surface.scripts().map(WebScript(it))
}

fn (t TestPagePlugins) catalog() !(i64, roomplugins.PageSet) {
	h := t.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	return h.edition, h.surface
}

// The callback authorizes each exact proposed or retained script.
// Plan outside the lock. If another apply won the race, retry from the
// newly published set. Preserve reports that arrived during approval.
pub fn (t TestPagePlugins) apply_web(builds []WebBuild, allow fn (WebScript) bool) !WebPublication {
	mut hub := t.hub
	expected, set := t.catalog()!
	if builds.len > 256 { return error(unavailable) }
	mut seen := map[string]bool{}
	for build in builds {
		if build.plugin in seen || !roomplugins.failure_label(build.plugin)
			|| (build.failed.len == 0 && !model.valid_digest(build.digest))
			|| (build.failed.len != 0 && build.digest != '') {
			return error(unavailable)
		}
		seen[build.plugin] = true
	}
	baseline := set.scripts()
	mut approved := map[string]string{}
	for b in builds {
		mut script := WebScript{ plugin: b.plugin, digest: b.digest }
		if b.failed.len > 0 {
			for old in baseline {
				if old.plugin == b.plugin { script = WebScript(old) }
			}
		}
		if model.valid_digest(script.digest) && allow(script) {
			approved[script.plugin] = script.digest
		}
	}
	hub.gate.lock()
	defer { hub.gate.unlock() }
	hub.check()!
	if hub.edition != expected || expected == 9007199254740991 { return error(unavailable) }
	prior_version := hub.book.snapshot().revision
	result := hub.surface.publish(mut hub.book, builds.map(roomplugins.PageBuild(it)), fn [approved] (s roomplugins.PageScript) bool {
		return s.plugin in approved && approved[s.plugin] == s.digest
	})!
	previous := hub.incidents.revision()
	hub.incidents.published(result)
	hub.edition++
	hub.notify(prior_version)!
	hub.notify_incidents(previous)!
	return WebPublication(result)
}

pub fn (t TestPagePlugins) worker_report(session string, kind string, incarnation i64, items []PluginIssue) ! {
	mut hub := t.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	hub.check()!
	prior_version := hub.book.snapshot().revision
	hub.book.worker(session, kind, incarnation, items.map(roomplugins.FailedPlugin(it)))!
	hub.notify(prior_version)!
}

pub fn (t TestPagePlugins) server_report(items []PluginIssue) ! {
	mut hub := t.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	hub.check()!
	prior_version := hub.book.snapshot().revision
	hub.book.server_reported(items.map(roomplugins.FailedPlugin(it)))!
	hub.notify(prior_version)!
}

fn read_issues(args json2.Any) ![]roomplugins.FailedPlugin {
	if args !is map[string]json2.Any || args.as_map().len != 1 { return error(unavailable) }
	list := model.field(args.as_map(), 'failed')
	if list !is []json2.Any || list.as_array().len > 64 { return error(unavailable) }
	mut result := []roomplugins.FailedPlugin{}
	for item in list.as_array() {
		if item !is map[string]json2.Any || item.as_map().len != 2 { return error(unavailable) }
		row := item.as_map()
		lines := model.field(row, 'lines')
		if lines !is []json2.Any || lines.as_array().any(it !is string) || model.field(row, 'plugin') !is string {
			return error(unavailable)
		}
		result << roomplugins.FailedPlugin{model.str_field(row, 'plugin'), model.string_list(row, 'lines')}
	}
	return result
}

fn (mut h PageReports) accept(actor Actor, bound i64, args json2.Any) !json2.Any {
	items := read_issues(args)!
	h.gate.lock()
	defer { h.gate.unlock() }
	h.check()!
	s := h.host.instance
	s.gate.lock()
	tokens := s.issued.keys()
	s.gate.unlock()
	for row in items {
		if !public_text(row.plugin, tokens) || row.lines.any(!public_text(it, tokens)) {
			return error(unavailable)
		}
	}
	prior_version := h.book.snapshot().revision
	news := h.book.page_failed(items, bound, h.access(actor))!
	for issue in news {
		// The journal holds only the logical plugin label. Only the trusted
		// control view can see the actual diagnostic lines.
		h.host.report(ServerIssue{'web_plugin_failed', issue.plugin})!
	}
	h.notify(prior_version)!
	return json2.Any(json2.null)
}

fn (t TestPagePlugins) endpoint(name string) TestObject {
	mut hub := t.hub
	observer := name != page_reports_name
	return TestObject{
		name:        name
		version:     1
		fingerprint: reports_key(name)
		admit:       fn [mut hub, observer, name] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 0 {
				return error(unavailable)
			}
			grant := hub.access(actor)
			bound := grant.generation
			if !grant.allows(bound) { return error(unavailable) }
			mut signals := map[int]chord.LiveSignal{}
			if name == page_observe_name { signals[0] = hub.counter.signal() }
			if name == incident_observe_name { signals[0] = hub.incident_counter.signal() }
			return ObjectBinding{
				observe_gate: hub.gate
				followed:     signals
				methods:      if observer { []int{} } else { [0] }
				live:         fn [hub, actor, bound] () bool {
					return hub.access(actor).allows(bound)
				}
				invoke:       fn [mut hub, actor, bound, observer] (method int, input json2.Any) !json2.Any {
					if observer || method != 0 { return error(unavailable) }
					return hub.accept(actor, bound, input)!
				}
				close:        fn () ! {}
			}
		}
	}
}

pub fn (t TestPagePlugins) objects() []TestObject {
	return [t.endpoint(page_reports_name), t.endpoint(page_observe_name), t.incident_endpoint(),
		t.endpoint(incident_observe_name)]
}

pub fn (client LocalClient) page_reporter() !ClientObject {
	return client.hold(page_reports_name, 1, reports_key(page_reports_name), map[string]json2.Any{})!
}

pub fn (client LocalClient) follow_plugins() !ClientObject {
	return client.hold_following(page_observe_name, 1, reports_key(page_observe_name), map[string]json2.Any{}, [0])!
}
