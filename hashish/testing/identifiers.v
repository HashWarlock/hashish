module testing

// Pi testing/test-ids.ts (MIT, docs/vroom/PI-LICENSE). V string aliases
// are interchangeable at a call site. Separate records retain each type
// while to_json preserves the original wire representation.
import encoding.utf8
import hashish.internal.model
import hashish.internal.roomregistry
import json2

pub struct TestIds {}

pub fn test_ids() TestIds { return TestIds{} }
pub const root_conversation = ConversationKey{'1'}

pub struct WorkspaceId {
pub:
	value string
}

pub fn (id WorkspaceId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) workspace(value string) WorkspaceId { return WorkspaceId{value} }

pub struct SessionId {
pub:
	value string
}

pub fn (id SessionId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) session(value string) SessionId { return SessionId{value} }

pub struct ThingId {
pub:
	value string
}

pub fn (id ThingId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) thing(value string) ThingId { return ThingId{value} }

pub struct PersonId {
pub:
	value string
}

pub fn (id PersonId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) person(value string) PersonId { return PersonId{value} }

pub struct GroupId {
pub:
	value string
}

pub fn (id GroupId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) group(value string) GroupId { return GroupId{value} }

pub struct KindName {
pub:
	value string
}

pub fn (id KindName) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) kind(value string) KindName { return KindName{value} }

pub struct EpochMs {
pub:
	value i64
}

pub fn (id EpochMs) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) epoch_ms(value i64) EpochMs { return EpochMs{value} }

pub struct ViewId {
pub:
	value string
}

pub fn (id ViewId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) view(value string) ViewId { return ViewId{value} }

pub struct ModalRouteId {
pub:
	value string
}

pub fn (id ModalRouteId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) modal_route(value string) ModalRouteId { return ModalRouteId{value} }

pub struct ConversationKey {
pub:
	value string
}

pub fn (id ConversationKey) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) conversation(value string) ConversationKey { return ConversationKey{value} }

pub struct EntryId {
pub:
	value i64
}

pub fn (id EntryId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) entry(value i64) EntryId { return EntryId{value} }

pub struct ModelId {
pub:
	value string
}

pub fn (id ModelId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) model(value string) ModelId { return ModelId{value} }

pub struct PluginName {
pub:
	value string
}

pub fn (id PluginName) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) plugin(value string) PluginName { return PluginName{value} }

pub struct PluginPath {
pub:
	value string
}

pub fn (id PluginPath) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) plugin_path(value string) PluginPath { return PluginPath{value} }

pub struct SignInId {
pub:
	value string
}

pub fn (id SignInId) to_json() string { return json2.encode(id.value) }
pub fn (_ TestIds) sign_in(value string) SignInId { return SignInId{value} }

pub struct FolderPath {
pub:
	value string
}

pub fn (id FolderPath) to_json() string { return json2.encode(id.value) }

// A session is a workspace. The inverse requires the caller to know the
// kind. No literal grants access to the resource it names.
pub fn (id SessionId) workspace() WorkspaceId {
	return WorkspaceId{id.value}
}

// For kinds or interfaces known at compile time, T distinguishes things
// held by different fixtures without adding a field to the wire.
pub struct TypedThing[T] {
pub:
	value string
}

pub fn (id TypedThing[T]) to_json() string { return json2.encode(id.value) }
pub fn (id TypedThing[T]) thing() ThingId { return ThingId{id.value} }

pub fn (_ TestIds) thing_as[T](name string) TypedThing[T] {
	return TypedThing[T]{name}
}

pub struct ThingIdentity {
pub:
	thing      ThingId
	kind       KindName
	implements ?KindName
}

pub fn id_of(kind KindName, row ThingIdentity) ?ThingId {
	if kind == row.kind { return row.thing }
	if face := row.implements {
		if kind == face { return row.thing }
	}
	return none
}

// Lexical only. The real machine resolves links before handing the test
// a path. The schema limits the joined path to 4096 Unicode code points.
pub fn (_ TestIds) folder(path string) !FolderPath {
	if path.len > 1_048_576 || !utf8.validate_str(path) { return error('ids.folder: invalid path') }
	root, parts := model.machine_parts(path, '', false) or { return error('ids.folder: no full path') }
	bare := root[..root.len - 1]
	if root != '/' && !model.machine_drive(bare) && !model.machine_share(bare) {
		return error('ids.folder: invalid root')
	}
	joined := root + parts.join(if root == '/' { '/' } else { '\\' })
	if joined.contains_u8(0) || joined.len > 16384 || joined.runes().len > 4096 {
		return error('ids.folder: invalid path')
	}
	return FolderPath{joined}
}

pub type PageTarget = WorkspaceId | ThingId | GroupId | PersonId

@[params]
pub struct TargetOptions {
pub:
	face  string = 'none'
	view  ?ViewId
	from  ?ViewId
	piece []string
}

// Use the page host's own encoder. Reject a link the parser would read
// as a different destination or as an invalid navigation.
pub fn target_path(path []WorkspaceId, target PageTarget, options TargetOptions) !string {
	if path.len == 0 || path.len > 511 || options.piece.len > 510 { return error(unavailable) }
	workspace := path.last().value
	point := match target {
		WorkspaceId { roomregistry.PageTarget{'workspace', target.value, ''} }
		ThingId { roomregistry.PageTarget{'thing', workspace, target.value} }
		PersonId { roomregistry.PageTarget{'person', workspace, target.value} }
		GroupId { roomregistry.PageTarget{'group', workspace, target.value} }
	}
	face := roomregistry.PageFace{
		kind: options.face
		id: if view := options.view { view.value } else { '' }
		from: if app := options.from { app.value } else { '' }
	}
	route := roomregistry.PageRoute{
		kind: 'target'
		path: path.map(it.value)
		target: point
		face: face
		piece: options.piece
	}
	address := route.address()!
	if roomregistry.page_link(address).route != route { return error(unavailable) }
	return address
}
