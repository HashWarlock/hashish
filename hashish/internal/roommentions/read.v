module roommentions

import hashish.internal.contracts
import json2
import time

struct Template {
	parts  []json2.Any
	failed bool
}

fn (w Worker) run_template(action fn (Rewrite) ![]json2.Any, req Rewrite, queue chan Template) {
	defer { _ := <-w.slots }
	if req.control.stopped() { return }
	parts := action(req) or {
		queue <- Template{ failed: true }
		return
	}
	queue <- Template{ parts: parts }
}

fn (w Worker) rewrite(call Call, typed Said) !Said {
	if !typed.text.starts_with('/') { return typed }
	action := call.host.rewrite or { return typed }
	c := call.control
	if c.stopped() { return typed }
	results := chan Template{cap: 1}
	req := Rewrite{w.scope, typed.text, typed.parts(), c}
	select {
		w.slots <- true {
			spawn w.run_template(action, req, results)
		}
		else {
			return typed
		}
	}
	for !c.stopped() {
		select {
			rewrite := <-results {
				if c.stopped() { break }
				if rewrite.failed { call.host.emit('rewrite_errors', 1) }
				if rewrite.parts.len == 0 { return typed }
				next := call.host.said(w.scope, rewrite.parts) or {
					call.host.emit('rewrite_errors', 1)
					return typed
				}
				if typed.permits(next) { return next }
				call.host.emit('rewrite_errors', 1)
				return typed
			}
			5 * time.millisecond {
			}
		}
	}
	if c.released() { return error(released) }
	return typed
}

fn (w Worker) read_one(index int, h Host, r Read, results chan Answer) {
	defer { _ := <-w.slots }
	if r.control.stopped() { return }
	value := h.expand(r) or {
		// An expander can report cancellation by throwing. Once its
		// deadline has passed, neither a value nor an error may replace
		// the timeout already assigned to this position.
		if r.control.stopped() { return }
		if err.msg() == denied {
			results <- Answer{ index: index, result: Expansion{ unavailable: true } }
		} else {
			results <- Answer{ index: index, reason: broken, report: true }
		}
		return
	}
	if r.control.stopped() { return }
	results <- Answer{ index: index, result: value }
}

// All reads share a clock. Collect by original index so a slow
// provider can time out independently of adjacent mentions.
fn (w Worker) read_all(call Call, said Said) ![]Answer {
	c := call.control
	share := contracts.mention_share(said.reads)
	results := chan Answer{cap: 20}
	mut pending := 0
	mut answers := []Answer{len: said.reads}
	mut tools := Tools{}
	mut located := false
	for i, m in said.marks[..said.reads] {
		if !m.access.readable { continue }
		answers[i] = Answer{ index: i, reason: timeout }
		if c.stopped() { continue }
		if m.access.tools && !located {
			tools = call.host.tools_at(w.scope)!
			located = true
		}
		req := Read{
			request:    m.request
			generation: m.access.generation
			bytes:      share
			control:    c
			tools:      if m.access.tools { tools } else { Tools{} }
		}
		select {
			w.slots <- true {
				pending++
				spawn w.read_one(i, call.host, req, results)
			}
			else {
				answers[i] = Answer{ index: i, reason: broken, report: true }
			}
		}
	}
	for pending > 0 {
		if c.released() { return error(released) }
		if c.stopped() && results.len == 0 { break }
		select {
			answer := <-results {
				answers[answer.index] = answer
				pending--
			}
			5 * time.millisecond {
			}
		}
	}
	if c.released() { return error(released) }
	call.host.emit('read_errors', answers.filter(it.report).len)
	return answers
}
