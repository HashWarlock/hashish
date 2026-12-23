module chord

// Common language and region aliases, plus likely scripts for catalog
// matching. The comparison fixture records the tested Intl cases.
fn locale_alias(lang string) string {
	return match lang {
		'in', 'ind' { 'id' }
		'iw', 'heb' { 'he' }
		'ji', 'yid' { 'yi' }
		'jw', 'jav' { 'jv' }
		'mo', 'ron', 'rum' { 'ro' }
		'sh', 'hbs', 'cnr', 'srp' { 'sr' }
		'tl' { 'fil' }
		'prs', 'tnf', 'drw' { 'fa' }
		'swc' { 'sw' }
		'cmn', 'zho', 'chi' { 'zh' }
		'deu', 'ger' { 'de' }
		'eng' { 'en' }
		'fra', 'fre' { 'fr' }
		'spa' { 'es' }
		'kor' { 'ko' }
		'jpn' { 'ja' }
		'por' { 'pt' }
		'ita' { 'it' }
		'rus' { 'ru' }
		'ara' { 'ar' }
		'hin' { 'hi' }
		else { lang }
	}
}

fn locale_region(region string) string {
	return match region {
		'UK', '826' { 'GB' }
		'BU' { 'MM' }
		'AN' { 'CW' }
		'CS', 'YU' { 'RS' }
		'CT' { 'KI' }
		'DY' { 'BJ' }
		'FQ', 'NQ' { 'AQ' }
		'FX' { 'FR' }
		'HV' { 'BF' }
		'JT', 'MI', 'PU', 'WK' { 'UM' }
		'NH' { 'VU' }
		'NT' { 'SA' }
		'PC' { 'FM' }
		'QU' { 'EU' }
		'RH' { 'ZW' }
		'SU' { 'RU' }
		'DD', '278', '280', '276' { 'DE' }
		'TP' { 'TL' }
		'ZR' { 'CD' }
		'YD' { 'YE' }
		'PZ' { 'PA' }
		'VD' { 'VN' }
		'840' { 'US' }
		'156' { 'CN' }
		'158' { 'TW' }
		'344' { 'HK' }
		'446' { 'MO' }
		'392' { 'JP' }
		'410' { 'KR' }
		'250' { 'FR' }
		'724' { 'ES' }
		'076' { 'BR' }
		'356' { 'IN' }
		else { region }
	}
}

fn locale_script(locale string) string {
	parts := locale.split('-')
	lang := parts[0]
	next := parts[1] or { '' }
	if next.len == 4 && next[0].is_letter() { return next }
	match lang + '-' + next {
		'zh-AU', 'zh-BN', 'zh-GB', 'zh-GF', 'zh-HK', 'zh-ID', 'zh-MO', 'zh-PA', 'zh-PF', 'zh-PH',
		'zh-SR', 'zh-TH', 'zh-TW', 'zh-US', 'zh-VN', 'und-TW', 'und-HK', 'und-MO' {
			return 'Hant'
		}
		'yue-CN', 'und-CN' { return 'Hans' }
		'sr-ME', 'sr-RO', 'sr-TR', 'ky-TR' { return 'Latn' }
		'az-RU', 'ku-AM', 'ku-AZ', 'ku-GE', 'ku-TM', 'ug-KZ', 'ug-MN', 'uz-CN' { return 'Cyrl' }
		'az-IQ', 'az-IR', 'pa-PK', 'ku-IQ', 'ku-IR', 'ku-LB', 'ha-CM', 'ha-SD',
		'kk-AF', 'kk-CN', 'kk-IR', 'kk-MN', 'uz-AF', 'ms-CC', 'tg-PK', 'ky-CN',
		'und-EG', 'und-IR', 'und-PK', 'und-SA' {
			return 'Arab'
		}
		'sd-IN', 'und-IN', 'pi-IN' { return 'Deva' }
		'pi-LK' { return 'Sinh' }
		'pi-MM' { return 'Mymr' }
		'pi-TH' { return 'Thai' }
		'mn-CN' { return 'Mong' }
		'und-IL' { return 'Hebr' }
		else {}
	}
	return match lang {
		'zh' { 'Hans' }
		'yue' { 'Hant' }
		'ja' { 'Jpan' }
		'ko' { 'Kore' }
		'ab', 'av', 'ba', 'be', 'bg', 'ce', 'cu', 'cv', 'kk', 'kv', 'ky', 'mk', 'mn', 'os', 'ru',
		'sr', 'tg', 'tt', 'uk' {
			'Cyrl'
		}
		'ar', 'fa', 'ks', 'ps', 'sd', 'ug', 'ur', 'ckb', 'bal', 'sdh' { 'Arab' }
		'he', 'yi' { 'Hebr' }
		'dv' { 'Thaa' }
		'syr' { 'Syrc' }
		'nqo' { 'Nkoo' }
		'rhg' { 'Rohg' }
		'am', 'ti' { 'Ethi' }
		'as', 'bn' { 'Beng' }
		'bh', 'hi', 'mr', 'ne', 'sa' { 'Deva' }
		'bo', 'dz' { 'Tibt' }
		'cr', 'iu', 'oj' { 'Cans' }
		'ae' { 'Avst' }
		'el' { 'Grek' }
		'gu' { 'Gujr' }
		'hy' { 'Armn' }
		'ii' { 'Yiii' }
		'ka' { 'Geor' }
		'km' { 'Khmr' }
		'kn' { 'Knda' }
		'lo' { 'Laoo' }
		'ml' { 'Mlym' }
		'my' { 'Mymr' }
		'or' { 'Orya' }
		'pa' { 'Guru' }
		'si' { 'Sinh' }
		'ta' { 'Taml' }
		'te' { 'Telu' }
		'th' { 'Thai' }
		'fil', 'und', 'aa', 'af', 'ak', 'an', 'ay', 'az', 'bi', 'bm', 'br', 'bs', 'ca', 'ch', 'co',
		'cs', 'cy', 'da', 'de', 'ee', 'en', 'eo', 'es', 'et', 'eu', 'ff', 'fi', 'fj', 'fo', 'fr',
		'fy', 'ga', 'gd', 'gl', 'gn', 'gv', 'ha', 'ho', 'hr', 'ht', 'hu', 'hz', 'ia', 'id', 'ie',
		'ig', 'ik', 'io', 'is', 'it', 'jv', 'kg', 'ki', 'kj', 'kl', 'kr', 'ku', 'kw', 'la', 'lb',
		'lg', 'li', 'ln', 'lt', 'lu', 'lv', 'mg', 'mh', 'mi', 'ms', 'mt', 'na', 'nb', 'nd', 'ng',
		'nl', 'nn', 'no', 'nr', 'nv', 'ny', 'oc', 'om', 'pi', 'pl', 'pt', 'qu', 'rm', 'rn', 'ro',
		'rw', 'sc', 'se', 'sg', 'sk', 'sl', 'sm', 'sn', 'so', 'sq', 'ss', 'st', 'su', 'sv', 'sw',
		'tk', 'tn', 'to', 'tr', 'ts', 'tw', 'ty', 'uz', 've', 'vi', 'vo', 'wa', 'wo', 'xh', 'yo',
		'za', 'zu' {
			'Latn'
		}
		else { '' }
	}
}

fn locale_direction(locale string) string {
	if locale_script(locale) in ['Adlm', 'Arab', 'Hebr', 'Mand', 'Nkoo', 'Rohg', 'Samr', 'Syrc',
		'Thaa', 'Yezi'] {
		return 'rtl'
	}
	return 'ltr'
}
