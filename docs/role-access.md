# Product roles and owner grants

Use roles for recurring responsibilities. A product owner can grant a teammate a specific additional skill and revoke it later. The owner signs in through the same SSO or OAuth flow as the recipient. Hashish uses the verified principal digest from `hashish whoami` for each person.

## Configure a product

1. Start with a reviewed product registry such as [Dispatch](../examples/harness/dispatch.json). In [the example fragment](../examples/access/dispatch.roles.json), replace both occurrences of the all-`a` digest with the verified owner and the all-`b` digest with the verified teammate.
2. Add the `roles` and `owners` fields to the product's `harness.json`. Merge the principal bindings and assign a `roles` array to every principal. Keep each person's approved agents, audit flag, workflow restrictions and reference permissions. An empty array gives no role skills.
3. Run `hashish review` against the product. Review the registry, denials and approval digest. Configure the trusted launcher with the new `HASHSTACK_POLICY_SHA256` and the selected `HASHSTACK_AGENT`. The example uses `mapper`.
4. Sign in and run `hashish access show`. Run `hashish skills` to see the callable interfaces for the current agent, including prerequisites for Vroom tools and permitted workflows.

| Example assignment | Skill aliases | What it allows |
| --- | --- | --- |
| `viewer` | `map_view`, `vroom_read` | Inspect the product and read rooms |
| `editor` | `vroom_write`, `map_comment` | Add to `viewer` to edit rooms and comment on the map |
| `researcher` | `find`, `read`, `brief` | Query the catalog, open a record and build context |
| `owners` | None by default | Inspect bindings and manage individual exceptions for other people |

Roles use the registered **skill alias**. A skill can invoke several ordered tools. Check its complete definition before assigning it. In particular, `vroom_write` includes the approved room write operations, including lifecycle file changes.

## Grant and revoke

In a trusted owner terminal, substitute the teammate's actual digest. Use the same product root and approved policy for both people.

```sh
hashish access show
hashish access show sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
hashish access grant sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb vroom_write
hashish access show sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
hashish access revoke sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb vroom_write
```

The example teammate keeps the viewer role throughout. During the grant they can create a Vroom. After revocation their next write is denied and they can still read the room. The open map checks access on each request. Refresh to see updated controls.

- `show` returns the principal, owner flag, assigned roles, explicit grants and effective broker skills. Self-inspection uses the current agent. An owner inspecting another person sees skills available across that person's bound agents. Workflow-only users have no direct skills.
- `grant` requires a skill assigned by the owner's own roles, available to the owner's active agent and available to at least one of the recipient's bound agents. Owners cannot grant themselves skills, transfer an exception, delegate to workflow-only users or add a duplicate of a role permission. Product ownership is a separate reviewed binding.
- `revoke` removes only a direct grant. An owner can revoke an exception even while a directive blocks the skill. To remove role access, update the assignment and review the registry again. Repeating a successful grant or revoke returns `changed` set to `false`.
- Directives, agent assignments, workflow gates, provider approvals, per-prompt consent and reference permissions still apply. The master retains its full registry for planning. Each delegated step requires a skill available to the signed-in principal and the assigned agent. A changed role scope stops a running workflow at the next protected step and fences model release.
- The CLI alone manages exceptions. MCP discovery and calls, chat tool selection, model offers, workflows and the map use the same restricted broker. The audit permission stays separate. Access operations record the authenticated actor and outcome without using user IDs or tool names as telemetry labels.

## Invite a teammate to a role

Use an invitation when a teammate should review a product role before accepting it. Both people need an approved principal and an assigned agent in the same product. In the [Dispatch example](../examples/access/dispatch.roles.json), the teammate already has `viewer`. The owner can offer `editor` to add room editing and map comments.

1. The owner uses the teammate's verified `whoami` digest. Save the returned `id` for withdrawal.

   ```sh
   hashish access invite sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb editor
   ```

2. The teammate signs in, runs `hashish access show` and checks the owner, role and `expiresMs` in `invitations`. Substitute the pending ID in the next command. No email, link or shared credential is needed.

   ```sh
   hashish access accept <id>
   hashish access show
   hashish skills
   ```

3. The role now appears in `invitedRoles`. The map checks the new permissions on its next request. A product owner can withdraw the offer before acceptance or remove the resulting role afterward. Use the original recipient and ID.

   ```sh
   hashish access withdraw sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb <id>
   ```

Each offer is valid once, for seven days. The last valid instant is one millisecond before the deadline. The accepted role remains in effect after that deadline. Withdrawing it preserves the account, static `roles`, separate `grants` and any other role that supplies a permission. Use `access revoke` for a direct skill grant.

Only the signed-in recipient can accept. The ID selects a record within the product and approved policy. It carries no authority. Both issuing and accepting require a listed owner whose static roles and original agent allow every skill, and a direct recipient with an eligible agent for each skill. Empty roles, duplicate offers, self-invitations and workflow-only recipients are refused. Owners cannot pass on invited permissions. Directives and all other broker checks still apply.

This CLI flow covers named accounts and product roles. It does not create guest identities, send email, expose anonymous join links or limit a role to a single room. Review the product scope before issuing an offer.

## Share a role with a Radius group

After [synchronizing an organization](authentication.md#enroll-radius-identities), find the group digest in `hashish access radius-show north`. An owner can grant an approved role to that group. Use the actual organization, group digest and role in place of these examples.

```sh
hashish access radius-grant north <group-digest> viewer
hashish access radius-show north
hashish access show <principal-digest>
hashish access radius-revoke north <group-digest> viewer
```

- The owner must hold every skill in the role through their own static assignments and active agent. Group access cannot be delegated. Workflow-only principals and owners receive no extra permissions from a group.
- The broker checks current membership, the original owner's authority, the recipient's approved agents and the product policy on every call. `access show` lists effective `groupRoles` separately from static roles, direct exceptions and invitations. Existing tool approvals, reference restrictions and consent still apply.
- A failed directory refresh suspends group access. A valid people list can still update names. Only a complete group response can remove a deleted group's assignments. An empty or departed membership loses access without deleting the group grant. An owner can revoke an assignment during a suspension. A later refresh cannot recreate a revoked grant.
- Each verified snapshot expires after six minutes, including when the watcher stops. A backward clock reading before verification is invalid. A disconnect fences outstanding requests. Reconnect by starting a new sync or watcher. Distinct organizations have separate group identifiers and independent grants.
- The private `.hashstack/radius-roster.sqlite` stores display names, identity digests, membership and grant records under the product and approval digest. Protect it like the owner grant store. Keep the directory out of prompts, shared exports and public repositories. Disconnect an organization before decommissioning it. Direct grants and product roles have independent lifetimes.

The two responses each have the OAuth transport limit of 256 KiB. One source supports up to 2,048 members, 1,024 groups, 8,192 membership entries and 128 role assignments.

## Model access

For [model tool discovery](vroom/tool-search.md), give the user access to the approved model, the room operations and only the catalog aliases they need. The agent and the user must both have access. In **Ask model**, the user reviews the available tools and can permit search for one prompt. Search only returns matching declarations. Reading a catalog record requires a separate call. The worker checks current permissions again before each step.

[Include saved catalog tools](vroom/tool-search.md#use-saved-tools-with-search) lets the user offer eligible saved aliases alongside search for one prompt. The list contains only saved catalog reads currently available to both the user and the agent. Revoking a grant can remove an alias from the offer while leaving its stored preference intact. If the approved offer changes, a held prompt cannot run with the old approval.

[Saving matches](vroom/tool-search.md#save-matches-for-later) records a preference for the signed-in person and agent on this branch. Only the user can opt in for a prompt. Saving a name grants no access. Later prompts need fresh approval to share tool descriptions and separate approval to run catalog reads.

Withdrawing an exception removes that skill from the next review if the user has no other access to it. A saved name stays dormant until access returns or the user clears the selection. If the eligible list changes after review, the worker declines the old request. Refresh the map to review the updated list. Removing access cannot recall earlier results already delivered to a model or quoted in shared replies.

## Storage and rollout

Existing registries without `roles` keep their agent-based permissions. Ownership and per-person role lists require a role registry. Upgrade launchers and review all assignments together. To disable delegation, omit `owners`. Role and owner changes alter the policy digest.

The launcher keeps up to 128 active grants per recipient, product and approval digest in `.hashstack/owner-grants.sqlite`. Each change atomically saves a new revision, the acting owner, time, recipient, skill and resulting selection. The shared map and transcript never carry that history. OAuth credentials remain in the system keystore.

The private `.hashstack/role-invitations.sqlite` store keeps up to 128 pending and accepted invitations per recipient, product and policy. Accepting the offer and activating the role use one transaction. Withdrawal records the acting owner. Expired and withdrawn offers disappear from the list. Preserve this database alongside the grant store when migrating the product. A restored database can restore older access decisions.

Use one trusted product service and store for participating sessions. A Git checkout on another machine does not synchronize local grants. Separate approved policies on the same host have separate grants. Restoring an earlier policy and approving its exact digest can restore its unrevoked exceptions. Revoke obsolete grants before rollback. The local OS account, product root, database and backups are trusted. Anyone able to replace those files can change access. On Unix use an owner-controlled product root and private database files.

A [native Vroom relay](vroom/bridge.md#connect-the-relay) reports current readers to the authorized gateway. Refresh its roster on every role change so a removed reader loses existing channels as well as new connections.
