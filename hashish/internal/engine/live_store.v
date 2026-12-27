module engine

import hashish.internal.durable
import hashish.internal.model { encode }
import os
import json2

// The caller selects the directory and access mode at startup. Frames can
// only address the current journal. Never print untrusted data on failure.
fn serve_live_store(root string, name string, mode string) ! {
	store := durable.open_live_store(root, name, mode) or {
		return error('Cannot open local Durable journal. Check mode, directory, access and writer ownership.')
	}
	serve_persistent_store(store)!
}

fn serve_pi_store(root string, args []string) ! {
	prefix := if args.len == 4 { args[3] } else { '' }
	store := durable.open_pi_sqlite(root, args[2], args[1], prefix) or {
		return error('Cannot open Durable SQLite store. Check mode, directory, access, prefix and schema.')
	}
	serve_persistent_store(store)!
}

// A restore consumes exactly one complete export frame. Check EOF before
// publishing so a truncated file or trailing command cannot create a store.
fn import_store_stream(root string, name string, owner string) !json2.Any {
	mut data := []u8{}
	for {
		chunk, eof := memory_chunk()!
		if eof { break }
		if chunk.len > durable.archive_bytes - data.len { return error('Archive too large') }
		data << chunk.bytes()
	}
	if data.len < 2 || data.last() != `\n` { return error('Incomplete archive') }
	end := if data[data.len - 2] == `\r` { data.len - 2 } else { data.len - 1 }
	line := data[..end].bytestr()
	if line.contains('\r') { return error('Invalid archive') }
	parts := durable.decode_chord_archive(line)!
	store := durable.import_chord_archive(root, name, owner, parts)!
	defer { store.close() }
	return store.status()!
}

interface StoreStream {
	exchange(string) !json2.Any
	is_closed() bool
	close()
}

fn serve_persistent_store(store StoreStream) ! {
	defer { store.close() }
	unbuffer_stdout()
	mut output := os.stdout()
	mut input := MemoryInput{}
	for {
		chunk, eof := memory_chunk()!
		if eof {
			input.finish()!
			return
		}
		for c in chunk {
			if c != `\n` {
				input.put(c)!
				continue
			}
			line := input.line()
			if line.contains('\r') { return error('Invalid journal frame') }
			value := store.exchange(line) or {
				if store.is_closed() {
					return error('Journal interrupted. Reopen and check the committed sequence before retrying.')
				}
				output.write_string('{"error":"Request rejected"}\n')!
				continue
			}
			output.write_string(encode({
				'result': value
			}) + '\n') or {
				return error('Cannot write journal reply. Check the committed sequence before retrying.')
			}
			if store.is_closed() { return }
		}
	}
}
