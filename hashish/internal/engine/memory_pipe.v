module engine

import hashish.internal.durable
import hashish.internal.model { encode }
import hashish.internal.nativeprocess
import hashish.internal.storage
import os

// A frame may span arbitrarily many reads, including split UTF-8.
struct MemoryInput {
mut:
	pending []u8
}

// Allow exactly one extra byte for CR while waiting for the final LF.
// Fail as soon as the frame cannot fit, even if the pipe is still open.
fn (mut input MemoryInput) put(c u8) ! {
	n := input.pending.len
	if n > durable.jsonl_request_bytes || (n == durable.jsonl_request_bytes && c != `\r`) {
		return error('Oversized memory store request')
	}
	input.pending << c
}

fn (mut input MemoryInput) line() string {
	mut end := input.pending.len
	if end > 0 && input.pending[end - 1] == `\r` { end-- }
	text := input.pending[..end].bytestr()
	input.pending.clear()
	return text
}

fn (input &MemoryInput) finish() ! {
	if input.pending.len != 0 { return error('Unterminated memory store request') }
}

fn memory_chunk() !(string, bool) {
	chunk, eof := nativeprocess.link_input() or {
		$if windows {
			// PeekNamedPipe cannot inspect a redirected regular file or a console.
			// Pipes use the raw handle to avoid CRT control-Z and CRLF translation.
			if err.msg() == 'Link pipe unavailable' {
				data, n := os.fd_read(0, 4096)
				if n >= 0 { return data, n == 0 }
			}
		}
		return error('Cannot read memory store input')
	}
	return chunk, eof
}

// Only the launcher chooses paths. Keep the original bytes for the final
// source recheck and use the same exclusive publication as commit-store.
struct MemoryPublication {
	root        string
	source      string
	destination string
	original    map[string]string
}

fn (target &MemoryPublication) publish(files map[string]string) ! {
	if target.source == '' {
		storage.publish_jsonl_store(target.root, target.destination, files)!
	} else {
		storage.publish_jsonl_commit(target.root, target.source, target.destination, target.original,
			files)!
	}
}

fn start_memory_store(root string, args []string) ! {
	staged := args[0] == 'stage-store'
	seeded := args.len == (if staged { 3 } else { 2 })
	files := if seeded { storage.read_jsonl_store(root, args[1])! } else { map[string]string{} }
	if staged {
		mut store := durable.new_staged_store(files)!
		serve_memory_store(mut store, MemoryPublication{
			root: root
			source: if seeded { args[1] } else { '' }
			destination: args.last()
			original: files
		})!
	} else {
		mut store := if seeded { durable.open_memory_store(files)! } else { durable.new_memory_store() }
		serve_memory_store(mut store, none)!
	}
}

fn memory_reply(mut store durable.MemoryStorage, line string, staged bool) !string {
	if !line.contains('\r') {
		if result := store.exchange(line) {
			return encode({'result': result}) + '\n'
		}
	}
	// A rejected command must prevent publication of earlier batches. Only
	// a volatile session can continue. Never echo the parser's input.
	if staged { return error('Staged store request rejected') }
	return '{"error":"Request rejected"}\n'
}

fn serve_memory_store(mut store durable.MemoryStorage, publication ?MemoryPublication) ! {
	unbuffer_stdout()
	mut output := os.stdout()
	mut input := MemoryInput{}
	staged := publication != none
	for {
		chunk, eof := memory_chunk()!
		if eof {
			input.finish()!
			if staged { return error('Expected close or publish before end of input') }
			return
		}
		for c in chunk {
			if c != `\n` {
				input.put(c)!
				continue
			}
			reply := memory_reply(mut store, input.line(), staged)!
			publishing := store.publish_ready()
			if publishing {
				target := publication or { return error('Missing publication destination') }
				target.publish(store.staged_files()!)!
			}
			output.write_string(reply) or {
				if publishing { return error('Store published. Cannot write receipt. Verify the copy before use.') }
				return error('Cannot write memory store response')
			}
			if publishing || store.is_closed() { return }
		}
	}
}
