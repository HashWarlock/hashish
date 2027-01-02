module roomregistry

import hashish.internal.contracts

struct MoveSubmission {
	request  PageMoveRequest
	signal   PageSheetSignal
	review   bool
	offers   []PageMoveOffer
	selected []PageMoveCheck
}

// Recheck the actual report the user saw. A rename, different access
// loss, new option set or other change requires another confirmation.
fn (d PageMoveDialog) submission() !MoveSubmission {
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	if !s.top(d.sheet.id) || s.layers.last().running != none || p.committed || p.reading != none
		|| p.reviewed == none || p.id == 2147483647 {
		s.gate.unlock()
		return error(refused)
	}
	before := p.reviewed or {
		s.gate.unlock()
		return error(refused)
	}
	next := p.id + 1
	checks := p.checks.clone()
	to := p.to
	s.gate.unlock()
	current := d.view()!
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(d.sheet.id) { return error(refused) }
	signal := PageSheetSignal{&SheetSignalData{}}
	review := MoveSubmission{ request: d.source, signal: signal, review: true }
	now := p.reviewed or { return review }
	if !contracts.dialog_submit(current.confirm, now == before && p.checks == checks,
		p.id == next && p.to == to && p.reading == none, s.layers.last().running != none,
		p.committed) {
		if p.id == next { p.reviewed = none }
		return review
	}
	s.layers[s.layers.len - 1].running = signal
	s.layers[s.layers.len - 1].failed = false
	p.reviewed = none
	return MoveSubmission{PageMoveRequest{ ...d.source, to: to }, signal, false, p.offers.clone(), checks}
}

// Each independent call owns its cancellation binding. A late success
// cannot run further options after Back or after the page has retired.
fn (d PageMoveDialog) follow() ?PageSheetSignal {
	mut s := d.sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(d.sheet.id) { return none }
	mut p := d.panel
	p.committed = true
	signal := PageSheetSignal{&SheetSignalData{}}
	s.layers[s.layers.len - 1].running = signal
	return signal
}

fn (d PageMoveDialog) settle(moved bool, failed string) PageMoveOutcome {
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	mode := contracts.dialog_finish(s.top(d.sheet.id), moved, failed != '')
	if mode == 0 {
		s.gate.unlock()
		return PageMoveOutcome{ step: 'dropped' }
	}
	p.committed = moved
	p.failed = failed
	if mode == 3 { p.clear_offers() }
	to := p.to
	mut row := &s.layers[s.layers.len - 1]
	row.running = none
	row.failed = mode == 1 || mode == 2
	release := row.release
	if mode == 3 { s.layers.delete_last() }
	s.gate.unlock()
	if mode == 3 {
		if end := release { end() }
	}
	return PageMoveOutcome{['dropped', 'retry', 'partial', 'moved'][mode], to, failed}
}

pub fn (d PageMoveDialog) confirm() !PageMoveOutcome {
	job := d.submission()!
	if job.review { return PageMoveOutcome{ step: 'review' } }
	if job.signal.aborted() { return PageMoveOutcome{ step: 'dropped' } }
	d.driver.write(job.request, job.signal) or {
		if !d.permitted() { d.dismiss('back') or {} }
		return d.settle(false, '')
	}
	for i, offer in job.offers {
		if !contracts.dialog_step(true, job.selected[i].checked, d.sheet.active(), false) {
			continue
		}
		signal := d.follow() or { return PageMoveOutcome{ step: 'dropped' } }
		if signal.aborted() { return PageMoveOutcome{ step: 'dropped' } }
		run := offer.run or { return d.settle(true, offer.key) }
		run(job.request, signal) or { return d.settle(true, offer.key) }
	}
	return d.settle(true, '')
}
