module model

pub fn plan_id(id string) bool {
	return id.len in 1 .. 49 && id[0] >= `a` && id[0] <= `z`
		&& id.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

pub fn plan_field(key string) bool {
	return key.len in 1 .. 65 && key[0].is_letter()
		&& key.bytes().all(it.is_alnum() || it in [`_`, `-`])
}

// Lowercase 8-4-4-4-12 wire format. This checks syntax only.
pub fn valid_uuid(id string) bool {
	if id.len != 36 { return false }
	for i, c in id {
		if i in [8, 13, 18, 23] {
			if c != `-` { return false }
		} else if !c.is_digit() && (c < `a` || c > `f`) {
			return false
		}
	}
	return true
}

// A model identifier is an opaque, case-sensitive label. It is never a
// filesystem path, transport address or executable.
pub fn valid_model_id(value string) bool {
	return value.len in 1 .. 129 && value[0].is_alnum()
		&& value.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`, `/`, `:`, `@`])
}

// Ranked from least to most effort. The Vroom session module uses the
// same order for its numeric-only browser interface.
pub const thinking_levels = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']

pub fn valid_thinking_level(value string) bool {
	return value in thinking_levels
}
