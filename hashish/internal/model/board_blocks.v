module model

// Pure formatting shared by the board adapter and the durable reducer.
// Recompute both blocks on replay so the typed entry cannot describe
// one selection to the person and a different one to the model.
import json2

fn board_attribute(value string) string {
	return value.replace('&', '&amp;').replace('"', '&quot;').replace('<', '&lt;').replace('>', '&gt;')
}

pub fn board_sender(person string, name string) string {
	return '<sender kind="person" person="' + board_attribute(person) + '" name="' + board_attribute(name) + '"/>'
}

pub fn board_selection(board string, name string, region map[string]json2.Any, note json2.Any) string {
	mut line := '<canvas-send board="' + board_attribute(board) + '" name="' + board_attribute(name) + '">\n<region'
	for k in ['x', 'y', 'w', 'h'] { line += ' ' + k + '="' + field(region, k).str() + '"' }
	line += '/>'
	if note is string { line += '\n<note>' + board_attribute(note) + '</note>' }
	return line + '\n</canvas-send>'
}
