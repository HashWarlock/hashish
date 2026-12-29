module nativeicu

fn test_model_search_folds_before_word_splitting() ! {
	assert picker_text(' Élan ﬁne!  \u0000 Ａ１２ 𐐀.𝟚 中 文 ')! == 'elan fine a12 𐐨 2 中 文'
	assert picker_text('ΑΘΉΝΑ ΟΣ')! == 'αθηνα ος'
	assert picker_text('a\u0301b')! == 'ab'
	assert picker_text('._/.')! == ''
	assert picker_text('')! == ''
	keys := picker_sort_keys(['Élan','E\u0301lan','Zulu','Alpha'])!
	assert keys[0] == keys[1] && keys[3] < keys[0] && keys[0] < keys[2]
	for bad in ['z'.repeat(8193), [u8(0xff)].bytestr()] {
		if _ := picker_text(bad) { assert false }
		if _ := picker_sort_keys([bad]) { assert false }
	}
}
