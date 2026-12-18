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

## Session lifecycle and boundaries

- One session is stored per OS user. Successful login replaces the previous session. On Unix the session is a private file at `~/.hashstack-auth/session` with mode 0600 under a 0700 directory. Keep the home directory user-owned and protected against writes by other users. On Windows the session under `%USERPROFILE%\.hashstack-auth\session` uses user-bound DPAPI encryption. Protect the profile with account-specific ACLs.
- Use separate OS profiles for separate users. A process running under the same account can access that account's credentials. Give the agent only the brokered connection. Keep shell access, operator commands and raw product files outside its permissions.
- The harness contacts the configured provider on each protected operation. If the network is unavailable, the issuer changes, the subject changes or the provider rejects the token, access fails. Revocation takes effect when the provider stops accepting the token at UserInfo. The session expires at the provider's access-token deadline or after 24 hours, whichever comes first. Run `hashish login` again after expiry.
- Run `hashish logout` to delete the local credential. This does not revoke the grant at the provider or end browser SSO. Use the provider's revocation and sign-out controls if needed. Restart existing MCP sessions after changing users.
