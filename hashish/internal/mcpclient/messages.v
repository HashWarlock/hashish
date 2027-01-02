module mcpclient

// English MCP catalog adapted from Pi messages.ts (MIT, docs/vroom/PI-LICENSE).
// The host may supply a translated template per key. Values are inserted
// once as plain text. Renderers remain responsible for output escaping.
import encoding.utf8

const messages_en = {
	'kindTitle':                   'MCP server'
	'tickRead':                    'View status and tools'
	'tickUse':                     'Use tools'
	'tickEdit':                    'Edit, reconnect and sign in'
	'tickConfigure':               'Edit and reconnect'
	'configuration':               'Configuration'
	'connectsThrough':             'Connection'
	'http':                        'Web address'
	'stdio':                       'Local program'
	'url':                         'Address'
	'urlPlaceholder':              'https://example.com/mcp'
	'command':                     'Command'
	'commandPlaceholder':          'server --local'
	'folder':                      'Folder'
	'folderPlaceholder':           'Home folder'
	'stdioLine':                   'Vroom starts this program under the local account and communicates through standard input and output.'
	'missingUrl':                  'Enter a valid HTTP or HTTPS address.'
	'missingCommand':              'Enter a command with complete arguments.'
	'badFolder':                   'Use a full folder path.'
	'save':                        'Save'
	'alias':                       'Alias'
	'aliasPlaceholder':            'Server name'
	'aliasLine':                   'Agents see tools as mcp__alias__tool.'
	'reconnect':                   'Reconnect'
	'tools':                       'Tools'
	'noTools':                     'No tools available.'
	'connecting':                  'Connecting'
	'connected':                   'Connected'
	'connectedTools':              'Connected · {0} tools'
	'signIn':                      'Sign-in required'
	'failed':                      'Connection failed'
	'retrying':                    'Vroom will retry shortly.'
	'details':                     'Details'
	'copied':                      'Copied'
	'unreachable':                 'The server is unreachable. Check the address and server status.'
	'machineHttpUnsupported':      'Update the session host to enable HTTP requests.'
	'httpStatus':                  'The server returned HTTP {0}. Check the address.'
	'notMcp':                      'The address did not respond as an MCP server.'
	'serverError':                 'The server returned an error.'
	'noProgram':                   'Check the program, folder and permissions.'
	'exited':                      'The program exited before it responded.'
	'closed':                      'The server closed the connection.'
	'timedOut':                    'The server did not respond in time.'
	'connectFailed':               'Vroom could not connect to this server.'
	'signInNeeded':                'Sign in to connect to this server.'
	'signInAgainNeeded':           'Sign in again to reconnect.'
	'signInBrowser':               'Sign in through the browser'
	'signInLoopback':              'Use a local return address'
	'signInAction':                'Sign in'
	'signInAgainAction':           'Sign in again'
	'signOut':                     'Sign out'
	'signInRequestTitle':          'Sign in to {0}'
	'signInRequestFinish':         'Done'
	'signInRequestDecline':        'Decline'
	'signInRequestUnavailable':    'Sign-in is unavailable for this server.'
	'signInRequestFailed':         'Your reply could not be delivered. Try again.'
	'addressChanged':              'The address changed during sign-in. Sign in again.'
	'stdioNeedsDevice':            'Running a program requires access to this device.'
	'notConnected':                'The server is disconnected.'
	'movingToSource':              'Updating the address for this account.'
	'sourceFixed':                 'The account provider manages the address and sign-in.'
	'sourceGoneLabel':             'Unavailable account'
	'sourceGoneProblem':           'The account for this connection is unavailable.'
	'keptField':                   'The address is managed in {0}.'
	'managedBy':                   'Managed by {0}'
	'filesTitle':                  'mcp.json'
	'filesTickRead':               'View active server files'
	'filesTickEdit':               'Select active server files'
	'filesNote':                   'Programs run on the session host. Only enable files you trust.'
	'machineFile':                 'Machine file'
	'projectFile':                 'Project file'
	'servers':                     'Servers'
	'filesHidden':                 'Servers from mcp.json are disabled here and in child workspaces.'
	'noMachine':                   'Agents cannot run programs on this device.'
	'filesReading':                'Reading files'
	'filesStopped':                'Servers will start with the session.'
	'filesNone':                   'No servers from mcp.json are active.'
	'filesOther':                  'A nearer mcp.json setting applies to this session.'
	'notLoaded':                   '{0} · Not loaded'
	'usesSettingsServer':          'Uses the registered server for {0}.'
	'fileOff':                     'Enable {0} to load this file.'
	'projectFileOff':              'Enable the project file to load {0}. Override the inherited project setting first.'
	'filesNoMachine':              'Agents cannot run servers from mcp.json on this device.'
}

fn message_text(text string) bool {
	return text.len <= 4096 && utf8.validate_str(text) && !text.bytes().any(it < 32 || it == 127)
}

pub fn mcp_message(key string, values []string, translations map[string]string) !string {
	english := messages_en[key] or { return error(refused) }
	arity := int(english.contains('{0}'))
	if values.len != arity { return error(refused) }
	mut template := translations[key] or { english }
	if !message_text(template) || template == '' || (arity == 0 && template.contains('{0}')) {
		return error(refused)
	}
	if arity == 0 { return template }
	value := values[0]
	if !message_text(value) { return error(refused) }
	if key in ['connectedTools', 'httpStatus'] && (value.len !in 1 .. 10 || !value.bytes().all(it.is_digit())
		|| value.int().str() != value) { return error(refused) }
	if key == 'connectedTools' && value == '1' && key !in translations {
		template = 'Connected · 1 tool'
	}
	if key == 'signInRequestTitle' && value == '' && key !in translations {
		template = 'Sign in to an MCP server'
	}
	if template.count('{0}') > 1 { return error(refused) }
	return template.replace('{0}', value)
}
