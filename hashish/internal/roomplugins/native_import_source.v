module roomplugins

// Read module names from already captured bytes. This small lexer runs
// before approval. No invocation of a compiler, resolver or build script
// is allowed here. Compare against v.scanner in native_import_source_test.
struct ImportSource {
	text string
mut:
	i int
}

fn (s ImportSource) at(offset int) u8 {
	if s.i + offset >= s.text.len { return 0 }
	return s.text[s.i + offset]
}

// Skip comments (including nested blocks) and V preprocessor lines.
fn (mut s ImportSource) trivia() ! {
	for s.i < s.text.len {
		c := s.at(0)
		if c.is_space() {
			s.i++
		} else if c == `#` || (c == `/` && s.at(1) == `/`) {
			for s.i < s.text.len && s.at(0) != `\n` { s.i++ }
		} else if c == `/` && s.at(1) == `*` {
			s.i += 2
			mut depth := 1
			for depth > 0 {
				if s.i >= s.text.len { return error(folder_input_error) }
				if s.at(0) == `/` && s.at(1) == `*` {
					depth++
					s.i += 2
				} else if s.at(0) == `*` && s.at(1) == `/` {
					depth--
					s.i += 2
				} else {
					s.i++
				}
			}
		} else {
			break
		}
	}
}

// A quoted string inside an interpolation can itself include comments,
// braces and quotes. Bound nesting independently of the byte limit.
fn (mut s ImportSource) literal(depth int) !bool {
	if depth > 32 { return error(folder_input_error) }
	raw := s.at(0) == `r` && s.at(1) in [`'`, `"`]
	if raw { s.i++ }
	quote := s.at(0)
	if quote !in [`'`, `"`, 96] { return false }
	s.i++
	for s.i < s.text.len {
		c := s.at(0)
		s.i++
		if c == quote { return true }
		if raw { continue }
		if c == `\\` {
			s.i++
		} else if c == `$` && s.at(0) == `{` && quote != 96 {
			s.i++
			mut braces := 1
			for braces > 0 {
				s.trivia()!
				if s.i >= s.text.len { return error(folder_input_error) }
				if s.literal(depth + 1)! { continue }
				if s.at(0) == `{` { braces++ }
				if s.at(0) == `}` { braces-- }
				s.i++
			}
		}
	}
	return error(folder_input_error)
}

fn (mut s ImportSource) word() string {
	start := s.i
	for s.at(0).is_alnum() || s.at(0) == `_` { s.i++ }
	return s.text[start..s.i]
}

fn source_imports(source string) ![]string {
	if source.len > 65536 || source.contains('\x00') { return error(folder_input_error) }
	mut s := ImportSource{ text: source }
	mut names := map[string]bool{}
	for s.i < source.len {
		s.trivia()!
		if s.i == source.len { break }
		if s.literal(0)! { continue }
		word := s.word()
		if word == '' { s.i++ }
		if word != 'import' { continue }
		mut parts := []string{}
		for {
			s.trivia()!
			part := s.word()
			if part == '' || parts.len >= 54 { return error(folder_input_error) }
			parts << part
			s.trivia()!
			if s.at(0) != `.` { break }
			s.i++
		}
		name := parts.join('/')
		if name.len > 1024 { return error(folder_input_error) }
		names[name] = true
	}
	return names.keys().sorted()
}
