module keystore

import encoding.utf8
import hashish.internal.contracts
import json2
import os

const invalid_credential = 'Invalid integration credential. Check the required values and store it again.'
const confirmation_failed = 'Could not verify the change in the OS credential store.'
const invalid_service = 'Unknown credential service or operation.'

// A credential is one complete record in one fixed account. The adapter
// accepts no product paths, arbitrary fields, or user-chosen account names.
interface IntegrationVault {
	read(account string) !string
mut:
	write(account string, data string) !
	remove(account string) !
}

struct NativeIntegrations {}

fn (_ NativeIntegrations) read(account string) !string {
	return platform_get(account)!
}

fn (mut v NativeIntegrations) write(account string, data string) ! {
	platform_put(account, data)!
}

fn (mut v NativeIntegrations) remove(account string) ! {
	platform_delete(account)!
}

struct CredentialSpec {
	account string
	keys    []string
}

fn credential_spec(service string) !CredentialSpec {
	account := service + '-v1'
	if !contracts.credential_account(service, account) { return error(invalid_service) }
	keys := match service {
		'github' { ['GH_TOKEN'] }
		'vroom-backup' { ['HASHISH_VROOM_BACKUP_KEY'] }
		'vroom-radius' { ['HASHISH_RADIUS_GATEWAY', 'HASHISH_RADIUS_SERVER_ID', 'HASHISH_RADIUS_TOKEN'] }
		'mongodb' { ['HASHSTACK_MONGODB_URI'] }
		'neo4j' { ['HASHSTACK_NEO4J_URI', 'HASHSTACK_NEO4J_USER', 'HASHSTACK_NEO4J_PASSWORD'] }
		else { return error(invalid_service) }
	}
	return CredentialSpec{account, keys}
}

// Preserve spaces inside passwords. Reject invalid UTF-8, blank values,
// control characters and line separators before crossing an OS boundary.
fn credential_value(key string, value string) bool {
	if value.len == 0 || value.len > 65536 || !utf8.validate_str(value) { return false }
	if key == 'HASHISH_RADIUS_TOKEN' {
		return value.len <= 4096 && value.bytes().all(it > 32 && it < 127)
	}
	if key == 'HASHISH_RADIUS_SERVER_ID' {
		return value.len <= 128 && value.bytes().all(it.is_alnum() || it in [`-`, `_`])
	}
	if key == 'HASHISH_RADIUS_GATEWAY' {
		return value.len <= 512 && value.starts_with('https://') && value.len > 8
			&& value[8..].bytes().all(it.is_alnum() || it in [`-`, `.`, `:`])
	}
	if key == 'HASHISH_VROOM_BACKUP_KEY' {
		return contracts.backup_key(value.len, value.bytes().all(it.is_digit() || (it >= `a` && it <= `f`)))
	}
	if key == 'GH_TOKEN' {
		return value.len <= 4000 && value.bytes().all(it > 32 && it < 127)
	}
	mut nonblank := false
	for ch in value.runes_iterator() {
		if ch < 0x20 || (ch >= 0x7f && ch <= 0x9f) || ch == 0x2028 || ch == 0x2029 {
			return false
		}
		if ch != 0xfeff && !utf8.is_space(ch) { nonblank = true }
	}
	return nonblank
}

fn (spec CredentialSpec) encode(values map[string]string) !string {
	if values.len != spec.keys.len { return error(invalid_credential) }
	for key in spec.keys {
		if !credential_value(key, values[key]) { return error(invalid_credential) }
	}
	raw := json2.encode(values)
	if raw.len > 65536 { return error(invalid_credential) }
	return raw
}

fn (spec CredentialSpec) decode(raw string) !map[string]string {
	if raw.len > 65536 || !utf8.validate_str(raw) { return error(invalid_credential) }
	values := json2.decode[map[string]string](raw, strict: true) or {
		return error(invalid_credential)
	}
	// Only accept the format we wrote. This also rejects duplicate fields
	// collapsed by a decoder and escaped aliases for field names.
	if spec.encode(values)! != raw { return error(invalid_credential) }
	return values
}

// The operator may import known variables only at explicit store time. Read
// each variable individually so unrelated launcher secrets stay out of scope.
pub fn manage(service string, action string) ! {
	mut vault := NativeIntegrations{}
	manage_with(service, action, os.getenv, mut vault)!
}

fn manage_with(service string, action string, lookup fn (string) string, mut vault IntegrationVault) ! {
	if !contracts.credential_command(service, action) { return error(invalid_service) }
	spec := credential_spec(service)!
	mut expected := ''
	if action == 'store' {
		mut values := map[string]string{}
		for key in spec.keys {
			if key == 'GH_TOKEN' {
				primary := lookup('GITHUB_TOKEN')
				values[key] = if primary != '' { primary } else { lookup(key) }
			} else {
				values[key] = lookup(key)
			}
		}
		expected = spec.encode(values)!
		vault.write(spec.account, expected) or { return error(unavailable) }
	} else {
		vault.remove(spec.account) or { return error(unavailable) }
	}
	actual := vault.read(spec.account) or { return error(unavailable) }
	if actual != expected { return error(confirmation_failed) }
}

// Runtime callers cannot import environment variables. Fail closed if no
// record exists or any field is missing, invalid or unexpected.
pub fn integration(service string) !map[string]string {
	return integration_with(service, NativeIntegrations{})!
}

fn integration_with(service string, vault IntegrationVault) !map[string]string {
	spec := credential_spec(service)!
	raw := vault.read(spec.account) or { return error(unavailable) }
	if raw == '' { return error('Integration credential missing from the OS credential store.') }
	return spec.decode(raw)!
}
