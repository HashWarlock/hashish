module main

import hashish
import json2

fn team(name string) json2.Any {
	return {
		'owners': json2.Any({
			'billing': json2.Any(name)
		})
	}
}

// A registry selects an owner. The release decision also follows the
// open findings and approval count. No intermediate decision is published.
fn release(inputs []json2.Any) !json2.Any {
	owners := inputs[0].as_map()['keyed']!.as_array()
	if owners.len == 0 { return error('No billing owner') }
	owner := owners[0].as_array()[1].as_map()['value']!.str()
	status := if inputs[1].int() == 0 && inputs[2].int() > 0 { 'Ship' } else { 'Hold' }
	return 'Billing  |  ${owner}  |  ${status}'
}

fn main() {
	state := hashish.new_vroom_state()
	defer { state.close() or {} }
	owners := state.registry('product.owners')!
	owners.contribute('platform', '', 1, team('Platform'))!
	primary := owners.contribute('billing', '', 1, team('Billing team'))!
	owners.serve_index('catalog', 1, 'owners', '', '')!

	open := state.writable(1)!
	approved := state.writable(0)!
	card := state.derive([owners.view(1)!, open.signal(), approved.signal()], release)!
	watch := card.observe(fn (event string, value json2.Any) ! {
		if event == 'value' { println(value.str()) }
	})!
	println(watch.initial.str())
	primary.remove()!
	state.commit([open.write(0), approved.write(1)])!
	watch.dispose()
	open.set(1)!
}
