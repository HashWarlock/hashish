module chord

fn test_decoder_is_independent_of_byte_splits_and_snapshot_schedule() ! {
	// Each malformed prefix is replaced once. Out-of-range continuations
	// are then reprocessed as potential start bytes.
	limits := OutputLimits{1024, 16, .tail}
	raw := [u8(0xef), 0xbb, 0xbf, 0xe2, 0x82, 0x41, 0xf0, 0x9f, 0x98, 0x80, 0x0a, 0xef, 0xbb, 0xbf,
		0xc0, 0x80, 0xf4, 0x90, 0x41, 0xf0, 0x9f, 0x98]
	expected := BoundedOutput{'�A😀\n\ufeff����A�', 0, 0}
	for i in 0 .. raw.len + 1 {
		for j in i .. raw.len + 1 {
			mut stream := output_buffer(limits)!
			stream.push_bytes(raw[..i], none)!
			stream.snapshot()!
			stream.push_bytes(raw[i..j], none)!
			stream.snapshot()!
			stream.push_bytes(raw[j..], none)!
			stream.end()!
			stream.end()!
			assert stream.snapshot()! == expected, 'Split at ${i}, ${j}'
		}
	}
}

fn test_streams_match_full_text_after_any_number_of_chunks() ! {
	chunks := ['a', 'b\n', 'c\n\n', '\r\t', '😀', 'ñ', 'e\u0301', '\ufeff', 'next', '\x1b[31m',
		'hey', '\x1b[0m', '🙂\r\n', 'five\n', '\x00\n', '', 'x'.repeat(32)]
	for limits in [OutputLimits{40, 3, .head}, OutputLimits{40, 3, .tail}, OutputLimits{7, 9, .head},
		OutputLimits{7, 9, .tail}, OutputLimits{0, 0, .head}, OutputLimits{0, 0, .tail},
		OutputLimits{0, 4, .tail}, OutputLimits{5, 0, .head}] {
		mut unsampled := output_buffer(limits)!
		mut sampled := output_buffer(limits)!
		mut stream := ''
		for i in 0 .. 300 {
			chunk := chunks[(i * 13 + i / 17) % chunks.len]
			stream += chunk
			assert unsampled.push_text(chunk, none)! == (chunk.len != 0)
			assert sampled.push_text(chunk, none)! == (chunk.len != 0)
			if i % 7 != 0 { continue }
			slice := bound_output(stream, limits)!
			view := sampled.snapshot()!
			assert view == BoundedOutput{sanitize_output(slice.text), slice.dropped_bytes, slice.dropped_lines}
			assert sampled.snapshot()! == view
			if limits.retain == .tail {
				assert sampled.stored_bytes() <= limits.max_bytes + 4
			}
		}
		assert unsampled.snapshot()! == sampled.snapshot()!
	}
}

fn test_skips_count_continuations_and_preserve_tail_context() ! {
	limits := OutputLimits{15, 2, .tail}
	mut complete := output_buffer(limits)!
	mut sampled := output_buffer(limits)!
	for i in 0 .. 120 {
		omitted := if i % 2 == 0 { 'one\ntwo\nthr' } else { '😀\r\n' }
		suffix := if i % 3 == 0 { 'ee\n4\n5\n6' } else { 'with a sufficiently long suffix\n' }
		complete.push_text(omitted, none)!
		complete.push_text(suffix, none)!
		skip := OutputSkip{omitted.len, omitted.count('\n'), omitted.ends_with('\n')}
		assert sampled.push_bytes(suffix.bytes(), skip)!
		assert complete.snapshot()! == sampled.snapshot()!
	}
	// A skip between two halves of the same rune flushes the first half
	// and starts a new decoder for the second half.
	mut cut := output_buffer(OutputLimits{1, 1, .tail})!
	assert !cut.push_bytes([u8(0xe2), 0x82], none)!
	assert cut.push_bytes([u8(0xac), 0x62], OutputSkip{5, 2, true})!
	assert cut.snapshot()! == BoundedOutput{'b', 11, 2}
}

fn test_invalid_inputs_and_counter_overflow_leave_stream_unchanged() ! {
	if _ := output_buffer(OutputLimits{-1, 1, .tail}) {
		assert false
	}
	if _ := output_buffer(OutputLimits{1, -1, .head}) {
		assert false
	}
	mut head := output_buffer(OutputLimits{10, 2, .head})!
	assert !head.push_bytes([u8(0xe2)], none)!
	if _ := head.push_text('x', OutputSkip{2, 1, true}) {
		assert false, 'Head stream accepted a skip'
	}
	if _ := head.push_text([u8(0xff)].bytestr(), none) {
		assert false
	}
	assert head.push_bytes([u8(0x82), 0xac], none)!
	assert head.snapshot()! == BoundedOutput{'€', 0, 0}
	mut tail := output_buffer(OutputLimits{10, 2, .tail})!
	for skip in [OutputSkip{-1, 0, false}, OutputSkip{1, 2, true}, OutputSkip{1, -1, false},
		OutputSkip{1, 1, false}, OutputSkip{1, 0, true}, OutputSkip{max_i64, 0, false}] {
		if _ := tail.push_text('x', skip) {
			assert false, 'Invalid skip or overflow'
		}
	}
	assert tail.snapshot()! == BoundedOutput{}
	assert tail.push_text('a\nb\nc\nx', OutputSkip{max_i64 - 7, 4, true})!
	if _ := tail.push_text('z', none) {
		assert false
	}
	assert tail.snapshot()! == BoundedOutput{'c\nx', max_i64 - 3, 6}
}

fn test_long_stream_does_not_retain_discarded_chunks() ! {
	mut head := output_buffer(OutputLimits{12, 2, .head})!
	mut tail := output_buffer(OutputLimits{12, 2, .tail})!
	for _ in 0 .. 6000 {
		head.push_text('x', none)!
		tail.push_text('x', none)!
		assert head.stored_bytes() <= 13
		assert tail.stored_bytes() <= 14
		assert tail.chunks.len <= 46
	}
	assert head.snapshot()! == BoundedOutput{'x'.repeat(12), 5988, 0}
	assert tail.snapshot()! == head.snapshot()!
	assert tail.stored_bytes() == 13
}
