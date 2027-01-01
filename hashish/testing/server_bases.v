module testing

import hashish.internal.contracts
import hashish.internal.model

pub enum BaseMode {
	recorded
	installed
}

// A checkout supplies the fingerprints of its own reviewed compiler
// inputs. A server built without a page can leave page empty. No paths,
// source text or compiler diagnostics pass into the test host.
pub struct BaseInputs {
pub:
	server string
	worker string
	page   string
}

pub type BaseReader = fn () !BaseInputs

pub struct BaseReview {
pub:
	mode     BaseMode
	changed  []string
}

fn (b BaseInputs) valid() bool {
	return model.valid_digest(b.server) && model.valid_digest(b.worker)
		&& (b.page == '' || model.valid_digest(b.page))
}

// Enter and leave with gate locked. Never hold the gate while a checkout
// reads compiler inputs. Keep a lease on the private tree and reject a
// second publisher during the read, even if the callback reenters.
fn (mut s Instance) inspect_bases() !BaseReview {
	mode := s.plan.bases
	match contracts.fixture_base_scan(s.plan.tier == 3, s.active, s.reading_bases,
		mode == .installed, s.plan.base_reader != none) {
		0 { return error(unavailable) }
		1 { return BaseReview{ mode: mode } }
		else {}
	}
	read := s.plan.base_reader or { return error(unavailable) }
	s.reading_bases = true
	s.work.add(1)
	s.gate.unlock()
	now := read() or { BaseInputs{} }
	s.gate.lock()
	s.work.done()
	s.reading_bases = false
	baseline := s.base_record or { BaseInputs{} }
	mut changed := []string{}
	match contracts.fixture_base_observe(s.active, now.valid(), s.base_record != none, now == baseline) {
		1 { s.base_record = now }
		2 {}
		3 {
			if baseline.server != now.server { changed << 'server' }
			if baseline.worker != now.worker { changed << 'worker' }
			if baseline.page != now.page { changed << 'page' }
		}
		else { return error(unavailable) }
	}
	return BaseReview{mode, changed}
}

// A restart reuses the source policy but begins a new record. A failed
// read may be retried. A changed input never replaces the original.
pub fn (h Host) record_bases() !BaseReview {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.inspect_bases()!
}
