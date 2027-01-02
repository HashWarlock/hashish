module roomsecrets

// Use V's authenticated envelope implementation with Pi's two wire
// formats. See secret-encryption.ts and docs/vroom/PI-LICENSE.
import crypto.aes
import crypto.rand as secure
import crypto.sha256
import crypto.subtle
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model
import json2

const max_value = 65536

pub struct Sealed {
pub:
	vault       string
	fingerprint string
	nonce       string
	ciphertext  string
	tag         string
}

pub fn (_ Sealed) str() string {
	return '[sealed value]'
}

struct Binding {
	token string
	thing string
}

fn (b Binding) associated(vault string) []u8 {
	tuple := if b.token == '' {
		['pi.secrets.sealed.v1', vault]
	} else {
		['pi.secrets.v1', b.token, b.thing, vault]
	}
	return model.encode(json2.Any(model.strings_any(tuple))).bytes()
}

fn (reg Registration) validate(key []u8) ! {
	if key.len != 32 { return refusal(failed) }
	if subtle.constant_time_compare(sha256.sum(key).hex().bytes(), reg.fingerprint.bytes()) != 1 {
		return refusal(key_missing)
	}
}

fn encrypt(reg Registration, binding Binding, value []u8, key []u8, nonce []u8) !Sealed {
	if value.len > max_value { return refusal(failed) }
	reg.validate(key)!
	cipher := aes.new_aes_gcm(key) or { return refusal(failed) }
	all := cipher.encrypt(value, nonce, binding.associated(reg.vault)) or { return refusal(failed) }
	return Sealed{reg.vault, reg.fingerprint, base64.encode(nonce), base64.encode(all[..value.len]), base64.encode(all[value.len..])}
}

fn decode_part(part string) ![]u8 {
	return base64.decode_strict(part) or { return refusal(damaged) }
}

fn (blob Sealed) open(binding Binding, key []u8) ![]u8 {
	reg := Registration{blob.vault, blob.fingerprint}
	reg.validate(key)!
	if !contracts.vault_encoding(blob.nonce.len, blob.ciphertext.len, blob.tag.len) {
		return refusal(damaged)
	}
	nonce := decode_part(blob.nonce)!
	tag := decode_part(blob.tag)!
	mut body := decode_part(blob.ciphertext)!
	if nonce.len != aes.gcm_nonce_size || tag.len != aes.gcm_tag_size || body.len > max_value {
		return refusal(damaged)
	}
	body << tag
	cipher := aes.new_aes_gcm(key) or { return refusal(failed) }
	return cipher.decrypt(body, nonce, binding.associated(blob.vault)) or { return refusal(damaged) }
}

fn (v Backend) wrap(reg Registration, binding Binding, value []u8) !Sealed {
	mut key := v.load(reg.vault, reg.fingerprint) or { return sanitized(err) }
	defer { subtle.secure_zero(mut key) }
	nonce := secure.bytes(aes.gcm_nonce_size) or { return refusal(failed) }
	return encrypt(reg, binding, value, key, nonce)!
}

fn (v Backend) unwrap(blob Sealed, binding Binding) ![]u8 {
	if !digest(blob.vault) || !digest(blob.fingerprint) { return refusal(damaged) }
	mut key := v.load(blob.vault, blob.fingerprint) or { return sanitized(err) }
	defer { subtle.secure_zero(mut key) }
	return blob.open(binding, key)!
}
