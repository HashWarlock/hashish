module mcpclient

fn attempt_gate(mut gate TryGate, results chan bool) {
	results <- gate.enter()
}

fn test_only_one_caller_can_hold_a_gate_and_it_can_be_reused() {
	mut gate := &TryGate{}
	mut copy := gate
	mut other := &TryGate{}
	assert gate.enter()
	assert !copy.enter()
	assert other.enter()
	other.leave()
	assert !gate.enter()
	gate.leave()
	// No contender releases until all have tried. Every loser must
	// finish while the winner still holds the shared gate.
	results := chan bool{cap: 8}
	for _ in 0 .. 8 {
		spawn attempt_gate(mut gate, results)
	}
	mut acquired := 0
	for _ in 0 .. 8 {
		if <-results { acquired++ }
	}
	assert acquired == 1
	assert !copy.enter()
	copy.leave()
	assert gate.enter()
	gate.leave()
}
