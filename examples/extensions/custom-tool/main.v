module main

import sdk.extension

struct Ticket {
	priority i64 @[required]
}

struct Score {
	urgent bool
}

fn score(ticket Ticket) !Score {
	if ticket.priority < 1 || ticket.priority > 5 {
		return error('Priority must be between 1 and 5')
	}
	return Score{ urgent: ticket.priority >= 4 }
}

fn main() {
	extension.serve[Ticket, Score](.tool, 'ext.score', score) or { exit(1) }
}
