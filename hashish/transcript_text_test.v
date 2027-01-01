module hashish

import json2

fn test_text_rendering_and_transcript_steps_are_available_to_the_host() {
	parts := vroom_message_parts('> Plan 🧪\n\n  Ready')
	assert parts.len == 2
	assert parts[0].kind == 'quote'
	assert parts[0].lines[0].at == 2
	assert parts[1].at == 13
	assert vroom_plain_text('See **[the plan](doc)** and `one_two`') == 'See the plan and one_two'
	assert vroom_display_lines('**Build\n\n- test') == 'Build\ntest'
	route := vroom_steps_route(['15', 'run', 'step-1']) or { panic('missing route') }
	assert route.segments() == ['15', 'run', 'step-1']
	assert vroom_steps_route(['0', 'run']) == none
	println('PASS public V transcript preview and steps API')
}

fn test_public_transcript_delivery_and_row_reuse() ! {
	mut store := VroomTranscriptFrames{}
	first := store.subscribe('slot:tool')!
	slot := VroomTranscriptSlot{ key: 'tool', ref: 12 }
	update := VroomTranscriptUpdate{ tools: [slot] }
	frame := store.publish(update)!
	assert store.shown().slots.len == 0
	assert store.frame(frame) == [first]
	assert store.shown().slots['tool'] == 12
	assert !vroom_show_queued_input('followUp', 'pi.things.reply')
	mut rows := VroomTranscriptRows{}
	assert rows.row('tool', [i64(12)], fn () i64 { return 4 }) == 4
	rows.sweep()
	assert rows.row('tool', [i64(12)], fn () i64 { return 5 }) == 4
	println('PASS public V transcript frame delivery and row reuse')
}

fn test_public_transcript_shares_builds_and_keeps_streamed_reveals() ! {
	mut rows := VroomSharedRows{}
	edition := VroomRowVersion{session: 'room', detail: 2, items: 1}
	first := rows.build(edition, fn () []VroomRowInputs {
		return [VroomRowInputs{key: 'a:9', deps: [i64(9)]}]
	})!
	reused := rows.build(edition, fn () []VroomRowInputs {
		panic('The Steps view must reuse the transcript build')
	})!
	assert reused.id == first.id
	assert reused.rows == first.rows
	mut view := vroom_reveals([], i64(9))
	activity := VroomTextRow{kind: 'activity', key: 'run'}
	answer := VroomTextRow{kind: 'answer', key: 'a:9'}
	view.committed([activity])
	assert view.handle(answer.key).origin == 'now'
	view.committed([activity, answer])
	kept := view.kept(answer.key) or { return error('Missing stream') }
	assert kept.origin == 'now'
	println('PASS public V transcript builds and streaming handle continuity')
}

fn test_public_transcript_identity_queue_and_chat_controls() ! {
	mut rows := VroomQueuedRows{}
	reader := VroomReadership{reader:'anna', withdraw:true}
	author := VroomInputAuthor{kind:'person', person:'anna', name:'Anna'}
	input := VroomQueuedInput{id:1, mode:'steer', author:author, parts:[VroomDraftPiece{text:'First'}]}
	change := rows.project(reader, [input], VroomTranscriptLabels{})!
	assert change.render.len == 1
	assert change.render.first().markup.contains('data-queued-edit')
	ticket := rows.take_back(1, false)!
	result := rows.finish(1, ticket, 'withdrawn', '', [VroomDraftPiece{text:'Next'}])!
	assert result.focus
	assert result.draft.map(it.text).join('') == 'First\nNext'
	slot := VroomChatSlot{}.decide('room', 'anna', 2, ['leo','anna'], false)
	assert slot.value == 'chat'
	mut checks := VroomChatChecks{}
	parties := [VroomChatParty{kind:'person', id:'leo'}]
	waiting := checks.refresh('room','agent','anna',parties,{})!
	assert slot.composer(waiting.access,true).pending
	scope := VroomChatScope{session:'room', thing:'agent', reader:'anna', grant:true, parties:parties, sends:{'leo':true}}
	hold := waiting.hold.first()
	ready := checks.refresh('room','agent','anna',parties,{hold.id:VroomChatAnswer(scope.answer(hold.question)!)})!
	assert slot.submit(ready.access,true,'people')! == 'people'
	println('PASS public V transcript sender, queue, restored draft and chat access')
}

fn test_public_committed_figures_and_revocation() ! {
	bundle := vroom_message_catalogs()!
	lang := VroomPluginLanguage(bundle.catalog('pi.transcript')!.language('en-US')!)
	initial := vroom_transcript_figures([], json2.null)!
	mut watch := VroomFigureWatch{}
	bar := watch.update(true, true, 0, fn [initial, lang] () !string {
		return vroom_figure_bar(initial, VroomFigureOptions{ capacity: 128000 }, lang)!
	})
	assert bar.changed && !bar.failed
	assert bar.markup.contains('0/128K') && bar.markup.contains('CH –')
	assert bar.markup.contains('$0.00')
	assert vroom_figure_styles().contains('@container')
	revoke := watch.update(false, true, 0, fn () !string {
		panic('Revoked draw')
	})
	assert revoke.changed && revoke.markup == ''
	println('PASS public V transcript figures and revocation')
}

fn test_public_localized_figures_follow_the_same_reader_as_plugin_details() ! {
	reader := vroom_plugin_reader('de', ['en-US'])!
	assert reader.locale == 'de'
	assert reader.description('pi.markdown-documents')!.title == 'Markdown-Dokumente'
	assert reader.messages('pi.things.page')!.text('days', [json2.Any(3)])! == '3 Tage'
	data := vroom_transcript_figures([], json2.null)!
	words := reader.messages('pi.transcript')!
	bar := vroom_figure_bar(data, VroomFigureOptions{ capacity: 128000 }, words)!
	assert bar.contains('Kosten dieser Unterhaltung') && bar.contains('0,00 \$')
	assert bar.contains('128 Tsd.')
	assert reader.messages('unknown') == none
}
