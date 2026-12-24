module toolsearch

// Lowercase Unicode 17 word characters with two-part canonical compositions.
// Each key is the last scalar of NFD(c). Each pair is NFC(the NFD prefix)
// and c, retained if the prefix is one scalar and NFC(prefix + mark) == c.
// Generated with Node 24.22.3. Hangul syllables compose algorithmically.
const composition_pairs = {
	0x300:   'aàeèiìoòuùüǜnǹеѐиѝēḕōṑwẁâầăằêềôồơờưừyỳἀἂἁἃἐἒἑἓἠἢἡἣἰἲἱἳὀὂὁὃὐὒὑὓὠὢὡὣαὰεὲηὴιὶοὸυὺωὼϊῒϋῢ'
	0x301:   'aáeéiíoóuúyýcćlĺnńrŕsśzźüǘgǵåǻæǽøǿϊΐαάεέηήιίϋΰοόυύωώϒϓгѓкќçḉēḗïḯkḱmḿõṍōṓpṕũṹwẃâấăắêếôốơớưứἀἄἁἅἐἔἑἕἠἤἡἥἰἴἱἵὀὄὁὅὐὔὑὕὠὤὡὥ'
	0x302:   'aâeêiîoôuûcĉgĝhĥjĵsŝwŵyŷzẑạậẹệọộ'
	0x303:   'aãnñoõiĩuũvṽâẫăẵeẽêễôỗơỡưữyỹ'
	0x304:   'aāeēiīoōuūüǖäǟȧǡæǣǫǭöȫõȭȯȱyȳиӣуӯgḡḷḹṛṝαᾱιῑυῡ'
	0x306:   'aăeĕgğiĭoŏuŭийуўжӂаӑеӗȩḝạặαᾰιῐυῠ'
	0x307:   'cċeėgġzżaȧoȯbḃdḋfḟhḣmṁnṅpṗrṙsṡśṥšṧṣṩtṫwẇxẋyẏſẛ𐗒𐗉𐗚𐗤'
	0x308:   'aäeëiïoöuüyÿιϊυϋϒϔеёіїаӓәӛжӝзӟиӥоӧөӫэӭуӱчӵыӹhḧõṏūṻwẅxẍtẗ'
	0x309:   'aảâẩăẳeẻêểiỉoỏôổơởuủưửyỷ'
	0x30a:   'aåuůwẘyẙ'
	0x30b:   'oőuűуӳ'
	0x30c:   'cčdďeělľnňrřsštťzžaǎiǐoǒuǔüǚgǧkǩʒǯjǰhȟ'
	0x30f:   'aȁeȅiȉoȍrȑuȕѵѷ'
	0x311:   'aȃeȇiȋoȏrȓuȗ'
	0x313:   'αἀεἐηἠιἰοὀυὐωὠρῤ'
	0x314:   'αἁεἑηἡιἱοὁυὑωὡρῥ'
	0x31b:   'oơuư'
	0x323:   'bḅdḍhḥkḳlḷmṃnṇrṛsṣtṭvṿwẉzẓaạeẹiịoọơợuụưựyỵ'
	0x324:   'uṳ'
	0x325:   'aḁ'
	0x326:   'sștț'
	0x327:   'cçgģkķlļnņrŗsştţeȩdḑhḩ'
	0x328:   'aąeęiįuųoǫ'
	0x32d:   'dḓeḙlḽnṋtṱuṷ'
	0x32e:   'hḫ'
	0x330:   'eḛiḭuṵ'
	0x331:   'bḇdḏkḵlḻnṉrṟtṯzẕhẖ'
	0x342:   'ἀἆἁἇἠἦἡἧἰἶἱἷὐὖὑὗὠὦὡὧαᾶηῆιῖϊῗυῦϋῧωῶ'
	0x345:   'ἀᾀἁᾁἂᾂἃᾃἄᾄἅᾅἆᾆἇᾇἠᾐἡᾑἢᾒἣᾓἤᾔἥᾕἦᾖἧᾗὠᾠὡᾡὢᾢὣᾣὤᾤὥᾥὦᾦὧᾧὰᾲαᾳάᾴᾶᾷὴῂηῃήῄῆῇὼῲωῳώῴῶῷ'
	0x653:   'اآ'
	0x654:   'اأوؤيئەۀہۂےۓ'
	0x655:   'اإ'
	0x93c:   'नऩरऱळऴ'
	0x9be:   'েো'
	0x9d7:   'েৌ'
	0xb3e:   'େୋ'
	0xb56:   'େୈ'
	0xb57:   'େୌ'
	0xbbe:   'ெொேோ'
	0xbd7:   'ஒஔெௌ'
	0xc56:   'ెై'
	0xcc2:   'ೆೊ'
	0xcd5:   'ಿೀೆೇೊೋ'
	0xcd6:   'ೆೈ'
	0xd3e:   'െൊേോ'
	0xd57:   'െൌ'
	0xdca:   'ෙේොෝ'
	0xdcf:   'ෙො'
	0xddf:   'ෙෞ'
	0x102e:  'ဥဦ'
	0x1b35:  'ᬅᬆᬇᬈᬉᬊᬋᬌᬍᬎᬑᬒᬺᬻᬼᬽᬾᭀᬿᭁᭂᭃ'
	0x3099:  'かがきぎくぐけげこごさざしじすずせぜそぞただちぢつづてでとどはばひびふぶへべほぼうゔゝゞカガキギクグケゲコゴサザシジスズセゼソゾタダチヂツヅテデトドハバヒビフブヘベホボウヴワヷヰヸヱヹヲヺヽヾ'
	0x309a:  'はぱひぴふぷへぺほぽハパヒピフプヘペホポ'
	0x110ba: '𑂙𑂚𑂛𑂜𑂥𑂫'
	0x11127: '𑄱𑄮𑄲𑄯'
	0x1133e: '𑍇𑍋'
	0x11357: '𑍇𑍌'
	0x113b8: '𑏅𑎸'
	0x113bb: '𑎄𑎅'
	0x113c2: '𑎋𑎎𑏅𑏂'
	0x113c9: '𑎂𑎃𑎐𑎑𑏅𑏉'
	0x114b0: '𑒹𑒼'
	0x114ba: '𑒹𑒻'
	0x114bd: '𑒹𑒾'
	0x115af: '𑖸𑖺𑖹𑖻'
	0x11930: '𑤵𑤸'
	0x1611e: '𖄡𖄞'
	0x1611f: '𖄦𖄩𖄤𖄡𖄦𖄢𖄧'
	0x16120: '𖄨𖄡𖄨'
	0x16129: '𖄡𖄩'
	0x16d67: '𖵨𖵧𖵣𖵩𖵩𖵪'
}

fn compose(previous rune, next rune) rune {
	if previous >= 0x1100 && previous <= 0x1112 && next >= 0x1161 && next <= 0x1175 {
		return 0xac00 + ((previous - 0x1100) * 21 + next - 0x1161) * 28
	}
	if previous >= 0xac00 && previous <= 0xd7a3 && (previous - 0xac00) % 28 == 0
		&& next >= 0x11a8 && next <= 0x11c2 {
		return previous + next - 0x11a7
	}
	choices := composition_pairs[int(next)] or { return 0 }
	pairs := choices.runes()
	for i := 0; i < pairs.len; i += 2 {
		if pairs[i] == previous { return pairs[i + 1] }
	}
	return 0
}
