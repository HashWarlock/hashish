module testing

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roombackup
import json2

// Pi SessionBackup v1, methods 1..5. The host binds a worker to its own
// session. No caller-provided session, target, path or device is accepted.
const backup_name = 'hashish.testing.session-backup'
const backup_bytes = PayloadSchema{ arguments: true }

fn backup_fingerprint() string {
	return model.sha('hashish.testing.session-backup/1;enabled,device,target;begin;describe;append:bytes;finish;abort')[7..23]
}

pub type BackupPiece = roombackup.BodyPiece
pub type BackupAnswer = roombackup.BatchResult

@[heap]
struct BackupHold {
	all     roombackup.Uploads
	session string
	grant   roombackup.StreamAccess
mut:
	id string
}

fn backup_object(all roombackup.Uploads) TestObject {
	return TestObject{
		name:        backup_name
		version:     1
		fingerprint: backup_fingerprint()
		admit:       fn [all] (actor Actor, params json2.Any) !ObjectBinding {
			if !contracts.upload_admit(actor.kind == 'worker', actor.sign_in != '', actor.id != '', params is json2.Null) {
				return error(unavailable)
			}
			grant := all.admission(actor.id)!
			mut h := &BackupHold{ all: all, session: actor.id, grant: grant }
			return ObjectBinding{
				methods:     [1, 2, 3, 4, 5]
				permissions: [1, 2, 3, 4, 5]
				members:     {
					0: json2.Any(grant.enabled)
					1: grant.device
					2: grant.target
				}
				payloads:    {
					3: PayloadMethod{
						schema: backup_bytes
						invoke: fn [h] (arg Payload) !Payload {
							fields := payload_fields(arg)!
							id := fields['upload'] or { return error(unavailable) }
							data := fields['bytes'] or { return error(unavailable) }
							if fields.len != 2 { return error(unavailable) }
							if id is string && data is []u8 {
								if !contracts.upload_member(3, true, h.id != '' && id == h.id) {
									return error(unavailable)
								}
								h.all.append(h.session, h.id, data)!
								return Payload(json2.null)
							}
							return error(unavailable)
						}
					}
				}
				live:        fn [h] () bool { return h.all.allowed(h.session, h.grant) }
				invoke:      fn [mut h] (method int, raw json2.Any) !json2.Any {
					return h.invoke(method, raw)!
				}
				close:       fn [mut h] () ! {
					if h.id != '' { h.all.abort(h.session, h.id)! }
					h.id = ''
				}
			}
		}
	}
}

fn batch_number(fields map[string]json2.Any, key string) !i64 {
	raw := model.encode(model.field(fields, key))
	if raw.len !in 1 .. 17 || !raw.bytes().all(it.is_digit()) || raw.i64() > 9007199254740991 {
		return error(unavailable)
	}
	return raw.i64()
}

fn decode_slot(fields map[string]json2.Any) !roombackup.BatchSlot {
	for key, value in fields {
		match key {
			'after', 'to' {}
			'archive' {
				if value !is bool { return error(unavailable) }
			}
			'copy' {
				if value !is string || model.str_field(fields, 'copy') == '' {
					return error(unavailable)
				}
			}
			else { return error(unavailable) }
		}
	}
	return roombackup.BatchSlot{
		after:   batch_number(fields, 'after')!
		to:      batch_number(fields, 'to')!
		archive: model.field(fields, 'archive').bool()
		copy:    model.str_field(fields, 'copy')
	}
}

fn batch_result(result roombackup.BatchResult) json2.Any {
	mut out := {
		'type': json2.Any(result.kind)
	}
	match result.kind {
		'exists' {
			out['device'] = result.device
			out['to'] = result.to
		}
		'not_head' { out['head'] = result.head }
		'refused' { out['reason'] = result.reason }
		else {}
	}
	return out
}

fn (mut h BackupHold) invoke(method int, raw json2.Any) !json2.Any {
	if raw !is map[string]json2.Any { return error(unavailable) }
	fields := raw.as_map()
	id := model.str_field(fields, 'upload')
	if !contracts.upload_member(method, false, id != '' && id == h.id && fields.len == 1) {
		return error(unavailable)
	}
	match method {
		1 {
			begun := h.all.begin_as(h.session, decode_slot(fields)!, h.grant)!
			h.id = begun.upload
			if answer := begun.result {
				return {
					'kind':   json2.Any('result')
					'result': batch_result(answer)
				}
			}
			return {
				'kind':   json2.Any('upload')
				'upload': begun.upload
			}
		}
		2 {
			if fields.len != 2 { return error(unavailable) }
			h.all.describe_as(h.session, model.str_field(fields, 'copy'), model.str_field(fields, 'at'), h.grant)!
		}
		4 {
			answer := h.all.finish(h.session, h.id)!
			h.id = ''
			return batch_result(answer)
		}
		5 {
			h.all.abort(h.session, h.id)!
			h.id = ''
		}
		else { return error(unavailable) }
	}
	return json2.null
}

fn decode_batch_result(raw json2.Any) !roombackup.BatchResult {
	if raw !is map[string]json2.Any { return error(unavailable) }
	f := raw.as_map()
	kind := model.str_field(f, 'type')
	match kind {
		'created' {
			if f.len == 1 { return roombackup.BatchResult{ kind: kind } }
		}
		'exists' {
			if f.len == 3 {
				return roombackup.BatchResult{ kind: kind, device: model.str_field(f, 'device'), to: batch_number(f, 'to')! }
			}
		}
		'not_head' {
			if f.len == 2 {
				return roombackup.BatchResult{ kind: kind, head: batch_number(f, 'head')! }
			}
		}
		'refused' {
			if f.len == 2 {
				return roombackup.BatchResult{ kind: kind, reason: model.str_field(f, 'reason') }
			}
		}
		else {}
	}
	return error(unavailable)
}

fn worker_batches(obj ClientObject, session string) roombackup.BatchRemote {
	return roombackup.BatchRemote{
		session: session
		begin:   fn [obj] (slot roombackup.BatchSlot) !roombackup.BatchStart {
			mut params := {
				'after': json2.Any(slot.after)
				'to':    slot.to
			}
			if slot.copy != '' { params['copy'] = slot.copy }
			if slot.archive { params['archive'] = true }
			reply := obj.call(1, params)!
			if reply !is map[string]json2.Any || reply.as_map().len != 2 {
				return error(unavailable)
			}
			f := reply.as_map()
			match model.str_field(f, 'kind') {
				'upload' { return roombackup.BatchStart{ upload: model.str_field(f, 'upload') } }
				'result' {
					return roombackup.BatchStart{ result: decode_batch_result(model.field(f, 'result'))! }
				}
				else { return error(unavailable) }
			}
		}
		append:  fn [obj] (id string, bytes []u8) ! {
			answer := obj.call_payload(3, payload_record({
				'upload': Payload(id)
				'bytes':  Payload(bytes)
			}), backup_bytes)!
			if answer !is json2.Null { return error(unavailable) }
		}
		finish:  fn [obj] (id string) !roombackup.BatchResult {
			return decode_batch_result(obj.call(4, {
				'upload': json2.Any(id)
			})!)!
		}
		abort:   fn [obj] (id string) ! {
			obj.call(5, {
				'upload': json2.Any(id)
			})!
		}
	}
}

pub fn (c LocalClient) put_backup(name string, after i64, to i64, archive bool, read fn () !BackupPiece) !BackupAnswer {
	actor := c.principal()!
	if actor.kind != 'worker' { return error(unavailable) }
	handle := c.hold(backup_name, 1, backup_fingerprint(), json2.null)!
	defer { handle.release() or {} }
	remote := worker_batches(handle, actor.id)
	return BackupAnswer(remote.put(name, after, to, archive, fn [read] () !roombackup.BodyPiece {
		return roombackup.BodyPiece(read()!)
	})!)
}

pub fn (c LocalClient) describe_backup(copy_id string, at string) ! {
	handle := c.hold(backup_name, 1, backup_fingerprint(), json2.null)!
	defer { handle.release() or {} }
	handle.call(2, {
		'copy': json2.Any(copy_id)
		'at':   at
	})!
}
