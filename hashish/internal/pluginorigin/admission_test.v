module pluginorigin

fn test_wildcards_keep_literal_boundaries() {
	assert !part_matches('ab*bc', 'abc')
	assert part_matches('a***b*c', 'aabc')
}
