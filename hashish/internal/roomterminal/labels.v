module roomterminal

import hashish.internal.chord

const captions = [
	chord.TranslationCatalog{
		locale:   'en'
		messages: {
			'rooms':        'Rooms'
			'messages':     'Messages'
			'live':         'Live'
			'pinned':       'Pinned'
			'revision':     'Revision'
			'noRooms':      'No rooms'
			'noMessages':   'No messages'
			'archived':     'Archived'
			'user':         'user'
			'assistant':    'assistant'
			'roomCount':    '{n} rooms'
			'position':     '{i} of {n}'
			'messageCount': 'Message {i} of {n}'
			'message':      'Message {i}'
			'selectHelp':   'Up/Down  Select    Enter  Open    R  Refresh    Q  Quit'
			'pageHelp':     'Left/Right  Pages    Enter  Read    R  Latest    Esc  Rooms    Q  Quit'
			'detailHelp':   'Up/Down  Scroll    Esc  Messages    R  Latest    Q  Quit'
			'shortRooms':   'Enter Open  R Refresh  Q Quit'
			'shortPages':   'H/L Pages  Esc Back  Q Quit'
			'shortDetail':  'Esc Back  R Latest  Q Quit'
			'resize':       'Resize to 30 x 6 or press Q'
		}
	},
	chord.TranslationCatalog{
		locale:   'de'
		messages: {
			'rooms':        'Räume'
			'messages':     'Nachrichten'
			'live':         'Live'
			'pinned':       'Fixiert'
			'revision':     'Version'
			'noRooms':      'Keine Räume'
			'noMessages':   'Keine Nachrichten'
			'archived':     'Archiviert'
			'user':         'Nutzer'
			'assistant':    'Assistent'
			'roomCount':    'Räume {n}'
			'position':     '{i} von {n}'
			'messageCount': 'Nachricht {i} von {n}'
			'message':      'Nachricht {i}'
			'selectHelp':   '↑/↓  Wählen    Enter  Öffnen    R  Aktualisieren    Q  Ende'
			'pageHelp':     '←/→  Seiten    Enter  Lesen    R  Neueste    Esc  Räume    Q  Ende'
			'detailHelp':   '↑/↓  Blättern    Esc  Nachrichten    R  Neueste    Q  Ende'
			'shortRooms':   'Enter Öffnen  R Neu  Q Ende'
			'shortPages':   'H/L Seiten  Esc Zurück  Q Aus'
			'shortDetail':  'Esc Zurück  R Neu  Q Ende'
			'resize':       '30 x 6 nötig, Q zum Beenden'
		}
	},
	chord.TranslationCatalog{
		locale:   'es'
		messages: {
			'rooms':        'Salas'
			'messages':     'Mensajes'
			'live':         'En vivo'
			'pinned':       'Fijado'
			'revision':     'Revisión'
			'noRooms':      'Sin salas'
			'noMessages':   'Sin mensajes'
			'archived':     'Archivada'
			'user':         'usuario'
			'assistant':    'asistente'
			'roomCount':    'Salas {n}'
			'position':     '{i} de {n}'
			'messageCount': 'Mensaje {i} de {n}'
			'message':      'Mensaje {i}'
			'selectHelp':   '↑/↓  Elegir    Enter  Abrir    R  Actualizar    Q  Salir'
			'pageHelp':     '←/→  Páginas    Enter  Leer    R  Último    Esc  Salas    Q  Salir'
			'detailHelp':   '↑/↓  Desplazar    Esc  Mensajes    R  Último    Q  Salir'
			'shortRooms':   'Enter Abrir  R Ver  Q Salir'
			'shortPages':   'H/L Pág.  Esc Atrás  Q Salir'
			'shortDetail':  'Esc Atrás  R Último  Q Salir'
			'resize':       'Amplía a 30 x 6 o pulsa Q'
		}
	},
	chord.TranslationCatalog{
		locale:   'fr'
		messages: {
			'rooms':        'Salons'
			'messages':     'Messages'
			'live':         'En direct'
			'pinned':       'Épinglé'
			'revision':     'Révision'
			'noRooms':      'Aucun salon'
			'noMessages':   'Aucun message'
			'archived':     'Archivé'
			'user':         'utilisateur'
			'assistant':    'assistant'
			'roomCount':    'Salons {n}'
			'position':     '{i} sur {n}'
			'messageCount': 'Message {i} sur {n}'
			'message':      'Message {i}'
			'selectHelp':   '↑/↓  Choisir    Entrée  Ouvrir    R  Actualiser    Q  Quitter'
			'pageHelp':     '←/→  Pages    Entrée  Lire    R  Dernier    Esc  Salons    Q  Quitter'
			'detailHelp':   '↑/↓  Défiler    Esc  Messages    R  Dernier    Q  Quitter'
			'shortRooms':   'Entrée Ouvrir  Q Quitter'
			'shortPages':   'H/L Pages  Esc Retour  Q Fin'
			'shortDetail':  'Esc Retour  R Dernier  Q Fin'
			'resize':       '30 x 6 minimum, Q pour sortir'
		}
	},
	chord.TranslationCatalog{
		locale:   'ja'
		messages: {
			'rooms':        'ルーム'
			'messages':     'メッセージ'
			'live':         'ライブ'
			'pinned':       '固定'
			'revision':     '版'
			'noRooms':      'ルームなし'
			'noMessages':   'メッセージなし'
			'archived':     '保管済み'
			'user':         'ユーザー'
			'assistant':    'アシスタント'
			'roomCount':    'ルーム数 {n}'
			'position':     '{n} 件中 {i} 件目'
			'messageCount': 'メッセージ {i} / {n}'
			'message':      'メッセージ {i}'
			'selectHelp':   '↑/↓ 選択    Enter 開く    R 更新    Q 終了'
			'pageHelp':     '←/→ ページ    Enter 読む    R 最新    Esc ルーム    Q 終了'
			'detailHelp':   '↑/↓ スクロール    Esc 戻る    R 最新    Q 終了'
			'shortRooms':   'Enter 開く  R 更新  Q 終了'
			'shortPages':   'H/L 移動  Esc 戻る  Q 終了'
			'shortDetail':  'Esc 戻る  R 最新  Q 終了'
			'resize':       '30 x 6 以上に拡大か Q で終了'
		}
	},
	chord.TranslationCatalog{
		locale:   'ko'
		messages: {
			'rooms':        '대화방'
			'messages':     '메시지'
			'live':         '실시간'
			'pinned':       '고정'
			'revision':     '버전'
			'noRooms':      '대화방 없음'
			'noMessages':   '메시지 없음'
			'archived':     '보관됨'
			'user':         '사용자'
			'assistant':    '도우미'
			'roomCount':    '대화방 {n}개'
			'position':     '{n}개 중 {i}번째'
			'messageCount': '메시지 {i} / {n}'
			'message':      '메시지 {i}'
			'selectHelp':   '↑/↓ 선택    Enter 열기    R 새로 고침    Q 종료'
			'pageHelp':     '←/→ 페이지    Enter 읽기    R 최신    Esc 목록    Q 종료'
			'detailHelp':   '↑/↓ 스크롤    Esc 메시지    R 최신    Q 종료'
			'shortRooms':   'Enter 열기  R 갱신  Q 종료'
			'shortPages':   'H/L 이동  Esc 뒤로  Q 종료'
			'shortDetail':  'Esc 뒤로  R 최신  Q 종료'
			'resize':       '30 x 6 이상으로 확대, Q 종료'
		}
	},
	chord.TranslationCatalog{
		locale:   'zh-Hans'
		messages: {
			'rooms':        '房间'
			'messages':     '消息'
			'live':         '实时'
			'pinned':       '已固定'
			'revision':     '版本'
			'noRooms':      '暂无房间'
			'noMessages':   '暂无消息'
			'archived':     '已归档'
			'user':         '用户'
			'assistant':    '助手'
			'roomCount':    '共 {n} 个房间'
			'position':     '第 {i} 项，共 {n} 项'
			'messageCount': '消息 {i} / {n}'
			'message':      '消息 {i}'
			'selectHelp':   '↑/↓ 选择    Enter 打开    R 刷新    Q 退出'
			'pageHelp':     '←/→ 翻页    Enter 阅读    R 最新    Esc 房间    Q 退出'
			'detailHelp':   '↑/↓ 滚动    Esc 消息    R 最新    Q 退出'
			'shortRooms':   'Enter 打开  R 刷新  Q 退出'
			'shortPages':   'H/L 翻页  Esc 返回  Q 退出'
			'shortDetail':  'Esc 返回  R 最新  Q 退出'
			'resize':       '放大到 30 x 6 或按 Q 退出'
		}
	},
	chord.TranslationCatalog{
		locale:   'zh-Hant'
		messages: {
			'rooms':        '房間'
			'messages':     '訊息'
			'live':         '即時'
			'pinned':       '已固定'
			'revision':     '版本'
			'noRooms':      '尚無房間'
			'noMessages':   '尚無訊息'
			'archived':     '已封存'
			'user':         '使用者'
			'assistant':    '助理'
			'roomCount':    '共 {n} 個房間'
			'position':     '第 {i} 項，共 {n} 項'
			'messageCount': '訊息 {i} / {n}'
			'message':      '訊息 {i}'
			'selectHelp':   '↑/↓ 選取    Enter 開啟    R 重新整理    Q 離開'
			'pageHelp':     '←/→ 翻頁    Enter 閱讀    R 最新    Esc 房間    Q 離開'
			'detailHelp':   '↑/↓ 捲動    Esc 訊息    R 最新    Q 離開'
			'shortRooms':   'Enter 開啟  R 更新  Q 離開'
			'shortPages':   'H/L 翻頁  Esc 返回  Q 離開'
			'shortDetail':  'Esc 返回  R 最新  Q 離開'
			'resize':       '放大至 30 x 6 或按 Q 離開'
		}
	},
]

const terminal_namespace = 'vroom.terminal'

// Only these compiled-in labels can become terminal chrome. Room titles,
// authors and messages remain data and never enter the translation index.
pub fn (mut b Browser) localize(pick string, preferred []string) !string {
	index := chord.compose_translations([chord.TranslationSource{
		plugin:    'vroom'
		namespace: terminal_namespace
		catalogs:  captions
	}], [])!
	language := index.language(pick, preferred)!
	mut translated := map[string]string{}
	for key, _ in captions[0].messages {
		caption := language.render(terminal_namespace, key)
		translated[key] = caption.text
	}
	b.captions = translated
	return language.locale
}

fn (b Browser) label(key string) string {
	return b.captions[key] or { captions[0].messages[key] }
}

fn (b Browser) number_label(key string, n string) string {
	return b.label(key).replace('{i}', n).replace('{n}', b.total.str())
}
