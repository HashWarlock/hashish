# Bundled plugin replay index

The [acceptance check](acceptance.md#06-plugin-lifecycle-and-toolkit) covers each plugin’s actions, permission failures and recovery. It remains open. A linked generator exercises selected source functions. Full plugin behavior still needs a separate replay for each plugin. Shared packages and indirect coverage are excluded from the direct comparison count.

The pinned checkout contains 1,050 test files across 44 plugins. 41 plugins have direct source comparisons and 3 have none. The counts describe files and links. See [comparisons](comparisons.md) for the V implementations and test cases.

The [inventory check](../../scripts/vroom-inventory.mjs) validates the plugin names, upstream test counts and source references. Rebuild this page with `node scripts/vroom-inventory.mjs ../pi --write`.

## Direct comparisons still needed

`pi.docs`, `pi.shell-env`, `pi.vcs`.

## Pinned sources

| Plugin | Pi test files | Direct comparison generators |
| --- | ---: | --- |
| [pi.agent-to-agent](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/agent-to-agent) | 12 | [Agent messaging and reply permissions](../../scripts/vroom-agent-mail-conformance.mjs) |
| [pi.auth](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/auth) | 12 | [OAuth callback delivery](../../scripts/vroom-oauth-returns-conformance.mjs) |
| [pi.backup](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/backup) | 31 | [Workspace backup](../../scripts/vroom-backup-conformance.mjs) |
| [pi.canvas](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/canvas) | 16 | [Board camera and shape selection](../../scripts/vroom-board-conformance.mjs) |
| [pi.chrome](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/chrome) | 69 | [application translations](../../scripts/vroom-application-translations-conformance.mjs), [personal preferences](../../scripts/vroom-personal-preferences-conformance.mjs) |
| [pi.coding](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/coding) | 67 | [Coding projects](../../scripts/vroom-coding-conformance.mjs) |
| [pi.commands](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/commands) | 10 | [Command shortcuts](../../scripts/vroom-shortcut-conformance.mjs) |
| [pi.context](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/context) | 8 | [Conversation quotes](../../scripts/vroom-history-quotes-conformance.mjs) |
| [pi.control](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control) | 14 | [Plugin status and apply preview](../../scripts/vroom-plugin-control-conformance.mjs) |
| [pi.debug](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/debug) | 6 | [Widget bridge and session diagnostics](../../scripts/vroom-widget-debug-conformance.mjs) |
| [pi.docs](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/docs) | 8 | — |
| [pi.environments](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/environments) | 15 | [Execution environments](../../scripts/vroom-environment-conformance.mjs) |
| [pi.files](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/files) | 43 | [file mentions](../../scripts/vroom-mention-conformance.mjs), [workspace files](../../scripts/vroom-workspace-files-conformance.mjs), [file expansion](../../scripts/vroom-file-expansion-conformance.mjs) |
| [pi.git](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/git) | 4 | [Git review](../../scripts/vroom-git-conformance.mjs) |
| [pi.harness](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/harness) | 39 | [Widget bridge and session diagnostics](../../scripts/vroom-widget-debug-conformance.mjs), [session search](../../scripts/vroom-search-host-conformance.mjs), [provider settings](../../scripts/vroom-provider-settings-conformance.mjs), [Conversation quotes](../../scripts/vroom-history-quotes-conformance.mjs), [Plugin interface tests](../../scripts/vroom-interface-kits-conformance.mjs), [Agent tool switches](../../scripts/vroom-tool-switches-conformance.mjs), [Delegated conversations](../../scripts/vroom-subagents-conformance.mjs) |
| [pi.home](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/home) | 15 | [Home and owner onboarding](../../scripts/vroom-home-conformance.mjs) |
| [pi.host-bridge](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/host-bridge) | 19 | [host bridge](../../scripts/vroom-host-bridge-conformance.mjs) |
| [pi.html-widgets](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/html-widgets) | 10 | [Widget bridge and session diagnostics](../../scripts/vroom-widget-debug-conformance.mjs) |
| [pi.layout](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/layout) | 10 | [Grouped dashboard panes](../../scripts/vroom-pane-tree-conformance.mjs) |
| [pi.markdown-documents](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/markdown-documents) | 11 | [review drafts](../../scripts/vroom-review-drafts-conformance.mjs), [document](../../scripts/vroom-document-conformance.mjs), [live reviews](../../scripts/vroom-review-host-conformance.mjs), [workspace files](../../scripts/vroom-workspace-files-conformance.mjs) |
| [pi.mcp](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/mcp) | 35 | [MCP catalog](../../scripts/vroom-mcp-catalog-conformance.mjs) |
| [pi.mentions](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/mentions) | 13 | [file mentions](../../scripts/vroom-mention-conformance.mjs), [workspace files](../../scripts/vroom-workspace-files-conformance.mjs) |
| [pi.model-tools](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/model-tools) | 4 | [Agent tool switches](../../scripts/vroom-tool-switches-conformance.mjs) |
| [pi.onboarding](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/onboarding) | 8 | [Home and owner onboarding](../../scripts/vroom-home-conformance.mjs) |
| [pi.ports](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/ports) | 10 | [Private forwards](../../scripts/vroom-private-ports-conformance.mjs) |
| [pi.preferences](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/preferences) | 2 | [personal preferences](../../scripts/vroom-personal-preferences-conformance.mjs) |
| [pi.prompt](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/prompt) | 40 | [Prompt templates and skill files](../../scripts/vroom-prompt-files-conformance.mjs) |
| [pi.providers](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/providers) | 65 | [model policy and cache](../../scripts/vroom-model-policy-conformance.mjs), [provider settings](../../scripts/vroom-provider-settings-conformance.mjs), [Plugin interface tests](../../scripts/vroom-interface-kits-conformance.mjs) |
| [pi.public-address](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/public-address) | 6 | [Public address routing](../../scripts/vroom-public-address-conformance.mjs) |
| [pi.radius](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/radius) | 49 | [Radius directory](../../scripts/vroom-roster-conformance.mjs), [relay](../../scripts/vroom-relay-conformance.mjs) |
| [pi.runner](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/runner) | 3 | [Local runner recovery](../../scripts/vroom-runner-conformance.mjs) |
| [pi.search](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/search) | 9 | [session search](../../scripts/vroom-search-host-conformance.mjs), [search](../../scripts/vroom-search-conformance.mjs) |
| [pi.secrets](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/secrets) | 22 | [Plugin interface tests](../../scripts/vroom-interface-kits-conformance.mjs) |
| [pi.sessions](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sessions) | 58 | [compact command](../../scripts/vroom-compact-command-conformance.mjs), [marks](../../scripts/vroom-marks-conformance.mjs), [page](../../scripts/vroom-page-conformance.mjs), [model policy and cache](../../scripts/vroom-model-policy-conformance.mjs), [Live agent settings](../../scripts/vroom-agent-follow-conformance.mjs), [Prompt templates and skill files](../../scripts/vroom-prompt-files-conformance.mjs) |
| [pi.shell-env](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/shell-env) | 5 | — |
| [pi.sign-in](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/sign-in) | 17 | [Device pairing](../../scripts/vroom-device-link-conformance.mjs) |
| [pi.ssh](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/ssh) | 19 | [SSH host keys](../../scripts/vroom-ssh-hosts-conformance.mjs) |
| [pi.subagents](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/subagents) | 15 | [Delegated conversations](../../scripts/vroom-subagents-conformance.mjs) |
| [pi.terminals](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/terminals) | 41 | [terminal recovery](../../scripts/vroom-terminal-recovery-conformance.mjs), [terminal stream](../../scripts/vroom-terminal-stream-conformance.mjs), [navigation](../../scripts/vroom-navigation-conformance.mjs) |
| [pi.things](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/things) | 93 | [Things fixtures and sharing](../../scripts/vroom-thing-testing-conformance.mjs) |
| [pi.tools](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/tools) | 16 | [Agent tool switches](../../scripts/vroom-tool-switches-conformance.mjs) |
| [pi.transcript](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/transcript) | 88 | [compact command](../../scripts/vroom-compact-command-conformance.mjs), [inline prompts](../../scripts/vroom-prompt-conformance.mjs), [scroll](../../scripts/vroom-scroll-conformance.mjs), [personal preferences](../../scripts/vroom-personal-preferences-conformance.mjs), [live transcript steps](../../scripts/vroom-live-steps-conformance.mjs) |
| [pi.translations](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations) | 3 | [application translations](../../scripts/vroom-application-translations-conformance.mjs), [catalog-freshness](../../scripts/vroom-catalog-freshness-conformance.mjs) |
| [pi.vcs](https://github.com/earendil-works/pi/tree/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/vcs) | 10 | — |
