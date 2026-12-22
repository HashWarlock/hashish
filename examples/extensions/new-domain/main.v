module main

import routing
import sdk.extension

struct Ticket {
	urgent bool @[required]
}

struct Assignment {
	queue string
}

fn route(ticket Ticket) !Assignment {
	queue := match routing.select_queue(ticket.urgent) {
		routing.expedite { 'expedite' }
		routing.standard { 'standard' }
		else { return error('Unknown routing decision') }
	}
	return Assignment{ queue: queue }
}

fn main() {
	extension.serve[Ticket, Assignment](.tool, 'ext.routing', route) or { exit(1) }
}
