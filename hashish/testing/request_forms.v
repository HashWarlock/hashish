module testing

import encoding.utf8
import hashish.internal.model { field, str_field }
import json2

pub const question_type = 'pi.things.question'
const question_duration = i64(604800000)

// Additional version-one declarations are installed by trusted fixture
// code. Acknowledgements take {question} and answer {}, polls take {}
// and answer {vote: bool}. The built-in Question always owns its name.
pub enum RequestShape {
	acknowledgement
	ballot
}

pub struct RequestForm {
pub:
	shape RequestShape
	rule  string = '{"kind":"first"}'
	// A pure resolver, given the serialized tally. Return an empty
	// string to keep waiting. The fixture must never call back into
	// the directory under its own writer lock.
	decide ?fn (string) !string
}

fn valid_request_forms(forms map[string]RequestForm) ! {
	if forms.len > 128 { return error(unavailable) }
	for name, form in forms {
		if !label(name) || name.starts_with('pi.things.') { return error(unavailable) }
		rule := thing_args(form.rule)!
		if form.decide != none {
			if rule.len != 1 || str_field(rule, 'kind') != 'custom' { return error(unavailable) }
		} else {
			request_resolution(rule, [], 0, [])!
		}
	}
}

fn request_text(value json2.Any, min int, max int) bool {
	if value !is string { return false }
	text := value.str()
	if text.len > max * 4 || !utf8.validate_str(text) { return false }
	n := text.runes().len
	return n >= min && n <= max
}

fn question_input(shape string, input json2.Any) ! {
	if input !is map[string]json2.Any { return error('invalid/requestInput') }
	row := input.as_map()
	if shape == 'ballot' {
		if row.len != 0 { return error('invalid/requestInput') }
		return
	}
	if shape == 'acknowledgement' {
		if row.len != 1 || field(row, 'question') !is string {
			return error('invalid/requestInput')
		}
		return
	}
	if shape != 'question' || !request_text(field(row, 'question'), 1, 4000)
		|| row.len != 1 + int('choices' in row) {
		return error('invalid/requestInput')
	}
	if choices := row['choices'] {
		if choices !is []json2.Any || choices.as_array().len !in 2 .. 11
			|| choices.as_array().any(!request_text(it, 1, 400)) {
			return error('invalid/requestInput')
		}
	}
}

fn question_answer(row map[string]json2.Any, answer json2.Any) ! {
	if answer !is map[string]json2.Any { return error('invalid/requestAnswer') }
	value := answer.as_map()
	match str_field(row, 'shape') {
		'ballot' {
			if value.len != 1 || field(value, 'vote') !is bool {
				return error('invalid/requestAnswer')
			}
		}
		'acknowledgement' {
			if value.len != 0 { return error('invalid/requestAnswer') }
		}
		'question' {
			text := field(value, 'text')
			if value.len != 1 || !request_text(text, 1, 4000) {
				return error('invalid/requestAnswer')
			}
			if choices := field(row, 'input').as_map()['choices'] {
				if text !in choices.as_array() { return error('invalid/requestChooseAnswer') }
			}
		}
		else { return error('invalid/requestTypeUnavailable') }
	}
}

fn (v &PeopleView) question_form(name string) !(string, map[string]json2.Any) {
	if name == question_type {
		return 'question', {
			'kind': json2.Any('first')
		}
	}
	form := v.config.request_forms[name] or { return error('invalid/requestTypeUnavailable') }
	return form.shape.str(), thing_args(form.rule)!
}

fn (v &PeopleView) question_available(row map[string]json2.Any) bool {
	shape, rule := v.question_form(str_field(row, 'type')) or { return false }
	return shape == str_field(row, 'shape') && json2.Any(rule) == field(row, 'rule')
}
