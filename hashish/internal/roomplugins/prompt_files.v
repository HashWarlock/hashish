module roomplugins

// Pi's restricted Markdown frontmatter and source ordering. See docs/vroom/PI-LICENSE.
// No path is opened. A reviewed host supplies the visible file contents.
import encoding.utf8
import hashish.internal.contracts
import json2

pub struct PromptDocument {
pub:
	fields                   map[string]string
	body                     string
	name                     string
	description              string
	disable_model_invocation bool
	summary                  string
	argument_hint            string
}

pub struct PromptEntry {
pub:
	name   string
	path   string
	source string
}

pub struct PromptTaken {
pub:
	path   string
	source string
	by     string
}

pub struct PromptList {
pub:
	offered []PromptEntry
	taken   []PromptTaken
}

pub fn offer_prompts(entries []PromptEntry, project bool, user bool) !PromptList {
	if entries.len > 2048 { return error(prompt_invalid) }
	mut names := map[string]string{}
	mut visible := []PromptEntry{}
	mut taken := []PromptTaken{}
	for item in entries {
		if item.source !in ['project', 'user'] || item.name.len !in 1 .. 257 || item.path.len !in 1 .. 4097
			|| !utf8.validate_str(item.name) || !utf8.validate_str(item.path)
			|| item.name.contains_u8(0) || item.path.contains_u8(0) {
			return error(prompt_invalid)
		}
		match contracts.prompt_candidate(item.source == 'project', project, user, item.name in names) {
			1 {
				names[item.name] = item.path
				visible << item
			}
			2 { taken << PromptTaken{item.path, item.source, names[item.name]} }
			else {}
		}
	}
	return PromptList{visible, taken}
}

pub fn prompt_command_conflict(name string) string {
	if name == '' || !utf8.validate_str(name) || name.contains_u8(0)
		|| name.runes().any(plugin_space(it)) {
		return 'untypable'
	}
	return if name == 'compact' { 'command' } else { '' }
}

fn prompt_trim(value string) string {
	points := value.runes()
	mut start := 0
	mut end := points.len
	for start < end && plugin_space(points[start]) { start++ }
	for end > start && plugin_space(points[end - 1]) { end-- }
	return points[start..end].string()
}

fn prompt_nonblank(value string) string {
	return if value.runes().all(plugin_space(it)) { '' } else { value }
}

fn block_kind(value string) bool {
	if value == '' || value[0] !in [124, 62] { return false }
	offset := if value.len >= 2 && value[1] in [43, 45] { 2 } else { 1 }
	return value[offset..].bytes().all(it.is_digit())
}

fn prompt_indent(raw string) int {
	mut size := 0
	for r in raw.runes() {
		if !plugin_space(r) { break }
		size++
	}
	return size
}

fn prompt_block(literal bool, lines []string) string {
	mut indent := 65536
	for line in lines {
		if prompt_nonblank(line) == '' { continue }
		n := prompt_indent(line)
		if n < indent { indent = n }
	}
	mut parts := []string{}
	for line in lines {
		points := line.runes()
		value := if indent >= points.len { '' } else { points[indent..].string() }
		parts << if !literal && value == '' { '\n' } else { value }
	}
	return prompt_trim(parts.join(if literal { '\n' } else { ' ' }))
}

fn prompt_scalar(first string, rest []string) string {
	if block_kind(first) { return prompt_block(first[0] == 124, rest) }
	mut parts := [first]
	for line in rest { parts << prompt_trim(line) }
	value := parts.filter(it != '').join(' ')
	if value == '' { return '' }
	if value[0] in [34, 39] {
		mut i := 1
		for i < value.len {
			if value[0] == 39 && value[i] == 39 && i + 1 < value.len && value[i + 1] == 39 {
				i += 2
				continue
			}
			if value[i] == value[0] { break }
			if value[0] == 34 && value[i] == 92 && i + 1 < value.len { i++ }
			i++
		}
		inner := value[1..i]
		if value[0] == 39 { return inner.replace("''", "'") }
		return json2.decode[string]('"' + inner + '"', strict: true) or { inner }
	}
	points := value.runes()
	for i, p in points {
		if p == 35 && i > 0 && plugin_space(points[i - 1]) {
			return prompt_trim(points[..i].string())
		}
	}
	return value
}

fn prompt_fields(yaml string) map[string]string {
	lines := yaml.split('\n')
	mut fields := map[string]string{}
	mut i := 0
	for i < lines.len {
		line := lines[i]
		i++
		colon := line.index(':') or { continue }
		if colon == 0 || !line[..colon].bytes().all(it.is_alnum() || it in [45, 95])
			|| (colon + 1 < line.len && line[colon + 1] !in [9, 32]) {
			continue
		}
		start := i
		for i < lines.len && (lines[i] == '' || prompt_indent(lines[i]) > 0) { i++ }
		fields[line[..colon]] = prompt_scalar(prompt_trim(line[colon + 1..]), lines[start..i])
	}
	return fields
}

// Never split a surrogate pair when shortening the first nonblank line.
fn prompt_summary(body string) string {
	for line in body.split('\n') {
		if prompt_nonblank(line) == '' { continue }
		points := line.runes()
		mut units := 0
		for i, p in points {
			units += prompt_width(p)
			if units > 60 { return points[..i].string() + '...' }
		}
		return line
	}
	return ''
}

pub fn prompt_document(text string) !PromptDocument {
	if text.len > 65536 || !utf8.validate_str(text) || text.contains_u8(0) {
		return error(prompt_invalid)
	}
	normalized := text.trim_string_left('\ufeff').replace('\r\n', '\n').replace('\r', '\n')
	mut fields := map[string]string{}
	mut body := normalized
	if normalized.starts_with('---') {
		if end := normalized.index_after('\n---', 3) {
			if end > 4 { fields = prompt_fields(normalized[4..end]) }
			body = prompt_trim(normalized[end + 4..])
		}
	}
	description := prompt_nonblank(fields['description'])
	return PromptDocument{
		fields:                   fields
		body:                     body
		name:                     prompt_nonblank(fields['name'])
		description:              description
		disable_model_invocation: fields['disable-model-invocation'] in ['true', 'True', 'TRUE']
		summary:                  if description != '' { description } else { prompt_summary(body) }
		argument_hint:            prompt_nonblank(fields['argument-hint'])
	}
}
