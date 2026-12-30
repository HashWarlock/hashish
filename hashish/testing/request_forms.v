module testing

import encoding.utf8
import hashish.internal.model { field, str_field }
import json2

pub const question_type = 'pi.things.question'
const question_duration = i64(604800000)

// Additional declarations are installed by trusted fixture
// code. Acknowledgements take {question} and answer {}, polls take {}
// and answer {vote: bool}. The built-in Question always owns its name.
pub enum RequestShape {
	acknowledgement
	ballot
	declared
}

pub struct RequestForm {
pub:
	worker_raise  bool
	raised_by     string
	notice        bool   = true
	version       int    = 1
	lasts         i64    = question_duration
	tally         string = 'always'
	title         string
	input_schema  string
	answer_schema string
	result_schema string
	migrate       ?RequestMigration
	describe      ?fn (string) !string
	shape         RequestShape
	rule          string = '{"kind":"first"}'
	// A pure resolver, given the serialized tally. Return an empty
	// string to keep waiting. The fixture must never call back into
	// the directory under its own writer lock.
	decide ?fn (string) !string
}

fn valid_request_forms(forms map[string]RequestForm) ! {
	if forms.len > 128 { return error(unavailable) }
	for name, form in forms {
		if !name.contains('.') || name.starts_with('pi.things.') { return error(unavailable) }
		define_request(name.all_before_last('.'), name.all_after_last('.'), form)!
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
	if shape == 'make' {
		if !make_kind_name(str_field(row, 'kind')) || row.len != 2 + int('prefill' in row)
			|| make_category(row) !in [1, 2] {
			return error('invalid/requestInput')
		}
		if suggested := row['prefill'] {
			if !valid_make_prefill(suggested) || (make_category(row) == 2 && 'input' in suggested.as_map()) {
				return error('invalid/requestInput')
			}
		}
		return
	}
	if shape == 'elevation' {
		if row.len == 0 { return }
		history := field(row, 'renewal').as_map()
		if row.len != 1 || history.len != 2 || !label(str_field(history, 'workspace')) {
			return error('invalid/requestInput')
		}
		people_time(field(history, 'lasted'))!
		return
	}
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
		'make' {
			if value.len != 2 || !make_kind_name(str_field(value, 'kind')) || !directory_name(str_field(value, 'name')) {
				return error('invalid/requestAnswer')
			}
		}
		'elevation' {
			if value.len != 2 || !label(str_field(value, 'workspace')) {
				return error('invalid/requestAnswer')
			}
			people_time(field(value, 'until')) or { return error('invalid/requestAnswer') }
		}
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

fn (v &PeopleView) question_form(name string) !(string, map[string]json2.Any, RequestForm) {
	if name == make_request_type {
		return 'make', {
			'kind': json2.Any('first')
		}, RequestForm{ worker_raise: true, raised_by: 'agents' }
	}
	if name == question_type {
		return 'question', {
			'kind': json2.Any('first')
		}, RequestForm{}
	}
	decl := v.accepted_form(name)!
	return decl.form.shape.str(), thing_args(decl.form.rule)!, decl.form
}

fn (v &PeopleView) question_available(row map[string]json2.Any) bool {
	v.interpret_request(row) or { return false }
	return true
}
