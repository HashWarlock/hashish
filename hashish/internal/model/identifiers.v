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
