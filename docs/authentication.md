# Sign in to the agent harness

Hashish uses the [OAuth 2.0 device authorization grant](https://www.rfc-editor.org/rfc/rfc8628) for a public CLI client. The user signs in on the identity provider's verification page. Corporate SSO, MFA and conditional access run at that provider. Hashish receives a short-lived bearer token and gets the authenticated subject from the provider's HTTPS UserInfo endpoint. A product operator must also assign the user to an agent.

## Configure a provider

1. Register a public native client with device authorization enabled and the `openid` scope. No client secret, local callback server or browser extension is required.
2. Use a single trusted issuer that publishes `/.well-known/openid-configuration` under its issuer URL. The returned `issuer` must match exactly. The discovery document must include `device_authorization_endpoint`, `token_endpoint` and `userinfo_endpoint`. The provider must return RFC 8628 `verification_uri` and `user_code`, a bearer access token with `expires_in`, and a stable `sub` in the JSON UserInfo response. Hashish ignores ID and refresh tokens.
3. Install a trusted `curl` executable on the launcher PATH. Use curl 7.55+ on Unix or 8.3+ on Windows. Hashish disables curl configuration files and redirects. It uses HTTPS with certificate verification. Configure your organization's CA trust and proxy settings in the launcher.
4. Set the exact issuer and public client ID in that launcher for the login, CLI and MCP processes. Keep control of the executable, environment and home directory outside the agent. The values below are placeholders.

```sh
export HASHSTACK_ISSUER='https://login.example.org/realms/engineering'
export HASHSTACK_CLIENT_ID='hashish-native'
```

In PowerShell use these assignments.

```powershell
$env:HASHSTACK_ISSUER = 'https://login.example.org/realms/engineering'
$env:HASHSTACK_CLIENT_ID = 'hashish-native'
```

By default, all endpoints and the verification page must share the issuer's exact HTTPS origin. For providers that split these services across hosts, configure `HASHSTACK_OAUTH_ORIGINS` as a comma-separated list of additional trusted origins, such as `https://profile.example.org,https://verify.example.org`. Omit paths, trailing slashes, spaces and wildcards. Review each host before granting it permission to participate in the sign-in flow.

## Enroll a user

The commands here assume `hashish` is on your PATH. From the repository root you can also invoke `./bin/hashish` directly. Run the commands from the product root or pass `--root` to select it. Each product has its own activity log.

```sh
hashish login
hashish whoami
```

Open the printed HTTPS page in a trusted browser, check its domain and enter the short user code. Approve only a request you initiated for the intended application. Keep the code private. The terminal waits for approval until the device code expires, for at most 30 minutes.

Both commands return a `user` identifier. This is the SHA-256 digest of the canonical JSON array containing the issuer and subject. The identifier is stable for that provider identity and allows correlation across events. It is personal data. It cannot be used as a substitute for a live session.

An operator should verify the identity before granting access. In the product's `harness.json`, replace the example key below with that user's full digest. Grant only the required agents. Enable `audit` only for operators who need to read other users' activity.

```json
{
  "principals": {
    "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef": {
      "agents": ["reviewer"],
      "audit": false
    }
  }
}
```

Use an agent name from the selected product's registry. The Hashish sample includes `reviewer`. Review the updated file with `hashish review`, then pin its approved digest in `HASHSTACK_POLICY_SHA256` and set `HASHSTACK_AGENT` in the trusted launcher. Run `hashish skills` to check the resulting grants. See [harness configuration](harness.md) and [activity analysis](observability.md).

To limit a person's tool access within those agents or delegate individual exceptions to product owners, configure [product roles and owner grants](role-access.md). The approval digest covers role definitions, assignments and owner identities.

## Enroll Radius identities

An owner of a [role-enabled product](role-access.md) can synchronize an organization from the same HTTPS origin that issued their OAuth session. This is an explicit CLI operation. Signing in alone does not read a directory. The issuer must have no path or trailing slash and must serve Radius `/v1/organizations/<org>/members` and `/groups` for this account. The client uses the verified OAuth session in the OS credential store. Only the two fixed paths are available. The backup server credential, discovery aliases and arbitrary gateway URLs cannot select the target.

Run the commands from the approved product with your own organization identifier. The example uses `north`. Use letters, digits, hyphens or underscores, up to 128 characters.

```sh
hashish login
hashish access radius-sync north
hashish access radius-show north
hashish access radius-watch north
```

`radius-sync` makes one pass and reports counts. `radius-show` displays private names, user digests, verified groups, existing group grants and the last verified time and expiry in milliseconds. Limit this output to the owner. `radius-watch` runs in the foreground and refreshes immediately and every five minutes. It retries a failed roster after one minute and reports the second consecutive failure once. Sign-in or policy changes can stop the watcher. Use `hashish access radius-disconnect north` to suspend group access immediately. A delayed response or sleeping watcher cannot undo that command. A new explicit sync can reconnect.

Identity uses the issuer and subject from `whoami`. A rename keeps the same identity. Two subjects with matching emails remain distinct. Names fall back to the email when the display name is blank. The connecting account is excluded. Enrollment creates no session, owner, agent assignment or access grant. Only an already approved product principal can use a [group role](role-access.md#share-a-role-with-a-radius-group).

This adapter has been tested against the pinned Radius reader and a local OAuth issuer using synthetic accounts. A live Radius tenant and a gateway separate from the issuer remain unverified.

## Session lifecycle and boundaries

Hashish saves one OAuth session per OS user in the [system credential store](platforms.md). The CLI, MCP server, map and Vroom share it across products and agents. A successful `hashish login` replaces the previous session. The service is `org.hashwarlock.hashish.oauth` and the account is `session-v1`.

| Platform | Where the session lives |
| --- | --- |
| Linux | The user's Secret Service collection, accessed through libsecret over the session D-Bus |
| macOS | A local, non-synchronizing generic password in the user's Keychain |
| Windows | Generic credentials in Windows Credential Manager, persistent for that user on this machine |

Unlock the store and launch Hashish from the same OS session as the user who signed in. If the store is unavailable or denies access, the operation fails. Hashish never saves credentials to a fallback file. Keep separate OS profiles for different users. Other processes under the same account may have access to its credentials. Give the agent only the brokered connection.

The stored JSON contains the issuer, public client ID, subject, expiry and access token. The bearer token may contain up to 8,192 bytes and the complete session up to 65,536 bytes. Hashish checks the issuer, client ID, expiry and live UserInfo subject on each protected operation. A network failure or rejected token blocks access. Revocation takes effect when UserInfo stops accepting the token.

The session expires at the provider's access-token deadline or after 24 hours, whichever comes first. Expiry stops access without deleting the entry. Run `hashish login` again to renew it. Run `hashish logout` to remove the local session and verify deletion. Use the provider's controls separately to revoke the grant or end browser SSO. Restart existing MCP sessions after changing users.

## Pair another browser

Open a signed-in map with `hashish vroom` or `hashish map`. In the original tab, choose **Preferences → Pair browser**. Copy the selected private link into a different browser or profile on this computer. Anyone who redeems it has your identity and product permissions. To grant another person access under their own name, use a [role invitation](role-access.md#invite-a-teammate-to-a-role).

The newest link works once for ten minutes. Creating another replaces the pending link. A paired tab can use the map API but cannot pair another browser, disconnect peers or open the relay transport. Up to eight tabs can pair per listener. Reloading a paired page clears its in-memory key. Choose **Disconnect paired browsers** in the original tab to invalidate every paired key and pending link, including keys for closed tabs. A disconnected tab clears its view on the next failed refresh. Stopping the listener clears all links and keys.

The address is bound to IPv4 loopback. This feature does not connect phones or other computers. The link secret travels in the URL fragment, which the page removes before sending a same-origin redemption request. Keep it out of messages, clipboard history and recordings. The listener retains only digests of link and paired tab keys in memory. OAuth credentials remain in the system store. Pairing rechecks the signed-in identity and direct map access for each product at redemption and on every paired call. A failed identity check invalidates those paired sessions. The audit records use the signed-in principal and the `map.pair.issue`, `map.pair.redeem`, `map.pair.check` and `map.pair.revoke` actions.

## Integration credentials

As the local OS user, import each integration once from a trusted launcher with the indicated variables set only for the import process. Never type secrets into command arguments, save them in shell profiles or add them to a product. The command verifies the stored record and prints only the service and action. It cannot display a secret. Each service has one separate account per OS user across all products. Use separate OS users for independent sets of service credentials.

| Import command | Values supplied at import | Launcher setting for subsequent calls |
| --- | --- | --- |
| `hashish credential store mongodb` | `HASHSTACK_MONGODB_URI` | `HASHISH_MONGODB_CREDENTIAL=system` |
| `hashish credential store neo4j` | `HASHSTACK_NEO4J_URI`, `HASHSTACK_NEO4J_USER`, `HASHSTACK_NEO4J_PASSWORD` | `HASHISH_NEO4J_CREDENTIAL=system` |
| `hashish credential store github` | `GITHUB_TOKEN` or `GH_TOKEN`, in that order | `HASHISH_GITHUB_CREDENTIAL=system` |
| `hashish credential store vroom-backup` | `HASHISH_VROOM_BACKUP_KEY` | Always uses the OS credential store |
| `hashish credential store vroom-radius` | `HASHISH_RADIUS_GATEWAY`, `HASHISH_RADIUS_SERVER_ID`, `HASHISH_RADIUS_TOKEN` | Always uses the OS credential store |

For [workspace recovery](vroom/portable.md#back-up-and-restore-a-workspace), keep a protected copy of each backup key before replacing or erasing it. The Radius server credential is independent of OAuth. The two Vroom integrations have no runtime environment fallback.

Remove the import values from the launch environment after provisioning. With `system` selected, missing, inaccessible or malformed entries fail the request, even if other credentials are available. Neo4j always loads the endpoint and identity together with its password. [Database drivers](connectors.md) receive the selected configuration in their process environment. The GitHub setting applies to the V library's GitHub API. Without a selector, existing launchers can supply runtime-only values and GitHub may also use an authenticated `gh` process. External tools manage their own storage.

Repeat the import to rotate a credential. Use `hashish credential erase neo4j` or substitute the service name to remove one entry. These local operator commands use the OS account's authority independently of OAuth and record an anonymous action and outcome in the product audit log. `hashish logout` removes only the OAuth session. Revoke access separately at each provider.

## Upgrading from a session file

Older builds saved `~/.hashstack-auth/session` on Linux and macOS or `%USERPROFILE%\.hashstack-auth\session` on Windows. Stop older builds before upgrading. Run `hashish whoami` to verify and migrate an existing session, `hashish login` to replace it, or `hashish logout` to remove it.

Hashish reads the old file's contents only when the credential store reports that the entry is missing. The file may contain up to 131,072 bytes before decryption. The decoded session has the same 65,536-byte limit as a new session. Hashish verifies the old session with the configured provider, writes it to the store, reads it back and removes the old file before granting access. If a native session already exists, a successful identity check retires the old file without importing it. A store error never triggers migration. Once the provider replies, Hashish locks the upgrade, checks the old file and current vault entry again, and rejects a stale result if another process has signed out or changed the session.

An expired, invalid or mismatched file can remain until a successful login or logout. Keep the home directory owned by the user and protected against other users' writes. On Unix the old directory and file must be private, typically modes `0700` and `0600`. On Windows keep the profile ACLs restricted to the user. The original Windows user account must decrypt the old file through DPAPI. Unsafe paths or removal failures block clean migration. Correct permissions and retry before assuming the old credential is gone.

A [native Vroom host](vroom/bridge.md) keeps remote access off until a signed-in owner enables it. Supply credentials from the system keystore in the connection adapter. On sign-out, retire the relay before releasing the account.
