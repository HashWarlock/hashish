module hashish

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
