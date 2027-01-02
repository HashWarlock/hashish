module roomplugins

import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.model
import json2

// A component can supply a small typed editor. The renderer and reducer
// must be pure. Only the host may commit a transition. Never expose a
// secret through a label, default value or summary.
pub struct PageField {
pub:
	key      string
	label    string
	kind     string = 'text'
	value    string
	options  []string
	required bool
}

pub struct PageButton {
pub:
	key      string
	label    string
	disabled bool
}

pub struct PageForm {
pub:
	legend  string
	summary string
	fields  []PageField
	buttons []PageButton
}

pub struct PageControls {
	source ?FormSource
pub:
	initial    string
	authorize  fn (string) i64       @[required]
	render     fn (string) !PageForm @[required]
	transition fn (string, string, map[string]string) !string @[required]
}

pub struct PageValue {
pub:
	revision i64
	state    string
}

pub type PageReader = fn (PageScript) !PageValue

struct FormOffer {
	handle     string
	edition    i64
	script     PageScript
	generation i64
	stored     PageValue
	panel      string
	actions    map[string]i64
}

fn form_key(key string) bool {
	return key.len > 0 && key.len <= 64 && key !in ['constructor', 'prototype', '__proto__']
		&& key.bytes().all(it.is_alnum() || it in [45, 95])
}

fn form_label(label string) bool {
	return label.len <= 128 && label.trim_space() != '' && page_public_text(label)
}

fn (f PageField) valid(value string, submit bool) bool {
	if value.len > 1024 || !page_public_text(value) || value.runes().len > 256
		|| (submit && f.required && value.trim_space() == '') {
		return false
	}
	match f.kind {
		'text' { return f.options.len == 0 }
		'checkbox' {
			return f.options.len == 0 && (value == 'true' || (value == 'false' && (!submit || !f.required)))
		}
		'select' {
			if f.options.len == 0 || f.options.len > 16 || value !in f.options { return false }
			for i, option in f.options {
				if !form_label(option) || option in f.options[..i] { return false }
			}
			return true
		}
		else { return false }
	}
}

fn (form PageForm) inputs(raw json2.Any) !map[string]string {
	if raw !is map[string]json2.Any { return error(report_denied) }
	values := raw.as_map()
	mut result := map[string]string{}
	for f in form.fields {
		value := values[f.key] or { return error(report_denied) }
		if value !is string || !f.valid(value.str(), true) { return error(report_denied) }
		result[f.key] = value.str()
	}
	if !contracts.page_form_inputs(form.fields.len, values.len, result.len == form.fields.len) {
		return error(report_denied)
	}
	return result
}

fn (controls PageControls) project(state string) !(PageForm, map[string]i64, string) {
	if state.len > 4096 || !page_public_text(state) { return error(report_denied) }
	form := controls.render(state) or { return error(report_denied) }
	if !form_label(form.legend) || form.summary.len > 1024 || !page_public_text(form.summary)
		|| form.fields.len > 8 || form.buttons.len == 0 || form.buttons.len > 4 {
		return error(report_denied)
	}
	mut seen := map[string]bool{}
	for f in form.fields {
		if !form_key(f.key) || f.key in seen || !form_label(f.label) || !f.valid(f.value, false) {
			return error(report_denied)
		}
		seen[f.key] = true
	}
	mut actions := map[string]i64{}
	mut buttons := []PageButton{}
	for button in form.buttons {
		if !form_key(button.key) || button.key in seen || !form_label(button.label) {
			return error(report_denied)
		}
		seen[button.key] = true
		epoch := controls.authorize(button.key)
		if epoch <= 0 { continue }
		buttons << button
		if contracts.page_form_offer(true, true, !button.disabled, epoch) {
			actions[button.key] = epoch
		}
	}
	panel := json2.encode(PageForm{ ...form, buttons: buttons })
	if panel.len > 8192 { return error(report_denied) }
	return form, actions, panel
}

fn (offer FormOffer) same(other FormOffer) bool {
	return offer.edition == other.edition && offer.script == other.script
		&& offer.generation == other.generation && offer.stored == other.stored
		&& offer.panel == other.panel && offer.actions == other.actions
}

fn (offer FormOffer) state(controls PageControls) string {
	return if offer.stored.revision == 0 { controls.initial } else { offer.stored.state }
}

// Reuse the handle across identical polls only. The browser never owns
// an action table or a reference to the stored record.
pub fn (mut root PageRoot) publish_forms(edition i64, writable bool, read PageReader) !map[string]json2.Any {
	old := root.offers.clone()
	root.offers.clear()
	mut offers := map[string]FormOffer{}
	mut output := map[string]json2.Any{}
	mut bytes := 0
	for item in root.installed {
		if !contracts.page_form_offer(writable, item.script == item.requested, item.script.plugin != 'pi.context', item.generation) {
			continue
		}
		controls := item.component.controls or { continue }
		if !root.authorized() { return error(report_denied) }
		stored := read(item.script)!
		if stored.revision < 0 || stored.revision >= 9007199254740991 {
			return error(report_denied)
		}
		state := if stored.revision == 0 { controls.initial } else { stored.state }
		_, actions, panel := controls.project(state)!
		if actions.len == 0 { continue }
		name := item.script.plugin
		candidate := FormOffer{'', edition, item.script, item.generation, stored, panel, actions}
		previous := old[name]
		handle := if name in old && previous.same(candidate) {
			previous.handle
		} else {
			random := cryptorand.bytes(24)!
			random.hex()
		}
		mut data := model.parse_json(panel)!.as_map().clone()
		data['handle'] = handle
		size := model.encode(data).len
		if !contracts.product_page_space(offers.len, bytes, size) { return error(report_denied) }
		bytes += size
		output[name] = data
		offers[name] = FormOffer{ ...candidate, handle: handle }
	}
	root.offers = offers.clone()
	if !root.forms_current() { return error(report_denied) }
	return output
}

pub fn (root PageRoot) forms_current() bool {
	if !root.authorized() { return false }
	for item in root.installed {
		offer := root.offers[item.script.plugin] or { continue }
		controls := item.component.controls or { return false }
		for action, epoch in offer.actions {
			if controls.authorize(action) != epoch { return false }
		}
	}
	return true
}

pub struct PageChange {
pub:
	script   PageScript
	previous PageValue
	next     PageValue
	offer    FormOffer
	action   string
}

fn (root PageRoot) action_live(offer FormOffer, action string, edition i64, allowed bool) bool {
	current := root.offers[offer.script.plugin] or { return false }
	if !allowed || current.handle != offer.handle || !root.authorized() { return false }
	for item in root.installed {
		if item.script != offer.script || item.script != item.requested { continue }
		controls := item.component.controls or { return false }
		return contracts.page_form_action(offer.edition, edition, offer.actions[action],
			controls.authorize(action), item.generation == offer.generation, allowed)
	}
	return false
}

// Execute a reviewed pure reducer outside storage and deployment locks.
// Rebuild the entire projection before invocation to reject stale options.
pub fn (root PageRoot) prepare_change(edition i64, args map[string]json2.Any, read PageReader, allowed fn () bool) !PageChange {
	handle := model.str_field(args, 'handle')
	action := model.str_field(args, 'action')
	if args.len != 3 || handle.len != 48 || !form_key(action) || !allowed() {
		return error(report_denied)
	}
	for item in root.installed {
		offer := root.offers[item.script.plugin] or { continue }
		if offer.handle != handle { continue }
		controls := item.component.controls or { return error(report_denied) }
		if action !in offer.actions || !root.action_live(offer, action, edition, true) || read(item.script)! != offer.stored {
			return error(report_denied)
		}
		old := offer.state(controls)
		form, actions, panel := controls.project(old)!
		if actions != offer.actions || panel != offer.panel { return error(report_denied) }
		fields := form.inputs(model.field(args, 'fields'))!
		before := root.action_live(offer, action, edition, allowed())
		if !before { return error(report_denied) }
		state := controls.transition(old, action, fields) or { return error(report_denied) }
		controls.project(state)!
		after := root.action_live(offer, action, edition, allowed())
		revision := contracts.page_form_commit(offer.stored.revision, offer.stored.revision, before, after, true)
		if revision < 1 { return error(report_denied) }
		return PageChange{item.script, offer.stored, PageValue{revision, state}, offer, action}
	}
	return error(report_denied)
}

pub fn (root PageRoot) change_current(change PageChange, edition i64, stored PageValue, allowed bool) bool {
	current := root.action_live(change.offer, change.action, edition, allowed)
	return change.next.revision == contracts.page_form_commit(change.previous.revision, stored.revision,
		change.offer.stored == change.previous, current, change.previous == stored)
}

pub fn (mut root PageRoot) consume(change PageChange) {
	root.offers.delete(change.script.plugin)
}
