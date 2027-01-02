module mcpclient

// Private, server-rendered MCP settings. One panel per authenticated
// page. No client-controlled scope, registry entry or action destination.
import crypto.rand as secure
import encoding.html
import encoding.utf8
import hashish.internal.contracts
import net.urllib
import time

pub struct SettingsTool {
pub:
	name        string
	title       string
	description string
}

pub struct ServerObservation {
pub:
	status    string
	signed_in bool
	tools     []SettingsTool
	failure   ConnectionFailure
}

pub struct SettingsRequest {
pub:
	target     SettingsTarget
	generation i64
	life       string
	revision   string
	route      string
}

// Host functions must resolve this exact selection. Recheck current
// under the host's own writer before starting any connection action.
pub struct SettingsActions {
pub:
	observe fn (SettingsRequest) !ServerObservation @[required]
	perform fn (SettingsRequest, string, fn () bool) ! @[required]
}

fn (s ServerSettings) request(v SettingsSnapshot) SettingsRequest {
	return SettingsRequest{s.target, v.rights.generation, v.row.life, v.row.revision, v.row.route}
}

@[heap]
struct SettingsForm {
	gate &TryGate = &TryGate{}
mut:
	ticket  string
	expires i64
	base    SettingsSnapshot
	actions []string
}

@[noinit]
pub struct SettingsPanel {
	settings ServerSettings
	origin   string
	host     SettingsActions
	form     &SettingsForm
}

pub fn (_ SettingsPanel) str() string { return '[private MCP settings page]' }

pub fn (s ServerSettings) panel(origin string, host SettingsActions) !SettingsPanel {
	if origin_of(origin) != origin || !endpoint(origin + '/settings', origin.starts_with('https://'),
		origin.starts_with('http://127.0.0.1:')) { return error(refused) }
	return SettingsPanel{s, origin, host, &SettingsForm{}}
}

fn settings_page(code int, body string) SignInPage {
	return SignInPage{code, {
		'Content-Type': 'text/html; charset=utf-8'
		'Cache-Control': 'private, no-store'
		'Referrer-Policy': 'same-origin'
		'X-Content-Type-Options': 'nosniff'
		'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'"
	}, body}
}

fn settings_params(body string) !map[string]string {
	if body.len == 0 || body.len > 262144 || body.count('&') > 6 { return error(refused) }
	mut params := map[string]string{}
	for pair in body.split('&') {
		key, raw := pair.split_once('=') or { return error(refused) }
		if key !in ['ticket','action','alias','kind','url','command','folder'] || key in params {
			return error(refused)
		}
		value := urllib.query_unescape(raw) or { return error(refused) }
		if !utf8.validate_str(value) || value.bytes().any(it < 32 || it == 127) { return error(refused) }
		params[key] = value
	}
	return params
}

fn (v SettingsSnapshot) buttons(watch ServerObservation) []string {
	if !v.rights.editor || v.rights.inherited { return []string{} }
	login := contracts.mcp_settings_login(v.rights.fields(), v.choice.transport.kind == 'http',
		watch.status == 'signIn', watch.signed_in)
	mut buttons := []string{}
	if v.rights.fields() >= 2 { buttons << 'save' }
	if login != 0 { buttons << 'sign-in' }
	if login == 2 { buttons << 'sign-out' }
	buttons << 'reconnect'
	return buttons
}

fn editor_line(issue string) string {
	return match issue {
		'saved' { 'Settings saved.' }
		'unchanged' { 'Settings are up to date.' }
		'missingUrl' { 'Enter a valid HTTP or HTTPS address.' }
		'missingCommand' { 'Enter a command with complete arguments.' }
		'badFolder' { 'Use a full folder path.' }
		'badAlias' { 'Check the alias and try again.' }
		'registration' { 'Choose a registered connection.' }
		'conflict' { 'Settings changed elsewhere. Review the latest values.' }
		'retry' { 'Connection change declined. Check access and retry.' }
		'action' { 'Connection action unavailable.' }
		else { '' }
	}
}

fn settings_tools(watch ServerObservation, transport string) !string {
	if watch.tools.len > 1024 { return error(refused) }
	label := match watch.status {
		'connected' { 'Connected' }
		'connecting' { 'Connecting' }
		'failed' { 'Connection failed' }
		'signIn' { 'Sign-in required' }
		else { return error(refused) }
	}
	mut content := '<p role="status">' + label + '</p>'
	problem := connection_problem(watch.status, transport, watch.failure, map[string]string{})!
	if problem.key != '' {
		content += '<p role="alert">' + html.escape(problem.message) + '</p>'
		if problem.details != '' {
			content += '<details><summary>Technical details</summary><code>' +
				html.escape(problem.details) + '</code></details>'
		}
	}
	content += '<details><summary>Tools · ' + watch.tools.len.str() + '</summary>'
	if watch.tools.len == 0 { content += '<p>No tools available.</p>' }
	for tool in watch.tools {
		if tool.name.len > 256 || tool.title.len > 512 || tool.description.len > 4096 { return error(refused) }
		title := if tool.title != '' { tool.title } else { tool.name }
		content += '<section><b>' + html.escape(title) + '</b><p>' + html.escape(tool.description) + '</p></section>'
		if content.len > 1048576 { return error(refused) }
	}
	return content + '</details>'
}

fn editor_input(label string, key string, value string, fixed bool) string {
	mode := if fixed { ' readonly' } else { ' name="' + key + '"' }
	hint := if key == 'alias' && !fixed { ' aria-describedby="alias-hint"' } else { '' }
	return '<label>' + label + '<input autocomplete="off" spellcheck="false"' + mode + hint +
		' value="' + html.escape(value) + '"></label>'
}

// Use the registered transport for file-managed rows. The editable
// alias is the only configuration field submitted with the save ticket.
fn settings_file_rows(t TransportDraft) string {
	mut rows := '<section aria-label="File-managed connection"><p>Connection managed by file.</p><dl>'
	if t.kind == 'http' {
		rows += '<dt>Address</dt><dd>' + html.escape(t.url) + '</dd>'
	} else {
		rows += '<dt>Command</dt><dd>' + html.escape(t.command) + '</dd>'
		if t.folder != '' { rows += '<dt>Folder</dt><dd>' + html.escape(t.folder) + '</dd>' }
	}
	return rows + '</dl></section>'
}

fn settings_fields(v SettingsSnapshot, draft TransportDraft) string {
	fields := v.rights.fields()
	if fields == 0 { return '' }
	mut form := '<h2>Configuration</h2>' + editor_input('Alias', 'alias', v.row.alias, fields == 1)
	if fields >= 2 {
		form += '<p id="alias-hint">Agents see tools as <code>mcp__alias__tool</code>.</p>'
	}
	if fields == 2 { form += settings_file_rows(v.choice.transport.draft()) }
	if fields == 3 {
		selected := if draft.kind == 'stdio' { ' selected' } else { '' }
		form += '<label>Connection<select name="kind"><option value="http">HTTP</option><option value="stdio"'
			+ selected + '>Local program</option></select></label>'
	}
	if fields == 3 || (fields == 1 && draft.kind == 'http') {
		form += '<div class="web">' + editor_input('Address','url',draft.url,fields < 3) + '</div>'
	}
	if fields == 3 || (fields == 1 && draft.kind == 'stdio') {
		form += '<div class="program">' + editor_input('Command','command',draft.command,fields < 3)
			+ editor_input('Folder','folder',draft.folder,fields < 3) + '</div>'
	}
	if fields >= 2 {
		form += '<nav><button name="action" value="save">Save</button><a href="">Reload</a></nav>'
	}
	return form
}

const settings_style = '<style>
main{max-width:40rem;margin:clamp(0rem,4vh,4rem) auto}
details{border-block:1px solid #deddd7;margin:1rem 0;padding:.8rem 0}
summary{font-weight:600;cursor:pointer;min-height:2rem}
section{padding:.8rem 0 0}section p{margin:.2rem 0}article{overflow-wrap:anywhere}
nav,form{display:flex;gap:.7rem;align-items:center;flex-wrap:wrap;margin-top:1rem}
form{display:block}h2{font-size:1.15rem;margin:1.5rem 0 .5rem}
label{display:block;font-size:.92rem;font-weight:600;margin:.8rem 0}
input,select{display:block;font:400 1rem/1.5 system-ui;color:inherit;background:white;width:100%;
border:1px solid #99998d;border-radius:.5rem;padding:.65rem;margin-top:.3rem;min-height:46px}
dt{font-weight:600}dd{margin:.25rem 0 .7rem;overflow-wrap:anywhere}\n#alias-hint{font-size:.92rem;margin:.25rem 0 1rem}
input[readonly]{background:#f6f5f1}a{color:inherit;padding:.55rem}
button:not([value=save]){background:#f3f2ec}
form:has(option[value=stdio]:checked) .web,form:has(option[value=http]:checked) .program{display:none}
</style>'

fn (p SettingsPanel) render(v SettingsSnapshot, issue string, draft TransportDraft) !SignInPage {
	mut f := p.form
	f.ticket = ''
	watch := p.host.observe(p.settings.request(v))!
	if p.settings.snapshot()! != v { return error(refused) }
	f.base = v
	f.actions = v.buttons(watch)
	mut body := '<h1>' + html.escape(v.choice.peer.name) + '</h1>' + settings_tools(watch, v.choice.transport.kind)!
	if v.rights.source != '' {
		body += '<p>Managed by ' + html.escape(v.rights.source) + '</p>'
		if v.rights.source == 'Radius' && v.rights.account { body += '<a href="/account/radius">Radius account</a>' }
	}
	if issue != '' {
		role := if issue in ['saved','unchanged'] { 'status' } else { 'alert' }
		body += '<p role="' + role + '">' + editor_line(issue) + '</p>'
	}
	mut hidden := ''
	if f.actions.len != 0 {
		f.ticket = secure.bytes(32)!.hex()
		f.expires = time.now().unix() + 300
		hidden = '<input type="hidden" name="ticket" value="' + f.ticket + '">'
	}
	if v.rights.fields() != 0 {
		fields := settings_fields(v, draft)
		body += if v.rights.fields() == 1 { fields } else { '<form method="post">' + hidden + fields + '</form>' }
	}
	if 'reconnect' in f.actions {
		body += '<form method="post">' + hidden + '<nav>'
		for action in f.actions {
			if action == 'save' { continue }
			label := match action {
				'sign-in' { if 'sign-out' in f.actions { 'Sign in again' } else { 'Sign in' } }
				'sign-out' { 'Sign out' }
				else { 'Reconnect' }
			}
			body += '<button name="action" value="' + action + '">' + label + '</button>'
		}
		body += '</nav></form>'
	}
	return settings_page(200, '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
		+ '<title>Server settings · Vroom</title>' + sign_in_style + settings_style +
		'</head><body><main><article><header><strong>vroom</strong>Server settings</header>' + body + '</article></main></body></html>')
}

// Mount only on a private route. Supply the authenticated principal and
// reject duplicate Origin and Content-Type headers in the HTTP adapter.
pub fn (p SettingsPanel) serve(principal string, method string, origin string, media string, body string) SignInPage {
	no := settings_page(403, 'Settings unavailable')
	if principal != p.settings.target.principal { return no }
	mut f := p.form
	if !f.gate.enter() { return settings_page(409, 'Settings busy') }
	defer { f.gate.leave() }
	if method == 'GET' && body == '' {
		v := p.settings.snapshot() or { return no }
		return p.render(v, '', v.choice.transport.draft()) or { no }
	}
	if method != 'POST' || origin != p.origin || media != 'application/x-www-form-urlencoded'
		|| f.ticket == '' { return no }
	params := settings_params(body) or { return no }
	action := params['action']
	once := params['ticket'] == f.ticket && time.now().unix() < f.expires
	if !once || action !in f.actions { return no }
	f.ticket = ''
	base := f.base
	before := p.settings.snapshot() or { return no }
	if !contracts.mcp_settings_post(principal == p.settings.target.principal, origin == p.origin,
		once, base.rights == before.rights && base.row.life == before.row.life,
		base.rights.generation, before.rights.generation) { return no }
	mut issue := ''
	mut retry := ?TransportDraft(none)
	if action == 'save' {
		fixed := base.rights.fields() == 2
		if 'alias' !in params || (fixed && params.len != 3) || (!fixed && params.len != 7) { return no }
		draft := if fixed { base.choice.transport.draft() } else {
			TransportDraft{params['kind'], params['url'], params['command'], params['folder']}
		}
		change := p.settings.save(base, params['alias'], draft)
		issue = if change.issue != '' { change.issue } else if change.alias || change.route { 'saved' } else { 'unchanged' }
		if issue == 'retry' {
			// Redisplay only a reviewed choice, never untrusted hidden fields.
			t := draft.checked() or { return no }
			retry = t.draft()
		}
	} else {
		if params.len != 2 || before != base { return no }
		request := p.settings.request(before)
		watch := p.host.observe(request) or { return no }
		current := fn [p, before] () bool { return p.settings.active(before) }
		if action !in before.buttons(watch) || !current() { return no }
		p.host.perform(request, action, current) or { issue = 'action' }
	}
	after := p.settings.snapshot() or { return no }
	if after.rights != base.rights || after.row.life != base.row.life { return no }
	if pending := retry {
		if after.row.route == before.row.route {
			return p.render(after, issue, pending) or { no }
		}
		issue = 'conflict'
	}
	return p.render(after, issue, after.choice.transport.draft()) or { no }
}
