module model

// The only names accepted at the file boundary. In particular the decimal
// suffix must be canonical. Pi uses this exact form for sidecar lookups.
pub fn jsonl_store_name(name string) bool {
	if name == 'main.jsonl' { return true }
	base := name.trim_string_right('.reclaim')
	if !base.ends_with('.jsonl') || !(base.starts_with('doc-') || base.starts_with('task-')) {
		return false
	}
	id := base.all_after_first('-').trim_string_right('.jsonl')
	return id.len > 0 && (id.len == 1 || id[0] != `0`) && id.bytes().all(it.is_digit())
}
