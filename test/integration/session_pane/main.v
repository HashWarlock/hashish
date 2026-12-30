module main

// Synthetic stdin-only host. It deliberately has no listener, cookies,
// network transport or access to the user's Vroom folders.
import hashish
import json2
import os
import rand

struct Access {
mut:
	allowed bool = true
}

// Seed two synthetic committed records without a live model or tool.
// The next read opens a new conversation session on the same Chord store.
fn seed_call(root string) ! {
	store := hashish.open_vroom_chord(root, 'billing', 'write', 'review')!
	defer { store.close() }
	sequence := store.status()!.as_map()['lastSequence']!.i64()
	payload := '{"expectedSequence":' + sequence.str() + ',"batches":[[
		{"type":"entry","value":{"id":10,"conversationId":1,"kind":"pi.assistant","model":[{
			"role":"assistant","provider":"fixture","model":"Billing review","api":"fixture",
			"content":[{"type":"toolCall","id":"rules","name":"Retention policy","arguments":{}}],
			"usage":{"input":126,"output":32,"cacheRead":48,"cacheWrite":0,"totalTokens":206,
			"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}},
			"stopReason":"toolUse","timestamp":5,"durationMs":350}]}},
		{"type":"entry","value":{"id":11,"conversationId":1,"kind":"pi.tool-result","model":[{
			"role":"toolResult","toolName":"Retention policy","toolCallId":"rules","isError":false,
			"content":[{"type":"text","text":"Policy available for review."}],"timestamp":365,"durationMs":10}]}}
	]]}'
	receipt := store.commit(payload, fn (_ int, _ i64) {})!
	if receipt.refused { return error('Fixture was not committed') }
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-session-pane-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut access := &Access{}
	host := hashish.VroomConversationHost{
		authorize: fn [mut access] (op string, key string) bool {
			return match op {
				'session' { key == 'billing' }
				'configure' { key == '1' && access.allowed }
				'create', 'append', 'read' { key == '1' }
				else { false }
			}
		}
	}
	start := hashish.open_vroom_conversations(root, 'billing', 'create', 'review', host)!
	defer { start.close() }
	room := start.root(hashish.VroomConversationOptions{})!
	start.append(room, 'Review the invoice export')!
	start.append(room, 'Check retention for billing records')!
	start.close()
	seed_call(root)!
	session := hashish.open_vroom_conversations(root, 'billing', 'write', 'review', host)!
	defer { session.close() }
	session.append(room, 'Confirm who can approve a refund')!
	reader := hashish.vroom_session_info(session, room)!
	mut pane := reader.pane()
	defer { pane.close() }
	for {
		input := os.get_raw_line()
		if input == '' { break }
		command := input.trim_space()
		if command == 'exit' { return }
		if command == 'revoke' { access.allowed = false }
		if command == 'append' {
			session.append(room, '<img src=x onerror=alert(1)> & ' + 'x'.repeat(190) + 'only-in-record')!
		}
		if command in ['revoke', 'append'] {
			println('true')
			flush_stdout()
			continue
		}
		value := pane.render(if command == 'open' { '' } else { command }) or {
			println('false')
			flush_stdout()
			continue
		}
		println(json2.encode({
			'body':  value
			'style': pane.stylesheet()
		}))
		flush_stdout()
	}
}

fn main() {
	run() or { panic(err) }
}
