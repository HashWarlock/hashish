module roomregistry

import hashish.internal.contracts

struct MoveVisit {
	id       int
	request  PageMoveRequest
	level    string
	form     string
	signal   PageSheetSignal
	registry i64
	offered  bool
	retry    bool
}

fn (d PageMoveDialog) visit() !MoveVisit {
	if !d.permitted() {
		d.dismiss('back') or {}
		return error(refused)
	}
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	if !s.top(d.sheet.id) || p.id == 2147483647 || s.layers.last().running != none {
		s.gate.unlock()
		return error(refused)
	}
	prev := p.reading
	p.id++
	signal := PageSheetSignal{&SheetSignalData{}}
	p.reading = signal
	layer := s.layers.last()
	visit := MoveVisit{
		id:       p.id
		request:  PageMoveRequest{ ...d.source, to: p.to }
		level:    p.level
		form:     if layer.form == 2 { 'drawer' } else { 'modal' }
		signal:   signal
		registry: p.registry
		offered:  p.offered
		retry:    layer.failed
	}
	s.gate.unlock()
	if old := prev { old.abort() }
	return visit
}

fn (d PageMoveDialog) end_read(v MoveVisit) {
	s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	if p.id == v.id { p.reading = none }
	s.gate.unlock()
}

fn (mut p MovePanel) clear_offers() {
	p.offered = false
	p.checks.clear()
	p.offers.clear()
	p.registry = 0
}

fn (d PageMoveDialog) level_read(v MoveVisit) !PageMoveLevel {
	if v.signal.aborted() { return error(refused) }
	level := d.driver.level(d.source, v.level)!
	if level.id != v.level || v.signal.aborted() { return error(refused) }
	return level
}

// Re-read the level before accepting any controls. The caller cannot
// jump to a guessed ID, enter a leaf or follow a stale parent link.
fn (d PageMoveDialog) select_move(action string, id string) ! {
	v := d.visit()!
	defer { d.end_read(v) }
	level := d.level_read(v)!
	rows := move_rows(level, d.source.subject.target, d.source.from, v.request.to, false, false)!
	mut next := ''
	for row in rows {
		if row.disabled { continue }
		if (action == 'up' && row.action == 'up') || (action == 'enter' && row.id == id && row.action == 'enter')
			|| (action == 'choose' && row.id == id && row.action in ['here', 'pick']) {
			next = row.id
		}
	}
	if next == '' || !d.permitted() { return error(refused) }
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.dialog_reply(s.top(d.sheet.id), p.id, v.id, v.signal.aborted(), false) {
		return error(refused)
	}
	entering := action != 'choose'
	if contracts.dialog_reset(entering, p.to != next, false) {
		p.clear_offers()
		p.reviewed = none
		s.layers[s.layers.len - 1].failed = false
	}
	if entering { p.level = next }
	p.to = if entering { '' } else { next }
}

pub fn (d PageMoveDialog) up() ! {
	d.select_move('up', '')!
}

pub fn (d PageMoveDialog) enter(id string) ! {
	d.select_move('enter', id)!
}

pub fn (d PageMoveDialog) choose(id string) ! {
	d.select_move('choose', id)!
}

pub fn (d PageMoveDialog) check(index int, value bool) ! {
	if !d.permitted() { return error(refused) }
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(d.sheet.id) || s.layers.last().running != none || p.reading != none
		|| (!p.committed && p.reviewed == none) || index < 0 || index >= p.checks.len {
		return error(refused)
	}
	p.checks[index] = PageMoveCheck{ ...p.checks[index], checked: value }
}

fn (d PageMoveDialog) ask(v MoveVisit) ![]PageMoveOffer {
	mut offers := []PageMoveOffer{}
	for option in d.driver.options {
		if !contracts.dialog_offer(d.workspace != none, v.request.to != '', false,
			v.request.kind in option.kinds, v.signal.aborted()) {
			continue
		}
		o := option.offer(v.request, v.signal)!
		if o.key == '' && o.run == none { continue }
		if !place_identifier(o.key) || o.run == none || !sheet_name(o.label) || o.label == '' {
			return error(refused)
		}
		offers << o
	}
	if v.signal.aborted() { return error(refused) }
	return offers
}

fn (a PageMoveRead) valid_move_read(workspace bool) bool {
	if a.state !in ['ready', 'loading', 'unavailable', 'failed'] || a.registry < 0 { return false }
	i := a.impact
	if a.state != 'ready' { return i == PageMoveImpact{} && a.needs == '' }
	if !workspace {
		return a.needs in ['', 'viewer', 'participant', 'editor', 'admin'] && i == PageMoveImpact{}
	}
	return a.needs == '' && i.items.len <= 16384 && i.people.len <= 16384 && i.choices.len <= 16384
		&& i.group_uses >= 0 && i.unseen_items >= 0 && i.unseen_people >= 0
		&& i.items.all(sheet_name(it)) && i.people.all(sheet_name(it))
		&& i.choices.all(it.count > 0 && sheet_name(it.label) && it.label != ''
			&& (it.item == '' || it.item in i.items))
}

fn (d PageMoveDialog) terminal_view() ?PageMoveView {
	s := d.sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(d.sheet.id) { return none }
	layer := s.layers.last()
	p := d.panel
	if layer.running == none && !p.committed { return none }
	return PageMoveView{
		form:          if layer.form == 2 { 'drawer' } else { 'modal' }
		state:         if layer.running != none { 'pending' } else { 'partial' }
		level:         p.level
		to:            p.to
		failed_option: p.failed
	}
}

pub fn (d PageMoveDialog) view() !PageMoveView {
	if done := d.terminal_view() {
		// A completed move can remove the old parent's access. Never
		// reconstruct stale private rows just to show a step failure.
		if done.state == 'pending' || !d.permitted() { return done }
	}
	mut v := d.visit()!
	defer { d.end_read(v) }
	for attempt in 0 .. 4 {
		// Poll before the read, then once after all external callbacks.
		// Never display a stale success or a stale refusal.
		d.panel.events.changed()
		result := d.paint(v, attempt)!
		if result.state != 'again' { return result }
		s := d.sheet.host.cmd.state
		mut p := d.panel
		s.gate.lock()
		if !s.top(d.sheet.id) || p.id != v.id {
			s.gate.unlock()
			return error(refused)
		}
		v = MoveVisit{ ...v, signal: PageSheetSignal{&SheetSignalData{}} }
		p.reading = v.signal
		s.gate.unlock()
	}
	return error(refused)
}

fn (d PageMoveDialog) paint(v MoveVisit, attempt int) !PageMoveView {
	ws := d.workspace != none
	target := d.source.subject.target
	to := v.request.to
	mut data := PageMoveRead{ state: 'choose' }
	mut rows := []PageMoveRow{}
	level := d.level_read(v) or {
		data = PageMoveRead{ state: 'unavailable' }
		PageMoveLevel{}
	}
	if level.id != '' { rows = move_rows(level, target, d.source.from, to, false, false)! }
	visible := rows.any(it.current && it.action in ['here', 'pick'] && !it.disabled)
	mut fresh := false
	mut offers := []PageMoveOffer{}
	if to != '' && visible {
		data = d.driver.read(v.request, v.signal) or { PageMoveRead{ state: 'failed' } }
		if !data.valid_move_read(ws) { data = PageMoveRead{ state: 'failed' } }
		fresh = ws && data.state == 'ready' && (!v.offered || data.registry != v.registry)
		if fresh {
			offers = d.ask(v) or {
				fresh = false
				data = PageMoveRead{ state: 'failed' }
				[]PageMoveOffer{}
			}
		}
		if !ws && data.state != 'loading' && (data.needs != '' || data.state != 'ready') {
			rows = move_rows(level, target, d.source.from, to, true, false)!
		}
	} else if to != '' {
		data = PageMoveRead{ state: 'unavailable' }
	}
	if v.signal.aborted() { return error(refused) }
	if !d.permitted() {
		d.dismiss('back') or {}
		return error(refused)
	}
	stale := d.panel.events.changed()
	mut s := d.sheet.host.cmd.state
	mut p := d.panel
	s.gate.lock()
	defer { s.gate.unlock() }
	live := s.top(d.sheet.id) && p.id == v.id
	if contracts.dialog_again(stale, true, live, attempt) { return PageMoveView{ state: 'again' } }
	if !contracts.dialog_reply(live, p.id, v.id, v.signal.aborted(), stale) {
		return error(refused)
	}
	p.reviewed = none
	if fresh {
		p.clear_offers()
		p.registry = data.registry
		p.offers = offers.clone()
		p.offered = true
		for offer in offers {
			p.checks << PageMoveCheck{offer.key, offer.label, offer.by_default}
		}
	}
	if to != '' && !rows.any(it.current && it.action in ['here', 'pick']) {
		p.to = ''
		p.clear_offers()
	}
	ready := contracts.dialog_ready(ws, p.to != '', visible, data.state == 'ready', data.state == 'ready',
		p.offered, data.needs != '', false, p.committed)
	if ready { p.reviewed = PageMoveRead{ ...data, impact: data.impact.copy() } }
	return PageMoveView{
		form:          v.form
		level:         v.level
		to:            p.to
		failed_option: p.failed
		state:         if p.committed {
			'partial'
		} else if v.retry && ready {
			'retry'
		} else {
			data.state
		}
		rows:          rows
		needs:         data.needs
		impact:        data.impact.copy()
		options:       if ready || (data.state == 'ready' && p.committed) {
			p.checks.clone()
		} else {
			[]PageMoveCheck{}
		}
		confirm:       ready
	}
}
