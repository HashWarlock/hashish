module testing

// A page attaches to a specific private server and one live sign-in.
// The host resolves reviewed V components by digest. A name on its
// own never selects an implementation.
import hashish.internal.contracts
import hashish.internal.roomplugins
import hashish.internal.model
import json2
import rand
import sync

pub struct ComponentContent {
pub:
	title string
	lines []string
}

pub type WebField = roomplugins.PageField
pub type WebButton = roomplugins.PageButton
pub type WebForm = roomplugins.PageForm
pub type WebControls = roomplugins.PageControls

pub struct WebComponent {
	mark ?&contracts.GenerationMark
pub:
	controls ?WebControls
	view     fn () !ComponentContent @[required]
	close    fn ()                   @[required]
}

pub struct WebSetup {
pub:
	component ?WebComponent
	failed    []string
}

pub type WebAccess = fn (Actor, WebScript) i64
pub type WebLoader = fn (Actor, WebScript) WebSetup

pub struct WebFrame {
pub:
	markup   string
	attempts []string
	failed   []PluginIssue
	reported bool
	forms    map[string]json2.Any
}

@[heap]
struct RootLease {
	gate &sync.Mutex = sync.new_mutex()
mut:
	page          roomplugins.PageRoot
	values        map[string]roomplugins.PageValue
	closed        bool
	busy          bool
	pane_id       string
	pane_revision i64
	pane_edition  i64
	panes         ?roomplugins.PaneLayout
}

@[noinit]
pub struct MountedWeb {
	plugins TestPagePlugins
	lease   &RootLease
	user    Actor
	client  LocalClient
}

fn mounted_user(client LocalClient, user Actor) bool {
	h := client.state.host
	known := h.authenticate('Bearer ' + client.state.token) or { return false }
	return known == user && h.instance.tree.intact()
}

pub fn (t TestPagePlugins) mount(client LocalClient, allow WebAccess, load WebLoader) !MountedWeb {
	instance := t.hub.host.instance
	if client.state.host.instance != instance { return error(unavailable) }
	user := client.principal()!
	if user.kind != 'person' || user.sign_in == '' || !mounted_user(client, user) {
		return error(unavailable)
	}
	root := roomplugins.page_root(fn [user, client, allow] (script roomplugins.PageScript) i64 {
		if !mounted_user(client, user) { return 0 }
		return allow(user, WebScript(script))
	}, fn [user, load] (script roomplugins.PageScript) roomplugins.ComponentLoad {
		item := load(user, WebScript(script))
		if component := item.component {
			// A V closure can outlive the mounted component. Capture only
			// the view callback and keep the probe on the component itself.
			render := component.view
			return roomplugins.ComponentLoad{
				component: roomplugins.PageComponent{
					mark: component.mark
					controls: if controls := component.controls {
						roomplugins.PageControls(controls)
					} else {
						none
					}
					view:     fn [render] () !roomplugins.ComponentView {
						value := render()!
						return roomplugins.ComponentView{value.title, value.lines}
					}
					close:    component.close
				}
				failed:    item.failed
			}
		}
		return roomplugins.ComponentLoad{ failed: item.failed }
	})
	lease := &RootLease{ page: root, pane_id: rand.uuid_v4() }
	page := MountedWeb{t, lease, user, client}
	t.hub.host.on_close(fn [page] () ! { page.close() })!
	return page
}

fn (mut lease RootLease) enter() ! {
	lease.gate.lock()
	defer { lease.gate.unlock() }
	if lease.closed || lease.busy { return error(unavailable) }
	lease.busy = true
}

fn (lease &RootLease) current() bool {
	lease.gate.lock()
	defer { lease.gate.unlock() }
	return !lease.closed
}

fn (mut lease RootLease) finish() {
	lease.gate.lock()
	lease.busy = false
	release_now := lease.closed
	lease.gate.unlock()
	if release_now { lease.page.close() }
}

// Closing during a callback withholds its result and disposes the
// components when the callback finishes. Do not invoke callbacks under
// a mutex, including component close hooks.
pub fn (page MountedWeb) close() {
	mut lease := page.lease
	lease.gate.lock()
	release_now := !lease.closed && !lease.busy
	lease.closed = true
	lease.gate.unlock()
	if release_now { lease.page.close() }
}

fn (page MountedWeb) report(failed []roomplugins.FailedPlugin) ! {
	binding := page.client.page_reporter()!
	defer { binding.release() or {} }
	for row in failed {
		item := model.parse_json(json2.encode(row))!
		binding.call(0, {
			'failed': json2.Any([item])
		})!
	}
}

fn (page MountedWeb) live(edition i64) bool {
	hub := page.plugins.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	return hub.active && hub.edition == edition && page.lease.current() && mounted_user(page.client, page.user)
}

// Compare the catalog generation again after the callback and report.
// Do not send an obsolete result to the DOM, even after an ABA edit.
pub fn (page MountedWeb) refresh() !WebFrame {
	frame, _ := page.collect(none)!
	return frame
}

fn (page MountedWeb) collect(plan ?roomplugins.PanePlan) !(WebFrame, roomplugins.PaneView) {
	mut instance := page.client.state.host.instance
	instance.enter()!
	defer { instance.work.done() }
	mut lease := page.lease
	lease.enter()!
	defer { lease.finish() }
	lease.panes = none
	if !mounted_user(page.client, page.user) {
		page.close()
		return error(unavailable)
	}
	edition, set := page.plugins.catalog()!
	frame := lease.page.refresh(set)!
	forms := lease.page.publish_forms(edition, true, lease.read_value) or {
		page.close()
		return error(unavailable)
	}
	if !page.live(edition) {
		page.close()
		return error(unavailable)
	}
	instance.gate.lock()
	tokens := instance.issued.keys()
	instance.gate.unlock()
	if !public_text(model.encode(forms), tokens) || !public_text(frame.markup, tokens) || frame.failed.any(!public_text(it.plugin, tokens) || !public_text(it.lines.join('\n'), tokens)) {
		page.close()
		return error(unavailable)
	}
	mut reported := false
	if frame.failed.len > 0 {
		reported = true
		page.report(frame.failed) or { reported = false }
	}
	mut view := roomplugins.PaneView{}
	if config := plan {
		if lease.pane_revision >= 9007199254740991 { return error(unavailable) }
		lease.pane_revision++
		layout := frame.panes(config, lease.pane_id, lease.pane_revision, forms) or {
			return error(unavailable)
		}
		view = layout.projection() or { return error(unavailable) }
		if !page.public(json2.encode(view)) { return error(unavailable) }
		lease.pane_edition = edition
		lease.panes = layout
	}
	if !lease.page.forms_current() || !page.live(edition) {
		page.close()
		return error(unavailable)
	}
	return WebFrame{frame.markup, frame.attempts, frame.failed.map(PluginIssue(it)), reported, forms}, view
}
