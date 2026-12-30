module main

import hashish.testing
import json2
import os

// Translation for the pinned browser callbacks only. Selector mapping,
// navigation and wheel bounds stay in V. No script or cookie enters V.
struct ProbeRequest {
	op     string
	target string
	value  string
	view   testing.Viewport
	x      int
	y      int
	dx     int
	dy     int
}

struct ProbeResponse {
	complete bool = true
	text     string
	errors   []string
	missing  bool
}

fn probe_request() !ProbeRequest {
	line := os.get_raw_line()
	if line.len !in 1 .. 8193 { return error('Invalid browser command') }
	return json2.decode[ProbeRequest](line)!
}

fn probe_target(selector string) !string {
	return match selector {
		'[data-probe-input]' { '#input' }
		'[data-probe-echo]' { '#echo' }
		'[data-probe-push]' { '#next' }
		'[data-probe-error]' { '#error' }
		else { return error('Unknown probe target') }
	}
}

fn probe_page(view testing.Viewport) ! {
	cases := testing.new_case_waits('pinned browser driver')
	defer { cases.end(false) }
	log := testing.new_page_errors(true, '')
	page := testing.start_browser(cases, log, view, dispatch)!
	defer { page.close() or {} }
	println(json2.encode(ProbeResponse{}))
	for {
		request := probe_request()!
		mut text := ''
		mut missing := false
		match request.op {
			'size' { page.size(request.view.width, request.view.height, request.view.phone)! }
			'open' { page.open(request.target)! }
			'click' {
				page.click(probe_target(request.target)!)!
				if request.target == '[data-probe-error]' { page.ready('#reported')! }
			}
			'text' { text = page.text(probe_target(request.target)!)! }
			'type' { page.type_text(probe_target(request.target)!, request.value)! }
			'history' { text = json2.encode(page.history()!) }
			'wheel' { page.wheel(request.x, request.y, request.dx, request.dy)! }
			'forward', 'back', 'reload' {
				page.navigate(request.op) or {
					if err.msg() != 'no history entry' { return err }
					missing = true
				}
			}
			'screenshot' { page.screenshot()! }
			'close' { page.close()! }
			else { return error('Unknown probe operation') }
		}
		println(json2.encode(ProbeResponse{ text: text, errors: log.errors(), missing: missing }))
		if request.op == 'close' { return }
	}
}

fn run_probes() ! {
	for {
		request := probe_request()!
		if request.op == 'end' { return }
		if request.op != 'start' { return error('A browser is required') }
		probe_page(request.view)!
	}
}
