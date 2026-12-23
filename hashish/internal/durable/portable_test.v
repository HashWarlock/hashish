module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import time
import os

fn test_vroom_portable_matches_pi_jsonl_storage_and_torn_scans() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-portable.json').to_string()
	fixture := json2.decode[map[string]json2.Any](raw, strict: true)!
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut checked := 0
	for sample in field(fixture, 'cases').as_array() {
		data := sample.as_map()
		messages := field(data, 'messages').as_array()
		mut writer := TranscriptWriter{}
		for item in messages {
			msg := item.as_map()
			writer.append(str_field(msg, 'role'), str_field(msg, 'text'))!
		}
		bytes := writer.finish()!
		assert bytes == str_field(data, 'jsonl')
		for raw_cut in field(data, 'cuts').as_array() {
			cut := raw_cut.as_map()
			length := field(cut, 'length').int()
			complete := field(cut, 'completeBytes').int()
			count := field(cut, 'entries').int()
			report := inspect_transcript(bytes[..length])!.as_map()
			assert field(report, 'complete').bool() == (length == bytes.len)
			assert field(report, 'expected').int() == messages.len
			assert field(report, 'entries').int() == count
			assert field(report, 'completeBytes').int() == complete
			assert field(report, 'trailingBytes').int() == length - complete
			users := messages[..count].filter(str_field(it.as_map(), 'role') == 'user').len
			assert field(report, 'userMessages').int() == users
			assert field(report, 'assistantMessages').int() == count - users
			checked++
		}
	}
	assert checked == 17
}

fn test_vroom_portable_checks_integrity_and_application_profile() ! {
	mut writer := TranscriptWriter{}
	writer.append('user', 'Message one')!
	writer.append('assistant', 'Reply')!
	bytes := writer.finish()!
	for malformed in ['', '{\n', bytes[..5], bytes + '{', bytes + '{}\n',
		bytes.replace('Reply', 'Other'), bytes.replace('Reply', '\xff'),
		bytes.replace('Reply', 'password=example-secret'), bytes.replace('"seq":3', '"seq":4'),
		bytes.replace('"id":4', '"id":3'), bytes.replace('"kind":', '"extra":0,"kind":'),
		bytes.replace('"version":1', '"version":2'), bytes.replace('vroom.message', 'pi.user'),
		bytes.replace('assistant', 'system'), bytes.replace('"conversationId":1', '"conversationId":2'),
		bytes.replace('"messages":2', '"messages":1'), bytes.replace('"messages":2', '"messages":4097'),
		bytes.replace('"text":', '"text":"x","text":'),
		bytes.replace('"role":', '"provider":"test","role":'),
		bytes.replace('Reply', 'v'.repeat(32769)), 'x'.repeat(contracts.portable_max_bytes + 1)] {
		if _ := inspect_transcript(malformed) {
			assert false
		}
	}
	assert field(inspect_transcript(bytes.replace('\n', '\r\n'))!.as_map(), 'complete').bool()
}

fn test_vroom_portable_bounds_and_text_rules() ! {
	mut writer := TranscriptWriter{}
	for invalid in ['', ' ', 'x'.repeat(4097), '\xff', 'password=example-secret',
		r'{"pass\u0077ord":"example-secret"}', 'a\x00b'] {
		if _ := writer.append('user', invalid) {
			assert false
		}
	}
	if _ := writer.append('system', 'hello') {
		assert false
	}
	assert writer.count == 0
	for _ in 0 .. contracts.portable_max_messages {
		writer.append('user', 'hello')!
	}
	if _ := writer.append('user', 'one too many') {
		assert false
	}
	assert field(inspect_transcript(writer.finish()!)!.as_map(), 'entries').int() == 4096
	assert contracts.portable_fits(4096, 4194303, 1)
	for nums in [[4097, 0, 100], [0, 4194303, 2], [0, 0, 0], [-1, 0, 1], [1, -1, 1], [1, 1, 2147483647]] {
		assert !contracts.portable_fits(nums[0], nums[1], nums[2])
	}
	mut large := TranscriptWriter{}
	text := 'v'.repeat(4096)
	for i in 0 .. 1024 {
		large.append('user', text) or {
			assert i > 900 && err.msg() == transcript_limit
			break
		}
	}
	assert large.count < 1024
}

fn test_vroom_portable_measurement() ! {
	if os.getenv('HASHISH_PORTABLE_BENCH') != '1' { return }
	mut samples := []i64{cap: 100}
	mut size := 0
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		mut writer := TranscriptWriter{}
		for _ in 0 .. 50 {
			writer.append('user', 'Review the product scope.')!
			writer.append('assistant', 'Requirements recorded.')!
		}
		bytes := writer.finish()!
		result := inspect_transcript(bytes)!.as_map()
		elapsed := timer.elapsed().nanoseconds()
		assert field(result, 'complete').bool() && field(result, 'entries').int() == 100
		size = bytes.len
		if i >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'messages': json2.Any(100)
		'bytes':    size
		'warmup':   10
		'samples':  samples.len
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
		'ns':       json2.Any(samples.map(json2.Any(it)))
	}))
}
