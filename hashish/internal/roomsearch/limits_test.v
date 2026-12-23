module roomsearch

fn test_utf16_search_limits() ! {
	validate('', false, 0, 100)!
	validate('漢'.repeat(200), false, 0, 36)!
	validate('🌍'.repeat(100), false, 0, 1)!
	validate('🌍'.repeat(250), true, 2147483647, 20)!
	for too_long in ['🌍'.repeat(100) + 'x', 'a'.repeat(201), '漢'.repeat(201)] {
		if _ := validate(too_long, false, 0, 1) { assert false }
	}
	if _ := validate('a'.repeat(501), true, 0, 1) { assert false }
	if _ := validate('🌍'.repeat(251), true, 1, 1) { assert false }
	if _ := validate('', true, 0, 1) { assert false }
	if _ := validate('abc', false, 1, 1) { assert false }
	if _ := validate('abc', true, -1, 1) { assert false }
	if _ := validate('abc', true, 1, 0) { assert false }
	if _ := validate('abc', true, 1, 21) { assert false }
	if _ := validate('abc', false, 0, 101) { assert false }
	if _ := validate([u8(0xc2)].bytestr(), false, 0, 1) { assert false }
}
