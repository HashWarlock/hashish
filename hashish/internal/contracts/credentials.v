module contracts

// Management never retrieves a credential for display or targets the OAuth
// session. Each command addresses one complete integration, never a field.
pub fn credential_command(service string, action string) bool
	ensures
		result == ((service == 'github' || service == 'mongodb' || service == 'neo4j' || service == 'vroom-backup' || service == 'vroom-radius')
			&& (action == 'store' || action == 'erase'))
{
	return (service == 'github' || service == 'mongodb' || service == 'neo4j' || service == 'vroom-backup' || service == 'vroom-radius')
		&& (action == 'store' || action == 'erase')
}

// Every accepted account name is bound to exactly one service. Even a caller
// supplying a valid account for the wrong service is denied.
pub fn credential_account(service string, account string) bool
	ensures
		result == ((service == 'github' && account == 'github-v1')
			|| (service == 'mongodb' && account == 'mongodb-v1')
			|| (service == 'neo4j' && account == 'neo4j-v1') || (service == 'vroom-backup' && account == 'vroom-backup-v1')
		|| (service == 'vroom-radius' && account == 'vroom-radius-v1'))
		!result || account != 'session-v1'
{
	return (service == 'github' && account == 'github-v1')
		|| (service == 'mongodb' && account == 'mongodb-v1')
		|| (service == 'neo4j' && account == 'neo4j-v1') || (service == 'vroom-backup' && account == 'vroom-backup-v1')
		|| (service == 'vroom-radius' && account == 'vroom-radius-v1')
}
