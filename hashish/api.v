module hashish

import hashish.internal.auth
import hashish.internal.catalog
import hashish.internal.chord
import hashish.internal.dashboard
import hashish.internal.durable
import hashish.internal.engine
import hashish.internal.github
import hashish.internal.mcpclient
import hashish.internal.model
import hashish.internal.pipelines
import hashish.internal.pluginworker
import hashish.internal.registryreader
import hashish.internal.roombridge
import hashish.internal.roomcoding
import hashish.internal.roomcontext
import hashish.internal.roomdebug
import hashish.internal.roomenv
import hashish.internal.roomfiles
import hashish.internal.roomlocale
import hashish.internal.roommentions
import hashish.internal.roomfs
import hashish.internal.roomgit
import hashish.internal.roomgitcomments
import hashish.internal.roomgitpane
import hashish.internal.roomimages
import hashish.internal.roommodels
import hashish.internal.roomplugins
import hashish.internal.roomports
import hashish.internal.roomregistry
import hashish.internal.roomrelay
import hashish.internal.roomreviews
import hashish.internal.roomboard
import hashish.internal.roomsearch
import hashish.internal.roomsecrets
import hashish.internal.roomssh
import hashish.internal.roomtelemetry
import hashish.internal.roomterminal
import hashish.internal.roomtranscript
import hashish.internal.roomwarming
import hashish.internal.storage
import hashish.internal.telemetry as observations
import json2
// The OAuth channel parameters need the sync runtime. Import it without
// a source name so V cannot implicitly shadow the public sync() below.
import sync as _

pub const version = model.version

pub fn compact(value json2.Any) string {
	return model.encode(value)
}

pub fn pretty(value json2.Any) string {
	return model.pretty(value)
}

// Authenticate one approved machine using the system SSH agent. Returns
// its pinned host fingerprint after a fixed readiness check.
pub type VroomSshTarget = roomssh.Target
pub type VroomSshRequest = roomssh.Request
pub type VroomSshGrant = roomssh.Grant
pub type VroomSshTools = roomssh.Tools

pub fn connect_vroom_ssh(target VroomSshTarget, authorize fn (VroomSshRequest) VroomSshGrant,
	tools VroomSshTools) !string {
	return roomssh.connect(roomssh.Target(target), fn [authorize] (q roomssh.Request) roomssh.Grant {
		return roomssh.Grant(authorize(VroomSshRequest(q)))
	}, roomssh.Tools(tools))!
}

// A private route table belongs to one authenticated owner and machine.
pub type VroomPortScope = roomports.Scope
pub type VroomPortGrant = roomports.Grant
pub type VroomPortDirectory = roomports.Directory
pub type VroomForward = roomports.Forward

pub fn new_vroom_ports(scope VroomPortScope, ports []int, check fn (VroomPortScope, int) VroomPortGrant) !VroomPortDirectory {
	result := roomports.create(roomports.Scope(scope), ports, fn [check] (s roomports.Scope, port int) roomports.Grant {
		return roomports.Grant(check(VroomPortScope(s), port))
	})!
	return VroomPortDirectory(result)
}

// Bind one trusted source controller to a server, product and owner.
// Service work and copied artifacts remain private to the authorized base.
pub type VroomSourceControl = roomplugins.SourceControl
pub type VroomSourceWork = roomplugins.SourceWork

pub fn open_vroom_source_control(root string, product string, principal string, started i64,
	owner fn () i64, clock fn () i64) !VroomSourceControl {
	return VroomSourceControl(roomplugins.source_control(root, product, principal, started,
		owner, clock)!)
}

// Publish reviewed manifests in a product-scoped, private catalog. The
// reviewer supplies a directory relative to root and a previously approved
// manifest digest. It must never execute code supplied by a package.
pub type VroomSourceHost = roomplugins.SourceHost
pub type VroomSourceReview = roomplugins.SourceReview

pub fn open_vroom_source_host(root string, product string, principal string, started i64,
	owner fn () i64, clock fn () i64, review fn (string, string) !VroomSourceReview) !VroomSourceHost {
	host := roomplugins.source_host(root, product, principal, started, owner, clock, fn [review] (request string, target string) !roomplugins.SourceReview {
		return roomplugins.SourceReview(review(request, target)!)
	})!
	return VroomSourceHost(host)
}

// A trusted host creates one panel per product, principal and monotonic
// owner grant. Keep the adapter, authenticated subject and restart receipts
// on the server. Bind only individual holder methods to the transport.
pub type VroomOwnerPanel = roomplugins.OwnerPanel
pub type VroomOwnerView = roomplugins.OwnerView

pub fn open_vroom_plugin_panel(root string, principal string, owner fn () i64,
	base fn (string, string, i64) !string) !VroomOwnerPanel {
	return VroomOwnerPanel(roomplugins.owner_panel(root, principal, owner, base)!)
}

// Host-side rollout control. Server and worker grants, discovery data
// and artifact delivery all come from the trusted runtime.
pub type VroomPluginDeployment = roomplugins.PluginDeployment
pub type VroomDeploymentNotice = roomplugins.DeploymentNotice
pub type VroomWorkReport = roomplugins.WorkReport
pub type VroomWorkReply = roomplugins.WorkReply
pub type VroomSessionWork = roomplugins.SessionWork
pub type VroomDeploymentPage = roomplugins.DeploymentPage

pub type VroomSubagentScope = roomplugins.SubagentScope
pub type VroomSubagentAccess = roomplugins.SubagentAccess
pub type VroomSubagentList = roomplugins.SubagentList
pub type VroomSubagentDisplay = roomplugins.SubagentDisplay
pub type VroomSubagentFrame = roomplugins.SubagentFrame
pub type VroomSubagentTarget = roomplugins.SubagentTarget
pub type VroomSubagentReference = roomplugins.SubagentReference
pub type VroomSubagentMessages = roomplugins.SubagentMessages
pub type VroomSubagentPane = roomplugins.SubagentPane
pub type VroomSubagentChange = roomplugins.SubagentChange

// References stay with the signed-in host. Supply only a per-visit
// lookup index to a page, never the raw transcript reader or grant.
pub fn (list VroomSubagentList) sender(key string, name string) !VroomSubagentReference {
	return VroomSubagentReference(roomplugins.SubagentList(list).sender(key, name)!)
}

pub fn (list VroomSubagentList) spawn_link(tool string, args string, details ?string) !VroomSubagentReference {
	return VroomSubagentReference(roomplugins.SubagentList(list).spawn_link(tool, args, details)!)
}

pub fn (list VroomSubagentList) row_link(key string) !VroomSubagentReference {
	return VroomSubagentReference(roomplugins.SubagentList(list).row_link(key)!)
}

pub fn (link VroomSubagentReference) pane(read fn (VroomSubagentScope, string) !VroomSubagentMessages) !VroomSubagentPane {
	result := roomplugins.SubagentReference(link).pane(fn [read] (scope roomplugins.SubagentScope,
		key string) !roomplugins.SubagentMessages {
		return roomplugins.SubagentMessages(read(VroomSubagentScope(scope), key)!)
	})!
	return VroomSubagentPane(result)
}

// The host binds a signed-in viewer to the agent of one product session.
// The callback's generation must change on sign-out or session replacement.
pub fn open_vroom_subagent_list(deployment VroomPluginDeployment, scope VroomSubagentScope,
	grant fn (VroomSubagentScope) VroomSubagentAccess, label fn (string, string) string) !VroomSubagentList {
	base := roomplugins.PluginDeployment(deployment)
	return VroomSubagentList(base.subagent_list(roomplugins.SubagentScope(scope),
		fn [grant] (s roomplugins.SubagentScope) roomplugins.SubagentAccess {
			return roomplugins.SubagentAccess(grant(VroomSubagentScope(s)))
		}, roomfiles.mention_score, label)!)
}

pub fn open_vroom_plugin_deployment(root string, product string, principal string, owner fn () i64,
	mount fn (string) !string, inventory string) !VroomPluginDeployment {
	return VroomPluginDeployment(roomplugins.plugin_deployment(root, product, principal, owner,
		mount, inventory)!)
}

// A trusted application binds the signed-in viewer and resolves approved
// plugin names and digests to compiled V components. Both grants must
// return positive, non-recycled generations or zero to deny access.
pub type VroomProductPage = roomplugins.ProductPage
pub type VroomProductPanes = roomplugins.ProductPanes
pub type VroomPanelSlot = roomplugins.PaneSlot
pub type VroomPanelGroup = roomplugins.PaneGroup
pub type VroomPanelPlan = roomplugins.PanePlan
pub type VroomPanelEvent = roomplugins.PaneEvent
pub type VroomPanelView = roomplugins.PaneView
pub type VroomPanelDecision = roomplugins.PaneDecision

pub struct VroomPageContent {
pub:
	title string
	lines []string
}

pub type VroomPageField = roomplugins.PageField
pub type VroomPageButton = roomplugins.PageButton
pub type VroomPageForm = roomplugins.PageForm
pub type VroomPageControls = roomplugins.PageControls

pub struct VroomPageComponent {
pub:
	controls ?VroomPageControls
	view     fn () !VroomPageContent @[required]
	close    fn ()                   @[required]
}

pub fn mount_vroom_page(deployment VroomPluginDeployment, product string, principal string,
	viewer fn () i64, grant fn (string, string) i64, load fn (string, string) !VroomPageComponent) !VroomProductPage {
	page := deployment.mount_page(product, principal, viewer, fn [grant] (script roomplugins.PageScript) i64 {
		return grant(script.plugin, script.digest)
	}, fn [load] (script roomplugins.PageScript) roomplugins.ComponentLoad {
		component := load(script.plugin, script.digest) or {
			return roomplugins.ComponentLoad{ failed: ['Component unavailable'] }
		}
		return roomplugins.ComponentLoad{
			component: roomplugins.PageComponent{
				controls: if controls := component.controls {
					roomplugins.PageControls(controls)
				} else {
					none
				}
				view:     fn [component] () !roomplugins.ComponentView {
					body := component.view()!
					return roomplugins.ComponentView{body.title, body.lines}
				}
				close:    component.close
			}
		}
	})!
	return VroomProductPage(page)
}

// Run the normal signed-in map launcher with optional product components.
// Mounts close with the session. The application still owns its deployments.
pub fn serve_vroom_pages(root string, policy string, pages []VroomProductPage) ! {
	engine.serve_map_pages(root, policy, pages.map(roomplugins.ProductPage(it)))!
}

// The authenticated worker host binds lease and identity on the server.
// A caller can request a named tool but cannot inject a grant or token.
pub type VroomControlWorker = roomplugins.ControlWorker
pub type VroomControlCheck = roomplugins.ControlCheck
pub type VroomControlGrant = roomplugins.ControlGrant
pub type VroomControlInvocation = roomplugins.ControlInvocation
pub type VroomAgentControl = roomplugins.AgentControl
pub type VroomControlResult = roomplugins.ControlResult

pub struct VroomControlRuntime {
pub:
	clock        fn () i64 @[required]
	authorize    fn (VroomControlCheck) VroomControlGrant @[required]
	base         fn (VroomControlInvocation) !string      @[required]
	review       fn (string, string) !VroomSourceReview   @[required]
	workspace    string
	protected    []string
	catalog_only bool
}

pub fn open_vroom_agent_control(root string, worker VroomControlWorker,
	runtime VroomControlRuntime) !VroomAgentControl {
	adapter := roomplugins.ControlRuntime{
		clock:        runtime.clock
		authorize:    fn [runtime] (check roomplugins.ControlCheck) roomplugins.ControlGrant {
			return roomplugins.ControlGrant(runtime.authorize(VroomControlCheck(check)))
		}
		base:         fn [runtime] (request roomplugins.ControlInvocation) !string {
			return runtime.base(VroomControlInvocation(request))!
		}
		review:       fn [runtime] (source string, target string) !roomplugins.SourceReview {
			return roomplugins.SourceReview(runtime.review(source, target)!)
		}
		workspace:    runtime.workspace
		protected:    runtime.protected.clone()
		catalog_only: runtime.catalog_only
	}
	return VroomAgentControl(roomplugins.agent_control(root, roomplugins.ControlWorker(worker),
		adapter)!)
}

pub fn render_vroom_control_activity(key string, tool string, result VroomControlResult) !string {
	return roomplugins.control_activity(key, tool, roomplugins.ControlResult(result))!
}

// Format already authorized control data. These functions hold no
// handles and cannot request, install or invoke the named tools.
pub type VroomControlAnswer = roomplugins.ControlAnswer

pub fn vroom_control_answer(kind string, text string, restart string, labels map[string]string) !VroomControlAnswer {
	return VroomControlAnswer(roomplugins.control_answer(kind, text, restart, labels)!)
}

pub type VroomPageErrorRow = roomplugins.PageErrorRow
pub type VroomAppliedErrors = roomplugins.AppliedErrors

pub fn vroom_control_tool_names() []string {
	return roomplugins.control_tool_names()
}

// Return localization keys and parameters for an authorized tool transcript.
pub fn vroom_control_card(tool string, status string, args string, count int, place string) !string {
	return roomplugins.control_card(tool, status, args, count, place)!
}

pub fn vroom_page_error_lines(rows []VroomPageErrorRow, dropped int) []string {
	return roomplugins.page_error_lines(rows.map(roomplugins.PageErrorRow(it)), dropped)
}

pub fn vroom_applied_errors_line(rows []VroomAppliedErrors) ?string {
	return roomplugins.applied_errors_line(rows.map(roomplugins.AppliedErrors(it)))
}

// Resolve metadata for a host-approved source. This does not install packages.
pub type VroomRemoteScope = roomplugins.RemoteScope
pub type VroomRemoteGrant = roomplugins.RemoteGrant
pub type VroomRemoteCandidate = roomplugins.RemoteCandidate
pub type VroomSourceTools = registryreader.Tools

pub fn resolve_vroom_source(scope VroomRemoteScope, authorize fn (VroomRemoteScope) VroomRemoteGrant,
	tools VroomSourceTools) !VroomRemoteCandidate {
	reader := registryreader.Tools(tools)
	result := roomplugins.resolve_remote(roomplugins.RemoteScope(scope),
		fn [authorize] (check roomplugins.RemoteScope) roomplugins.RemoteGrant {
			return roomplugins.RemoteGrant(authorize(VroomRemoteScope(check)))
		}, fn [reader] (q roomplugins.RemoteQuery) !string {
			return reader.read(q)!
		})!
	return VroomRemoteCandidate(result)
}

// Stage the current contents of a trusted local folder layer. The
// adapter returns native binding IDs. No package code runs at discovery.
pub type VroomInstallScope = roomplugins.InstallScope
pub type VroomInstallGrant = roomplugins.InstallGrant
pub type VroomInstallBuild = roomplugins.InstallBuild
pub type VroomInstallReport = roomplugins.InstallReport
pub type VroomFolderInstalls = roomplugins.FolderInstalls

pub fn stage_vroom_folder_installs(root string, scope VroomInstallScope,
	authorize fn (VroomInstallScope) VroomInstallGrant,
	prepare fn (VroomInstallBuild) !string) !(VroomFolderInstalls, VroomInstallReport) {
	host, report := roomplugins.stage_folder_installs(root, roomplugins.InstallScope(scope),
		fn [authorize] (q roomplugins.InstallScope) roomplugins.InstallGrant {
			return roomplugins.InstallGrant(authorize(VroomInstallScope(q)))
		}, fn [prepare] (b roomplugins.InstallBuild) !string {
			return prepare(VroomInstallBuild(b))!
		})!
	return VroomFolderInstalls(host), VroomInstallReport(report)
}

// Per-room native registry bindings. The host supplies trusted approval,
// handler and link callbacks. All room-visible declarations are data.
pub type VroomRegistryKind = roomregistry.Kind
pub type VroomRegistryOwner = roomregistry.Owner
pub type VroomRegistryItem = roomregistry.Item
pub type VroomControl = roomregistry.Control
pub type VroomRegistryCheck = roomregistry.Check
pub type VroomRegistryGrant = roomregistry.Grant
pub type VroomRegistryEntry = roomregistry.Entry
pub type VroomRegistryView = roomregistry.View
pub type VroomRegistryHook = roomregistry.Hook
pub type VroomRegistryLink = roomregistry.Link
pub type VroomShortcutPress = roomregistry.ShortcutPress
pub type VroomShortcutRecording = roomregistry.ShortcutRecording
pub type VroomKeyChange = roomregistry.KeyChange
pub type VroomKeyRules = roomregistry.KeyRules
pub type VroomKeyEdit = roomregistry.KeyEdit
pub type VroomKeyEntries = roomregistry.KeyEntries
pub type VroomKeyLayers = roomregistry.KeyLayers
pub type VroomKeyGrant = roomregistry.KeyGrant
pub type VroomKeyFiles = roomregistry.KeyFiles
pub type VroomKeyDefaults = roomregistry.KeyDefaults
pub type VroomKeyReport = roomregistry.KeyReport
pub type VroomBindings = roomregistry.Bindings
pub type VroomAppOptions = roomregistry.AppOptions
pub type VroomAppSnapshot = roomregistry.AppSnapshot
pub type VroomPageFace = roomregistry.PageFace
pub type VroomPageRow = roomregistry.PageRow
pub type VroomPageView = roomregistry.PageView
pub type VroomPageViews = roomregistry.PageViews
pub type VroomPageRoute = roomregistry.PageRoute
pub type VroomPageTarget = roomregistry.PageTarget
pub type VroomPageLink = roomregistry.PageLink
pub type VroomPageFrame = roomregistry.PageFrame
pub type VroomPageParts = roomregistry.PageParts
pub type VroomPageRead = roomregistry.PageRead
pub type VroomPageDisplay = roomregistry.PageDisplay
pub type VroomPageHost = roomregistry.PageHost
pub type VroomPageLinks = roomregistry.PageLinks
pub type VroomPageDestination = roomregistry.PageDestination
pub type VroomPageMove = roomregistry.PageMove
pub type VroomPageOptions = roomregistry.PageOptions
pub type VroomPageClick = roomregistry.PageClick

pub type VroomPageSubject = roomregistry.PageSubject
pub type VroomPageCommandGrant = roomregistry.PageCommandGrant
pub type VroomPageMenu = roomregistry.PageMenu
pub type VroomPageShare = roomregistry.PageShare
pub type VroomPageInvite = roomregistry.PageInvite
pub type VroomPageCommands = roomregistry.PageCommands
pub type VroomPageInviteRow = roomregistry.PageInviteRow
pub type VroomPageLinkPerson = roomregistry.PageLinkPerson
pub type VroomPageInviteSnapshot = roomregistry.PageInviteSnapshot
pub type VroomPageInviteList = roomregistry.PageInviteList
pub type VroomPageInviteDetail = roomregistry.PageInviteDetail
pub type VroomPageRevoke = roomregistry.PageRevoke
pub type VroomPageConsequences = roomregistry.PageConsequences
pub type VroomPageInvitations = roomregistry.PageInvitations
pub type VroomPageRevokeQuestion = roomregistry.PageRevokeQuestion
pub type VroomPageGroupOutcome = roomregistry.PageGroupOutcome
pub type VroomPageGroupSheet = roomregistry.PageGroupSheet
pub type VroomPageSettingsLink = roomregistry.PageSettingsLink

pub type VroomPageSettingsAccess = roomregistry.PageSettingsAccess
pub type VroomPageSettingsMenu = roomregistry.PageSettingsMenu
pub type VroomPageSheetOptions = roomregistry.PageSheetOptions
pub type VroomPageSheetView = roomregistry.PageSheetView
pub type VroomPageSheetResult = roomregistry.PageSheetResult
pub type VroomPageSheetChange = roomregistry.PageSheetChange
pub type VroomPageSheetSignal = roomregistry.PageSheetSignal
pub type VroomPageSheets = roomregistry.PageSheets
pub type VroomPageSheet = roomregistry.PageSheet

pub fn (cmd VroomPageCommands) sheets(read fn (VroomPageSubject) VroomPageSettingsAccess) !VroomPageSheets {
	return VroomPageSheets(roomregistry.PageCommands(cmd).sheets(fn [read] (subject roomregistry.PageSubject) roomregistry.PageSettingsAccess {
		return roomregistry.PageSettingsAccess(read(VroomPageSubject(subject)))
	})!)
}

pub fn (sheets VroomPageSheets) show(options VroomPageSheetOptions) !VroomPageSheet {
	return VroomPageSheet(roomregistry.PageSheets(sheets).show(roomregistry.PageSheetOptions(options))!)
}

fn sheet_writer(write fn (VroomPageSheetChange, VroomPageSheetSignal) !) roomregistry.SheetWriter {
	return fn [write] (change roomregistry.PageSheetChange, signal roomregistry.PageSheetSignal) ! {
		write(VroomPageSheetChange(change), VroomPageSheetSignal(signal))!
	}
}

pub fn (sheet VroomPageSheet) confirm(write fn (VroomPageSheetChange, VroomPageSheetSignal) !) !VroomPageSheetResult {
	return VroomPageSheetResult(roomregistry.PageSheet(sheet).confirm(sheet_writer(write))!)
}

pub fn (sheet VroomPageSheet) blur(write fn (VroomPageSheetChange, VroomPageSheetSignal) !) !VroomPageSheetResult {
	return VroomPageSheetResult(roomregistry.PageSheet(sheet).blur(sheet_writer(write))!)
}

pub type VroomPageManagedRow = roomregistry.PageManagedRow
pub type VroomPageRowActions = roomregistry.PageRowActions
pub type VroomPageListedRow = roomregistry.PageListedRow
pub type VroomPageRowGroup = roomregistry.PageRowGroup
pub type VroomPageRowList = roomregistry.PageRowList
pub type VroomPageListOptions = roomregistry.PageListOptions
pub type VroomPageWorkspaceRead = roomregistry.PageWorkspaceRead
pub type VroomPageWorkspaceMenu = roomregistry.PageWorkspaceMenu
pub type VroomPageWorkspaceView = roomregistry.PageWorkspaceView
pub type VroomPageWorkspace = roomregistry.PageWorkspace
pub type VroomPageWorkspaceEdit = roomregistry.PageWorkspaceEdit
pub type VroomPageWorkspaceChange = roomregistry.PageWorkspaceChange
pub type VroomPageWorkspaceQuestion = roomregistry.PageWorkspaceQuestion

pub fn (cmd VroomPageCommands) workspace(config VroomPageListOptions,
	read fn (VroomPageSubject) !VroomPageWorkspaceRead) !VroomPageWorkspace {
	return VroomPageWorkspace(roomregistry.PageCommands(cmd).workspace(roomregistry.PageListOptions(config),
		fn [read] (subject roomregistry.PageSubject) !roomregistry.PageWorkspaceRead {
			return roomregistry.PageWorkspaceRead(read(VroomPageSubject(subject))!)
		})!)
}

fn workspace_writer(write fn (VroomPageWorkspaceChange, VroomPageSheetSignal) !) roomregistry.PageWorkspaceWriter {
	return fn [write] (request roomregistry.PageWorkspaceChange, signal roomregistry.PageSheetSignal) ! {
		write(VroomPageWorkspaceChange(request), VroomPageSheetSignal(signal))!
	}
}

pub fn (p VroomPageWorkspace) apply(change VroomPageWorkspaceEdit,
	write fn (VroomPageWorkspaceChange, VroomPageSheetSignal) !) !VroomPageSheetResult {
	return VroomPageSheetResult(roomregistry.PageWorkspace(p).apply(roomregistry.PageWorkspaceEdit(change), workspace_writer(write))!)
}

pub fn (p VroomPageWorkspace) ask_delete(phone bool) !VroomPageWorkspaceQuestion {
	return VroomPageWorkspaceQuestion(roomregistry.PageWorkspace(p).ask_delete(phone)!)
}

pub fn (q VroomPageWorkspaceQuestion) confirm(write fn (VroomPageWorkspaceChange, VroomPageSheetSignal) !) !VroomPageSheetResult {
	return VroomPageSheetResult(roomregistry.PageWorkspaceQuestion(q).confirm(workspace_writer(write))!)
}

pub type VroomPageMoveRequest = roomregistry.PageMoveRequest
pub type VroomPageMoveChild = roomregistry.PageMoveChild
pub type VroomPageMoveLevel = roomregistry.PageMoveLevel
pub type VroomPageMoveChoice = roomregistry.PageMoveChoice
pub type VroomPageMoveImpact = roomregistry.PageMoveImpact
pub type VroomPageMoveRead = roomregistry.PageMoveRead
pub type VroomPageMoveEvents = roomregistry.PageMoveEvents
pub type VroomPageMoveView = roomregistry.PageMoveView
pub type VroomPageMoveRow = roomregistry.PageMoveRow
pub type VroomPageMoveCheck = roomregistry.PageMoveCheck
pub type VroomPageMoveOutcome = roomregistry.PageMoveOutcome
pub type VroomPageMoveDialog = roomregistry.PageMoveDialog

pub type VroomMoveAction = fn (VroomPageMoveRequest, VroomPageSheetSignal) !

pub struct VroomPageMoveOffer {
pub:
	key        string
	label      string
	by_default bool
	run        ?VroomMoveAction
}

pub struct VroomPageMoveOption {
pub:
	kinds []string
	offer fn (VroomPageMoveRequest, VroomPageSheetSignal) !VroomPageMoveOffer @[required]
}

pub struct VroomPageMoveDriver {
pub:
	kind    string
	level   fn (VroomPageMoveRequest, string) !VroomPageMoveLevel              @[required]
	read    fn (VroomPageMoveRequest, VroomPageSheetSignal) !VroomPageMoveRead @[required]
	write   VroomMoveAction @[required]
	watch   ?fn (VroomPageMoveRequest) !VroomPageMoveEvents
	options []VroomPageMoveOption
}

fn native_move_action(call VroomMoveAction) fn (roomregistry.PageMoveRequest, roomregistry.PageSheetSignal) ! {
	return fn [call] (request roomregistry.PageMoveRequest, signal roomregistry.PageSheetSignal) ! {
		call(VroomPageMoveRequest(request), VroomPageSheetSignal(signal))!
	}
}

fn native_move_option(step VroomPageMoveOption) roomregistry.PageMoveOption {
	return roomregistry.PageMoveOption{
		kinds: step.kinds
		offer: fn [step] (q roomregistry.PageMoveRequest, signal roomregistry.PageSheetSignal) !roomregistry.PageMoveOffer {
			answer := step.offer(VroomPageMoveRequest(q), VroomPageSheetSignal(signal))!
			if run := answer.run {
				return roomregistry.PageMoveOffer{answer.key, answer.label, answer.by_default, native_move_action(run)}
			}
			if answer.key != '' { return error('missing move action') }
			return roomregistry.PageMoveOffer{}
		}
	}
}

fn (driver VroomPageMoveDriver) native_move() roomregistry.PageMoveDriver {
	return roomregistry.PageMoveDriver{
		kind:    driver.kind
		options: driver.options.map(native_move_option(it))
		level:   fn [driver] (q roomregistry.PageMoveRequest, id string) !roomregistry.PageMoveLevel {
			return roomregistry.PageMoveLevel(driver.level(VroomPageMoveRequest(q), id)!)
		}
		read:    fn [driver] (q roomregistry.PageMoveRequest, signal roomregistry.PageSheetSignal) !roomregistry.PageMoveRead {
			return roomregistry.PageMoveRead(driver.read(VroomPageMoveRequest(q), VroomPageSheetSignal(signal))!)
		}
		write:   native_move_action(driver.write)
		watch:   fn [driver] (q roomregistry.PageMoveRequest) !roomregistry.PageMoveEvents {
			if watch := driver.watch {
				return roomregistry.PageMoveEvents(watch(VroomPageMoveRequest(q))!)
			}
			return roomregistry.PageMoveEvents{}
		}
	}
}

pub fn (place VroomPageWorkspace) move_dialog(phone bool, driver VroomPageMoveDriver) !VroomPageMoveDialog {
	return VroomPageMoveDialog(roomregistry.PageWorkspace(place).move_dialog(phone, driver.native_move())!)
}

pub fn (sheets VroomPageSheets) move_dialog(phone bool, driver VroomPageMoveDriver) !VroomPageMoveDialog {
	return VroomPageMoveDialog(roomregistry.PageSheets(sheets).move_dialog(phone, driver.native_move())!)
}

pub fn (dlg VroomPageMoveDialog) view() !VroomPageMoveView {
	return VroomPageMoveView(roomregistry.PageMoveDialog(dlg).view()!)
}

pub fn (dlg VroomPageMoveDialog) confirm() !VroomPageMoveOutcome {
	return VroomPageMoveOutcome(roomregistry.PageMoveDialog(dlg).confirm()!)
}

// Supply a live permission reader and native effects from the host. The
// target and principal always come from the bound document.
pub fn (links VroomPageLinks) target_commands(origin string,
	read fn (VroomPageSubject) VroomPageCommandGrant) !VroomPageCommands {
	return VroomPageCommands(roomregistry.PageLinks(links).commands(origin,
		fn [read] (s roomregistry.PageSubject) roomregistry.PageCommandGrant {
			return roomregistry.PageCommandGrant(read(VroomPageSubject(s)))
		})!)
}

pub fn (cmd VroomPageCommands) invite(role string, issue fn (VroomPageInvite) !string, write fn (string) !) ! {
	roomregistry.PageCommands(cmd).invite(role, fn [issue] (offer roomregistry.PageInvite) !string {
		return issue(VroomPageInvite(offer))
	}, write)!
}

pub fn (cmd VroomPageCommands) invitations(group string,
	read fn (VroomPageSubject, string) !VroomPageInviteSnapshot) !VroomPageInvitations {
	return VroomPageInvitations(roomregistry.PageCommands(cmd).invitations(group,
		fn [read] (s roomregistry.PageSubject, id string) !roomregistry.PageInviteSnapshot {
			return roomregistry.PageInviteSnapshot(read(VroomPageSubject(s), id)!)
		})!)
}

pub fn (links VroomPageInvitations) copy(id string, fetch fn (VroomPageSubject, string) !string,
	write fn (string) !) ! {
	roomregistry.PageInvitations(links).copy(id, fn [fetch] (s roomregistry.PageSubject, row string) !string {
		return fetch(VroomPageSubject(s), row)
	}, write)!
}

pub fn (q VroomPageRevokeQuestion) confirm(remove bool, commit fn (VroomPageRevoke) !) ! {
	roomregistry.PageRevokeQuestion(q).confirm(remove, fn [commit] (change roomregistry.PageRevoke) ! {
		commit(VroomPageRevoke(change))!
	})!
}

pub fn (sheet VroomPageGroupSheet) make(name string, role string, create fn (VroomPageSubject, string) !string,
	assign fn (VroomPageSubject, string, string) !) !VroomPageGroupOutcome {
	return VroomPageGroupOutcome(roomregistry.PageGroupSheet(sheet).make(name, role,
		fn [create] (s roomregistry.PageSubject, label string) !string {
			return create(VroomPageSubject(s), label)
		}, fn [assign] (s roomregistry.PageSubject, id string, chosen string) ! {
			assign(VroomPageSubject(s), id, chosen)!
		})!)
}

// A page address is data only. Use a separate host for every document
// and embedded tab. The lookup must check this reader at the target.
pub fn vroom_page_link(address string) VroomPageLink {
	return VroomPageLink(roomregistry.page_link(address))
}

pub fn (r VroomPluginRegistry) page_host(lookup fn (VroomPageTarget) VroomPageRead) !VroomPageHost {
	return VroomPageHost(r.host.page_host(fn [lookup] (target roomregistry.PageTarget) roomregistry.PageRead {
		return roomregistry.PageRead(lookup(VroomPageTarget(target)))
	})!)
}

pub fn (h VroomPageHost) render(frame VroomPageFrame,
	run fn (VroomPageFrame, VroomRegistryEntry) !json2.Any) !json2.Any {
	return roomregistry.PageHost(h).draw(roomregistry.PageFrame(frame),
		fn [run] (current roomregistry.PageFrame, entry roomregistry.Entry) !json2.Any {
			return run(VroomPageFrame(current), VroomRegistryEntry(entry))
		})!
}

pub type VroomPageLocation = roomregistry.PageLocation
pub type VroomPagePiece = roomregistry.PagePiece
pub type VroomPageProps = roomregistry.PageProps
pub type VroomPageCommit = roomregistry.PageCommit

pub struct VroomPagePainter {
pub:
	revision i64
	location fn () !VroomPageLocation @[required]
	parse    ?fn (VroomPageFrame, []string) !VroomPagePiece
	render   fn (VroomPageProps, VroomRegistryEntry) !json2.Any @[required]
}

// A renderer computes a value. Apply the output and any address repair
// only after paint succeeds and while the returned location is current.
pub fn (h VroomPageHost) paint(frame VroomPageFrame, painter VroomPagePainter) !VroomPageCommit {
	return VroomPageCommit(roomregistry.PageHost(h).paint(roomregistry.PageFrame(frame), roomregistry.PagePainter{
		revision: painter.revision
		location: fn [painter] () !roomregistry.PageLocation {
			return roomregistry.PageLocation(painter.location()!)
		}
		parse:    fn [painter] (f roomregistry.PageFrame, segments []string) !roomregistry.PagePiece {
			if parse := painter.parse {
				return roomregistry.PagePiece(parse(VroomPageFrame(f), segments)!)
			}
			return roomregistry.PagePiece{ valid: segments.len == 0 }
		}
		render:   fn [painter] (props roomregistry.PageProps, entry roomregistry.Entry) !json2.Any {
			return painter.render(VroomPageProps(props), VroomRegistryEntry(entry))!
		}
	})!)
}

// Select from this user's current registration winners. A selected entry
// must pass the live draw check before its implementation can run.
pub fn (r VroomPluginRegistry) page_apps() !VroomAppSnapshot {
	return VroomAppSnapshot(r.host.page_apps()!)
}

pub fn (r VroomPluginRegistry) draw_app(entry VroomRegistryEntry, run fn (VroomRegistryEntry) !json2.Any) !json2.Any {
	return r.host.draw_app(roomregistry.Entry(entry), fn [run] (row roomregistry.Entry) !json2.Any {
		return run(VroomRegistryEntry(row))
	})
}

// One value type ties the panel parser to its formatter. A successful
// parse retains inner segments. A malformed piece replaces history once.
pub struct VroomSideValue[T] {
pub:
	value T
	inner []string
}

pub struct VroomSideShape[T] {
pub:
	parse  fn ([]string) ?VroomSideValue[T] @[required]
	format fn (T) []string @[required]
}

pub struct VroomSidePiece[T] {
pub:
	value       T
	inner       []string
	replace     bool
	replacement []string
}

pub fn (shape VroomSideShape[T]) piece_of(value T, inner []string) []string {
	mut path := shape.format(value).clone()
	path << inner
	return path
}

pub fn (shape VroomSideShape[T]) read(piece []string) !VroomSidePiece[T] {
	result := roomregistry.hosted_piece[VroomSideValue[T]](piece, shape.parse,
		fn [shape] [T](item VroomSideValue[T]) []string {
			return shape.piece_of(item.value, item.inner)
		})!
	return VroomSidePiece[T]{
		value: result.value.value
		inner: result.value.inner
		replace: result.replace
		replacement: result.replacement
	}
}

// A panel with no route has no segments. True requests replacement by [].
pub fn vroom_bare_side_replace(piece []string) bool {
	return roomregistry.bare_piece(piece)
}

pub fn vroom_shortcut_label(raw string, apple bool) !string {
	return roomregistry.shortcut_label(raw, apple)
}

pub fn vroom_shortcut_caps(raw string, apple bool, class_name string) !string {
	return roomregistry.shortcut_caps(raw, apple, class_name)
}

pub fn vroom_shortcut_text(raw string) !string {
	return roomregistry.shortcut_text(raw)
}

pub fn record_vroom_shortcut(previous VroomShortcutRecording, press VroomShortcutPress, apple bool) !VroomShortcutRecording {
	return VroomShortcutRecording(roomregistry.record_shortcut(roomregistry.ShortcutRecording(previous),
		roomregistry.ShortcutPress(press), apple)!)
}

pub fn (r VroomPluginRegistry) bindings(rules VroomKeyRules, apple bool) !VroomBindings {
	return VroomBindings(r.host.bindings(roomregistry.KeyRules(rules), apple)!)
}

pub fn read_vroom_key_entries(text string) !VroomKeyEntries {
	return VroomKeyEntries(roomregistry.read_key_entries(text)!)
}

// Pass trusted absolute settings directories, with an empty admin
// directory name to disable the optional device policy.
pub fn open_vroom_key_files(admin string, pi string,
	authorize fn (string) VroomKeyGrant) !VroomKeyFiles {
	return VroomKeyFiles(roomregistry.new_key_files(admin, pi,
		fn [authorize] (person string) roomregistry.KeyGrant {
			return roomregistry.KeyGrant(authorize(person))
		})!)
}

pub fn (r VroomPluginRegistry) key_preview(layers VroomKeyLayers, apple bool) !VroomBindings {
	return VroomBindings(r.host.key_preview(roomregistry.KeyLayers(layers), apple)!)
}

pub fn (r VroomPluginRegistry) shortcut_with_args(layers VroomKeyLayers, apple bool,
	presses []VroomShortcutPress, run fn (VroomRegistryEntry, ?json2.Any) !json2.Any) !json2.Any {
	return r.host.shortcut_with_args(roomregistry.KeyLayers(layers), apple,
		presses.map(roomregistry.ShortcutPress(it)),
		fn [run] (entry roomregistry.Entry, args ?json2.Any) !json2.Any {
			return run(VroomRegistryEntry(entry), args)!
		})
}

pub fn (r VroomPluginRegistry) shortcut(rules VroomKeyRules, apple bool, presses []VroomShortcutPress,
	run fn (VroomRegistryEntry) !json2.Any) !json2.Any {
	return r.host.shortcut(roomregistry.KeyRules(rules), apple, presses.map(roomregistry.ShortcutPress(it)),
		fn [run] (entry roomregistry.Entry) !json2.Any {
			return run(VroomRegistryEntry(entry))!
		})
}

@[noinit]
pub struct VroomPluginRegistry {
	host roomregistry.Registry
}

@[noinit]
pub struct VroomRegistration {
	handle roomregistry.Registration
}

pub fn open_vroom_registry(principal string, product string, room string, kind VroomRegistryKind,
	authorize fn (VroomRegistryCheck) VroomRegistryGrant) !VroomPluginRegistry {
	return VroomPluginRegistry{roomregistry.open(principal, product, room, roomregistry.Kind(kind),
		fn [authorize] (query roomregistry.Check) roomregistry.Grant {
			return roomregistry.Grant(authorize(VroomRegistryCheck(query)))
		})!}
}

pub fn (r VroomPluginRegistry) register(owner VroomRegistryOwner, items []VroomRegistryItem) !VroomRegistration {
	return VroomRegistration{r.host.register(roomregistry.Owner(owner), items.map(roomregistry.Item(it)))!}
}

pub fn (t VroomRegistration) replace(items []VroomRegistryItem) !VroomRegistration {
	return VroomRegistration{t.handle.replace(items.map(roomregistry.Item(it)))!}
}

pub fn (t VroomRegistration) remove() ! {
	t.handle.remove()!
}

pub fn (r VroomPluginRegistry) read() !VroomRegistryView {
	return r.host.read()!
}

// A selected native implementation is bound to the exact live entry,
// including its owner, position, metadata and registration ticket.
pub fn (r VroomPluginRegistry) control(entry VroomRegistryEntry, run fn (VroomRegistryEntry) !json2.Any) !json2.Any {
	return r.host.control(roomregistry.Entry(entry), fn [run] (row roomregistry.Entry) !json2.Any {
		return run(VroomRegistryEntry(row))
	})
}

pub fn (r VroomPluginRegistry) command(key string, run fn (VroomRegistryEntry) !json2.Any) !json2.Any {
	return r.host.command(key, fn [run] (entry roomregistry.Entry) !json2.Any {
		return run(VroomRegistryEntry(entry))!
	})!
}

pub fn (r VroomPluginRegistry) open_link(start fn (VroomRegistryEntry) !VroomRegistryHook) !VroomRegistryLink {
	return r.host.open_link(fn [start] (entry roomregistry.Entry) !roomregistry.Hook {
		return roomregistry.Hook(start(VroomRegistryEntry(entry))!)
	})!
}

pub fn (r VroomPluginRegistry) close() ! {
	r.host.close()!
}

// Persistent single-plugin processes for trusted native hosts.
// The access callback receives principal, product, room, installation name,
// binding digest and member. Return an exclusive Unix expiry or zero.
pub type VroomPluginSpec = pluginworker.Spec
pub type VroomPluginWorker = pluginworker.Worker
pub type VroomPluginBase = pluginworker.Base

pub type VroomPluginHost = pluginworker.Host
pub type VroomPluginOrigin = pluginworker.OriginPolicy

// Source keys come from the operator's provenance record. This grant
// cannot be reused on a direct worker or one registered to another source.
pub fn vroom_plugin_host_binding(origin VroomPluginOrigin, principal string, product string,
	room string, spec VroomPluginSpec) !string {
	return pluginworker.host_binding(pluginworker.OriginPolicy(origin), principal, product,
		room, pluginworker.Spec(spec))!
}

// Hold one approved plugin in a fixed set of rooms. All handles to this
// host see one revision. Calling apply upgrades the group or retains it.
pub fn open_vroom_plugin_host(root string, scratch string, principal string, product string,
	rooms []string, origin VroomPluginOrigin, spec VroomPluginSpec,
	expiry fn (string, string, string, string, string, string) i64) !VroomPluginHost {
	return VroomPluginHost(pluginworker.open_host(root, scratch, principal, product, rooms,
		pluginworker.OriginPolicy(origin), pluginworker.Spec(spec), expiry)!)
}

// Capture once when a native server starts, before accepting requests.
// A single base can host several independently approved plugin groups.
pub type VroomServerBase = storage.StartupImage

pub fn vroom_server_base() VroomServerBase {
	return VroomServerBase(storage.startup_image())
}

pub struct VroomApplyResult {
pub:
	revision       int
	reloaded       bool
	restart_needed bool
}

// Apply an approved native edit in place. Failed builds and stale grants
// retain the old workers. A changed base never initiates a restart.
pub fn (base VroomServerBase) apply(host VroomPluginHost, expected int,
	spec VroomPluginSpec) !VroomApplyResult {
	revision := host.apply(expected, spec)!
	return VroomApplyResult{revision, revision != expected, base.changed()}
}

// Snapshot a reviewed installation once at native host startup. Each
// base.start checks fresh address and method grants as for a direct worker.
pub fn build_vroom_plugin_base(scratch string, spec VroomPluginSpec) !VroomPluginBase {
	return VroomPluginBase(pluginworker.build(scratch, pluginworker.Spec(spec))!)
}

pub fn vroom_plugin_binding(principal string, product string, room string, spec VroomPluginSpec) !string {
	return pluginworker.binding(principal, product, room, pluginworker.Spec(spec))!
}

pub fn start_vroom_plugin(root string, principal string, product string, room string, spec VroomPluginSpec,
	expiry fn (string, string, string, string, string, string) i64) !VroomPluginWorker {
	return VroomPluginWorker(pluginworker.start(root, principal, product, room, pluginworker.Spec(spec), expiry)!)
}

// Dedicated telemetry links. Both ends require a trusted, principal-bound
// policy supplied independently of the wire. See docs/vroom/telemetry-link.md.
pub type VroomTelemetryBinding = roomtelemetry.Binding
pub type VroomTelemetrySender = roomtelemetry.Sender
pub type VroomTelemetryCollector = roomtelemetry.Collector

pub fn new_vroom_telemetry_sender(binding VroomTelemetryBinding) !VroomTelemetrySender {
	return VroomTelemetrySender(roomtelemetry.new_sender(roomtelemetry.Binding(binding))!)
}

pub fn new_vroom_telemetry_collector(binding VroomTelemetryBinding) !VroomTelemetryCollector {
	return VroomTelemetryCollector(roomtelemetry.new_collector(roomtelemetry.Binding(binding))!)
}

// Volatile Vroom storage for cooperating callers within one process.
pub type VroomMemory = durable.SharedMemory

pub fn new_vroom_memory() VroomMemory {
	return VroomMemory(durable.new_shared_memory())
}

pub fn open_vroom_memory(files map[string]string) !VroomMemory {
	return VroomMemory(durable.open_shared_memory(files)!)
}

// Persistent Pi format 1 storage. Use create for a fresh child, read for
// a stable refreshable snapshot, or write to resume one private journal.
// Always close the handle. Copies share the same writer lease.
pub type VroomJournal = durable.LiveStore

pub fn open_vroom_journal(root string, name string, mode string) !VroomJournal {
	return VroomJournal(durable.open_live_store(root, name, mode)!)
}

// A local Pi SQLite session. Select access and table prefix at open time.
pub type VroomSqlite = durable.SqliteStore

pub fn open_vroom_sqlite(root string, name string, mode string, prefix string) !VroomSqlite {
	return VroomSqlite(durable.open_pi_sqlite(root, name, mode, prefix)!)
}

// A private Durable stream. A replica accepts validated Pi outbox
// packets. Only source handles may publish new Durable records.
pub type VroomChord = durable.ChordStore

pub fn open_vroom_chord(root string, name string, mode string, owner string) !VroomChord {
	return VroomChord(durable.open_chord_store(root, name, mode, owner)!)
}

// Initialize a new, private source from the parts returned by export_archive.
pub fn import_vroom_chord(root string, name string, owner string, parts []json2.Any) !VroomChord {
	return VroomChord(durable.import_chord_archive(root, name, owner, parts)!)
}

pub type VroomHistoryScope = durable.HistoryScope
pub type VroomHistoryGrant = durable.HistoryGrant

// The trusted loader reads committed entries only for the authorized scope.
// The output is quoted data and must not be used as a system instruction.
pub fn quote_vroom_history(scope VroomHistoryScope, authorize fn (VroomHistoryScope) VroomHistoryGrant,
	load fn (VroomHistoryScope) ![]json2.Any) !json2.Any {
	return durable.history_excerpts(durable.HistoryScope(scope),
		fn [authorize] (s durable.HistoryScope) durable.HistoryGrant {
			return durable.HistoryGrant(authorize(VroomHistoryScope(s)))
		}, fn [load] (s durable.HistoryScope) ![]json2.Any {
			return load(VroomHistoryScope(s))!
		})!
}

// One authorized provider request. Partial blocks are private to the
// host. Only ordinary completed answer text can pass through answer().
pub type VroomPiBinding = durable.PiBinding
pub type VroomPiCall = durable.PiCall
pub type VroomPiReceipt = durable.PiReceipt

pub fn start_vroom_pi_call(binding VroomPiBinding, authorize fn (string, string) bool) !VroomPiCall {
	return VroomPiCall(durable.start_pi_call(durable.PiBinding(binding), authorize)!)
}

pub type VroomProviderStream = durable.ProviderStream

pub fn open_vroom_provider_stream(provider string, model_id string, authorize fn (string,string) bool) !VroomProviderStream {
	return VroomProviderStream(durable.open_provider_stream(provider,model_id,authorize)!)
}

// Live Markdown documents. The trusted listener supplies the identity,
// scope and grants separately from commands from a document viewer.
pub type VroomEditor = roomreviews.Editor
pub type VroomEditorScope = roomreviews.Scope
pub type VroomReviewCheck = roomreviews.Check
pub type VroomReviewGrant = roomreviews.Grant
pub type VroomReviewView = roomreviews.View
pub type VroomPassageComment = roomreviews.PassageComment
pub type VroomReadingPlace = roomreviews.ReadingPlace
pub type VroomDocumentReader = roomreviews.Reader
pub type VroomReaderBlock = roomreviews.ReaderBlock
pub type VroomSelection = roomreviews.Selection
pub type VroomReviewEdit = roomfs.Edit
pub type VroomHighlight = roomreviews.Highlight
pub type VroomDocumentWorker = roomreviews.DocumentWorker
pub type VroomDocumentScope = roomreviews.WorkerScope
pub type VroomDocumentCheck = roomreviews.WorkerCheck
pub type VroomDocumentGrant = roomreviews.WorkerGrant
pub type VroomDocumentSummary = roomfs.DocumentSummary
pub type VroomDocumentKind = roomreviews.DocumentKind
pub type VroomTextDelta = roomreviews.TextDelta

pub fn vroom_document_kind() VroomDocumentKind {
	return VroomDocumentKind(roomreviews.document_kind())
}

pub fn vroom_document_members(role string) []string {
	return roomreviews.document_members(role)
}

pub fn open_vroom_document_worker(scope VroomDocumentScope,
	check fn (VroomDocumentCheck) VroomDocumentGrant) !VroomDocumentWorker {
	return VroomDocumentWorker(roomreviews.document_worker(roomreviews.WorkerScope(scope),
		fn [check] (q roomreviews.WorkerCheck) roomreviews.WorkerGrant {
			return roomreviews.WorkerGrant(check(VroomDocumentCheck(q)))
		})!)
}

// A new pane passes zero. A returning pane supplies the last drawn
// revision and the visible block keys from that same document.
pub fn (editor VroomEditor) read_document(previous int, place VroomReadingPlace) !VroomDocumentReader {
	return VroomDocumentReader(roomreviews.Editor(editor).reader(previous, roomreviews.ReadingPlace(place))!)
}

pub fn (editor VroomEditor) highlight_words(revision int, first int, last int,
	anchor VroomSelection, visible string) !VroomHighlight {
	return VroomHighlight(roomreviews.Editor(editor).highlight(revision, first, last,
		roomreviews.Selection(anchor), visible)!)
}

pub fn (editor VroomEditor) save_selection(request string, revision int,
	selection VroomSelection, text string) !string {
	return roomreviews.Editor(editor).note_selection(request, revision,
		roomreviews.Selection(selection), text)!
}

pub fn (editor VroomEditor) replace_passages(edits []VroomReviewEdit) !int {
	return roomreviews.Editor(editor).edit(edits.map(roomfs.Edit(it)))!
}

pub fn (editor VroomEditor) send_comments(request string, revision int, comments []VroomPassageComment,
	turns VroomTurns) !string {
	return roomreviews.Editor(editor).send_passages(request, revision,
		comments.map(roomreviews.PassageComment(it)), durable.TurnSession(turns))!
}

pub fn open_vroom_editor(scope VroomEditorScope,
	access fn (VroomReviewCheck) VroomReviewGrant) !VroomEditor {
	return VroomEditor(roomreviews.open(roomreviews.Scope(scope),
		fn [access] (check roomreviews.Check) roomreviews.Grant {
			return roomreviews.Grant(access(VroomReviewCheck(check)))
		})!)
}

pub type VroomImageLimits = roomimages.Limits
pub type VroomFittedImages = roomimages.Fitted

// Hosts call these before saving model-visible inputs or tool results.
pub fn fit_vroom_images(content []json2.Any, limits VroomImageLimits) !VroomFittedImages {
	return roomimages.blocks(content, limits)!
}

pub fn fit_vroom_tool_images(result json2.Any, nested bool, limits VroomImageLimits) !json2.Any {
	return roomimages.after_tool(result, nested, limits)!
}

pub type VroomFileHit = roomfiles.FileHit
pub type VroomFileMatches = roomfiles.FileMatches
pub type VroomFileLookupOptions = roomfiles.LookupOptions
pub type VroomFileSuggestion = roomfiles.FileSuggestion
pub type VroomFileSuggestions = roomfiles.FileSuggestions
pub type VroomFileSuggestOptions = roomfiles.FileSuggestOptions
pub type VroomFileIndexRequest = roomfiles.FileIndexRequest
pub type VroomFileIndexResult = roomfiles.FileIndexResult
pub type VroomFileIndexLink = roomfiles.FileIndexLink
pub type VroomMentionRank = roomfiles.MentionRank
pub type VroomMentionScope = roommentions.Scope
pub type VroomMentionGrant = roommentions.Grant
pub type VroomMentionHost = roommentions.Host
pub type VroomMentionWorker = roommentions.Worker
pub type VroomMentionDelivery = roommentions.Delivery
pub type VroomMentionOptions = roommentions.Options

pub fn vroom_file_mentions(workspace VroomWorkspace,
	authorize fn (VroomMentionScope) VroomMentionGrant) VroomMentionHost {
	return VroomMentionHost(roomfiles.Workspace(workspace).file_mentions(fn [authorize] (s roommentions.Scope) roommentions.Grant {
		return roommentions.Grant(authorize(VroomMentionScope(s)))
	}))
}

pub fn open_vroom_mentions(root string, scope VroomMentionScope, host VroomMentionHost) !VroomMentionWorker {
	return VroomMentionWorker(roommentions.open(root, roommentions.Scope(scope), roommentions.Host(host))!)
}

pub fn vroom_mention_score(query string, label string) !int {
	return roomfiles.mention_score(query, label)!
}

pub fn vroom_top_mentions(rows []VroomMentionRank) ![]int {
	return roomfiles.top_mentions(rows.map(roomfiles.MentionRank(it)))!
}

// The signed-in host can select a trusted, scoped file index.
pub fn vroom_index_workspace(workspace VroomWorkspace,
	index fn (VroomFileIndexRequest) !VroomFileIndexResult) VroomWorkspace {
	return VroomWorkspace(roomfiles.Workspace(workspace).with_file_index(fn [index] (req roomfiles.FileIndexRequest) !roomfiles.FileIndexResult {
		return roomfiles.FileIndexResult(index(VroomFileIndexRequest(req))!)
	}))
}

// Name-only hints. Supply viewers in approved plugin order. These
// functions cannot read, open or serve a file.
pub fn vroom_file_types() []VroomFileType {
	return roomfiles.file_types().map(VroomFileType(it))
}

pub fn vroom_file_extensions(kind string) []string {
	return roomfiles.file_extensions(kind)
}

pub fn vroom_file_view(name string, registered []VroomFileViewer, text string) !VroomFileView {
	return VroomFileView(roomfiles.file_view(name, registered.map(roomfiles.FileViewer(it)), text)!)
}

// Signed-in host with fixed product, room, machine roots and model.
// The caller receives only the scoped workspace handle.
pub type VroomWorkspace = roomfiles.Workspace
pub type VroomWorkspaceScope = roomfiles.Scope
pub type VroomWorkspaceRequest = roomfiles.Request
pub type VroomWorkspaceGrant = roomfiles.Grant
pub type VroomWorkspaceBudget = roomfiles.Budget
pub type VroomWorkspaceEntry = roomfiles.Entry
pub type VroomWorkspaceFile = roomfiles.File
pub type VroomFileServer = roomfiles.FileServer
pub type VroomFileSession = roomfiles.FileSession
pub type VroomFileResponse = roomfiles.FileResponse
pub type VroomFileHold = roomfiles.FileHold
pub type VroomFileDrag = roomfiles.FileDrag
pub type VroomFileHome = roomfiles.FileHome
pub type VroomFileShown = roomfiles.FileShown
pub type VroomFileListing = roomfiles.FileListing
pub type VroomFilePage = roomfiles.FilePage
pub type VroomFileUpload = roomfiles.FileUpload
pub type VroomFileUploadOptions = roomfiles.UploadOptions
pub type VroomFileUploadOutcome = roomfiles.UploadOutcome
pub type VroomFileWatch = roomfiles.FileWatch
pub type VroomUploadPanel = roomfiles.UploadPanel
pub type VroomUploadCard = roomfiles.UploadCard
pub type VroomFileSpot = roomfiles.FileSpot
pub type VroomFileDestination = roomfiles.FileDestination
pub type VroomFileMentionScope = roomfiles.FileMentionScope
pub type VroomFilePathStep = roomfiles.FilePathStep
pub type VroomMachinePath = roomfiles.MachinePath

// Resolve display names using the machine's path rules on any host.
// These helpers confer no permission to access a mount.
pub fn vroom_machine_path(path string) !VroomMachinePath {
	return VroomMachinePath(roomfiles.machine_path(path)!)
}

pub fn vroom_file_path_query(query string) bool {
	return roomfiles.file_path_query(query)
}

pub fn vroom_file_path_step(query string, home string, start string) !VroomFilePathStep {
	return VroomFilePathStep(roomfiles.file_path_step(query, home, start)!)
}

pub fn vroom_file_path(folder string, relative string) !string {
	return roomfiles.appended_path(folder, relative)!
}

pub fn vroom_tool_path(name string, base string) !string {
	return roomfiles.tool_path(name, base)!
}

// The host passes a sign-in lookup, independent of any client-supplied
// URL, and the configured HTTPS relay origin (or an empty string).
pub fn open_vroom_file_server(workspace VroomWorkspace,
	session fn (string) VroomFileSession, relay string) !VroomFileServer {
	return VroomFileServer(roomfiles.file_server(roomfiles.Workspace(workspace),
		fn [session] (key string) roomfiles.FileSession {
			return roomfiles.FileSession(session(key))
		}, relay)!)
}

pub type VroomFileType = roomfiles.FileType
pub type VroomFileViewer = roomfiles.FileViewer
pub type VroomFileView = roomfiles.FileView
pub type VroomGitRange = roomgit.Range
pub type VroomGitStack = roomgit.Stack
pub type VroomGitRepository = roomgit.Repository
pub type VroomGitComments = roomgitcomments.Session
pub type VroomGitAnchor = roomgitcomments.Selection
pub type VroomGitComment = roomgitcomments.Comment
pub type VroomGitFiles = roomgit.Files
pub type VroomGitPatch = roomgit.Patch
pub type VroomReviewComment = roomgit.ReviewComment
pub type VroomReviewPatch = roomgit.ReviewPatch
pub type VroomReviewThread = roomgit.ReviewThread

pub type VroomGitPane = roomgitpane.Pane
pub type VroomGitPaneEvent = roomgitpane.Event
pub type VroomGitPaneCall = roomgitpane.Call
pub type VroomGitPaneFrame = roomgitpane.Frame

pub fn vroom_git_pane_styles() string {
	return $embed_file('@VMODROOT/hashish/internal/roomgitpane/pane.css').to_string()
}

pub fn vroom_git_pane() VroomGitPane {
	return VroomGitPane(roomgitpane.create())
}

pub type VroomChangesRoute = roomgit.ChangesRoute
pub type VroomPatchSlots = roomgit.PatchSlots
pub type VroomSentComment = roomgit.SentComment

pub fn vroom_changes_route(segments []string) !VroomChangesRoute {
	return VroomChangesRoute(roomgit.changes_route(segments)!)
}

pub fn vroom_patch_slots(limit int) !VroomPatchSlots {
	return VroomPatchSlots(roomgit.patch_slots(limit)!)
}

pub fn vroom_review_prompt(root string, comments []VroomSentComment) !string {
	return roomgit.comments_text(root, comments.map(roomgit.SentComment(it)))!
}

pub fn vroom_review_threads(patch VroomReviewPatch, comments []VroomReviewComment) ![]VroomReviewThread {
	rows := patch.threads(comments.map(roomgit.ReviewComment(it)))!
	return rows.map(VroomReviewThread(it))
}

pub type VroomShellPlan = roomenv.ShellPlan
pub type VroomShellSnapshot = roomenv.ShellSnapshot

pub fn vroom_shell_plan(shell string, home string, env map[string]string) !VroomShellPlan {
	return roomenv.shell_plan(shell,home,env)!
}

pub fn vroom_shell_sources(trace string) ![]string {
	return roomenv.shell_sources(trace)!
}

pub fn vroom_shell_values(names []string, snapshot VroomShellSnapshot) !map[string]string {
	return roomenv.shell_values(names,snapshot)!
}

pub type VroomLoginAttempt = roomenv.LoginAttempt
pub type VroomLoginRead = roomenv.LoginRead
pub type VroomRegistryRead = roomenv.RegistryRead

// These calls consume approved, nonsecret observations from a trusted host.
// No program is started and no machine environment is read.
pub fn vroom_login_read(shell string, home string, env map[string]string, allowed []string,
	first VroomLoginAttempt, retry VroomLoginAttempt) !VroomLoginRead {
	return VroomLoginRead(roomenv.login_read(shell, home, env, allowed, first, retry)!)
}

pub fn vroom_registry_read(names []string, user VroomRegistryRead, system VroomRegistryRead,
	fallback map[string]string, allowed []string) !map[string]string {
	return roomenv.registry_read(names, user, system, fallback, allowed)!
}

// The selected environment checks the machine lease and calls the
// operation authorizer on every read and delivery. Use env.settings()
// for one server-side owner, and close it when leaving the room.
pub type VroomSettingsFollowers = roomenv.SettingsFollowers
pub type VroomSettingsMonitor = roomenv.SettingsMonitor
pub type VroomSettingsNotice = roomenv.SettingsNotice
pub type VroomSettingsRequest = roomenv.SettingsRequest
pub type VroomSettingResult = roomenv.SettingResult
pub type VroomSettingsPaths = roomenv.SettingsPaths
pub type VroomSettingsStamp = roomenv.SettingsStamp
pub type VroomSettingsScan = roomenv.SettingsScan
pub type VroomRegistrySignals = roomenv.RegistrySignals
pub type VroomProgramOptions = roomenv.ProgramOptions
pub type VroomProgramTexts = roomenv.ProgramTexts
pub type VroomProgramResult = roomenv.ProgramResult

pub fn vroom_registry_signals(start_ms i64) !VroomRegistrySignals {
	return VroomRegistrySignals(roomenv.registry_signals(start_ms)!)
}

pub type VroomPreferencePanel = roomplugins.PreferencePanel

pub fn new_vroom_preference_panel() VroomPreferencePanel {
	return VroomPreferencePanel(roomplugins.preference_panel())
}

pub type VroomPreferenceChoice = roomplugins.PreferenceChoice
pub type VroomPreferencePick = roomplugins.PreferencePick
pub type VroomChoiceView = roomplugins.ChoiceView

// A native plugin owns rendering, authentication and storage. This row
// tracks overlapping selections and which refusal may still be displayed.
pub fn new_vroom_preference_choice(options []json2.Any, current json2.Any) !VroomPreferenceChoice {
	return VroomPreferenceChoice(roomplugins.preference_choice(options, current)!)
}

pub type VroomGuide = roomplugins.Guide
pub type VroomGuideHeading = roomplugins.GuideHeading
pub type VroomGuideHead = roomplugins.GuideHead

pub fn vroom_guide_head(text string, fallback string) !VroomGuideHead {
	return roomplugins.guide_head(text,fallback)!
}

pub fn vroom_guide_index(text string, headings []VroomGuideHeading, whole bool) !VroomGuide {
	return roomplugins.guide_index(text,headings.map(roomplugins.GuideHeading(it)),whole)!
}

pub fn vroom_guide_parts(text string) ![]string {
	return roomplugins.guide_parts(text)!
}

pub fn open_vroom_workspace(scope VroomWorkspaceScope,
	authorize fn (VroomWorkspaceRequest) VroomWorkspaceGrant,
	generate fn (string, string, json2.Any) !json2.Any) !VroomWorkspace {
	return VroomWorkspace(roomfiles.open(roomfiles.Scope(scope),
		fn [authorize] (request roomfiles.Request) roomfiles.Grant {
			return roomfiles.Grant(authorize(VroomWorkspaceRequest(request)))
		}, generate)!)
}

// Supply only a single authorized, committed conversation snapshot. Use
// json2.null for an unavailable ledger. No session or message is retained.
pub type VroomTranscriptFigures = model.TranscriptFigures
pub type VroomFigureOptions = roomtranscript.FigureOptions
pub type VroomFigureWatch = roomtranscript.FigureWatch
pub type VroomFigurePatch = roomtranscript.FigurePatch

pub fn vroom_transcript_figures(items []json2.Any, ledger json2.Any) !VroomTranscriptFigures {
	return VroomTranscriptFigures(durable.transcript_figures(items, ledger)!)
}

pub fn vroom_figure_bar(data VroomTranscriptFigures, options VroomFigureOptions, language VroomPluginLanguage) !string {
	return roomtranscript.figure_bar(model.TranscriptFigures(data), roomtranscript.FigureOptions(options),
		roomlocale.PluginLanguage(language))!
}

pub fn vroom_figure_styles() string {
	return roomtranscript.figure_styles()
}

// Render caller-supplied transcript text. These helpers do not fetch
// messages, follow links or grant access to a conversation.
pub type VroomTranscriptPart = roomtranscript.MessagePart
pub type VroomQuotedLine = roomtranscript.QuotedLine
pub type VroomStepsSpot = roomtranscript.StepsSpot

pub fn vroom_message_parts(text string) []VroomTranscriptPart {
	return roomtranscript.message_parts(text).map(VroomTranscriptPart(it))
}

pub fn vroom_plain_text(markdown string) string {
	return roomtranscript.plain_text(markdown)
}

pub fn vroom_display_lines(markdown string) string {
	return roomtranscript.display_lines(markdown)
}

pub fn vroom_steps_route(segments []string) ?VroomStepsSpot {
	return VroomStepsSpot(roomtranscript.steps_route(segments)?)
}

// Keep one observer per authorized transcript. Discard it on reload,
// session close or a change to the set of approved tool cards.
pub type VroomArrivalSlot = roomtranscript.ArrivalSlot
pub type VroomArrivalEntry = roomtranscript.ArrivalEntry
pub type VroomListedCall = roomtranscript.ListedCall
pub type VroomArrivedCall = roomtranscript.ArrivedCall
pub type VroomArrivals = roomtranscript.Arrivals

pub fn vroom_arrivals(session string, tools []string) !VroomArrivals {
	return VroomArrivals(roomtranscript.arrivals(session, tools)!)
}

// One frame reducer and row cache per authorized transcript. Identities
// refer to immutable host objects and are scoped to that transcript.
pub type VroomTranscriptFrames = roomtranscript.Frames
pub type VroomTranscriptUpdate = roomtranscript.LiveUpdate
pub type VroomTranscriptSlot = roomtranscript.LiveSlot
pub type VroomTranscriptSnapshot = roomtranscript.LiveSnapshot
pub type VroomTranscriptRows = roomtranscript.RowCache
pub type VroomRowVersion = roomtranscript.RowVersion
pub type VroomRowInputs = roomtranscript.RowInputs
pub type VroomRowBuild = roomtranscript.RowBuild
pub type VroomSharedRows = roomtranscript.SharedRows
pub type VroomTextRow = roomtranscript.TextRow
pub type VroomTextReveal = roomtranscript.TextReveal
pub type VroomReveals = roomtranscript.Reveals

pub fn vroom_reveals(rows []VroomTextRow, streaming ?i64) VroomReveals {
	open := roomtranscript.opened_texts(rows.map(roomtranscript.TextRow(it)), streaming)
	return VroomReveals(roomtranscript.reveals(open))
}

pub fn (mut view VroomReveals) committed(rows []VroomTextRow) {
	view.arrived(rows.map(roomtranscript.TextRow(it)))
}

pub fn (mut rows VroomSharedRows) build(version VroomRowVersion, prepare fn () []VroomRowInputs) !VroomRowBuild {
	return VroomRowBuild(rows.share(roomtranscript.RowVersion(version), fn [prepare] () []roomtranscript.RowInputs {
		return prepare().map(roomtranscript.RowInputs(it))
	})!)
}

// One queue and set of live chat holds per authorized conversation.
// Bound withdrawal tickets and roster snapshots belong to the host.
// The page receives only row patches and per-hold Send/size answers.
pub type VroomInputAuthor = roomtranscript.InputAuthor
pub type VroomSender = roomtranscript.Sender
pub type VroomReadership = roomtranscript.Readership
pub type VroomTranscriptLabels = roomtranscript.TranscriptLabels
pub type VroomDraftPiece = roomtranscript.DraftPiece
pub type VroomQueuedInput = roomtranscript.QueuedInput
pub type VroomQueuedRows = roomtranscript.QueuedRows
pub type VroomQueueChange = roomtranscript.QueueChange
pub type VroomRowPatch = roomtranscript.RowPatch
pub type VroomTakeBack = roomtranscript.TakeBack
pub type VroomChatSlot = roomtranscript.ChatSlot
pub type VroomChatParty = roomtranscript.ChatParty
pub type VroomChatScope = roomtranscript.ChatScope
pub type VroomChatQuestion = roomtranscript.ChatQuestion
pub type VroomChatAnswer = roomtranscript.ChatAnswer
pub type VroomChatChecks = roomtranscript.ChatChecks
pub type VroomChatPlan = roomtranscript.ChatPlan
pub type VroomChatHold = roomtranscript.ChatHold
pub type VroomChatComposer = roomtranscript.ChatComposer

pub fn (mut rows VroomQueuedRows) project(view VroomReadership, inputs []VroomQueuedInput, labels VroomTranscriptLabels) !VroomQueueChange {
	return VroomQueueChange(rows.update(roomtranscript.Readership(view),
		inputs.map(roomtranscript.QueuedInput(it)), roomtranscript.TranscriptLabels(labels))!)
}

pub fn (mut rows VroomQueuedRows) finish(id i64, ticket i64, result string, failure string, draft []VroomDraftPiece) !VroomTakeBack {
	return VroomTakeBack(rows.resolve(id, ticket, result, failure, draft.map(roomtranscript.DraftPiece(it)))!)
}

pub fn (mut checks VroomChatChecks) refresh(session string, thing string, reader string, parties []VroomChatParty, answers map[i64]VroomChatAnswer) !VroomChatPlan {
	mut ready := map[i64]roomtranscript.ChatAnswer{}
	for id, answer in answers { ready[id] = roomtranscript.ChatAnswer(answer) }
	return VroomChatPlan(checks.plan(session, thing, reader, parties.map(roomtranscript.ChatParty(it)), ready)!)
}

pub fn vroom_show_queued_input(mode string, kind string) bool {
	return roomtranscript.show_queued_input(mode, kind)
}

// Native session search. Only the trusted host creates identities and
// receives SessionRemoved. Give each caller just its bound client handle.
pub type VroomSessionSearch = roomsearch.SessionSearch
pub type VroomSearchIdentity = roomsearch.SearchIdentity
pub type VroomSearchAccess = roomsearch.SearchAccess
pub type VroomSearchClient = roomsearch.SearchClient
pub type VroomHistoryWorker = roomsearch.HistoryWorker
pub type VroomSearchHit = roomsearch.SearchHit
pub type VroomHistoryMatches = roomsearch.HistoryMatches
pub type VroomSearchRecovery = roomsearch.SearchRecovery
pub type VroomMessagePanel = roomsearch.MessagePanel
pub type VroomMessageAction = roomsearch.MessageAction
pub type VroomMessagePart = roomsearch.MessagePart
pub type VroomMessageView = roomsearch.MessageView
pub type VroomMessageRequest = roomsearch.MessageRequest
pub type VroomMessageReply = roomsearch.MessageReply

pub fn open_vroom_search(root string, product string, phase string,
	access fn (string, string, string, i64, string) VroomSearchAccess) !VroomSessionSearch {
	return VroomSessionSearch(roomsearch.open_sessions(root, product, phase,
		fn [access] (principal string, scope string, session string, room i64, action string) roomsearch.SearchAccess {
			return roomsearch.SearchAccess(access(principal, scope, session, room, action))
		})!)
}

// A private conversation history with rewindable agent settings. The host
// supplies current grants and code. Documents persist names and data only.
pub type VroomConversations = durable.ConversationSession
pub type VroomConversationHost = durable.ConversationHost
pub type VroomConversationHook = durable.ConversationHook
pub type VroomConversationOptions = durable.ConversationOptions
pub type VroomAgentExtension = durable.AgentExtension
pub type VroomAgentTool = durable.AgentTool

pub fn open_vroom_conversations(root string, name string, mode string, owner string, host VroomConversationHost) !VroomConversations {
	return VroomConversations(durable.open_conversations(root, name, mode, owner, durable.ConversationHost(host))!)
}

// Data-only continuations with host-selected, versioned V tools.
// Each native host supplies an authorized private root and replay-safe callbacks.
pub type VroomTurns = durable.TurnSession
pub type VroomTurnHost = durable.TurnHost
pub type VroomTurnTool = durable.TurnTool
pub const vroom_context_family = roomplugins.context_family
pub const vroom_context_search = roomplugins.context_search
pub const vroom_context_read = roomplugins.context_read
pub const vroom_coding_tools = roomplugins.coding_family
pub const vroom_model_tools = roomplugins.model_family
pub const vroom_mail_tools = roomplugins.mail_family
pub const vroom_subagent_tools = roomplugins.subagent_family
pub const vroom_docs_tools = roomplugins.docs_family
pub const vroom_places_tools = roomplugins.places_family
pub const vroom_review_tools = roomplugins.review_family
pub const vroom_plugin_tools = roomplugins.control_family
pub const vroom_terminal_tool_family = roomplugins.terminal_family
pub const vroom_docs_list = roomplugins.docs_list
pub const vroom_docs_read = roomplugins.docs_read

pub type VroomGuideIdentity = roomplugins.GuideIdentity
pub type VroomGuidePrompt = roomplugins.GuidePrompt
pub type VroomGuideFile = roomplugins.GuideFile
pub type VroomGuidePlugin = roomplugins.GuidePlugin
pub type VroomGuideIndex = roomplugins.GuideIndex
pub type VroomGuideContent = roomplugins.GuideContent
pub type VroomGuideRequest = roomplugins.GuideRequest
pub type VroomGuideAccess = roomplugins.GuideAccess

pub struct VroomGuideSource {
pub:
	access fn (VroomToolScope) VroomGuideAccess @[required]
	list fn (VroomToolScope,string,fn () bool) !VroomGuideIndex @[required]
	find fn (VroomToolScope,string,fn () bool) !VroomGuideFile @[required]
	read fn (VroomToolScope,VroomGuideFile,fn () bool) !VroomGuideContent @[required]
}

fn (s VroomGuideSource) source() roomplugins.GuideSource {
	return roomplugins.GuideSource{
		access: fn [s] (scope roomplugins.ToolScope) roomplugins.GuideAccess {
			return roomplugins.GuideAccess(s.access(VroomToolScope(scope)))
		}
		list: fn [s] (scope roomplugins.ToolScope, prefix string, active roomplugins.GuideLive) !roomplugins.GuideIndex {
			return roomplugins.GuideIndex(s.list(VroomToolScope(scope),prefix,active)!)
		}
		find: fn [s] (scope roomplugins.ToolScope, id string, active roomplugins.GuideLive) !roomplugins.GuideFile {
			return roomplugins.GuideFile(s.find(VroomToolScope(scope),id,active)!)
		}
		read: fn [s] (scope roomplugins.ToolScope, file roomplugins.GuideFile, active roomplugins.GuideLive) !roomplugins.GuideContent {
			return roomplugins.GuideContent(s.read(VroomToolScope(scope),VroomGuideFile(file),active)!)
		}
	}
}

pub fn vroom_docs_identity(offer VroomToolOffer, source VroomGuideSource, prompt VroomGuidePrompt) !VroomGuideIdentity {
	return VroomGuideIdentity(offer.docs_identity(source.source(),roomplugins.GuidePrompt(prompt))!)
}

pub fn vroom_docs_settings(family VroomToolFamily, read_only bool) !VroomModelPanel {
	return VroomModelPanel(family.docs_panel(read_only)!)
}

pub fn vroom_docs_form(target VroomToolFamily, ancestor ?VroomToolFamily) !VroomModelPanel {
	mut parent := ?roomplugins.ToolFamily(none)
	if inherited := ancestor { parent = roomplugins.ToolFamily(inherited) }
	return VroomModelPanel(target.docs_form(parent)!)
}

pub fn vroom_docs_search(offer VroomToolOffer, source VroomGuideSource, query string,
	limit int, active fn () bool) ![]string {
	return engine.docs_search(roomplugins.ToolOffer(offer),source.source(),query,limit,active)!
}

// Documentation reads are available to the authenticated worker's code
// session. Owner settings stay on the separate management interface.
pub fn bind_vroom_docs_tools(offer VroomToolOffer, source VroomGuideSource, active fn () bool) ![]VroomCodeTool {
	backend := source.source()
	mut result := []VroomCodeTool{}
	for name in offer.tools() {
		if name !in [vroom_docs_list,vroom_docs_read] { continue }
		scope, identity := offer.docs_bound(backend,name,active)!
		result << VroomCodeTool{
			name:name
			version:1
			script:true
			replay_safe:true
			binding:identity
			available:fn [offer,scope,name,backend,identity,active] (actor string, product string, room string) bool {
				if actor != scope.principal || product != scope.product || room != scope.room { return false }
				_, current := offer.docs_bound(backend,name,active) or { return false }
				return current == identity
			}
			accept:fn [name] (args json2.Any) bool { return roomplugins.docs_accept(name,args) }
			execute:fn [offer,name,backend,identity,active] (_ string,args json2.Any) !json2.Any {
				return offer.docs_call(backend,name,identity,args,active)!
			}
		}
	}
	return result
}

pub type VroomBoard = roomboard.Board
pub type VroomBoardScope = roomboard.Scope
pub type VroomBoardGrant = roomboard.Grant
pub type VroomBoardRead = roomboard.Read
pub type VroomBoardPage = roomboard.Page
pub type VroomBoardReceipt = roomboard.Receipt

// The trusted Vroom host supplies a private root, authenticated identity
// and a live authorization callback for this product, room and board.
pub fn open_vroom_board(root string, scope VroomBoardScope, create bool,
	authorize fn (VroomBoardScope) VroomBoardGrant) !VroomBoard {
	return VroomBoard(roomboard.open(root, roomboard.Scope(scope), create,
		fn [authorize] (asked roomboard.Scope) roomboard.Grant {
			return roomboard.Grant(authorize(VroomBoardScope(asked)))
		})!)
}

// Preserve typed board metadata and separate sender and text blocks.
pub fn vroom_board_send_typed(selection VroomBoardSelection, turns VroomTurns) !string {
	return selection.dispatch_entry(fn [turns] (root string, product string, room string, key string, draft json2.Any, current fn () bool) ! {
		turns.submit_drawn(root, product, room, key, draft, current)!
	})!
}

pub fn vroom_board_entry(selection VroomBoardSelection, turns VroomTurns) !json2.Any {
	return selection.read_entry(fn [turns] (root string, product string, room string, key string, draft json2.Any, current fn () bool) !json2.Any {
		return turns.drawn_entry(root, product, room, key, draft, current)!
	})!
}

pub const vroom_board_kind = roomboard.kind_name

pub type VroomBoardHost = roomboard.Host
pub type VroomBoardHold = roomboard.Hold
pub type VroomBoardAuthority = roomboard.Authority
pub type VroomBoardListing = roomboard.Listing
pub type VroomBoardText = roomboard.TextView
pub type VroomBoardTextSnapshot = roomboard.TextSnapshot
pub type VroomBoardSelection = roomboard.Selection
pub type VroomBoardMessages = roomboard.Messages
pub type VroomBoardHostStats = roomboard.HostStats
pub type VroomBoardScreen = roomboard.Screen
pub type VroomBoardScreenSize = roomboard.ScreenSize

// One browser surface per authenticated hold. Serialize all calls on this host.
pub fn vroom_board_screen(hold VroomBoardHold, size VroomBoardScreenSize) !VroomBoardScreen {
	return VroomBoardScreen(roomboard.screen(roomboard.Hold(hold), roomboard.ScreenSize(size))!)
}

pub fn vroom_board_shell(title string) !string {
	return roomboard.screen_shell(title)!
}

pub fn vroom_board_styles() string {
	return roomboard.screen_styles()
}

pub fn vroom_board_module() string {
	return roomboard.screen_module()
}

pub fn vroom_board_host(root string, address VroomBoardScope, resolve fn (VroomBoardScope, string) VroomBoardAuthority, clock fn () i64) !VroomBoardHost {
	return VroomBoardHost(roomboard.host(root, roomboard.Scope(address), fn [resolve] (s roomboard.Scope, w string) roomboard.Authority {
		return roomboard.Authority(resolve(VroomBoardScope(s), w))
	}, clock)!)
}

pub fn vroom_board_messages(translations map[string]string) !VroomBoardMessages {
	return VroomBoardMessages(roomboard.messages(translations)!)
}

// Place an authorized selection in its home Vroom's private turn queue.
// Reuse the scoped review admission path, including its under-lock guard.
pub fn vroom_board_send(selection VroomBoardSelection, turns VroomTurns) !string {
	return selection.dispatch(fn [turns] (root string, product string, room string, key string, text string, current fn () bool) ! {
		turns.submit_review(root, product, room, key, text, current)!
	})!
}

pub type VroomBoardAgent = roomboard.Agent
pub type VroomBoardDestination = roomboard.Destination
pub type VroomBoardWorker = roomboard.Worker
pub type VroomBoardAnswer = roomboard.Answer
pub type VroomBoardWorkerHost = roomboard.WorkerHost

pub fn vroom_board_tools() []string {
	return roomboard.worker_names.clone()
}

pub fn vroom_board_worker(root string, actor VroomBoardAgent, broker VroomBoardWorkerHost) !VroomBoardWorker {
	return VroomBoardWorker(roomboard.worker(root, roomboard.Agent(actor), roomboard.WorkerHost(broker))!)
}

pub type VroomBoardRelay = roomboard.Relay
pub type VroomBoardUpdate = roomboard.Update
pub type VroomBoardGlyph = roomboard.Glyph
pub type VroomBoardPicture = roomboard.Picture

pub fn vroom_board_picture(items []json2.Any) !VroomBoardPicture {
	return VroomBoardPicture(roomboard.picture(items)!)
}

pub fn vroom_board_render(items []json2.Any, frame VroomBoardRect, scale f64) !VroomBoardPicture {
	return VroomBoardPicture(roomboard.render(items, dashboard.BoardRect(frame), scale)!)
}

pub fn vroom_board_draw(input json2.Any) !json2.Any {
	return roomboard.draw(input)!
}

pub fn vroom_board_shown(item json2.Any) !json2.Any {
	return roomboard.shown(item)!
}

pub fn vroom_board_region(items []json2.Any) !VroomBoardRect {
	return VroomBoardRect(roomboard.region(items)!)
}

pub fn vroom_board_glyph(ch rune) VroomBoardGlyph {
	return VroomBoardGlyph(roomboard.glyph(ch))
}

pub fn vroom_board_card_count(args json2.Any) ?int {
	return roomboard.card_count(args)
}

pub fn vroom_board_card_id(call json2.Any) ?string {
	return roomboard.card_board(call)
}

pub type VroomBoardRect = dashboard.BoardRect
pub type VroomBoardShape = dashboard.BoardShape
pub type VroomBoardCamera = dashboard.BoardCamera

pub fn vroom_board_fit(region VroomBoardRect, width f64, height f64) !VroomBoardCamera {
	return dashboard.board_fit(region,width,height)!
}

pub fn vroom_board_bounds(boxes []VroomBoardRect) !VroomBoardRect {
	return dashboard.board_bounds(boxes.map(dashboard.BoardRect(it)))!
}

pub type VroomWidgetBinding = roomplugins.WidgetBinding
pub type VroomDebugRoute = roomplugins.DebugRoute
pub type VroomSessionInfo = roomdebug.Reader
pub type VroomInfoRefresh = roomdebug.Refresh

// Session Info requires read and configure access along the visible lineage.
pub fn vroom_session_info(session VroomConversations, conversation i64) !VroomSessionInfo {
	return VroomSessionInfo(roomdebug.open(durable.ConversationSession(session), conversation)!)
}

pub fn vroom_prompt_change(message json2.Any) !string {
	return roomdebug.prompt_change(message)!
}

pub fn vroom_widget_message(binding VroomWidgetBinding, source string, raw string) !json2.Any {
	return roomplugins.widget_message(binding,source,raw)!
}

pub fn vroom_debug_route(parts []string) !VroomDebugRoute {
	return roomplugins.debug_route(parts)!
}

pub fn vroom_debug_record(raw string) !json2.Any {
	return roomplugins.debug_record(raw)!
}

pub type VroomHomeItem = dashboard.HomeItem
pub type VroomHomeFloor = dashboard.HomeFloor
pub type VroomTourFacts = dashboard.TourFacts
pub type VroomTourRoute = dashboard.TourRoute
pub type VroomTourStep = dashboard.TourStep
pub type VroomTourProgress = dashboard.TourProgress
pub type VroomTourGrant = dashboard.TourGrant

pub fn vroom_home(items []VroomHomeItem) !VroomHomeFloor {
	return dashboard.home_floor(items.map(dashboard.HomeItem(it)))!
}

pub fn vroom_tour_route(parts []string) !VroomTourRoute {
	return dashboard.tour_route(parts)!
}

pub fn vroom_tour_steps(current string, facts VroomTourFacts) ![]VroomTourStep {
	rows := dashboard.tour_steps(current, facts)!
	return rows.map(VroomTourStep(it))
}

pub struct VroomTourHost {
pub:
	authorize fn (op string) VroomTourGrant @[required]
	status    fn (workspace string) !string @[required]
	create    fn (key string) !string @[required]
}

pub fn vroom_owner_tour(root string, principal string, host VroomTourHost, op string, step string) !VroomTourProgress {
	return dashboard.owner_tour(root, principal, dashboard.TourHost{
		authorize: fn [host] (op string) dashboard.TourGrant {
			return dashboard.TourGrant(host.authorize(op))
		}
		status: host.status
		create: host.create
	}, op, step)!
}

pub type VroomAgentMail = roomplugins.AgentMail
pub type VroomMailCheck = roomplugins.MailCheck
pub type VroomMailGrant = roomplugins.MailGrant
pub type VroomMailMessage = roomplugins.MailMessage
pub type VroomMailInbox = roomplugins.MailInbox
pub type VroomMailAccess = roomplugins.MailAccess
pub type VroomMailSettings = roomplugins.MailSettings
pub type VroomMailPage = roomplugins.MailPage
pub type VroomMailSession = roomplugins.MailSession
pub type VroomMailNetwork = roomplugins.MailNetwork
pub type VroomMailWatch = roomplugins.MailWatch
pub type VroomMailReference = roomplugins.MailReference
pub type VroomMailFollower = roomplugins.MailFollower
pub type VroomMailCard = roomplugins.MailCard

pub fn vroom_mail_card(tool string, running bool, args json2.Any, preview bool) !VroomMailCard {
	return VroomMailCard(roomplugins.mail_card(tool, running, args, preview)!)
}

pub fn (mut f VroomMailFollower) observe(present bool, healthy bool, rows []VroomMailNetwork,
	hold fn (VroomMailReference) !fn ()) !VroomMailReference {
	return VroomMailReference(f.update(present, healthy, rows.map(roomplugins.MailNetwork(it)),
		fn [hold] (ref roomplugins.MailReference) !fn () {
			return hold(VroomMailReference(ref))!
		})!)
}

pub fn vroom_mail_network(rows []VroomMailNetwork) !VroomMailNetwork {
	return VroomMailNetwork(roomplugins.mail_network(rows.map(roomplugins.MailNetwork(it)))!)
}

pub fn (mut w VroomMailWatch) update(present bool, healthy bool, rows []VroomMailNetwork) !VroomMailReference {
	return VroomMailReference(w.follow(present, healthy, rows.map(roomplugins.MailNetwork(it)))!)
}

pub fn (w VroomMailWatch) visible(ref VroomMailReference, flags VroomToolSettings) bool {
	return w.show(roomplugins.MailReference(ref), roomplugins.ToolSettings(flags))
}

// Use an empty mode to read. The trusted host binds the current principal.
pub fn vroom_mail_settings(root string, session string, mode string,
	authorize fn (string) VroomMailAccess) !VroomMailSettings {
	return VroomMailSettings(roomplugins.mail_settings(root, session, mode,
		fn [authorize] (id string) roomplugins.MailAccess {
			return roomplugins.MailAccess(authorize(id))
		})!)
}

pub fn vroom_mail_receiver(known bool, main string, conversation string, callable []string) string {
	return roomplugins.mail_receiver(known, main, conversation, callable)
}

pub fn vroom_mail_members(party string, role string, present bool, main bool) []string {
	return roomplugins.mail_members(party, role, present, main)
}

pub fn vroom_mail_panel(key string, switches VroomToolSettings, editable bool, session bool,
	settings ?VroomMailSettings) !string {
	if state := settings {
		return roomplugins.mail_panel(key, roomplugins.ToolSettings(switches), editable, session,
			roomplugins.MailSettings(state))!
	}
	return roomplugins.mail_panel(key, roomplugins.ToolSettings(switches), editable, session, none)!
}

pub fn vroom_mail_share(available bool, session bool, thing bool, place string) string {
	return roomplugins.mail_share(available, session, thing, place)
}

pub struct VroomMailHost {
pub:
	authorize fn (VroomMailCheck) VroomMailGrant @[required]
	deliver   fn (VroomMailMessage) !string @[required]
	answer    ?fn (string, int) !string
	stop      ?fn (string) !bool
	candidates ?fn (string, string, int) ![]string
}

// Bind from the private session host. Session IDs are unique in this
// server root. The effective network is rechecked on each call.
pub fn vroom_agent_mail(root string, sender string, network string, host VroomMailHost) !VroomAgentMail {
	return VroomAgentMail(roomplugins.agent_mail(root, sender, network, roomplugins.MailHost{
		authorize: fn [host] (q roomplugins.MailCheck) roomplugins.MailGrant {
			return roomplugins.MailGrant(host.authorize(VroomMailCheck(q)))
		}
		deliver: fn [host] (msg roomplugins.MailMessage) !string {
			return host.deliver(VroomMailMessage(msg))!
		}
		answer: host.answer
		stop:   host.stop
		candidates: host.candidates
	})!)
}

// Host lifecycle callback after permanent removal. Never use for archive.
pub fn forget_vroom_agent_mail(root string, session string) ! {
	roomplugins.forget_agent_mail(root, session)!
}

pub type VroomOAuthReturns = auth.OAuthReturns
pub type VroomOAuthAttempt = auth.OAuthAttempt
pub type VroomAuthorizationCode = auth.AuthorizationCode

// One receiver per trusted sign-in host. Browser replies are not sessions.
pub fn vroom_oauth_returns() VroomOAuthReturns {
	return VroomOAuthReturns(auth.oauth_returns())
}

pub type VroomAddressGrant = roomplugins.AddressGrant
pub type VroomAddressChange = roomplugins.AddressChange
pub type VroomAddressView = roomplugins.AddressView
pub type VroomAddresses = roomplugins.Addresses
pub type VroomAddressConfig = roomplugins.AddressConfig
pub type VroomAddressSettings = roomplugins.AddressSettings
pub type VroomAddressScreen = roomplugins.AddressScreen

pub fn vroom_address_english(key string, value string) string {
	return roomplugins.address_english(key, value)
}

pub fn vroom_address_host(typed string) !string {
	return roomplugins.address_host(typed)!
}

// The trusted service supplies this server's root and a live grant lookup.
// A listed host is only a routing decision. It grants no product access.
pub fn vroom_addresses(root string, other []string, authorize fn (bool) VroomAddressGrant) !VroomAddresses {
	return roomplugins.public_addresses(root, other, fn [authorize] (edit bool) roomplugins.AddressGrant {
		return roomplugins.AddressGrant(authorize(edit))
	})!
}

pub type VroomToolScope = roomplugins.ToolScope
pub type VroomToolCheck = roomplugins.ToolCheck
pub type VroomToolAccess = roomplugins.ToolAccess
pub type VroomToolFamily = roomplugins.ToolFamily
pub type VroomToolChange = roomplugins.ToolLimits
pub type VroomToolSettings = roomplugins.ToolSettings
pub type VroomToolOffer = roomplugins.ToolOffer

// Bind only from an authenticated, trusted host. authorize resolves the
// effective thing, policy and actor from host state on every call.
pub fn vroom_tool_family(root string, scope VroomToolScope,
	authorize fn (VroomToolCheck) VroomToolAccess, settle ?fn (VroomToolCheck) !) !VroomToolFamily {
	mut host := roomplugins.ToolHost{
		authorize: fn [authorize] (q roomplugins.ToolCheck) roomplugins.ToolAccess {
			return roomplugins.ToolAccess(authorize(VroomToolCheck(q)))
		}
	}
	if wait := settle {
		host = roomplugins.ToolHost{
			...host
			settle: fn [wait] (q roomplugins.ToolCheck) ! { wait(VroomToolCheck(q))! }
		}
	}
	return VroomToolFamily(roomplugins.tool_family(root, roomplugins.ToolScope(scope), host)!)
}

// Bind history to one authorized conversation. Search is optional. Never
// route a handoff through a script or accept a model-supplied consent flag.
pub type VroomContextTools = roomcontext.Tools
pub type VroomContextChoice = roomplugins.ContextChoice
pub type VroomContextForm = roomplugins.ContextForm

pub fn vroom_context_form(target VroomToolFamily, overrides ?VroomToolFamily) !VroomContextForm {
	f := roomplugins.ToolFamily(target)
	if origin := overrides {
		return VroomContextForm(f.context_form(roomplugins.ToolFamily(origin))!)
	}
	return VroomContextForm(f.context_form(none)!)
}

pub fn vroom_context_tools(offer VroomToolOffer, session VroomConversations, room i64,
	worker ?VroomHistoryWorker) !VroomContextTools {
	o := roomplugins.ToolOffer(offer)
	s := durable.ConversationSession(session)
	if w := worker {
		return VroomContextTools(roomcontext.open(o, s, room, roomsearch.HistoryWorker(w))!)
	}
	return VroomContextTools(roomcontext.open(o, s, room, none)!)
}

// For an index that can still start, supply a nonblocking registry read.
// A fixed, known-absent provider can use vroom_context_tools with none.
pub fn vroom_context_tools_waiting(offer VroomToolOffer, session VroomConversations, room i64,
	lookup fn () ?VroomHistoryWorker, cancelled fn () bool) !VroomContextTools {
	return VroomContextTools(roomcontext.open_waiting(roomplugins.ToolOffer(offer),
		durable.ConversationSession(session), room, fn [lookup] () ?roomsearch.HistoryWorker {
			worker := lookup() or { return none }
			return roomsearch.HistoryWorker(worker)
		}, cancelled)!)
}

pub fn vroom_context_choice(limit int, edit bool) !VroomContextChoice {
	return VroomContextChoice(roomplugins.context_choice(limit, edit)!)
}

pub fn vroom_context_handoff(offer VroomToolOffer, requested fn () bool) !VroomTurnTool {
	return VroomTurnTool(roomcontext.handoff(roomplugins.ToolOffer(offer), requested)!)
}

pub fn vroom_context_card(name string, running bool) !json2.Any {
	return roomcontext.card(name, running)!
}

pub fn vroom_history_section(code_mode bool, names []string) string {
	return roomcontext.history_section(code_mode, names)
}

// No implementation arrives over the wire. Only the host can install a
// replay-safe callback. The current limits accompany each admitted call.
pub struct VroomToolHandler {
pub:
	name        string
	version     int
	replay_safe bool
	sequential  bool
	handoff     bool
	terminate   bool
	accept      fn (json2.Any) bool @[required]
	execute     fn (string, json2.Any, VroomToolSettings) !json2.Any @[required]
}

pub fn bind_vroom_turn_tool(offer VroomToolOffer, handler VroomToolHandler) !VroomTurnTool {
	name := handler.name
	offer.check(name)!
	if handler.version < 1 || !handler.replay_safe { return error('Vroom tools unavailable') }
	return VroomTurnTool{
		name:        name
		version:     handler.version
		replay_safe: true
		sequential:  handler.sequential
		handoff:     handler.handoff
		terminate:   handler.terminate
		binding:     offer.binding()
		available:   fn [offer, name] () bool {
			offer.check(name) or { return false }
			return true
		}
		accept:      handler.accept
		execute:     fn [handler, offer, name] (id string, args json2.Any) !json2.Any {
			current := offer.check(name)!
			return handler.execute(id, args, VroomToolSettings(current))!
		}
	}
}

// Render only text and reference labels already authorized for this turn.
// The native host resolves reference IDs separately at dispatch.
pub type VroomPromptDocument = roomplugins.PromptDocument
pub type VroomPromptEntry = roomplugins.PromptEntry
pub type VroomPromptList = roomplugins.PromptList
pub type VroomPromptSpan = roomplugins.PromptSpan
pub type VroomPromptFill = roomplugins.PromptFill

pub fn vroom_prompt_document(markdown string) !VroomPromptDocument {
	return VroomPromptDocument(roomplugins.prompt_document(markdown)!)
}

pub fn vroom_prompt_list(entries []VroomPromptEntry, project bool, user bool) !VroomPromptList {
	return VroomPromptList(roomplugins.offer_prompts(entries.map(roomplugins.PromptEntry(it)), project, user)!)
}

pub fn vroom_prompt_conflict(name string) string {
	return roomplugins.prompt_command_conflict(name)
}

pub fn render_vroom_prompt(markdown string, args string, chips []VroomPromptSpan, agent bool) !VroomPromptFill {
	doc := roomplugins.prompt_document(markdown)!
	if agent && doc.disable_model_invocation { return error('Direct user request required') }
	return VroomPromptFill(roomplugins.fill_prompt(doc.body, args, chips.map(roomplugins.PromptSpan(it)))!)
}

pub type VroomCompaction = durable.TurnCompaction
pub type VroomSummaryHook = durable.TurnSummaryHook

pub fn open_vroom_turns(root string, name string, mode string, owner string, host VroomTurnHost, tools []VroomTurnTool) !VroomTurns {
	return VroomTurns(durable.open_turn_session_with_driver(root, name, mode, owner, durable.TurnHost(host),
		tools.map(durable.TurnTool(it)), engine.turn_summary_driver())!)
}

// Private delegated conversations. A child has no handle to its parent.
pub type VroomSubagents = durable.Subagents
pub type VroomSubagentHost = durable.SubagentHost
pub type VroomSubagentTool = durable.SubagentTool
pub type VroomSubagentOptions = durable.SubagentOptions
pub type VroomSubagentCheck = durable.SubagentCheck
pub type VroomSubagentGrant = durable.SubagentGrant
pub type VroomSubagentAddress = durable.SubagentAddress
pub type VroomSubagentResult = durable.SubagentResult
pub type VroomSubagentView = durable.SubagentView
pub type VroomSubagentReport = durable.SubagentReport
pub type VroomSubagentInput = roomplugins.SubagentInput
pub type VroomSubagentSwitches = roomplugins.SubagentSwitches
pub type VroomSubagentStored = roomplugins.SubagentStored
pub type VroomSubagentCard = roomplugins.SubagentCard

pub fn vroom_subagent_tool_spec() VroomModelToolSpec {
	return VroomModelToolSpec(roomplugins.subagent_tool_spec())
}

pub fn vroom_subagent_card(tool string, args json2.Any) VroomSubagentCard {
	return VroomSubagentCard(roomplugins.subagent_card(tool, args))
}

// The host binds a visit to an authenticated person. The inherited
// switches are a draft until submit().apply() commits them.
pub fn vroom_subagent_settings(family VroomToolFamily, read_only bool) !VroomModelPanel {
	return VroomModelPanel(family.subagent_panel(read_only)!)
}

pub fn vroom_subagent_form(target VroomToolFamily, source ?VroomToolFamily,
	input VroomSubagentInput) !VroomModelPanel {
	mut parent := ?roomplugins.ToolFamily(none)
	if inherited := source { parent = roomplugins.ToolFamily(inherited) }
	return VroomModelPanel(target.subagent_form(parent, roomplugins.SubagentInput(input))!)
}

// Intersect the durable host's grants with the current delegated tool
// offer. A settings change doesn't revoke the host's existing deliveries.
pub fn open_vroom_delegation(root string, name string, mode string, owner string, host VroomSubagentHost,
	tools []VroomSubagentTool, offered VroomToolOffer) !VroomSubagents {
	offer := roomplugins.ToolOffer(offered)
	if !offer.subagent_bound(root, host.principal, host.product, host.room) {
		return error('Subagent unavailable')
	}
	base := durable.SubagentHost(host)
	bound := durable.SubagentHost{
		...base
		authorize: fn [base, offer, root] (q durable.SubagentCheck) durable.SubagentGrant {
			g := base.authorize(q)
			if !g.approved || !g.use || !g.enabled || q.action !in ['spawn', 'send', 'answer',
				'update', 'stop', 'list'] {
				return g
			}
			return durable.SubagentGrant{
				...g
				enabled: offer.subagent_permits(root, q.principal, q.product, q.room, q.action)
			}
		}
	}
	return VroomSubagents(durable.open_subagents(root, name, mode, owner, bound,
		tools.map(durable.SubagentTool(it)))!)
}

pub fn open_vroom_subagents(root string, name string, mode string, owner string, host VroomSubagentHost,
	tools []VroomSubagentTool) !VroomSubagents {
	return VroomSubagents(durable.open_subagents(root, name, mode, owner, durable.SubagentHost(host),
		tools.map(durable.SubagentTool(it)))!)
}

// Caller-owned MCP connections. Only trusted native code supplies the
// transport and checks current server and tool grants for this principal.
pub type VroomMcpCatalog = durable.McpCatalog
pub type VroomMcpServer = durable.McpServer

pub fn open_vroom_mcp(principal string, servers []VroomMcpServer, authorize fn (string, string, string) bool) !VroomMcpCatalog {
	return VroomMcpCatalog(durable.open_mcp_catalog(principal, servers.map(durable.McpServer(it)), authorize)!)
}

// Managed native connections. The host supplies the authenticated
// principal and issues expiry times for reviewed product and peer bindings.
pub type VroomMcpPeer = mcpclient.Peer

pub fn vroom_mcp_binding(principal string, product string, peer VroomMcpPeer) !string {
	return mcpclient.binding(principal, product, mcpclient.Peer(peer))!
}

pub fn store_vroom_mcp_bearer(principal string, product string, peer VroomMcpPeer, token string) ! {
	mcpclient.store_bearer(principal, product, mcpclient.Peer(peer), token)!
}

pub fn forget_vroom_mcp_bearer(principal string, product string, peer VroomMcpPeer) ! {
	mcpclient.forget_bearer(principal, product, mcpclient.Peer(peer))!
}

pub fn connect_vroom_mcp(principal string, product string, peers []VroomMcpPeer, expiry fn (string, string, string, string, string) i64) !VroomMcpCatalog {
	return VroomMcpCatalog(mcpclient.open(principal, product, peers.map(mcpclient.Peer(it)), expiry)!)
}

// A server choice describes a previously reviewed peer. Text from an
// editor can only select a choice already present in this host registry.
pub type VroomMcpTransport = mcpclient.Transport
pub type VroomMcpTransportDraft = mcpclient.TransportDraft
pub type VroomMcpSettingsTarget = mcpclient.SettingsTarget
pub type VroomMcpSettingsRights = mcpclient.SettingsRights
pub type VroomMcpSettingsRequest = mcpclient.SettingsRequest
pub type VroomMcpServerSettings = mcpclient.ServerSettings
pub type VroomMcpSettingsPanel = mcpclient.SettingsPanel
pub type VroomMcpSource = mcpclient.SourceState
pub type VroomMcpRouteChange = mcpclient.RouteChange
pub type VroomMcpRouteLines = mcpclient.RouteLines
pub type VroomMcpRouteRecovery = mcpclient.RouteRecovery
pub type VroomMcpSettingsTool = mcpclient.SettingsTool

pub struct VroomMcpChoice {
pub:
	peer      VroomMcpPeer
	transport VroomMcpTransport
}

pub fn (c VroomMcpChoice) key() !string {
	return mcpclient.ServerChoice{mcpclient.Peer(c.peer), mcpclient.Transport(c.transport)}.key()!
}

pub struct VroomMcpSettingsPolicy {
pub:
	rights  fn (VroomMcpSettingsTarget) VroomMcpSettingsRights @[required]
	approve fn (VroomMcpSettingsTarget, string) bool @[required]
	work    fn (VroomMcpSettingsTarget, string) bool @[required]
	lines    VroomMcpRouteLines
	provider fn (VroomMcpSettingsTarget) VroomMcpSource = fn (_ VroomMcpSettingsTarget) VroomMcpSource {
		return VroomMcpSource{}
	}
	gone fn (VroomMcpSettingsTarget, string) ! = fn (_ VroomMcpSettingsTarget, _ string) ! {
		return error('MCP source unavailable')
	}
	delegate fn (VroomMcpSettingsTarget, string) bool = fn (_ VroomMcpSettingsTarget, _ string) bool { return false }
	file     fn (VroomMcpSettingsTarget) i64 = fn (_ VroomMcpSettingsTarget) i64 { return 0 }
	pending  fn (VroomMcpSettingsTarget) = fn (_ VroomMcpSettingsTarget) {}
}

pub fn vroom_mcp_server_settings(root string, target VroomMcpSettingsTarget, choices []VroomMcpChoice,
	policy VroomMcpSettingsPolicy) !VroomMcpServerSettings {
	mut registered := []mcpclient.ServerChoice{}
	for c in choices {
		registered << mcpclient.ServerChoice{mcpclient.Peer(c.peer), mcpclient.Transport(c.transport)}
	}
	access := mcpclient.SettingsPolicy{
		lines: mcpclient.RouteLines(policy.lines)
		provider: fn [policy] (t mcpclient.SettingsTarget) mcpclient.SourceState {
			return mcpclient.SourceState(policy.provider(VroomMcpSettingsTarget(t)))
		}
		gone: fn [policy] (t mcpclient.SettingsTarget, life string) ! {
			policy.gone(VroomMcpSettingsTarget(t), life)!
		}
		delegate: fn [policy] (t mcpclient.SettingsTarget, action string) bool {
			return policy.delegate(VroomMcpSettingsTarget(t), action)
		}
		file: fn [policy] (t mcpclient.SettingsTarget) i64 {
			return policy.file(VroomMcpSettingsTarget(t))
		}
		pending: fn [policy] (t mcpclient.SettingsTarget) {
			policy.pending(VroomMcpSettingsTarget(t))
		}
		rights: fn [policy] (t mcpclient.SettingsTarget) mcpclient.SettingsRights {
			return mcpclient.SettingsRights(policy.rights(VroomMcpSettingsTarget(t)))
		}
		approve: fn [policy] (t mcpclient.SettingsTarget, key string) bool {
			return policy.approve(VroomMcpSettingsTarget(t), key)
		}
		work: fn [policy] (t mcpclient.SettingsTarget, key string) bool {
			return policy.work(VroomMcpSettingsTarget(t), key)
		}
	}
	return VroomMcpServerSettings(mcpclient.server_settings(root, mcpclient.SettingsTarget(target),
		registered, access)!)
}

pub type VroomMcpFailure = mcpclient.ConnectionFailure
pub type VroomMcpProblem = mcpclient.PublicProblem

pub fn vroom_mcp_message(key string, values []string, translations map[string]string) !string {
	return mcpclient.mcp_message(key, values, translations)!
}

pub fn vroom_mcp_problem(status string, transport string, failure VroomMcpFailure,
	translations map[string]string) !VroomMcpProblem {
	return VroomMcpProblem(mcpclient.connection_problem(status, transport,
		mcpclient.ConnectionFailure(failure), translations)!)
}

pub struct VroomMcpObservation {
pub:
	status    string
	signed_in bool
	tools     []VroomMcpSettingsTool
	failure   VroomMcpFailure
}

pub struct VroomMcpSettingsActions {
pub:
	observe fn (VroomMcpSettingsRequest) !VroomMcpObservation @[required]
	perform fn (VroomMcpSettingsRequest, string, fn () bool) ! @[required]
}

pub fn vroom_mcp_settings_panel(settings VroomMcpServerSettings, origin string,
	actions VroomMcpSettingsActions) !VroomMcpSettingsPanel {
	if !auth.valid_browser_origin(origin) { return error('Server settings unavailable') }
	host := mcpclient.SettingsActions{
		observe: fn [actions] (r mcpclient.SettingsRequest) !mcpclient.ServerObservation {
			v := actions.observe(VroomMcpSettingsRequest(r))!
			return mcpclient.ServerObservation{v.status, v.signed_in, v.tools.map(mcpclient.SettingsTool(it)),
				mcpclient.ConnectionFailure(v.failure)}
		}
		perform: fn [actions] (r mcpclient.SettingsRequest, action string, current fn () bool) ! {
			actions.perform(VroomMcpSettingsRequest(r), action, current)!
		}
	}
	return VroomMcpSettingsPanel(settings.panel(origin, host)!)
}

// Machine and administrator MCP server registrations, managed by a trusted host.
pub type VroomMcpKeptInput = mcpclient.KeptInput
pub type VroomMcpKeptFiles = mcpclient.KeptFiles
pub type VroomMcpKeptReport = mcpclient.KeptReport

pub fn vroom_mcp_kept_files(generation i64, local VroomMcpKeptInput, admin VroomMcpKeptInput) !VroomMcpKeptFiles {
	return VroomMcpKeptFiles(mcpclient.kept_files(generation, mcpclient.KeptInput(local), mcpclient.KeptInput(admin))!)
}

// File-backed MCP sessions are bound to a product policy and one
// authorized location. File text never defines a command or address.
pub type VroomMcpFilePolicy = durable.McpFilePolicy
pub type VroomMcpFileSettings = durable.McpFileSettings
pub type VroomMcpFileSnapshot = mcpclient.FileSnapshot
pub type VroomMcpFileSession = mcpclient.FileSession

pub fn open_vroom_mcp_file_policy(root string, principal string, product string, create bool,
	grant fn (string, string, string) i64) !VroomMcpFilePolicy {
	return VroomMcpFilePolicy(durable.open_mcp_file_policy(root, principal, product, create, grant)!)
}

pub fn connect_vroom_mcp_files(policy VroomMcpFilePolicy, peers []VroomMcpPeer, generation fn () i64,
	read fn (bool, bool) !VroomMcpFileSnapshot, expiry fn (string, string, string, string, string) i64) !VroomMcpFileSession {
	return VroomMcpFileSession(mcpclient.open_files(durable.McpFilePolicy(policy), peers.map(mcpclient.Peer(it)),
		generation, fn [read] (machine bool, project bool) !mcpclient.FileSnapshot {
		return mcpclient.FileSnapshot(read(machine, project)!)
	}, expiry)!)
}

pub type VroomMcpFileBoard = mcpclient.FileBoard
pub type VroomMcpFileReporter = mcpclient.FileReporter
pub type VroomMcpFileStatus = mcpclient.FileStatus

pub fn open_vroom_mcp_file_board(product string, access fn (string, string, string, string) i64) !VroomMcpFileBoard {
	return VroomMcpFileBoard(mcpclient.file_board(product, access)!)
}

pub type VroomMcpWorkspaceAccess = durable.McpWorkspaceAccess
pub type VroomMcpFileWorkspace = durable.McpFileWorkspace
pub type VroomMcpFilePanel = durable.McpFilePanel

pub fn open_vroom_mcp_workspace(policy VroomMcpFilePolicy, actor string, path []string,
	access fn (string, string, string, string, string) VroomMcpWorkspaceAccess) !VroomMcpFileWorkspace {
	return VroomMcpFileWorkspace(durable.open_mcp_workspace(durable.McpFilePolicy(policy),
		actor, path, access)!)
}

pub fn bind_vroom_mcp_file_tools(workspace VroomMcpFileWorkspace) ![]VroomCodeTool {
	return workspace.code_tools()!.map(VroomCodeTool(it))
}

// Mount only through a signed, approved product page. The policy and
// workspace stay in the host. The browser receives just the two switches.
pub fn vroom_mcp_settings(workspace VroomMcpFileWorkspace) !VroomPageComponent {
	w := durable.McpFileWorkspace(workspace)
	scope := w.account_scope()!
	controls := roomplugins.mcp_switch_controls(scope.directory, scope.product, scope.principal,
		fn [w] () !roomplugins.McpSwitchView {
			row := w.panel()!
			return roomplugins.McpSwitchView{row.revision, row.files, row.machine_file, row.project_file,
				row.inherited && row.can_make, !row.inherited && row.can_edit}
		}, w.editor_epoch, fn [w] (revision string, id string, patch string, current fn () bool) ! {
			w.save_if(revision, id, patch, current)!
		})
	return VroomPageComponent{
		view: fn [w] () !VroomPageContent {
			row := w.panel()!
			source := if row.locked { 'Locked by product policy' } else if row.inherited {
				'Inherited settings'
			} else { 'Workspace settings' }
			machine := if row.machine_file { 'On' } else { 'Off' }
			project := if row.project_file { 'On' } else { 'Off' }
			return VroomPageContent{'MCP files', [source, 'Machine file · ' + machine, 'Project file · ' + project]}
		}
		controls: VroomPageControls(controls)
		close: fn () {}
	}
}

pub type VroomMcpFileTokens = mcpclient.FileTokens
pub type VroomMcpFileLogin = mcpclient.FileLogin
pub type VroomMcpFileLoginStatus = mcpclient.FileLoginStatus

// Trusted native adapter. Neither OAuth callback is exposed to tools.
pub fn vroom_mcp_file_login(workspace VroomMcpFileWorkspace, peer VroomMcpPeer, machine string,
	use fn (string, string, string, string, string) i64,
	renew fn (string, string, string) !VroomMcpFileTokens) !VroomMcpFileLogin {
	return VroomMcpFileLogin(mcpclient.file_login(durable.McpFileWorkspace(workspace),
		mcpclient.Peer(peer), machine, use, renew)!)
}

pub type VroomMcpOAuthProvider = mcpclient.OAuthProvider
pub type VroomMcpOAuthHost = mcpclient.OAuthHost

pub fn vroom_mcp_oauth_host(workspace VroomMcpFileWorkspace) !VroomMcpOAuthHost {
	return VroomMcpOAuthHost(mcpclient.oauth_host(durable.McpFileWorkspace(workspace))!)
}

pub fn vroom_mcp_oauth_approval(principal string, product string, peer VroomMcpPeer,
	provider VroomMcpOAuthProvider) !string {
	return mcpclient.oauth_approval(principal, product, mcpclient.Peer(peer),
		mcpclient.OAuthProvider(provider))!
}

// Native configuration only. Never let a file, a model or a tool name
// a provider, registration endpoint or callback listener.
pub fn vroom_mcp_oauth_login(host VroomMcpOAuthHost, peer VroomMcpPeer, machine string,
	provider VroomMcpOAuthProvider, use fn (string, string, string, string, string) i64) !VroomMcpFileLogin {
	return VroomMcpFileLogin(host.login(mcpclient.Peer(peer), machine, mcpclient.OAuthProvider(provider), use)!)
}

@[noinit]
pub struct VroomMcpSignIn {
	pending  auth.OAuthAttempt
	exchange mcpclient.OAuthExchange
pub:
	url string
}

pub fn (_ VroomMcpSignIn) str() string { return '[private MCP sign-in]' }

// Pass the trusted receiver's literal address. Registration refusal
// leaves the fallback to an explicit new attempt on a loopback listener.
pub fn start_vroom_mcp_oauth(login VroomMcpFileLogin, expected string, returns VroomOAuthReturns,
	redirect string, signal chan int) !VroomMcpSignIn {
	pending := returns.begin_browser(redirect, signal) or { return error('MCP sign-in unavailable') }
	exchange := login.authorize(expected, redirect, pending.state, pending.active) or {
		pending.close()
		return error('MCP sign-in unavailable')
	}
	return VroomMcpSignIn{pending, exchange, exchange.url}
}

pub fn (s VroomMcpSignIn) paste(address string) bool {
	return s.pending.paste(address)
}

pub fn (s VroomMcpSignIn) cancel() {
	s.exchange.close()
	s.pending.close()
}

pub fn (s VroomMcpSignIn) finish() ! {
	reply := s.pending.response() or {
		if !s.pending.active() { s.exchange.close() }
		return error('MCP sign-in unavailable')
	}
	s.exchange.complete(reply.code, reply.state, reply.iss) or {
		return error('MCP sign-in unavailable')
	}
}

pub type VroomMcpSignInTarget = mcpclient.SignInTarget
pub type VroomMcpSignInRights = mcpclient.SignInRights
pub type VroomMcpSignInServer = mcpclient.SignInServer
pub type VroomMcpSignInPanel = mcpclient.SignInPanel

pub struct VroomMcpSignInActions {
pub:
	rights    fn (VroomMcpSignInTarget) !VroomMcpSignInRights @[required]
	watch     fn (VroomMcpSignInTarget) !VroomMcpSignInServer @[required]
	reconnect fn (VroomMcpSignInTarget) ! @[required]
	reply     fn (VroomMcpSignInTarget, i64, bool) ! @[required]
}

// Mount for one person and request. The listener owns the literal origin
// and cancellation signal. Only the callback receiver handles query data.
pub fn vroom_mcp_sign_in_panel(target VroomMcpSignInTarget, origin string, login VroomMcpFileLogin,
	returns VroomOAuthReturns, signal chan int, actions VroomMcpSignInActions) !VroomMcpSignInPanel {
	if !auth.valid_browser_origin(origin) { return error('MCP sign-in unavailable') }
	callbacks := mcpclient.SignInActions{
		rights: fn [actions, signal] (t mcpclient.SignInTarget) !mcpclient.SignInRights {
			if signal.closed { return mcpclient.SignInRights{} }
			return mcpclient.SignInRights(actions.rights(VroomMcpSignInTarget(t))!)
		}
		watch: fn [actions] (t mcpclient.SignInTarget) !mcpclient.SignInServer {
			return mcpclient.SignInServer(actions.watch(VroomMcpSignInTarget(t))!)
		}
		reconnect: fn [actions] (t mcpclient.SignInTarget) ! {
			actions.reconnect(VroomMcpSignInTarget(t))!
		}
		reply: fn [actions, signal] (t mcpclient.SignInTarget, epoch i64, accept bool) ! {
			if signal.closed { return error('MCP sign-in unavailable') }
			actions.reply(VroomMcpSignInTarget(t), epoch, accept)!
		}
	}
	redirect := origin + auth.oauth_callback_path
	return VroomMcpSignInPanel(mcpclient.sign_in_panel(mcpclient.SignInTarget(target), origin,
		mcpclient.FileLogin(login), callbacks, fn [login, returns, redirect, signal] (expected string,
		current fn () bool) !mcpclient.SignInAttempt {
		pending := returns.begin_browser(redirect, signal)!
		exchange := login.authorize(expected, redirect, pending.state, fn [current, pending] () bool {
			return pending.active() && current()
		}) or {
			pending.close()
			return error('MCP sign-in unavailable')
		}
		attempt := VroomMcpSignIn{pending, exchange, exchange.url}
		return mcpclient.SignInAttempt{attempt.url, pending.ready, attempt.finish, attempt.cancel}
	})!)
}

pub fn connect_vroom_mcp_workspace(workspace VroomMcpFileWorkspace, peers []VroomMcpPeer,
	logins []VroomMcpFileLogin, generation fn () i64,
	read fn (bool, bool) !VroomMcpFileSnapshot, expiry fn (string, string, string, string, string) i64) !VroomMcpFileSession {
	return VroomMcpFileSession(mcpclient.open_workspace_files(durable.McpFileWorkspace(workspace),
		peers.map(mcpclient.Peer(it)), logins.map(mcpclient.FileLogin(it)), generation, read, expiry)!)
}

pub type VroomCodeSession = durable.CodeSession
pub type VroomCodeHost = durable.CodeHost
pub type VroomCodeTool = durable.CodeTool

// One private script or direct model call per named Chord store.
pub fn open_vroom_code(root string, name string, mode string, owner string, host VroomCodeHost,
	tools []VroomCodeTool) !VroomCodeSession {
	return VroomCodeSession(durable.open_code_session(root, name, mode, owner, durable.CodeHost(host),
		tools.map(durable.CodeTool(it)))!)
}

// The caller owns the catalog. Use its current refresh revision and
// explicitly grant the script tools, discovery and Things list.
pub fn open_vroom_mcp_code(root string, name string, mode string, owner string, host VroomCodeHost,
	peers VroomMcpCatalog, revision string) !VroomCodeSession {
	return VroomCodeSession(durable.open_mcp_code_session(root, name, mode, owner, durable.CodeHost(host),
		durable.McpCatalog(peers), revision)!)
}

// Reserve a host-approved tool while its first MCP listing is pending.
pub fn open_vroom_connecting_mcp_code(root string, name string, mode string, owner string,
	host VroomCodeHost, peers VroomMcpCatalog, server string, raw string) !VroomCodeSession {
	return VroomCodeSession(durable.open_connecting_mcp_code(root, name, mode, owner,
		durable.CodeHost(host), durable.McpCatalog(peers), server, raw)!)
}

pub type VroomTasks = durable.TaskSession
pub type VroomTaskTool = durable.TaskTool

pub fn open_vroom_tasks(root string, name string, mode string, owner string, tools []VroomTaskTool) !VroomTasks {
	return VroomTasks(durable.open_task_session(root, name, mode, owner, tools.map(durable.TaskTool(it)))!)
}

// Pluggable host timers. An empty host uses the native fallback.
pub type VroomTimers = durable.TaskTimers
pub type VroomAlarm = durable.TaskAlarm
pub type VroomTimerRegistration = durable.TimerRegistration

pub fn new_vroom_timers() VroomTimers {
	return VroomTimers(durable.task_timers(durable.TimerHost{}))
}

pub fn vroom_host_timers(arm fn (fn (), i64, bool) !VroomTimerRegistration, report fn (string)) VroomTimers {
	return VroomTimers(durable.task_timers(durable.TimerHost{
		arm: fn [arm] (fire fn (), delay i64, background bool) !durable.TimerRegistration {
			return durable.TimerRegistration(arm(fire, delay, background)!)
		}
		report: report
	}))
}

// Private Chord documents. Handles share the object and its seal fence.
pub type VroomDocuments = durable.DocumentSet

pub fn open_vroom_documents(root string, object_id string, declarations string) !VroomDocuments {
	return VroomDocuments(durable.open_document_set(root, object_id, declarations)!)
}

// Pi Chord schema 4 on a dedicated SQLite file. The trusted host
// selects the owner, file, access mode and persistent declarations.
pub type VroomPiDocuments = durable.PiDocuments

pub fn open_vroom_pi_documents(root string, file string, mode string, owner string, declarations string,
	checkpoint_after int) !VroomPiDocuments {
	return VroomPiDocuments(durable.open_pi_documents(root, file, mode, owner, declarations,
		checkpoint_after)!)
}

// In-process Chord registries, sources and observers for one trusted host.
pub type VroomState = chord.LiveState

pub fn new_vroom_state() VroomState {
	return VroomState(chord.new_live_state())
}

// One trusted job declaration for an already authorized Vroom object.
pub type VroomJob = durable.JobHost

pub type VroomInvocation = durable.JobInvocation

pub type VroomToolLimits = durable.ToolLimits
pub type VroomToolStream = durable.ToolStream
pub type VroomToolFrame = durable.ToolFrame
pub type VroomOutputSkip = chord.OutputSkip

// Run host-supplied code under the current job ticket. The host is
// responsible for approving the tool and filtering what it may report.
pub fn (work VroomInvocation) stream(limits VroomToolLimits, execute fn (VroomToolStream) !,
	deliver fn (VroomToolFrame) !) !VroomToolFrame {
	result := work.run_tool(durable.ToolLimits(limits), fn [execute] (out durable.ToolStream) ! {
		execute(VroomToolStream(out))!
	}, fn [deliver] (frame durable.ToolFrame) ! {
		deliver(VroomToolFrame(frame))!
	})!
	return VroomToolFrame(result)
}

pub fn open_vroom_job(root string, object_id string, declaration string) !VroomJob {
	return VroomJob(durable.open_job(root, object_id, declaration)!)
}

@[noinit]
pub struct VroomWorker {
	job    VroomJob
	run    fn (VroomInvocation) !string @[required]
	finish fn (json2.Any) ! @[required]
}

pub fn (job VroomJob) bind(run fn (VroomInvocation) !string, finish fn (json2.Any) !) VroomWorker {
	return VroomWorker{job, run, finish}
}

// Advance one ready phase. The caller controls scheduling and shutdown.
// Callbacks run outside the host mutex and database write transaction.
pub fn (worker VroomWorker) step() !bool {
	claimed := worker.job.claim()!
	if claimed.len == 0 { return false }
	work := claimed[0]
	if work.phase == 'finishing' {
		worker.finish(work.outcome) or {
			work.retry_finish()!
			return true
		}
		work.finish()!
	} else {
		result := worker.run(VroomInvocation(work)) or {
			work.fail()!
			return true
		}
		work.succeed(result) or {
			if err.msg() != durable.job_invalid { return err }
			work.fail()!
		}
	}
	return true
}

// Product catalog and local graph.
pub type Index = storage.Index

pub fn open_graph(root string) !Index {
	return Index(catalog.open_graph(root)!)
}

pub fn check(root string) !json2.Any {
	return catalog.check(root)
}

pub fn sync(root string) !json2.Any {
	return catalog.sync(root)
}

pub fn pin(root string) !json2.Any {
	return catalog.pin(root)
}

pub fn init_catalog(root string, options map[string]string) !json2.Any {
	return catalog.init_catalog(root, options)
}

pub fn bootstrap(root string, stack string) !json2.Any {
	return catalog.bootstrap(root, stack)
}

pub fn decision(root string, kind string, title string) !json2.Any {
	return catalog.decision(root, kind, title)
}

pub fn github_status() !json2.Any {
	return github.github_status()
}

pub fn github_repos(page int) !json2.Any {
	return github.github_repos(page)
}

pub fn github_seed(repo string) !map[string]json2.Any {
	return github.github_seed(repo)
}

// Policy inspection and authenticated operations.
pub fn review_policy(root string, path string) !json2.Any {
	return engine.review_policy(root, path)
}

pub fn review_rules(root string, path string, workflow string, node string) !json2.Any {
	return engine.review_rules(root, path, workflow, node)
}

// The local operator can change fixed integration accounts. There is no
// public operation for reading back a credential.
pub fn credential(root string, action string, service string) !json2.Any {
	return engine.credential(root, action, service)
}

pub fn authentication(root string, command string) !json2.Any {
	return engine.authentication(root, command)
}

pub fn run_skill(root string, policy string, request map[string]json2.Any) !json2.Any {
	return engine.run_skill(root, policy, request)
}

pub fn run_request(root string, policy string, path string) !json2.Any {
	return engine.run_request(root, policy, path)
}

pub fn manage_access(root string, policy string, args []string) !json2.Any {
	return engine.manage_access(root, policy, args)
}

pub fn list_skills(root string, policy string) !json2.Any {
	return engine.list_skills(root, policy)
}

// Launch the product-scoped Vroom app using serve_map, or run a native
// Vroom subcommand under the same authenticated agent and policy.
pub fn vroom(root string, policy string, args []string) !json2.Any {
	return engine.vroom_command(root, policy, args)!
}

// Live views for trusted native Vroom clients. Keep handles on one UI
// event loop. All message functions are supplied by the signed-in host.
pub type VroomSurfacePack = roomterminal.SurfacePack
pub type VroomSurfaceSettings = roomterminal.SurfaceSettings
pub type VroomSurfaceFrame = roomterminal.SurfaceFrame

@[noinit]
pub struct VroomSurfaces {
	host roomterminal.Surfaces
}

pub fn new_vroom_surfaces(principal string, product string, room string, authorize fn (string, string, string, string, string) bool) !VroomSurfaces {
	return VroomSurfaces{roomterminal.new_surfaces(principal, product, room, authorize)!}
}

pub fn (s VroomSurfaces) reload(packs []VroomSurfacePack) ! {
	s.host.reload(packs.map(roomterminal.SurfacePack(it)))!
}

pub fn (s VroomSurfaces) mount(settings VroomSurfaceSettings, data map[string]json2.Any, draw fn (VroomSurfaceFrame) !) !roomterminal.SurfaceClient {
	return s.host.mount(roomterminal.SurfaceSettings(settings), data, fn [draw] (frame roomterminal.SurfaceFrame) ! {
		draw(VroomSurfaceFrame(frame))!
	})!
}

pub fn (s VroomSurfaces) on_reload(callback fn (i64, bool)) !roomterminal.SurfaceSubscription {
	return s.host.on_reload(callback)!
}

pub fn (s VroomSurfaces) close() {
	s.host.close()
}

// Pinned, host-only V implementations of the bundled plugin messages.
pub type VroomMessageCatalogs = roomlocale.PluginBundle
pub type VroomPluginLanguage = roomlocale.PluginLanguage
pub type VroomPluginReader = roomlocale.PluginReader

pub fn vroom_message_catalogs() !VroomMessageCatalogs {
	return VroomMessageCatalogs(roomlocale.plugin_bundle()!)
}

// Select one language for the reader. Keep this view with the current
// account and replace it when the language preference changes.
pub fn vroom_plugin_reader(pick string, preferred []string) !VroomPluginReader {
	return VroomPluginReader(roomlocale.plugin_reader(pick, preferred)!)
}

pub fn (r &VroomPluginReader) messages(namespace string) !VroomPluginLanguage {
	return VroomPluginLanguage(r.language(namespace)!)
}

pub fn vroom_number(locale string, value f64) !string {
	return chord.format_number(locale, value)!
}

pub fn vroom_date(locale string, millis i64) !string {
	return chord.format_date(locale, millis)!
}

pub fn vroom_time(locale string, millis i64) !string {
	return chord.format_time(locale, millis)!
}

// Opt-in action host for one signed-in client. Only receive accepts
// sandbox frames. Input, approval tickets and dispatch stay with the host.
pub type VroomActionHost = roomterminal.ActionHost
pub type VroomActions = roomterminal.Actions
pub type VroomActionView = roomterminal.ActionView

pub fn new_vroom_actions(host VroomActionHost) !VroomActions {
	return VroomActions(roomterminal.new_actions(roomterminal.ActionHost(host))!)
}

// Native terminal clients bind a single authorized session to a trusted
// parser and one owner loop. Output is binary and must never be passed
// to the operating system terminal as control sequences.
pub type VroomTerminalTarget = roomterminal.TerminalTarget
pub type VroomTerminalGrant = roomterminal.TerminalGrant
pub type VroomTerminalStep = roomterminal.TerminalStep
pub type VroomTerminalEvent = roomterminal.TerminalEvent
pub type VroomTerminalAttachment = roomterminal.TerminalAttachment
pub type VroomTerminalWindow = roomterminal.TerminalWindow

pub struct VroomTerminalHost {
pub:
	target      VroomTerminalTarget
	authorize   fn (VroomTerminalTarget) VroomTerminalGrant @[required]
	apply       fn (VroomTerminalStep) !                    @[required]
	draw        fn () !                                     @[required]
	acknowledge fn (int) !                                  @[required]
	send        fn ([]u8) !                                 @[required]
	clear       fn ()                                       @[required]
}

pub fn attach_vroom_terminal(host VroomTerminalHost) !VroomTerminalAttachment {
	authorize, apply := host.authorize, host.apply
	return VroomTerminalAttachment(roomterminal.attach_terminal(
		target: roomterminal.TerminalTarget(host.target)
		authorize: fn [authorize] (target roomterminal.TerminalTarget) roomterminal.TerminalGrant {
			return roomterminal.TerminalGrant(authorize(VroomTerminalTarget(target)))
		}
		apply: fn [apply] (step roomterminal.TerminalStep) ! {
			apply(VroomTerminalStep(step))!
		}
		draw: host.draw
		acknowledge: host.acknowledge
		send: host.send
		clear: host.clear
	)!)
}

// Bind the native host and the page separately. The embedder supplies
// the exact trusted origin, source identity and product-scoped grant.
pub type VroomBridgeBinding = roombridge.Binding
pub type VroomHostBridge = roombridge.Host
pub type VroomPageBridge = roombridge.Page
pub type VroomWindowEvent = roombridge.WindowEvent
pub type VroomHostBatch = roombridge.HostBatch
pub type VroomPageBatch = roombridge.PageBatch

pub fn new_vroom_host_bridge(binding VroomBridgeBinding, route string) !VroomHostBridge {
	return VroomHostBridge(roombridge.new_host(roombridge.Binding(binding), route)!)
}

pub fn new_vroom_signal_page(binding VroomBridgeBinding) !VroomPageBridge {
	return VroomPageBridge(roombridge.new_signal_page(roombridge.Binding(binding))!)
}

pub fn new_vroom_page_bridge(binding VroomBridgeBinding) !VroomPageBridge {
	return VroomPageBridge(roombridge.new_page(roombridge.Binding(binding))!)
}

// The owner holds the relay. Give the authenticated transport only its
// current generation's link, and each client only its admitted channel.
pub type VroomRelayAdapter = roomrelay.Adapter
pub type VroomRelayIdentity = roomrelay.RelayMember
pub type VroomRelayChannel = roomrelay.Channel

@[noinit]
pub struct VroomRelay {
	owner roomrelay.Relay
}

@[noinit]
pub struct VroomRelayLink {
	link roomrelay.Link
}

pub fn new_vroom_relay(adapter VroomRelayAdapter) !VroomRelay {
	return VroomRelay{roomrelay.new_relay(roomrelay.Adapter(adapter))!}
}

pub fn (r VroomRelay) enable(people []VroomRelayIdentity) !VroomRelayLink {
	return VroomRelayLink{r.owner.enable(people.map(roomrelay.RelayMember(it)))!}
}

pub fn (r VroomRelay) disable() ! {
	r.owner.disable()!
}

pub fn (r VroomRelay) sign_out() {
	r.owner.sign_out()
}

pub fn (r VroomRelay) status() string {
	return r.owner.status()
}

pub fn (s VroomRelayLink) refresh(people []VroomRelayIdentity) ! {
	s.link.refresh(people.map(roomrelay.RelayMember(it)))!
}

pub fn (s VroomRelayLink) open(frame string) !VroomRelayChannel {
	return VroomRelayChannel(s.link.open(frame)!)
}

pub fn (s VroomRelayLink) tick() !string {
	return s.link.tick()!
}

pub fn (s VroomRelayLink) control(frame string) !string {
	return s.link.control(frame)!
}

pub fn (s VroomRelayLink) close() {
	s.link.close()
}

// Bind a trusted emulator and its machine transport to an existing program.
// Share only the individual viewer handles with authenticated connections.
pub type VroomTerminalProgram = roomterminal.TerminalProgram
pub type VroomTerminalFeed = roomterminal.TerminalFeed
pub type VroomTerminalViewer = roomterminal.TerminalViewer
pub type VroomTerminalBatch = roomterminal.TerminalBatch
pub type VroomTerminalHistory = roomterminal.TerminalHistory

pub struct VroomTerminalMachine {
pub:
	product   string
	room      string
	terminal  string
	authorize fn (VroomTerminalTarget) VroomTerminalGrant @[required]
	apply     fn (VroomTerminalStep) ![]u8                @[required]
	snapshot  fn () ![]u8                                @[required]
	write     fn ([]u8) !                                @[required]
	resize    fn (int, int) !                            @[required]
	finish    fn (bool)                                  @[required]
}

pub fn new_vroom_terminal(machine VroomTerminalMachine) !VroomTerminalProgram {
	authorize, apply := machine.authorize, machine.apply
	return VroomTerminalProgram(roomterminal.terminal_program(
		product: machine.product
		room: machine.room
		terminal: machine.terminal
		authorize: fn [authorize] (target roomterminal.TerminalTarget) roomterminal.TerminalGrant {
			return roomterminal.TerminalGrant(authorize(VroomTerminalTarget(target)))
		}
		apply: fn [apply] (step roomterminal.TerminalStep) ![]u8 {
			return apply(VroomTerminalStep(step))!
		}
		snapshot: machine.snapshot
		write: machine.write
		resize: machine.resize
		finish: machine.finish
	)!)
}

// Terminal scopes and machine callbacks are trusted server capabilities.
// Give a worker only the bound tools for its current session. Never expose
// a store or the recovery channel directly to a page.
pub type VroomTerminalScope = roomterminal.TerminalScope
pub type VroomTerminalCheck = roomterminal.TerminalCheck
pub type VroomTerminalApproval = roomterminal.TerminalApproval
pub type VroomTerminalStore = roomterminal.TerminalStore
pub type VroomTerminalTools = roomterminal.TerminalTools
pub type VroomTerminalCall = roomterminal.TerminalCall
pub type VroomTerminalEffect = roomterminal.TerminalEffect
pub type VroomTerminalOutcome = roomterminal.TerminalOutcome
pub type VroomTerminalSource = roomterminal.TerminalSource
pub type VroomTerminalSample = roomterminal.TerminalSample
pub type VroomTerminalReply = roomterminal.TerminalReply
pub type VroomToolWindow = roomterminal.ToolWindow
pub type VroomTerminalActivity = roomterminal.TerminalActivity
pub type VroomTerminalWait = roomterminal.TerminalWait

pub fn open_vroom_terminal_store(scope VroomTerminalScope,
	allow fn (VroomTerminalCheck) VroomTerminalApproval) !VroomTerminalStore {
	return VroomTerminalStore(roomterminal.terminal_store(roomterminal.TerminalScope(scope),
		fn [allow] (c roomterminal.TerminalCheck) roomterminal.TerminalApproval {
			return roomterminal.TerminalApproval(allow(VroomTerminalCheck(c)))
		})!)
}

pub fn vroom_terminal_tools(store VroomTerminalStore,
	effect fn (VroomTerminalEffect) !VroomTerminalOutcome,
	sample fn (VroomTerminalSource) !VroomTerminalSample) VroomTerminalTools {
	return VroomTerminalTools(roomterminal.TerminalStore(store).tools(fn [effect] (e roomterminal.TerminalEffect) !roomterminal.TerminalOutcome {
		return roomterminal.TerminalOutcome(effect(VroomTerminalEffect(e))!)
	}, fn [sample] (s roomterminal.TerminalSource) !roomterminal.TerminalSample {
		return roomterminal.TerminalSample(sample(VroomTerminalSource(s))!)
	}))
}

pub fn (tools VroomTerminalTools) run(call VroomTerminalCall) !VroomTerminalReply {
	return VroomTerminalReply(roomterminal.TerminalTools(tools).execute(roomterminal.TerminalCall(call))!)
}

pub fn vroom_terminal_wait(wait string, fallback string, seconds f64, pattern string,
	ignore_case bool, valid fn (string, bool) bool) !VroomTerminalWait {
	return VroomTerminalWait(roomterminal.terminal_wait(wait, fallback, seconds, pattern, ignore_case, valid)!)
}

pub fn vroom_terminal_wait_result(mode string, matched bool, closed bool, ended bool,
	settled bool, timeout bool) !string {
	return roomterminal.terminal_wait_result(mode, matched, closed, ended, settled, timeout)!
}

pub fn vroom_terminal_route(parts []string) !string {
	return roomterminal.terminal_route(parts)!
}

pub fn vroom_terminal_parts(id string) ![]string {
	return roomterminal.terminal_parts(id)!
}

pub fn vroom_terminal_socket(address string, host string, secure bool) !string {
	return roomterminal.terminal_socket(address, host, secure)!
}

// A trusted adapter owns the synchronized pi-env connection, Vroom
// grants and enrolled stores. Expose only the projected updates to users.
pub type VroomKeptCheck = roomterminal.KeptCheck
pub type VroomKeptGrant = roomterminal.KeptGrant
pub type VroomKeptHost = roomterminal.KeptHost
pub type VroomKeptReader = roomterminal.KeptReader
pub type VroomKeptUpdate = roomterminal.KeptUpdate
pub type VroomKeptChange = roomterminal.KeptChange
pub type VroomKeptReplay = roomterminal.KeptReplay

pub struct VroomKeptConfig {
pub:
	product   string
	workspace string
	machine   string
	home      string
	exchange  fn ([]u8) ![]u8                    @[required]
	authorize fn (VroomKeptCheck) VroomKeptGrant @[required]
	live      fn (string) !bool                  @[required]
	name      fn (string, string) !string        @[required]
}

pub fn vroom_kept_host(config VroomKeptConfig, stores []VroomTerminalStore) !VroomKeptHost {
	allow := config.authorize
	return VroomKeptHost(roomterminal.kept_host(roomterminal.KeptHostConfig{
		product:   config.product
		workspace: config.workspace
		machine:   config.machine
		home:      config.home
		exchange:  config.exchange
		authorize: fn [allow] (c roomterminal.KeptCheck) roomterminal.KeptGrant {
			return roomterminal.KeptGrant(allow(VroomKeptCheck(c)))
		}
		live:      config.live
		name:      config.name
	}, stores.map(roomterminal.TerminalStore(it)))!)
}

// Localized terminal cards and machine controls for a single authorized view.
pub type VroomTerminalMessages = roomterminal.TerminalMessages
pub type VroomCardDiagnostic = roomterminal.CardDiagnostic
pub type VroomCardCall = roomterminal.CardCall
pub type VroomTerminalCard = roomterminal.TerminalCard
pub type VroomTerminalSide = roomterminal.TerminalSide
pub type VroomTerminalCommand = roomterminal.TerminalCommand
pub type VroomTerminalStart = roomterminal.TerminalStart
pub type VroomKeptProgram = roomterminal.KeptProgram
pub type VroomKeptSnapshot = roomterminal.KeptSnapshot
pub type VroomKeptItem = roomterminal.KeptItem
pub type VroomKeptView = roomterminal.KeptView
pub type VroomKeptPanel = roomterminal.KeptPanel

pub fn vroom_terminal_messages(pick string, preferred []string) !VroomTerminalMessages {
	return VroomTerminalMessages(roomterminal.terminal_messages(pick, preferred)!)
}

// Page colors and machine notifications are separate. Only a socket
// with Use may set the program palette.
pub type VroomTerminalPalette = roomterminal.TerminalPalette
pub type VroomTerminalTheme = roomterminal.TerminalTheme

pub fn vroom_terminal_color(computed string) int {
	return roomterminal.terminal_color(computed)
}

pub fn vroom_terminal_palette(fg int, bg int) !VroomTerminalPalette {
	return VroomTerminalPalette(roomterminal.terminal_palette(fg, bg)!)
}

pub fn (viewer VroomTerminalViewer) set_terminal_page(fg int, bg int,
	apply fn (VroomTerminalPalette) !bool) !bool {
	return roomterminal.TerminalViewer(viewer).set_page(fg, bg, fn [apply] (colors roomterminal.TerminalPalette) !bool {
		return apply(VroomTerminalPalette(colors))!
	})!
}

// Pane-bound display of a trusted emulator's already authorized frames.
// A new subscription or a revoked view must retire the earlier feed.
pub type VroomPaneScreen = roomterminal.PaneScreen
pub type VroomScreenVisit = roomterminal.ScreenVisit
pub type VroomScreenList = roomterminal.ScreenList
pub type VroomTerminalDisplay = roomterminal.TerminalDisplay
pub type VroomScreenCell = roomterminal.ScreenCell
pub type VroomScreenRow = roomterminal.ScreenRow
pub type VroomScreenBox = roomterminal.ScreenBox
pub type VroomScreenGrid = roomterminal.ScreenGrid
pub type VroomScreenCursor = roomterminal.ScreenCursor
pub type VroomScreenScroll = roomterminal.ScreenScroll
pub type VroomScreenFrame = roomterminal.ScreenFrame
pub type VroomScreenPaint = roomterminal.ScreenPaint
pub type VroomScreenSpan = roomterminal.ScreenSpan
pub type VroomScreenPatch = roomterminal.ScreenPatch

pub fn vroom_screen_grid(box VroomScreenBox) !VroomScreenGrid {
	return VroomScreenGrid(roomterminal.screen_grid(roomterminal.ScreenBox(box))!)
}

// A signed-in session's terminal pane. A fresh owner is required for
// each account, product, room or session change.
pub type VroomPaneShell = roomterminal.PaneShell
pub type VroomPaneAction = roomterminal.PaneAction
pub type VroomPaneCommand = roomterminal.PaneCommand
pub type VroomPaneSnapshot = roomterminal.PaneSnapshot
pub type VroomPaneView = roomterminal.PaneView
pub type VroomPaneRow = roomterminal.PaneRow

pub fn vroom_terminal_shell(principal string, product string, room string, text VroomTerminalMessages) !VroomPaneShell {
	return VroomPaneShell(roomterminal.terminal_shell(principal, product, room, roomterminal.TerminalMessages(text))!)
}

pub fn vroom_terminal_keeps(event VroomTerminalEvent) bool {
	return roomterminal.terminal_keeps(roomterminal.TerminalEvent(event))
}

pub type VroomTerminalPane = roomterminal.TerminalPane
pub type VroomPaneCall = roomterminal.PaneCall
pub type VroomPaneUpdate = roomterminal.PaneUpdate
pub type VroomTerminalLink = roomterminal.TerminalLink
pub type VroomTerminalSplitter = roomterminal.TerminalSplitter
pub type VroomListRange = roomterminal.ListRange
pub type VroomTerminalAccess = roomterminal.TerminalAccess
pub type VroomTerminalChoices = roomterminal.TerminalChoices

pub fn vroom_terminal_splitter(saved int, save fn (int) !) !VroomTerminalSplitter {
	return VroomTerminalSplitter(roomterminal.terminal_splitter(saved, save)!)
}

pub fn vroom_terminal_range(measured int, width int, least int) !VroomListRange {
	return VroomListRange(roomterminal.list_range(measured, width, least)!)
}

pub fn vroom_terminal_choices(own string, machines []VroomTerminalAccess) !VroomTerminalChoices {
	return VroomTerminalChoices(roomterminal.terminal_choices(own, machines.map(roomterminal.TerminalAccess(it)))!)
}

pub fn vroom_shown_terminal(windows []VroomToolWindow, named string) !string {
	return roomterminal.shown_terminal(windows.map(roomterminal.ToolWindow(it)), named)!
}

// One display-only terminal render with a host-approved bundle digest.
pub type VroomPluginScope = roomterminal.PluginScope
pub type VroomPluginGrant = roomterminal.PluginGrant
pub type VroomPluginDisplay = roomterminal.PluginDisplay

pub fn render_vroom_terminal_plugin(scope VroomPluginScope, node string, source string,
	authorize fn (VroomPluginScope) VroomPluginGrant) !VroomPluginDisplay {
	result := roomterminal.run_isolated(roomterminal.PluginScope(scope), node, source,
		fn [authorize] (s roomterminal.PluginScope) roomterminal.PluginGrant {
			return roomterminal.PluginGrant(authorize(VroomPluginScope(s)))
		})!
	return VroomPluginDisplay(result)
}

// One preselected Chord terminal endpoint. Only the host can connect it,
// set console mode or supply keys. Only receive accepts untrusted bytes.
pub type VroomTerminalClient = roomterminal.TerminalClient

pub struct VroomClientHost {
pub:
	actions    VroomActionHost
	terminal   string
	connect    fn () !     @[required]
	disconnect fn ()       @[required]
	raw        fn (bool) ! @[required]
}

pub fn vroom_console_control() fn (bool) ! {
	return roomterminal.console_control()
}

pub fn launch_vroom_client(host VroomClientHost, columns int, rows int) !VroomTerminalClient {
	return VroomTerminalClient(roomterminal.launch_terminal(roomterminal.ClientHost{
		actions: roomterminal.ActionHost(host.actions)
		terminal: host.terminal
		connect: host.connect
		disconnect: host.disconnect
		raw: host.raw
	}, columns, rows)!)
}

// Open a read-only terminal browser with a fresh grant check per data request.
pub fn open_terminal(root string, policy string, room string) !roomterminal.Browser {
	source := engine.terminal_source(root, policy)!
	return roomterminal.open(room, fn [source] (id string, revision int, last int) !json2.Any {
		return source.read(id, revision, last)!
	})
}

// Render only an authorized vroom terminal result. Piped output is plain text.
pub fn terminal_view(result json2.Any, color bool, truecolor bool) !string {
	return roomterminal.render(result, color, truecolor)
}

pub fn serve_map(root string, policy string) ! {
	engine.serve_map(root, policy)!
}

pub fn serve_harness(root string, policy string) ! {
	engine.serve_harness(root, policy)!
}

pub fn activity(root string, policy string, user string, trace string, limit int) !json2.Any {
	return engine.activity(root, policy, user, trace, limit)
}

// telemetry returns aggregate metrics with the same identity and scope as activity.
pub fn telemetry(root string, policy string, user string, trace string) !json2.Any {
	return engine.telemetry_report(root, policy, user, trace)
}

// prometheus renders an authorized telemetry snapshot for a text collector.
pub fn prometheus(report json2.Any) !string {
	return observations.prometheus(report)
}

pub fn standards(query string) !json2.Any {
	return engine.standards(query)
}

pub fn review_stage(root string, path string, workflow string, node string, stage string) !json2.Any {
	return engine.review_stage(root, path, workflow, node, stage)
}

// Offline operator pipeline. No remote records, policy changes or deployments.
pub fn pipeline(root string, args []string) !json2.Any {
	return pipelines.execute(root, args)
}

// Private coding projects use a trusted host and a dedicated Chord journal.
pub type VroomCodingRoute = roomcoding.Route

pub fn vroom_coding_route(piece []string) ?VroomCodingRoute {
	return VroomCodingRoute(roomcoding.route(piece)?)
}

pub fn vroom_coding_close_dialog(open string, which string) string {
	return roomcoding.close_dialog(open, which)
}

pub type VroomCodingWorkspace = roomcoding.Workspace
pub type VroomCodingArea = roomcoding.Area
pub type VroomCodingHost = roomcoding.Host
pub type VroomCodingGrant = roomcoding.Grant
pub type VroomCodingCheck = roomcoding.Check
pub type VroomCodingAddress = roomcoding.Address
pub type VroomCodingDefaults = roomcoding.Defaults
pub type VroomCodingProject = roomcoding.Project
pub type VroomCodingCreate = roomcoding.Create
pub type VroomCodingStart = roomcoding.Start
pub type VroomCodingReadiness = roomcoding.Readiness
pub type VroomCodingAttachment = roomcoding.Attachment
pub type VroomCodingView = roomcoding.View
pub type VroomCodingUpload = roomcoding.Upload

pub fn vroom_coding_attachment(name string, data []u8) VroomCodingAttachment {
	return roomcoding.attachment(name, data)
}

pub fn create_vroom_project(root string, id string, host VroomCodingHost, create VroomCodingCreate) !VroomCodingWorkspace {
	return roomcoding.open(root, id, host, create)!
}

pub fn open_vroom_project(root string, id string, host VroomCodingHost) !VroomCodingWorkspace {
	return roomcoding.open(root, id, host, none)!
}

// Native hosts supply a trusted machine selection and recheck the exact
// operation against the current room and capability grants.
pub type VroomEnvironment = roomenv.Environment
pub type VroomMachineSelection = roomenv.Selection
pub type VroomMachineRequest = roomenv.Request
pub type VroomMachineGrant = roomenv.Grant

pub fn select_vroom_machine(selection VroomMachineSelection, authorize fn (VroomMachineRequest) VroomMachineGrant) !VroomEnvironment {
	return roomenv.select_machine(selection, authorize)!
}

pub type VroomEnvironmentCommand = roomenv.Command
pub type VroomEnvironmentProcess = roomenv.Process
pub type VroomEnvironmentReader = roomenv.Binary
pub type VroomEnvironmentDirectory = roomenv.Directory
pub type VroomEnvironmentWatch = roomenv.Watch
pub type VroomEnvironmentTarget = roomenv.Target
pub type VroomEnvironmentList = roomenv.ListOptions
pub type VroomEnvironmentSpill = roomenv.Spill

pub fn await_vroom_machine(selection VroomMachineSelection, authorize fn (VroomMachineRequest) VroomMachineGrant,
	wait fn () bool) !VroomEnvironment {
	return roomenv.await_machine(selection, authorize, wait)!
}

// Optional provider cache refreshes. Own one worker per conversation
// and serialize events with the foreground request and compaction hooks.
// The host keeps credentials in its provider adapter and owns the timers.
pub type VroomCacheOffer = roomwarming.Offer
pub type VroomCacheLive = roomwarming.Live
pub type VroomCacheRequest = roomwarming.Request
pub type VroomCacheUsage = roomwarming.Usage
pub type VroomCacheAttempt = roomwarming.Attempt
pub type VroomCacheReceipt = roomwarming.Receipt
pub type VroomCacheDispatch = roomwarming.Dispatch
pub type VroomCacheWorker = roomwarming.Worker
pub type VroomCacheStatus = roomwarming.Status

pub fn vroom_cache_worker() VroomCacheWorker {
	return VroomCacheWorker(roomwarming.new_worker())
}

pub type VroomModelDescriptor = roommodels.Descriptor
pub type VroomModelRequest = roommodels.Request
pub type VroomModelMake = roommodels.Make
pub type VroomModelMade = roommodels.Made
pub type VroomModelWorker = roommodels.Worker
pub type VroomModelUsage = durable.Usage

pub struct VroomModelProvider {
pub:
	provider      string
	name          string
	provider_name string
	models        []VroomModelDescriptor
}

// Bind these callbacks to one authenticated session. grant returns a
// non-secret revision, changed on regrant, or '' to hide the account.
// The host resolves credentials in the system keystore at dispatch.
pub struct VroomModelHost {
pub:
	catalog fn () ![]VroomModelProvider       @[required]
	grant   fn (string) string                @[required]
	call    fn (VroomModelRequest) !json2.Any @[required]
	make    ?fn (VroomModelMake) !VroomModelMade
	meter   ?fn (string, VroomModelUsage) !
	uploads string
}

pub fn vroom_model_worker(offer VroomToolOffer, host VroomModelHost) !VroomModelWorker {
	mut callbacks := roommodels.Host{
		catalog: fn [host] () ![]roommodels.Provider {
			mut rows := []roommodels.Provider{}
			for p in host.catalog()! {
				rows << roommodels.Provider{p.provider, p.name, p.provider_name, p.models.map(roommodels.Descriptor(it))}
			}
			return rows
		}
		grant:   host.grant
		call:    fn [host] (r roommodels.Request) !json2.Any {
			return host.call(VroomModelRequest(r))!
		}
		uploads: host.uploads
	}
	if make := host.make {
		callbacks = roommodels.Host{
			...callbacks
			make: fn [make] (r roommodels.Make) !roommodels.Made {
				return roommodels.Made(make(VroomModelMake(r))!)
			}
		}
	}
	if meter := host.meter {
		callbacks = roommodels.Host{
			...callbacks
			meter: fn [meter] (id string, usage durable.Usage) ! {
				meter(id, VroomModelUsage(usage))!
			}
		}
	}
	return VroomModelWorker(roommodels.worker(roomplugins.ToolOffer(offer), callbacks)!)
}

pub fn bind_vroom_model_tools(worker VroomModelWorker) ![]VroomCodeTool {
	return worker.code_tools()!.map(VroomCodeTool(it))
}

pub type VroomModelPanel = roomplugins.ModelPanel
pub type VroomToolSettingsPage = roomplugins.ToolSettingsPage

// Keep legacy controls for the original three panels. The grouped panels
// use the same messages as the other views of each plugin.
pub fn vroom_tool_settings_page(families []VroomToolFamily, read_only bool, current fn () i64) !VroomToolSettingsPage {
	mut selected := []roomplugins.ToolFamily{}
	for family in families { selected << roomplugins.ToolFamily(family) }
	if selected.any(it.grouped_panel()) {
		reader := vroom_plugin_reader('en', [])!
		return reader.tool_settings(families, read_only, current)!
	}
	return VroomToolSettingsPage(roomplugins.tool_settings_page(selected, read_only, current)!)
}

fn (r &VroomPluginReader) switch_labels() !roomplugins.SwitchText {
	mut catalogs := map[string]roomlocale.PluginLanguage{}
	for ns in ['pi.harness', 'pi.vcs', 'pi.control', 'pi.terminals', 'pi.agent-to-agent', 'pi.docs', 'pi.things.page'] {
		catalogs[ns] = r.language(ns)!
	}
	return fn [catalogs] (ns string, key string) !string {
		language := catalogs[ns] or { return error('Unknown tool group') }
		return language.text(key, [])!
	}
}

pub fn (r &VroomPluginReader) tool_settings(families []VroomToolFamily, read_only bool, current fn () i64) !VroomToolSettingsPage {
	mut selected := []roomplugins.ToolFamily{}
	for family in families { selected << roomplugins.ToolFamily(family) }
	text := r.switch_labels()!
	return VroomToolSettingsPage(roomplugins.settings_with_labels(selected, read_only, current, text)!)
}

// A signed visit owns one draft. A submitted value cannot select a parent,
// destination, identity, grant, plugin or session.
pub fn (r &VroomPluginReader) tool_override(target VroomToolFamily, parent ?VroomToolFamily, prefill ?[]string, current fn () i64) !VroomModelPanel {
	mut source := ?roomplugins.ToolFamily(none)
	if family := parent { source = roomplugins.ToolFamily(family) }
	return VroomModelPanel(target.override_form(source, prefill, current, r.switch_labels()!)!)
}

pub type VroomModelEdit = roomplugins.ModelEdit
pub type VroomModelScreen = roomplugins.ModelScreen

pub fn vroom_model_settings(family VroomToolFamily, read_only bool) !VroomModelPanel {
	return VroomModelPanel(family.model_settings(read_only)!)
}

pub fn vroom_model_form(target VroomToolFamily, source ?VroomToolFamily, prefill ?[]string) !VroomModelPanel {
	mut parent := ?roomplugins.ToolFamily(none)
	if ancestor := source { parent = roomplugins.ToolFamily(ancestor) }
	return VroomModelPanel(target.model_form(parent, prefill)!)
}

pub type VroomModelToolSpec = roomplugins.ModelToolSpec

pub fn vroom_model_tool_spec() VroomModelToolSpec {
	return VroomModelToolSpec(roomplugins.model_tool_spec())
}

pub type VroomRadiusSignIn = auth.RadiusSignIn
pub const vroom_radius_flow = auth.radius_flow

pub type VroomSignIns = auth.SignIns
pub type VroomSignInDestination = auth.SignInDestination
pub type VroomSignInCandidate = auth.SignInCandidate
pub type VroomPreparedCredential = auth.PreparedCredential
pub type VroomSignInNeed = auth.SignInNeed
pub type VroomOAuthRedirect = auth.OAuthRedirect
pub type VroomOAuthCallback = auth.OAuthCallback
pub type VroomRedirectChoice = auth.RedirectChoice

pub const vroom_oauth_callback_path = auth.oauth_callback_path

// Create one host per authenticated principal and product. Policy is a
// trusted lookup of operation, flow, method, product item and target.
// Zero denies. Use a fresh positive generation for every new grant.
pub fn vroom_sign_ins(product string, principal string, policy fn (string, string, string, string, string) i64) !VroomSignIns {
	return VroomSignIns(auth.sign_ins(product, principal, policy)!)
}

// Trusted host callback only. Store the opaque token with the authorized
// item and keep all credential bytes out of product data and telemetry.
pub fn save_vroom_sign_in(host VroomSignIns, dest VroomSignInDestination, prepare fn ([]u8) !VroomPreparedCredential) !VroomSignInCandidate {
	return VroomSignInCandidate(host.save(auth.SignInDestination(dest), fn [prepare] (raw []u8) !auth.PreparedCredential {
		return auth.PreparedCredential(prepare(raw)!)
	})!)
}

pub fn vroom_sign_in_need(page string, working bool, waiting bool, prompt string, address string, alternate bool, others []string) !VroomSignInNeed {
	return VroomSignInNeed(auth.sign_in_need(page, working, waiting, prompt, address, alternate, others)!)
}

pub type VroomProviderPage = auth.ProviderPage
pub type VroomProviderAction = auth.ProviderAction
pub type VroomProviderSignal = auth.ProviderSignal
pub type VroomProviderMethod = auth.ProviderMethod
pub type VroomProviderOption = auth.ProviderOption
pub type VroomProviderForm = auth.ProviderForm
pub type VroomProviderStep = auth.ProviderStep

pub const vroom_provider_page_path = auth.provider_page_path

// The host owns the authenticated session and chooses a compiled provider.
// A browser may only select options offered by that provider.
pub fn vroom_provider_page(host VroomSignIns, config VroomProviderForm, handler fn (VroomProviderAction) !VroomProviderStep) !VroomProviderPage {
	return VroomProviderPage(host.provider_page(auth.ProviderForm(config), fn [handler] (action auth.ProviderAction) !auth.ProviderStep {
		return auth.ProviderStep(handler(VroomProviderAction(action))!)
	})!)
}
// Server-only credentials for an authenticated principal in one product.
// Grant checks are synchronous. Return zero to deny and a fresh positive
// generation on each regrant. Keep inventory and rotation owner-only.
pub type VroomSecrets = roomsecrets.Host
pub type VroomSealed = roomsecrets.Sealed
pub type VroomVaultPosition = roomsecrets.Position

pub fn vroom_secrets(root string, product string, principal string, policy fn (string, string) i64) !VroomSecrets {
	return VroomSecrets(roomsecrets.host(root, product, principal, policy)!)
}

pub fn vroom_value_unavailable(err IError) bool {
	return roomsecrets.value_unavailable(err)
}

pub fn vroom_value_damaged(err IError) bool {
	return roomsecrets.value_damaged(err)
}
