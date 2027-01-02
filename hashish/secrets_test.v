module hashish

import hashish.internal.model
import os
import rand

fn test_public_secrets_deny_every_action_before_touching_storage() ! {
	root := os.join_path(os.real_path(os.temp_dir()), 'vroom-denied-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	policy := fn (_ string, _ string) i64 { return 0 }
	if _ := vroom_secrets(root, 'shop', 'anonymous', policy) {
		assert false
	}
	v := vroom_secrets(root, 'shop', model.sha('alice'), policy)!
	if _ := v.initialize() {
		assert false
	} else {
		assert vroom_value_unavailable(err)
	}
	if _ := v.position() {
		assert false
	}
	if _ := v.saved_things() {
		assert false
	}
	if _ := v.put('app', [u8(2)]) {
		assert false
	}
	if _ := v.prepare('old') {
		assert false
	}
	if _ := v.switch_vault('old', 'new') {
		assert false
	}
	if _ := v.finish_page('new') {
		assert false
	}
	if _ := v.seal([u8(1)]) {
		assert false
	}
	v.with_secret('app', 'token', fn (_ []u8) ! {
		assert false
	}) or {
		assert vroom_value_unavailable(err)
		assert !vroom_value_damaged(err)
		assert os.ls(root)!.len == 0
		return
	}
	assert false
}
