module engine

import hashish.internal.durable
import hashish.internal.model { encode }
import os

// The caller selects the directory and access mode at startup. Frames can
// only address the current journal. Never print untrusted data on failure.
fn serve_live_store(root string, name string, mode string) ! {
	store := durable.open_live_store(root, name, mode) or {
		return error('Cannot open local Durable journal. Check mode, directory, access and writer ownership.')
	}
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
