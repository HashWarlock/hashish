module roomplugins

// Pi's shared settings schema. The row order and message IDs come from
// the pinned web registrations (MIT, docs/vroom/PI-LICENSE).
pub const places_family = 'pi.harness.places'
pub const review_family = 'pi.vcs.tools'
pub const control_family = 'pi.control.tools'
pub const terminal_family = 'pi.terminals.tools'

const brokered_families = [places_family, review_family, control_family, terminal_family]

struct SwitchKey {
	name    string
	label   string
	line    string
	heading string
}

struct SwitchGroup {
	plugin     string
	title      string
	note       string
	prefix     string
	management string
	rows       []SwitchKey
}

fn switch_group(kind string) !SwitchGroup {
	return match kind {
		places_family {
			SwitchGroup{
				plugin:     'pi.harness'
				title:      'placesTitle'
				note:       'placesNote'
				prefix:     'pi__things__workspace__'
				management: 'pi__harness__places__'
				rows:       [
					SwitchKey{'things', 'placesThings', '', 'placesFind'},
					SwitchKey{'workspaces', 'placesWorkspaces', '', ''},
					SwitchKey{'open', 'placesOpen', 'placesOpenLine', ''},
					SwitchKey{'rename', 'placesRename', 'placesRenameLine', 'placesOrganize'},
					SwitchKey{'remove', 'placesRemove', 'placesRemoveLine', ''},
					SwitchKey{'archive', 'placesArchive', '', ''},
					SwitchKey{'restore', 'placesRestore', '', ''},
					SwitchKey{'archived', 'placesArchived', '', ''},
					SwitchKey{'move', 'placesMove', '', ''},
					SwitchKey{'preview_move', 'placesPreviewMove', 'placesPreviewMoveLine', ''},
					SwitchKey{'hide', 'placesHide', 'placesHideLine', ''},
					SwitchKey{'show_things', 'placesShowThings', 'placesShowThingsLine', ''},
					SwitchKey{'roles', 'placesRoles', '', 'placesAccess'},
					SwitchKey{'candidates', 'placesCandidates', '', ''},
					SwitchKey{'set_role', 'placesSetRole', 'placesSetRoleLine', ''},
					SwitchKey{'set_role_extra', 'placesSetRoleExtra', '', ''},
					SwitchKey{'unset_role', 'placesUnsetRole', '', ''},
					SwitchKey{'set_private', 'placesSetPrivate', '', ''},
					SwitchKey{'preview_private', 'placesPreviewPrivate', 'placesPreviewPrivateLine', ''},
					SwitchKey{'invite', 'placesInvite', 'placesInviteLine', 'placesLinks'},
					SwitchKey{'preview_invite', 'placesPreviewInvite', 'placesPreviewInviteLine', ''},
					SwitchKey{'invites', 'placesInvites', '', ''},
					SwitchKey{'invite_link', 'placesInviteLink', '', ''},
					SwitchKey{'revoke_invite', 'placesRevokeInvite', '', ''},
					SwitchKey{'groups', 'placesGroups', '', 'placesMembership'},
					SwitchKey{'group', 'placesGroup', '', ''},
					SwitchKey{'make_group', 'placesMakeGroup', '', ''},
					SwitchKey{'rename_group', 'placesRenameGroup', '', ''},
					SwitchKey{'remove_group', 'placesRemoveGroup', 'placesRemoveGroupLine', ''},
					SwitchKey{'add_member', 'placesAddMember', '', ''},
					SwitchKey{'remove_member', 'placesRemoveMember', '', ''},
					SwitchKey{'ask', 'placesAsk', '', 'placesQuestions'},
					SwitchKey{'ask_elevation', 'placesAskElevation', 'placesAskElevationLine', ''},
					SwitchKey{'drop_elevation', 'placesDropElevation', '', ''},
					SwitchKey{'request', 'placesRequest', '', ''},
					SwitchKey{'request_schema', 'placesRequestSchema', '', ''},
					SwitchKey{'requests', 'placesRequests', '', ''},
					SwitchKey{'withdraw', 'placesWithdraw', '', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', 'switchesSelection'},
				]
			}
		}
		review_family {
			SwitchGroup{
				plugin:     'pi.vcs'
				title:      'toolsTitle'
				note:       'toolsNote'
				prefix:     'pi__vcs__tools__'
				management: 'pi__vcs__tools__'
				rows:       [
					SwitchKey{'comments', 'toolComments', '', ''},
					SwitchKey{'comment', 'toolComment', '', ''},
					SwitchKey{'reply', 'toolReply', '', ''},
					SwitchKey{'resolve', 'toolResolve', 'toolResolveLine', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', ''},
				]
			}
		}
		control_family {
			SwitchGroup{
				plugin:     'pi.control'
				title:      'toolsTitle'
				note:       'toolsNote'
				prefix:     'pi__control__plugins__'
				management: 'pi__control__tools__'
				rows:       [
					SwitchKey{'apply', 'toolApply', 'toolApplyLine', 'groupRuntime'},
					SwitchKey{'restart', 'toolRestart', 'toolRestartLine', ''},
					SwitchKey{'config', 'toolConfig', '', ''},
					SwitchKey{'errors', 'toolErrors', 'toolErrorsLine', ''},
					SwitchKey{'list', 'toolList', '', 'groupPlugins'},
					SwitchKey{'switch', 'toolSwitch', '', ''},
					SwitchKey{'sources', 'toolSources', '', 'groupSources'},
					SwitchKey{'check_updates', 'toolCheckUpdates', '', ''},
					SwitchKey{'install', 'toolInstall', 'toolInstallLine', ''},
					SwitchKey{'remove', 'toolRemove', 'toolRemoveLine', ''},
					SwitchKey{'update', 'toolUpdate', '', ''},
					SwitchKey{'retry', 'toolRetry', '', ''},
					SwitchKey{'new', 'toolNew', 'toolNewLine', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', 'switchesSelection'},
				]
			}
		}
		terminal_family {
			SwitchGroup{
				plugin:     'pi.terminals'
				title:      'toolsTitle'
				note:       'toolsNote'
				prefix:     'pi__terminals__tools__'
				management: 'pi__terminals__tools__'
				rows:       [
					SwitchKey{'open', 'toolOpen', 'toolOpenLine', ''},
					SwitchKey{'send', 'toolSend', 'toolSendLine', ''},
					SwitchKey{'read', 'toolRead', '', ''},
					SwitchKey{'capture', 'toolCapture', '', ''},
					SwitchKey{'list', 'toolList', '', ''},
					SwitchKey{'close', 'toolClose', 'toolCloseLine', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', ''},
				]
			}
		}
		docs_family {
			SwitchGroup{
				plugin:     'pi.docs'
				title:      'kindTitle'
				note:       'toolsNote'
				prefix:     'pi__docs__tools__'
				management: 'pi__docs__tools__'
				rows:       [
					SwitchKey{'list', 'toolList', '', ''},
					SwitchKey{'read', 'toolRead', '', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', ''},
				]
			}
		}
		mail_family {
			SwitchGroup{
				plugin:     'pi.agent-to-agent'
				title:      'kindTitle'
				note:       'toolsNote'
				prefix:     'pi__agent_to_agent__messages__'
				management: 'pi__agent_to_agent__messages__'
				rows:       [
					SwitchKey{'send', 'toolSend', 'toolSendLine', ''},
					SwitchKey{'answer', 'toolAnswer', '', ''},
					SwitchKey{'stop', 'toolStop', '', ''},
					SwitchKey{'list', 'toolList', '', ''},
					SwitchKey{'manage', 'switchesManage', 'switchesManageLine', ''},
				]
			}
		}
		else { return error(tool_invalid) }
	}
}
