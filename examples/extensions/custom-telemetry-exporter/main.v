module main

import sdk.extension

// Read only the aggregate counters used in the report.
struct Summary {
	completed i64 @[required]
	denied    i64 @[required]
}

struct Metrics {
	summary Summary @[required]
}

struct Snapshot {
	metrics Metrics @[required]
}

struct Report {
	text string
}

fn summarize(snapshot Snapshot) !Report {
	totals := snapshot.metrics.summary
	if totals.denied < 0 || totals.denied > totals.completed {
		return error('Inconsistent telemetry counters')
	}
	return Report{ text: 'completed=${totals.completed} denied=${totals.denied}' }
}

fn main() {
	extension.serve[Snapshot, Report](.exporter, 'ext.summary', summarize) or { exit(1) }
}
