module roomplugins

// These budgets apply both to the full glob and to each raw segment used
// to prune the directory walk. The caller separately limits total work
// across all patterns and visited folders. The matcher never opens a path.
const plugin_glob_bytes = 256
const plugin_glob_alternatives = 64
const plugin_glob_expanded_bytes = 4096
const glob_limit_error = 'Plugin glob exceeds the pattern or expansion limit'

struct PluginGlob {
	alternatives []GlobExpression
	segments     []GlobSegment
}

struct GlobSegment {
	recursive    bool
	alternatives []GlobExpression
}

fn glob_ascii(text string) bool {
	for c in text {
		if c < 32 || c > 126 { return false }
	}
	return true
}

// Find the leftmost balanced group with a comma at its own level.
// Braces without a comma stay literal, but may contain other groups.
fn glob_group(text string) (int, int) {
	mut starts := [plugin_glob_bytes]int{}
	mut commas := [plugin_glob_bytes]bool{}
	mut depth := 0
	mut left := -1
	mut right := -1
	for i, c in text {
		match c {
			`{` {
				starts[depth] = i
				commas[depth] = false
				depth++
			}
			`,` {
				if depth > 0 { commas[depth - 1] = true }
			}
			`}` {
				if depth == 0 { continue }
				depth--
				if commas[depth] && (left < 0 || starts[depth] < left) {
					left = starts[depth]
					right = i
				}
			}
			else {}
		}
	}
	return left, right
}

// Expand before interpreting wildcards or character classes, including
// empty alternatives. Charge pending branches before allocating them.
fn glob_alternatives(pattern string) ![]string {
	if pattern.len > plugin_glob_bytes || !glob_ascii(pattern) {
		return error(glob_limit_error)
	}
	mut pending := [pattern]
	mut result := []string{}
	mut bytes := 0
	for pending.len > 0 {
		text := pending.pop()
		left, right := glob_group(text)
		if left < 0 {
			bytes += text.len
			if bytes > plugin_glob_expanded_bytes { return error(glob_limit_error) }
			result << text
			continue
		}
		// Push right to left so the stack yields the pin's expansion order.
		mut end := right
		mut depth := 0
		for i := right - 1; i >= left; i-- {
			if i == left || (depth == 0 && text[i] == `,`) {
				if pending.len + result.len >= plugin_glob_alternatives {
					return error(glob_limit_error)
				}
				pending << text[..left] + text[i + 1..end] + text[right + 1..]
				end = i
			} else if text[i] == `}` {
				depth++
			} else if text[i] == `{` {
				depth--
			}
		}
	}
	return result
}

enum GlobKind {
	one
	star
	tree
	directories
}

struct GlobAtom {
	kind    GlobKind
	allowed [2]u64
}

fn (a GlobAtom) accepts(c u8) bool {
	return a.allowed[c >> 6] & (u64(1) << (c & 63)) != 0
}

// A class, unlike "?" and "*", can match a slash. The first "]" is a
// literal when it immediately follows "[". Both ! and ^ negate a class.
fn glob_class(body string) !GlobAtom {
	negate := body[0] in [`!`, `^`]
	mut allowed := [2]u64{}
	mut i := if negate { 1 } else { 0 }
	for i < body.len {
		low := body[i]
		range := i + 2 < body.len && body[i + 1] == `-`
		high := if range { body[i + 2] } else { low }
		if high < low { return error('Descending range in plugin glob') }
		for c in int(low) .. int(high) + 1 {
			allowed[c >> 6] |= u64(1) << (c & 63)
		}
		i += if range { 3 } else { 1 }
	}
	if negate {
		allowed[0] = ~allowed[0]
		allowed[1] = ~allowed[1]
	}
	return GlobAtom{ allowed: allowed }
}

struct GlobExpression {
	atoms   []GlobAtom
	minimum int
}

fn glob_expression(text string) !GlobExpression {
	mut atoms := []GlobAtom{cap: text.len}
	mut minimum := 0
	mut i := 0
	for i < text.len {
		c := text[i]
		if c == `*` {
			i++
			if i == text.len || text[i] != `*` {
				atoms << GlobAtom{ kind: .star }
				continue
			}
			i++
			if i < text.len && text[i] == `/` {
				atoms << GlobAtom{ kind: .directories }
				i++
			} else {
				atoms << GlobAtom{ kind: .tree }
			}
			continue
		}
		minimum++
		if c == `[` && i + 2 < text.len {
			if close := text.index_after(']', i + 2) {
				atoms << glob_class(text[i + 1..close])!
				i = close + 1
				continue
			}
		}
		mut allowed := [2]u64{}
		if c == `?` {
			allowed[0] = ~(u64(1) << `/`)
			allowed[1] = ~u64(0)
		} else {
			allowed[c >> 6] = u64(1) << (c & 63)
		}
		atoms << GlobAtom{ allowed: allowed }
		i++
	}
	return GlobExpression{ atoms: atoms, minimum: minimum }
}

// Peel fixed-width ends first. For the variable middle, row[k] means
// the first k atoms consumed exactly the bytes seen. A **/ atom can skip
// entirely or consume any prefix ending in slash. Its open bit remembers
// that a prefix from which to start it has already matched. Each byte
// updates the row once, O(bytes * atoms) time and bounded stack memory.
fn (expr GlobExpression) matches(path string) bool {
	if path.len < expr.minimum { return false }
	mut first := 0
	for first < expr.atoms.len && expr.atoms[first].kind == .one {
		if !expr.atoms[first].accepts(path[first]) { return false }
		first++
	}
	if first == expr.atoms.len { return first == path.len }
	mut stop := expr.atoms.len
	mut end := path.len
	for expr.atoms[stop - 1].kind == .one {
		stop--
		end--
		if !expr.atoms[stop].accepts(path[end]) { return false }
	}
	if stop == first + 1 {
		if expr.atoms[first].kind == .directories { return first == end || path[end - 1] == `/` }
		if expr.atoms[first].kind == .star {
			for i in first .. end { if path[i] == `/` { return false } }
		}
		return true
	}
	mut row := [plugin_glob_bytes + 1]bool{}
	mut open := [plugin_glob_bytes]bool{}
	row[first] = true
	for i in first .. stop {
		row[i + 1] = row[i] && expr.atoms[i].kind != .one
	}
	for pos in first .. end {
		c := path[pos]
		mut prior := row[first]
		row[first] = false
		for i in first .. stop {
			old := row[i + 1]
			match expr.atoms[i].kind {
				.one { row[i + 1] = prior && expr.atoms[i].accepts(c) }
				.star { row[i + 1] = row[i] || (old && c != `/`) }
				.tree { row[i + 1] = row[i] || old }
				.directories {
					open[i] = open[i] || prior
					row[i + 1] = row[i] || (open[i] && c == `/`)
				}
			}
			prior = old
		}
	}
	return row[stop]
}

fn glob_expressions(pattern string) ![]GlobExpression {
	mut result := []GlobExpression{}
	for text in glob_alternatives(pattern)! { result << glob_expression(text)! }
	return result
}

fn compile_glob(pattern string) !PluginGlob {
	alternatives := glob_expressions(pattern)!
	mut segments := []GlobSegment{}
	for segment in pattern.split('/') {
		if segment.contains('**') {
			segments << GlobSegment{ recursive: true }
			break
		}
		segments << GlobSegment{ alternatives: glob_expressions(segment)! }
	}
	return PluginGlob{ alternatives: alternatives, segments: segments }
}

fn (g PluginGlob) matches(path string) bool {
	return glob_ascii(path) && g.alternatives.any(it.matches(path))
}

// The pin prunes using the original slash-separated segments before
// expansion. Any segment containing ** immediately permits descent.
fn (g PluginGlob) may_match_below(path string) bool {
	if !glob_ascii(path) { return false }
	parts := path.split('/')
	for i, part in parts {
		if i >= g.segments.len { return false }
		segment := g.segments[i]
		if segment.recursive { return true }
		if !segment.alternatives.any(it.matches(part)) { return false }
	}
	return g.segments.len > parts.len
}
