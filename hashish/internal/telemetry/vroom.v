module telemetry

import hashish.internal.model { valid_principal }
import json2

// Each terminal action contributes one duration to the signed-in subject's
// distribution. Nearest rank includes slow outliers and needs no extension.
// Never group by session IDs, catalog targets, inputs, or agent-supplied names.
pub fn vroom_metrics(root string, user string) !json2.Any {
	if !valid_principal(user) { return error('Signed-in Vroom principal required') }
	mut db, source, args := audit_snapshot(root, user, '')!
	defer { db.close() }
	sql := "WITH completed AS (
		SELECT action, outcome, duration_ms,
			ROW_NUMBER() OVER (PARTITION BY action ORDER BY duration_ms) AS position,
			COUNT(*) OVER (PARTITION BY action) AS n" + source + "
		AND action IN ('vroom.create','vroom.rename','vroom.message','vroom.pin','vroom.unpin',
			'vroom.reset','vroom.compact','vroom.plan_summary','vroom.pressure','vroom.auto_compact','vroom.review_overflow','vroom.resume_overflow','vroom.draft_summary','vroom.summary_inference','vroom.summary_retry','vroom.cancel_summary','vroom.tasks','vroom.fork','vroom.archive','vroom.restore','vroom.read','vroom.watch','vroom.entries','vroom.export','vroom.link','vroom.route','vroom.search','vroom.history',
			'vroom.files','vroom.file','vroom.put_file','vroom.move_file','vroom.remove_file','vroom.checkout',
			'vroom.edit_file','vroom.comment_file','vroom.set_provider','vroom.set_compaction','vroom.provider_setting','vroom.tool_search','vroom.tool_setting','vroom.clear_tools','map.vroom.seen','map.vroom.upload',
			'vroom.supervise','vroom.worker','vroom.view','vroom.scan','vroom.reconcile','vroom.submit','vroom.run','vroom.generate','vroom.schedule','vroom.release','vroom.inference','vroom.tool_call','vroom.tool_discovery','vroom.tool_load','vroom.poll','vroom.cancel_deferred','vroom.preview','vroom.first_delta','vroom.first_preview','vroom.abort','vroom.context','vroom.list','vroom.handoff','vroom.resolve')
		AND outcome != 'started')
		SELECT action, COUNT(*), SUM(outcome='success'), SUM(outcome='failure'), SUM(outcome='denied'),
			SUM(duration_ms), MIN(duration_ms), MAX(duration_ms),
			MAX(CASE WHEN position = (n*50+99)/100 THEN duration_ms END),
			MAX(CASE WHEN position = (n*95+99)/100 THEN duration_ms END),
			MAX(CASE WHEN position = (n*99+99)/100 THEN duration_ms END)
		FROM completed GROUP BY action ORDER BY action"
	mut results := []json2.Any{}
	for row in db.query(sql, args)! {
		mut measurement := { 'action': json2.Any(row[0]) }
		for i, key in ['completed','success','failure','denied','durationSumMs','minMs','maxMs','p50Ms','p95Ms','p99Ms'] {
			measurement[key] = row[i+1].i64()
		}
		results << json2.Any(measurement)
	}
	return results
}
