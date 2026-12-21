module model

pub fn plan_id(id string) bool {
	return id.len in 1 .. 49 && id[0] >= `a` && id[0] <= `z`
		&& id.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

pub fn plan_field(key string) bool {
	return key.len in 1 .. 65 && key[0].is_letter()
		&& key.bytes().all(it.is_alnum() || it in [`_`, `-`])
}
