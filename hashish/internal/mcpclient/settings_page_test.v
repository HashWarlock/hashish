module mcpclient

fn test_file_managed_rows_only_display_the_registered_transport() {
	t := Transport{kind: 'http', url: 'https://a.example/?first=1&second=2'}
	v := SettingsSnapshot{
		rights: SettingsRights{editor: true, kept: true, generation: 1}
		choice: ServerChoice{transport: t}
	}
	content := settings_fields(v, TransportDraft{url: 'https://other.invalid/'})
	assert content.contains('https://a.example/?first=1&amp;second=2')
	assert content.contains('Connection managed by file')
	assert !content.contains('other.invalid')
	assert content.count('<input') == 1
	assert content.contains('name="alias"') && content.contains('aria-describedby="alias-hint"')
	assert content.contains('id="alias-hint"') && content.contains('mcp__alias__tool')
	assert !content.contains('name="url"') && !content.contains('<select')
	assert settings_fields(SettingsSnapshot{choice: v.choice}, t.draft()) == ''
}

fn test_file_managed_commands_and_folders_are_escaped_text() {
	content := settings_file_rows(TransportDraft{
		kind:    'stdio'
		command: 'review <orders>'
		folder:  '/work/A&B'
	})
	assert content.contains('review &lt;orders&gt;')
	assert content.contains('/work/A&amp;B')
	assert !content.contains('<input') && !content.contains('<orders>')
	assert !settings_file_rows(TransportDraft{kind: 'stdio', command: 'review'}).contains('Folder')
}
