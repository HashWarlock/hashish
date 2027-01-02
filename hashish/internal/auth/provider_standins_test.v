module auth

// Private pipe for Pi's page stand-ins. The provider is synthetic and
// sees only its own calls. All decisions and markup come from Vroom.
import hashish.internal.model
import json2
import os
import time

struct StandReply {
	step     ProviderStep
	rejected bool
}

struct StandRequest {
	action ProviderAction @[required]
	answer chan StandReply
}

struct StandInput {
	others []ProviderForm
	index  int
	op     string
	form   ProviderForm
	event  ProviderEvent
	id     string
	serial i64
	value  StandReply
	method string
}

struct StandOutput {
	watchers []int
	frame    ProviderFrame
	cancel   string
	id       string
	serial   i64
	method   string
	option   string
	question string
	value    string
}

fn (c StandInput) ready(page ProviderPage) !ProviderFrame {
	for _ in 0 .. 1000 {
		mut s := page.state.host.state
		s.gate.lock()
		busy := if e := s.entries[c.id] { e.page.pending } else { false }
		s.gate.unlock()
		if !busy { return page.exchange(ProviderEvent{ op: 'status' })! }
		time.sleep(time.millisecond)
	}
	return error('fixture provider timeout')
}

fn stand_call(call StandRequest) StandOutput {
	a := call.action
	return StandOutput{
		id:       a.attempt
		serial:   a.serial
		method:   a.method
		option:   a.option
		question: a.question
		value:    a.value.bytestr()
	}
}

fn run_provider_stand_in(c StandInput) ! {
	host := sign_ins('local', model.sha('synthetic'), fn (_ string, _ string, _ string, _ string, _ string) i64 {
		return 1
	})!
	defer { host.close() }
	requests := chan StandRequest{cap: 4}
	page := host.provider_page(c.form, fn [requests] (action ProviderAction) !ProviderStep {
		channel := chan StandReply{cap: 1}
		requests <- StandRequest{action, channel}
		select {
			reply := <-channel {
				if reply.rejected { return error('rejected') }
				return reply.step
			}
			_ := <-action.stopped {
				return error('cancelled')
			}
			15000 * time.millisecond {
				return error('fixture timeout')
			}
		}
		return error('fixture stopped')
	})!
	mut views := [page]
	for form in c.others {
		views << host.provider_page(form, page.state.handler)!
	}
	defer {
		for view in views { view.close() }
	}
	mut signals := map[string]ProviderSignal{}
	mut held := []StandRequest{}
	mut delivered := false
	if c.method != '' {
		// A resumed synthetic question belongs to the same host. Seed
		// it by dispatching the trusted method before mounting the view.
		mut state := page.state
		mut s := host.state
		s.gate.lock()
		state.begin(mut s, c.method, '') or {
			s.gate.unlock()
			return err
		}
		s.gate.unlock()
		call := <-requests
		call.answer <- c.value
		held << call
		signals[call.action.attempt] = call.action.signal()
		delivered = true
		start := StandInput{ id: call.action.attempt }
		start.ready(page)!
	}
	println(json2.encode(StandOutput{ id: host.state.current }))
	for {
		raw := os.get_raw_line()
		if raw == '' { return }
		q := json2.decode[StandInput](raw, strict: true)!
		if q.op == 'close' { return }
		mut response := StandOutput{}
		if q.op == 'signal' {
			signal := signals[q.id] or { return error('unknown status source') }
			mut watchers := []int{}
			for i, view in views {
				if view.observes(signal) { watchers << i }
			}
			response = StandOutput{ watchers: watchers }
		} else if q.op == 'event' {
			old := host.state.current
			frame := if q.event.op == 'leave' {
				// Same lifetime as the authenticated HTTP exit route.
				views[q.index].close()
				ProviderFrame{}
			} else {
				views[q.index].exchange(q.event) or { return error('unexpected form event ' + q.event.op) }
			}
			id := host.state.current
			if old != '' && old != id {
				assert held.len > 0 && held.last().action.stopped.closed
				response = StandOutput{ cancel: old }
				held.clear()
			}
			mut s := host.state
			s.gate.lock()
			new_call := if entry := s.entries[id] {
				entry.page.pending && (held.len == 0 || entry.page.serial != held.last().action.serial)
			} else {
				false
			}
			s.gate.unlock()
			if new_call {
				call := <-requests
				assert id == call.action.attempt
				held << call
				signals[id] = call.action.signal()
				delivered = false
				invocation := stand_call(call)
				response = StandOutput{ ...invocation, cancel: response.cancel }
			}
			response = StandOutput{ ...response, frame: frame }
		} else if q.id != '' && q.id == host.state.current && held.len > 0 && q.serial == held.last().action.serial {
			call := held.last()
			match q.op {
				'finish' {
					host.finish(q.id, '{"standin":true}'.bytes())!
					if !delivered { call.answer <- StandReply{} }
				}
				'notice' { call.action.notice(q.value.step.notice)! }
				'reply' {
					assert !delivered
					delivered = true
					call.answer <- q.value
				}
				else { return error('unknown provider operation') }
			}
			response = StandOutput{ frame: q.ready(page)! }
		}
		println(json2.encode(response))
	}
}

fn test_provider_page_stand_ins() ! {
	if os.getenv('HASHISH_PROVIDER_STAND_IN') != '1' { return }
	for {
		line := os.get_raw_line()
		if line == '' { break }
		c := json2.decode[StandInput](line, strict: true)!
		assert c.op == 'open'
		run_provider_stand_in(c)!
	}
}
