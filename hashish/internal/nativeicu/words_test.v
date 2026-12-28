module nativeicu

import encoding.utf16

fn test_native_unicode_calls_use_explicit_lengths() ! {
	assert utf16.decode_strict(nfc('E\u0301\u0000문')!)! == 'É\u0000문'
	assert utf16.decode_strict(lowercase(utf16.encode('İΣ ΟΣ 𐐀'))!)! == 'i\u0307ς ος 𐐨'
	observed := words(utf16.encode('搜索文档  🤝  a\u0000b ภาษาไทย'))!
	assert observed == ['搜索', '文', '档', 'a', 'b', 'ภาษา', 'ไทย']
	assert words(utf16.encode('🐈 ‼'))! == []string{}
	assert words([]u16{})! == []string{}
}

fn test_native_limits_and_bad_surrogates() {
	for units in [[u16(0xd800)], [u16(0xdc00)], [u16(97), 0xd800, 98]] {
		words(units) or {
			assert err.msg() == invalid
			continue
		}
		assert false
	}
	lowercase([]u16{len: 524289}) or {
		assert err.msg() == invalid
		return
	}
	assert false
}

fn parallel_segments(text string, word string) !bool {
	for _ in 0 .. 64 {
		input := lowercase(nfc(text)!)!
		if words(input)! != [word] { return false }
	}
	return true
}

fn test_parallel_iterators_do_not_share_a_cursor() ! {
	a := spawn parallel_segments('Cafe\u0301', 'café')
	b := spawn parallel_segments('北京', '北京')
	c := spawn parallel_segments('ΟΣ', 'ος')
	d := spawn parallel_segments('İSTANBUL', 'i\u0307stanbul')
	first := a.wait()!
	second := b.wait()!
	third := c.wait()!
	fourth := d.wait()!
	assert first && second && third && fourth
}
