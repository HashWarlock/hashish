module engine

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.telemetry
import hashish.internal.durable
import hashish.internal.model { Graph, digest, encode, field, str_field }
import hashish.internal.roommigration
import hashish.internal.roomplugins
import hashish.internal.roomsearch
import hashish.internal.storage
import hashish.internal.schema { schema_integer }
import hashish.internal.vroom
import json2
import os
import rand
import strconv
import time

pub fn vroom_command(root string, policy string, args []string) !json2.Any {
	if args.len == 0 || !contracts.vroom_command(args[0], args.len) {
		return error('Expected a Vroom subcommand')
	}
	mut input := map[string]json2.Any{}
	mut tool := 'vroom.read'
	mut path := ''
	match args[0] {
		'start', 'status', 'stop', 'restart', 'server', 'apply', 'config' {
			return service_command(root, policy, args[0])!
		}
		'backup', 'restore' {
			return harness_host(policy).call(root, Operation{
				action: 'vroom.' + args[0]
				request: { 'folder': json2.Any(args[1]), 'name': args[2] }
			})!
		}
		'migrate', 'inspect-install' {
			if policy != '' || (args.len == 3 && args[2] != 'apply') {
				return error('Use a local installation name and an optional apply argument. Omit --policy.')
			}
			return roommigration.command(root, args[1], args[0] == 'inspect-install', args.len == 3)!
		}
		'follow' {
			follow_room(root, policy, args) or {
				return error('Vroom follow stopped. Check access, revision and streams.')
			}
			return json2.Any(json2.null)
		}
		'link' {
			serve_room_link(root, policy, args[1], args[2]) or {
				return error('Vroom link closed. Check access, protocol and revision.')
			}
			return json2.Any(json2.null)
		}
		'task-store' {
			if policy != '' { return error('Local task sessions require private filesystem access. Omit --policy.') }
			store := durable.open_task_session(root, args[2], args[1], args[3], durable.review_tools()) or {
				return error('Cannot open task session. Check the directory, owner, writer and records.')
			}
			serve_persistent_store(store)!
			return json2.Any(json2.null)
		}
		'chord-store' {
			if policy != '' { return error('Local Chord sessions require filesystem access. Omit --policy.') }
			if args[1] == 'import' {
				return import_store_stream(root, args[2], args[3]) or {
					return error('Cannot import Durable Chord archive. Check the archive, owner and unused store name.')
				}
			}
			store := durable.open_chord_store(root, args[2], args[1], args[3]) or {
				return error('Cannot open Durable Chord store. Check mode, directory, owner and history.')
			}
			serve_persistent_store(store)!
			return json2.Any(json2.null)
		}
		'sqlite-store' {
			if policy != '' { return error('Local SQLite sessions require filesystem access. Omit --policy.') }
			serve_pi_store(root, args)!
			return json2.Any(json2.null)
		}
		'live-store' {
			if policy != '' { return error('Local Durable journals require filesystem access. Omit --policy.') }
			serve_live_store(root, args[2], args[1])!
			return json2.Any(json2.null)
		}
		'memory-store', 'stage-store' {
			if policy != '' { return error('Durable store operations are offline. Omit --policy.') }
			start_memory_store(root, args)!
			return json2.Any(json2.null)
		}
		'query-store', 'commit-store' {
			if policy != '' { return error('Durable store operations are offline. Omit --policy.') }
			if !args[2].ends_with('.json') { return error('Expected a local JSON request') }
			request := storage.read_local_bounded(root, args[2], durable.jsonl_request_bytes) or {
				return error('Cannot read local Durable request')
			}
			source := storage.read_jsonl_store(root, args[1])!
			if args[0] == 'commit-store' {
				plan := durable.plan_jsonl_commit(source, request)!
				plan.verify_complete()!
				storage.publish_jsonl_commit(root, args[1], args[3], source, plan.files)!
				return json2.Any({
					'copied': json2.Any(true)
					'previousSequence': plan.previous
					'lastSequence': plan.previous + plan.stored
					'stored': plan.stored
					'receipts': json2.Any(plan.receipts)
				})
			}
			query := durable.parse_jsonl_request(request)!
			recovered := durable.recover_jsonl(source)!
			reader := recovered.reader()
			return json2.Any({
				'result': reader.query(query)!
			})
		}
		'inspect-store', 'recover-store' {
			if policy != '' { return error('Durable recovery is offline. Omit --policy.') }
			source := storage.read_jsonl_store(root, args[1])!
			recovered := durable.recover_jsonl(source)!
			if args[0] == 'inspect-store' { return recovered.report }
			// Reopen in memory before publication. A recovery that would
			// discard more on its next pass is not safe to copy out.
			reopened := durable.recover_jsonl(recovered.files)!
			if reopened.files != recovered.files {
				return error('Durable recovery did not converge')
			}
			storage.publish_jsonl_store(root, args[2], recovered.files)!
			mut report := recovered.report.as_map().clone()
			report['copied'] = true
			return report
		}
		'inspect-export' {
			if policy != '' { return error('Export inspection is offline. Omit --policy.') }
			return durable.inspect_transcript(storage.read_transcript(root, args[1])!)!
		}
		'export' {
			raw := args[2]
			if raw.len !in 1 .. 11 || !raw.bytes().all(it.is_digit()) {
				return error('Expected a positive Vroom revision')
			}
			// Parse wide first. V clamps overflowing 32-bit input to the nearest bound.
			revision := strconv.parse_int(raw, 10, 64)!
			if revision < 1 || revision > 2147483647 {
				return error('Expected a positive Vroom revision')
			}
			input['id'] = args[1]
			input['exportRevision'] = int(revision)
		}
		'plugin-sources' {
			if policy != '' { return error('Installed sources use their own declarations. Omit --policy.') }
			if args.len == 4 && args[2] != 'follow' { return error('Expected follow and a review digest') }
			return roomplugins.installed_report(root, args[1], args[3] or { '' }, args.len == 4)!
		}
		'plugin-scan', 'plugin-watch' {
			if policy != '' { return error('Local plugin scans use a plan file. Omit --policy.') }
			return roomplugins.local_report(root, args[1..], args[0] == 'plugin-watch')!
		}
		'plugin-plan' {
			if policy != '' { return error('Plugin previews use a plan file. Omit --policy.') }
			if args.len == 2 && args[1] == '' { return error('Expected a plugin plan path') }
			return roomplugins.report(root, args[1] or { '' })!
		}
		'supervise' {
			mode := contracts.runner_option(args.len, args[2] or { '' })
			if mode == 0 { return error('Expected recover after the worker idle interval') }
			serve_supervisor(root, policy, args[1] or { '300' }, mode == 2)!
			return json2.Any(json2.null)
		}
		'worker', 'drain' {
			if args.len == 1 { return vroom_worker(root, policy, args[0] == 'worker')! }
			serve_room_worker(root, policy, args[1], args[2] or { '300' })!
			return json2.Any(json2.null)
		}
		'stats' { tool = 'vroom.stats' }
		'telemetry' {
			tool = 'vroom.stats'
			input['telemetry'] = true
			if args.len == 2 {
				if args[1].len !in 1 .. 17 || !args[1].bytes().all(it.is_digit()) {
					return error('Expected Unix milliseconds')
				}
				input['beforeMs'] = strconv.parse_int(args[1], 10, 64)!
			}
		}
		'handoff' {
			tool = 'vroom.handoff'
			path = args[1]
		}
		'generate' {
			tool = 'vroom.generate'
			path = args[1]
		}
		'create' {
			tool = 'vroom.write'
			input['action'] = 'create'
			input['title'] = args[1]
			input['id'] = rand.uuid_v4()
			input['requestId'] = rand.uuid_v4()
			input['revision'] = 0
		}
		'write' {
			tool = 'vroom.write'
			path = args[1]
		}
		'tui' { return error('Use the interactive terminal reader') }
		'terminal' {
			if args.len == 2 {
				if args[1] == '' { return error('Expected a Vroom ID') }
				input['id'] = args[1]
				input['entries'] = json2.Any({'limit': json2.Any(20)})
			}
		}
		'show' { input['id'] = args[1] }
		'tools' {
			input['id'] = args[1]
			input['toolSetting'] = true
		}
		'tasks' {
			input['id'] = args[1]
			input['taskGraph'] = true
		}
		'entries' {
			if args[1] == '' { return error('Expected a Vroom entries request path') }
			path = args[1]
		}
		'files', 'file', 'checkout' {
			input['id'] = args[1]
			single := args[0] == 'file'
			if single { input['path'] = args[2] } else { input['files'] = true }
			if args.len == (if single { 4 } else { 3 }) {
				n := args.last()
				if n.len == 0 || n.len > 10 || !n.bytes().all(it.is_digit()) {
					return error('Expected a positive Vroom revision')
				}
				input['revision'] = int(strconv.parse_int(n, 10, 32)!)
			}
		}
		'search' { input['query'] = args[1] }
		'history' {
			input['id'] = args[1]
			input['query'] = args[2]
			if args.len == 4 {
				if args[3] == '' || !args[3].bytes().all(it.is_digit()) {
					return error('Expected a positive revision for the exclusive history bound')
				}
				input['before'] = int(strconv.parse_int(args[3], 10, 32)!)
			}
		}
		'run' {
			tool = 'vroom.run'
			input['id'] = args[1]
			input['taskId'] = args[2]
		}
		'plan-summary' {
			tool = 'vroom.context'
			input['id'] = args[1]
			for i, key in ['revision','keepRecentTokens'] {
				value := args[i+2]
				if value.len !in 1 .. 11 || !value.bytes().all(it.is_digit()) {
					return error('Expected revision and recent token count')
				}
				input[key] = int(strconv.parse_int(value,10,32)!)
			}
		}
		'watch', 'context' {
			if args[0] == 'context' { tool = 'vroom.context' }
			if args.len == 2 {
				if !args[1].ends_with('.json') { return error('Expected a local JSON request') }
				path = args[1]
			} else {
				input['id'] = args[1]
				if args[2].len == 0 || !args[2].bytes().all(it.is_digit()) {
					return error('Expected a nonnegative revision')
				}
				revision := strconv.parse_int(args[2], 10, 32)!
				key := if args[0] == 'context' { 'revision' } else { 'since' }
				input[key] = int(revision)
			}
		}
		else {}
	}
	mut host := harness_host(policy)
	if tool == 'vroom.handoff' && os.getenv('HASHISH_MAP_PORTFOLIO') != '' {
		session := map_session(root, host, os.getenv('HASHISH_MAP_PORTFOLIO'))!
		host = session.portfolio_host(session.sources[0].host)
	}
	return host.call(root, Operation{
		action: if args[0] == 'checkout' { 'vroom.checkout' } else { 'vroom.cli' }
		path: path
		request: {
			'tool': json2.Any(tool)
			'args': input
		}
	})!
}

fn (h Harness) vroom_tool(host Host, tool string, args map[string]json2.Any) !json2.Any {
	skills := h.map_skills(host.actor, false)
	if tool !in skills || host.user == '' { return error('Vroom access denied') }
	// Only stable, schema-checked action labels enter metrics.
	action := if tool == 'vroom.write' { 'vroom.' + str_field(args, 'action') }
		else if tool == 'vroom.generate' && 'overflowTaskId' in field(args, 'autoCompact').as_map() { 'vroom.resume_overflow' }
		else if tool == 'vroom.context' && 'overflowTaskId' in args { 'vroom.review_overflow' }
		else if tool == 'vroom.generate' && 'autoCompact' in args { 'vroom.auto_compact' }
		else if tool == 'vroom.generate' && ('waitForRelease' in args || 'wakeAt' in args) { 'vroom.schedule' }
		else if tool == 'vroom.context' && 'provider' in args { 'vroom.pressure' }
		else if tool == 'vroom.context' && 'keepRecentTokens' in args { 'vroom.plan_summary' }
		else if tool == 'vroom.read' && 'exportRevision' in args { 'vroom.export' }
		else if tool == 'vroom.read' && 'toolSetting' in args { 'vroom.tool_setting' }
		else if tool == 'vroom.read' && 'providerSetting' in args { 'vroom.provider_setting' }
		else if tool == 'vroom.read' && 'taskGraph' in args { 'vroom.tasks' }
		else if tool == 'vroom.read' && 'entries' in args { 'vroom.entries' }
		else if tool == 'vroom.read' && 'files' in args { 'vroom.files' }
		else if tool == 'vroom.read' && 'path' in args { 'vroom.file' }
		else if tool == 'vroom.read' && 'query' in args && 'id' in args { 'vroom.history' }
		else if tool == 'vroom.read' && 'query' in args { 'vroom.search' }
		else if tool == 'vroom.read' && 'since' in args { 'vroom.watch' }
		else if tool == 'vroom.read' && args.len == 0 { 'vroom.list' }
		else { tool }
	span := host.trace.start(host.actor, action, '')!
	result := h.vroom_request(host, tool, args, skills) or {
		span.finish('failure')!
		return err
	}
	span.finish('success')!
	return result
}

fn (h Harness) vroom_request(host Host, tool string, args map[string]json2.Any, skills map[string]string) !json2.Any {
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	id := str_field(args, 'id')
	match tool {
		'vroom.stats' {
			if args.len > 0 {
				now := time.now().unix_milli()
				if field(args, 'telemetry') != json2.Any(true) || args.keys().any(it !in ['telemetry', 'beforeMs']) {
					return error('Expected Vroom telemetry request')
				}
				cutoff := args['beforeMs'] or { json2.Any(now - now % telemetry.ingest_interval_ms) }
				before_ms, problem := schema_integer(cutoff)
				if problem != 0 { return error('Expected Unix milliseconds') }
				batch := telemetry.phase_batch(h.root, host.user, before_ms, now)!
				h.recheck_room_permission(host, 'vroom.stats')!
				return batch
			}
			mut report := durable.usage_report(h.root, product, host.user)!
			report['product'] = product
			report['storage'] = chord.metrics(h.root, product)!
			report['operations'] = telemetry.vroom_metrics(h.root, host.user)!
			report['phases'] = telemetry.phase_metrics(h.root, host.user)!
			report['streams'] = telemetry.stream_metrics(h.root, host.user)!
			h.recheck_room_permission(host, 'vroom.stats')!
			return report
		}
		'vroom.read' {
			if args.len == 0 {
				return { 'vrooms': json2.Any(durable.list(h.root, product)!) }
			}
			if 'toolSetting' in args {
				if args.len != 2 || id == '' || field(args, 'toolSetting') != json2.Any(true) {
					return error('Expected a room and tool setting request')
				}
				at, tools := h.tool_setting(host, skills, id, 0)!
				h.recheck_tool_access(host)!
				mut setting := {'id': json2.Any(id), 'revision': at, 'tools': tools}
				providers := h.model_providers(host.actor)
				if providers.any('allowToolSearch' in it.as_map()) {
					catalog := h.discovery_catalog(host.actor)
					if catalog.tools.len > 0 { setting['toolSearch'] = catalog.review(tools) }
				}
				if tools.len > 0 && providers.any('maxToolCalls' in it.as_map()) {
					setting['catalogReads'] = tools.filter(h.can_offer_read(host.actor,
						str_field(it.as_map(), 'name'))).map(field(it.as_map(), 'name'))
				}
				return setting
			}
			if 'providerSetting' in args {
				if args.keys().any(it !in ['id','providerSetting','query']) || id == ''
					|| field(args, 'providerSetting') != json2.Any(true)
					|| 'vroom.generate' !in skills {
					return error('Expected a room and model setting access')
				}
				return h.provider_menu(host, id, args)!
			}
			if 'exportRevision' in args {
				if args.len != 2 || id == '' { return error('Expected a room and export revision') }
				point, problem := schema_integer(field(args, 'exportRevision'))
				if problem != 0 || point < 1 || point > 2147483647 {
					return error('Expected a positive Vroom revision')
				}
				result := durable.export_transcript(h.root, product, id, int(point))!
				h.recheck_room_read(host)!
				return result
			}
			if 'taskGraph' in args {
				if args.len != 2 || id == '' || field(args, 'taskGraph') != json2.Any(true) {
					return error('Expected a room ID and a task graph request')
				}
				graph := durable.room_task_graph(h.root, product, id)!
				h.recheck_room_read(host)!
				return graph
			}
			if 'entries' in args {
				if args.len != 2 || id == '' || field(args, 'entries') !is map[string]json2.Any {
					return error('Expected a room ID and an entries query')
				}
				page := durable.transcript_page(h.root, product, id, field(args, 'entries').as_map())!
				h.recheck_room_read(host)!
				return page
			}
			if 'files' in args || 'path' in args || 'revision' in args {
				return h.room_files(host, args)!
			}
			if !contracts.search_shape('query' in args, id != '', 'before' in args, 'since' in args) {
				return error('History requires a room and query. Search and watch cannot be combined.')
			}
			if 'query' in args {
				limit := if 'limit' in args { field(args, 'limit').int() } else if id != '' { 20 } else { 36 }
				before := if 'before' in args { field(args, 'before').int() } else { 0 }
				page := roomsearch.search(h.root, product, str_field(args, 'query'), id, before, limit)!
				// Initial scans can outlive a session or a policy. Recheck both
				// before releasing any excerpts, including hit counts.
				h.recheck_room_read(host)!
				return page
			}
			if id == '' { return error('Missing room ID') }
			if 'since' in args {
				since := field(args, 'since').int()
				limit := if 'limit' in args { field(args, 'limit').int() } else { 100 }
				entries := durable.watch(h.root, product, id, since, limit)!
				return {
					'id': json2.Any(id)
					'product': product
					'since': since
					'entries': entries
				}
			}
			if 'limit' in args { return error('Replay limit requires a starting revision') }
			if 'vroom.generate' in skills {
				return h.room_with_provider(host, id, false)!
			}
			return durable.read(h.root, product, id)!
		}
		'vroom.context' {
			if 'overflowTaskId' in args { return h.overflow_review(host, skills, args)! }
			if args.keys().any(it in ['provider', 'prompt', 'modelId', 'thinkingLevel', 'runThinkingLevel']) {
				return h.preview_pressure(host, skills, args)!
			}
			if 'keepRecentTokens' in args {
				if args.len != 3 { return error('Summary planning does not accept a packet byte budget') }
				plan := durable.summary_plan(h.root, product, id, field(args, 'revision').int(),
					field(args, 'keepRecentTokens').int())!
				h.recheck_summary_access(host, false)!
				mut preview := plan.as_map().clone()
				if durable.can_draft_plan(preview) {
					offers := h.summary_providers(host, skills)
					if offers.len > 0 { preview['draftProviders'] = offers }
				}
				return preview
			}
			budget := if 'budgetBytes' in args { field(args, 'budgetBytes').int() } else { 32768 }
			room := durable.read_context(h.root, product, id, budget)!.as_map()
			if field(room, 'revision').int() != field(args, 'revision').int() {
				return error('Vroom revision changed')
			}
			if 'attachments' in args || 'includeTools' in args {
				if 'attachments' in args { h.require_attachment_access(host, skills, false)! }
				revision := field(room, 'revision').int()
				view := h.context_with_sources(host, room, revision, args, budget)!
				if 'includeTools' in args {
					h.recheck_tool_access(host)!
				} else {
					h.recheck_attachment_access(host, false)!
				}
				return view
			}
			return vroom.packet(h.view(host.actor, Graph{})!, room, budget)!
		}
		'vroom.handoff' {
			return h.handoff(host, args) or { return error('Handoff unavailable. Check references, permissions and revision.') }
		}
		'vroom.generate' { return h.queue_generation(host, args)! }
		'vroom.write' {
			action := str_field(args, 'action')
			if action in ['draft_summary', 'cancel_summary'] { return h.draft_summary(host, skills, args)! }
			if 'allowDraftRetry' in args { return error('Unexpected draft retry consent') }
			if action in ['tool_search', 'clear_tools'] { return h.edit_tool_setting(host, skills, args)! }
			if action == 'set_compaction' {
				return h.save_compaction(host, args, skills)!
			}
			if action == 'set_provider' {
				return h.save_room_provider(host, args, skills)!
			}
			if action == 'compact' {
				if 'vroom.context' !in skills { return error('Vroom context access required') }
				return durable.compact(h.root, product, actor, args, fn [h, host] () ! {
					h.recheck_summary_access(host, true)!
				})!
			}
			if action in ['pin', 'submit'] {
				vroom.validate_target(h.graph, args)!
			}
			if action == 'submit' {
				if 'vroom.run' !in skills { return error('Vroom execution denied') }
				mut submission := args.clone()
				submission['skill'] = skills['context.build']
				return durable.submit(h.root, product, actor, submission)!
			}
			if action == 'release' {
				if 'vroom.generate' !in skills || 'vroom.run' !in skills { return error('Generation access denied') }
				return durable.release_generation(h.root, product, actor, args, h.generation_hooks(host, id))!
			}
			if action == 'abort' { return durable.abort(h.root, product, actor, args, h.generation_hooks(host, id))! }
			if host.prompt_upload {
				return durable.upload(h.root, product, actor, args, fn [h, host] () ! {
					h.check_attachment_scope(host, true, true)!
				})!
			}
			return durable.apply(h.root, product, actor, args)!
		}
		'vroom.run' {
			task_id := str_field(args, 'taskId')
			info := durable.task_info(h.root, product, id, task_id)!.as_map()
			if str_field(info, 'kind') == 'generation' {
				if 'vroom.generate' !in skills { return error('Generation access denied') }
				// A disabled context plugin must leave a queued file turn
				// untouched, including follow-ups waiting for placement.
				if 'includeTools' in info { h.require_tool_access(host, skills)! }
				if 'attachments' in info { h.require_attachment_access(host, skills, true)! }
				return h.run_generation(host, id, task_id, info)!
			}
			return h.run_check(host, id, task_id, skills['context.build'])!
		}
		else { return error('Unknown Vroom tool') }
	}
}

// The claim is durable before any work starts. Only an approved, deterministic
// read is retryable. Never persist a capability, lease or private evidence in
// the public transcript. Revalidate both the pinned target and skill on resume.
fn (h Harness) run_check(host Host, id string, task_id string, skill string) !json2.Any {
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	task := durable.claim(h.root, product, actor, id, task_id)!.as_map()
	lease := str_field(task, 'lease')
	if str_field(task, 'status') == 'running' && lease != '' {
		phase := h.room_phase(host, .check, id, task_id, task)
		if str_field(task, 'skill') != skill {
			phase.fail(false)!
			return error('Approved context skill changed')
		}
		vroom.validate_target(h.graph, task) or {
			phase.fail(false)!
			return err
		}
		packet := h.invoke(host, skill, {
			'query': json2.Any(str_field(task, 'hash'))
			'depth': 1
			'limit': 50
			'budgetBytes': 32768
		}) or {
			phase.fail(true)!
			return err
		}
		settled := durable.complete(h.root, product, actor, id, task_id, lease, {
			'digest': json2.Any(digest(packet))
			'bytes': encode(packet).len
			'evidenceCount': field(packet.as_map(), 'evidence').as_array().len
			'omitted': field(packet.as_map(), 'omitted').int()
		}) or {
			phase.record_abort()!
			return err
		}
		phase.record(settled)!
	}
	return durable.read(h.root, product, id)!
}

// Summarizing a large room can outlive the session or its original grants.
// Never release the selected text or save the proposed summary under a new
// identity, policy, product or disabled interactive feature.
fn (h Harness) recheck_summary_access(host Host, writing bool) ! {
	h.summary_authority(host, writing)!
}

fn (h Harness) summary_authority(host Host, writing bool) !Harness {
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	current := host.open(h.root, false)!
	access := current.grants(host.user, host.actor)!
	skills := current.map_skills(host.actor, access.workflow_only)
	if current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin
		|| current.broker.denied != h.broker.denied || !current.broker.same_role_scope(h.broker)
		|| 'vroom.context' !in skills || (writing && 'vroom.write' !in skills) {
		return error('Vroom summary access changed')
	}
	if host.interactive_map { current.check_interactive_feature(host, 'vroom.context', {}, skills)! }
	return current
}
