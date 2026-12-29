module keystore

// Use a separate mutex from the credential's internal multi-part write.
// This guard spans the final checks, native store change and legacy removal.
pub struct MigrationGuard {
	handle voidptr
}

pub fn lock_migration(_ string) !MigrationGuard {
	return MigrationGuard{win_lock(win_service + '/upgrade')!}
}

fn vault_lock(_ string, name string) !MigrationGuard {
	return MigrationGuard{win_lock(win_service + '/provision/' + name)!}
}

pub fn (guard MigrationGuard) release() {
	if !isnil(guard.handle) { win_unlock(guard.handle) }
}
