module roomplugins

import v.pref
import v.scanner
import v.token

// The V and TOML scanners share a generated C symbol in V 0.5.3. This
// comparison runs in roomplugins, away from the catalog's TOML parser.
fn reference_imports(source string) ![]string {
	if source.len > 65536 || source.contains('\x00') { return error(folder_input_error) }
	mut files := token.FileSet.new()
	mut file := files.add_file('fixture.v', source.len)
	file.index_lines(source)
	mut scan := scanner.new_scanner(&pref.Preferences{}, .normal)
	scan.init(file, source)
	mut names := map[string]bool{}
	mut kind := scan.scan()
	for kind != .eof {
		if kind != .key_import {
			kind = scan.scan()
			continue
		}
		mut parts := []string{}
		for {
			kind = scan.scan()
			if (kind != .name && !kind.is_keyword()) || parts.len >= 54 {
				return error(folder_input_error)
			}
			parts << scan.lit
			kind = scan.scan()
			if kind != .dot { break }
		}
		name := parts.join('/')
		if name.len > 1024 { return error(folder_input_error) }
		names[name] = true
	}
	if scan.diagnostics.any(it.severity != 'warning:') { return error(folder_input_error) }
	return names.keys().sorted()
}

fn test_v_import_scanner_matches_pinned_compiler() ! {
	for line in [
		'import sdk.worker\nimport modules.core as api\nimport modules.core { field }',
		'import modules.shared /* more /* nest */ */ . color { yellow }',
		'// import nope.line\nimport shared.messages\n/* import nope.block */',
		'const note = "import hidden.a"\nconst raw = r\'import hidden.b\'',
		'const note = "quoted \\"import hidden.b\\""\nimport modules.data',
		'const note = "\${print_msg("import hidden.c")}"',
		'const letter = `a`\nconst escaped = `\\n`',
		'\$if windows {\nimport modules.windows\n} \$else {\nimport modules.unix\n}',
		'import modules.codec as v1\r\nimport modules.codec\r\nimport modules.games',
		'fn example() { println(\$embed_file("import hidden.path").to_string()) }',
		$embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/worker.v').to_string(),
		$embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/server.v').to_string(),
		$embed_file('@VMODROOT/examples/vroom/compiled-facets/modules/messages/labels.v').to_string(),
	] {
		source := 'module main\n' + line + '\n'
		expected := reference_imports(source)!
		assert source_imports(source)! == expected, line
	}
}

fn test_v_import_scanner_rejects_malformed_or_excessive_input() {
	for text in ['import', 'import modules.', 'import ..outside', '/* nested /* comment */',
		'const b = "unterminated', 'import x\x00', 'import ' + 'a.'.repeat(54) + 'x',
		'import ' + 'x'.repeat(1025), 'a'.repeat(65537), '"\${'.repeat(34) + '0' + '}"'.repeat(34)] {
		if _ := source_imports(text) {
			assert false, 'expected a refused source'
		}
	}
}
