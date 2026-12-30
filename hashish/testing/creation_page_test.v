module testing

import context
import hashish.internal.model { render }
import json2

struct CreateTrace {
	revision string
	cases    []CreatePageCase
}

struct CreatePageCase {
	file  string
	line  int
	title string
	steps []CreatePageStep
}

struct CreatePageStep {
	method   string
	args     string
	expected string
}

struct CreatePageInput {
	rows        []ItemListRow
	kind        string
	makes       []string
	move        bool
	hide        bool
	known       bool
	wanted      string
	catalog     []PageKind
	offers      []PageOffer
	recommended []string
	folded      []string
	query       string
	headings    map[string]string
}

fn test_original_settings_and_new_page() ! {
	trace := json2.decode[CreateTrace]($embed_file('testdata/creation_page.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 27
	mut total := 0
	for c in trace.cases {
		for step in c.steps {
			args := json2.decode[CreatePageInput](step.args, strict: true)!
			listing := ItemListing{ rows: args.rows }
			options := CreationOptions{ kinds: args.makes }
			page := CreatePage{ recommended: args.recommended, folded: args.folded, query: args.query, headings: args.headings }
			result := match step.method {
				'settings' {
					json2.encode(listing.defaults(args.kind, args.makes, args.move, args.hide))
				}
				'effective' {
					json2.encode(listing.defaults(args.kind, [], false, false).effective)
				}
				'offers' {
					json2.encode(options.page_offers(args.catalog, args.wanted, args.known, listing))
				}
				'sections' { json2.encode(page.sections(args.offers)!) }
				else { return error('unknown trace step') }
			}
			assert render(thing_json(result)!, .canonical) == render(thing_json(step.expected)!, .canonical), c.file + ' line ' + c.line.str() + ' ' + c.title + ' ' + result + ' expected ' + step.expected
			total++
		}
	}
	assert total == 42
	println('PASS 11 override and 16 New menu callbacks, 42 decisions')
}

fn test_creation_page_visibility_and_override() ! {
	ctx := context.background()
	h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'ann' })!] })!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	team := thing_json(t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Team","input":{},"by":{"kind":"plugin","plugin":"test"}}', ctx)!)!.str()
	id := thing_json(t.call('make', '{"workspace":"pi","kind":"test.defaults","name":"Root defaults","input":{},"by":{"kind":"plugin","plugin":"test"}}', ctx)!)!.str()
	person := t.person('Kim', [team], 'editor', ctx)!.person
	header := 'Bearer ' + h.token('person', person)!
	w := h.hold_workspace(header, team, ctx)!
	menu := w.creation_menu(ctx)!
	page := CreatePage{
		wanted: 'test.defaults'
		titles: {
			'test.defaults': 'Préférences'
		}
		query:  'pref'
	}
	offers := menu.page(page, ctx)!.things
	assert offers.len == 1 && offers[0].offers[0].overrides == id
	w.edit('hideThing', '{"thing":"' + id + '","shown":false}', ctx)!
	hidden := menu.page(page, ctx)!.things
	assert hidden.len == 1 && !hidden[0].offers[0].overriding && hidden[0].offers[0].overrides == ''
	w.edit('makeThing', '{"kind":"test.defaults","name":"Team defaults","input":{}}', ctx)!
	assert menu.page(page, ctx)!.things.len == 0
	t.call('unsetRole', '{"workspace":"' + team + '","party":{"kind":"person","person":"' + person + '"}}', ctx)!
	if _ := menu.page(page, ctx) {
		assert false
	}
	println('PASS signed New menu, inherited default, Hide, local override, role withdrawal')
}

fn test_creation_page_stable_headings() ! {
	a := PageOffer{'thing', 'a.host', 'a', 'a.machine', 'Équipe', '', false}
	b := PageOffer{'thing', 'a.local', 'a', 'a.machine', 'equipe', '', false}
	c := PageOffer{'thing', 'a.other', 'a', 'a.machine', 'equipe', '', false}
	page := CreatePage{
		headings:    {
			'a.machine': 'Machine'
		}
		recommended: [c.kind]
		folded:      [a.kind, b.kind]
	}
	assert page.interface_offers([a, c, b], 'a.machine')! == [a, b]
	result := page.sections([a, c, b])!
	assert result.recommended == [c] && result.configuration.len == 1 && result.things.len == 0
	search := CreatePage{ ...page, query: 'éq' }
	rows := search.sections([a, c, b])!.things
	assert rows.len == 2 && rows[0].offers == [a] && rows[1].offers == [b]
}
