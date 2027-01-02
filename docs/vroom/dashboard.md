# Vroom dashboard

After [signing in and launching Vroom](README.md#launch-from-a-product), select **Dashboard** at the top of My Map. New dashboards start in **Panes**. To stack more than one tile in a pane, choose [**Tabs**](#grouped-tabs). Each window shows authorized product records, room details or metrics. Select a title bar and press **H** to split right or **V** to split down. Choose a tile in the library. Drag a divider to resize or drop one window on another to swap them. **Details** opens counts, record links or the underlying room.

The chat bar sits between the upper and lower panes and moves with the main divider. Use the speech bubble to show recent commands and Escape to dismiss them. In a single row, zoom or **Grid**, the bar sits below the tiles. Existing saved Grid layouts reopen in Grid. Choose **Panes** to switch. Grid supports **Small**, **Wide** and **Large** cards. **Reset layout** restores the default panes and keeps the theme.

## Mobile panels

At widths up to 700 CSS pixels, the dashboard shows one panel above the chat bar. Chat is the only control surface. Swipe left for the next panel and right for the previous one. Vertical movement scrolls the records. The first and last panels wrap. Changing panels keeps your draft and leaves saved desktop splits intact.

| In chat | Result |
| --- | --- |
| `next` or `previous` | Show the neighboring panel |
| `panels` | List the saved panels and their numbers |
| `/3` or `panel 3` | Jump to the third saved panel. Numbers follow the current layout, up to 48 panels |
| `select Dispatch Components` | Select a panel by product and name |
| `summary` or `details` | Read the current panel in chat |
| `open` | Open the selected room, metric or product with your current permissions |
| `/compact` or `/compact release decisions` | Open [context review](summaries.md#review-from-chat) in the selected idle Vroom. The optional focus stays out of the chat log. |
| `/model` | List approved models for the selected Vroom and review its shared default |
| `add tile` or `add Billing` | List available tiles or add one to the saved layout |
| `theme midnight` | Save a theme change |
| `map` | Return to the product map |
| `help` | Show shortcuts and commands |

The sample dashboard also accepts `initial`, `ready` and `matrix` to switch sample runs or open the service matrix. In the signed-in dashboard the microphone still requires explicit confirmation. The microphone asks for permission inside chat. **Listen once** starts recognition. **Cancel**, closing chat or switching panels dismisses the request. A transcript stays in the input until you send it. The downloadable offline demo uses text input.

With a keyboard, **Alt + 1** through **Alt + 9** jump directly to a saved panel, including while editing a draft. A number outside the layout leaves the current panel in place. Use **Left** or **Right** to switch panels and **/** to focus chat. While editing, **Alt + Left** and **Alt + Right** switch panels and plain arrows move the caret. **?** opens help outside the editor. **Esc** closes chat and returns focus to the panel. **Alt + V** controls voice input where supported.

The [V mobile module](../../cmd/vroom_canvas/mobile.v) checks gesture direction and distance, resolves panel position and routes keyboard and chat commands. Only numeric values cross into the WebAssembly module. The browser handles touch events, viewport changes, focus and rendering.

## Try it

1. Choose **Add tile** and search for a product, a room or a measure such as Components. Select an existing tile or add a new one.
2. Press **/** and enter `summary`. The chat displays the current tile's authorized data. If two products have a tile with the same name, include the product name or use the tile library.
3. Enter `split right`, `split down`, `resize left`, `balance`, `zoom` or `theme midnight`. Try `undo` to reverse one change. The touch arrows select a neighbor. Toggle **Move tile** to swap windows or **Resize** to shift a divider.
4. Press **Alt + V** or the microphone button. Choose **Listen once**, speak one command and review the text. Edit it before pressing Enter. Press Alt + V again to cancel listening.

The chat recognizes a limited set of commands and tile questions locally. Type `help` for examples. The command log lives in the open dashboard and clears when the data changes. It never posts messages to a room, invokes a model, deploys services or approves a release. To talk with teammates, select a room tile and choose **Details → Open Vroom**.

Speech recognition needs a supported browser, a secure context and microphone access. A browser can send audio to its speech recognition provider. Avoid speaking sensitive information. Hashish stores no audio or command transcripts. Keyboard, touch and typed commands work without microphone access.

## Choose a Vroom provider

On a signed-in dashboard, swipe to a Vroom panel or select its tile. Choose an individual room such as **Weekend handoffs**. If necessary, type `add Weekend handoffs` to place the panel on your dashboard.

1. Type `/model` to see the current default and a numbered list of approved choices for the selected product. A worker that offers several models has a row for each, such as `review_choice / qwen3:0.6b` and `review_choice / qwen3:1.7b`.
2. To narrow the list, type `/model find` and a provider or model ID. For example, `/model find review/1.7b` searches both terms. Numbers refer to the latest list. Type `/model` again to restore all approved choices.
3. Type `model 2` to propose the second choice. Check the product, room, revision, provider and model ID in the reply. For a model with thinking options, add a level as in `model 2 medium`. Review both the requested and effective level. Type `model cancel` to discard the proposal.
4. Type `model confirm` to save the choice for everyone using this Vroom. On a phone, type `open` to leave the dashboard. In the room, choose **Ask model** to review the preselected choice and optionally [preview saved files](files.md#attach-files-to-a-prompt). No prompt is sent until you submit it.
5. To remove the preference, type `model`, `model clear`, then `model confirm`. You can omit the leading slash on all these commands.

The [V picker](quality.md#model-picker) ranks names and IDs on the server. Search ignores case and accents. The selected account and ID keep their exact spelling. A new search clears a pending change. No match, an unknown result or a duplicate cannot fall back to an old selection. The room revision and provider approval are checked again on save. Searches do not contact the provider.

Supported requests are `off`, `minimal`, `low`, `medium`, `high`, `xhigh` and `max`. The first selection starts at `medium` if you omit the level. A later selection can keep the requested level while the new model runs at another level. The [V decision](../../hashish/internal/contracts/thinking.v) picks the next available level at or above your request. If none is available it uses the highest level offered. For example, requesting `medium` on a model offering only `off` and `high` selects `high`. Check the effective value even when requesting `off`. Use **Thinking level** in **Ask model** to change one prompt without changing the room default. Workers without a level list keep their existing controls.

Numbers refer to the displayed list. Switching panels, sending an unrelated command, closing chat or refreshing the list cancels a proposal. After a conflict or missing reply, type `model` again to check what was saved. Each voice command still requires you to review the text and submit it.

New prompts use the selected default if it is available to you. A withdrawn choice requires a manual selection. Existing drafts keep their own choice and follow-ups keep the parent task’s provider, model ID and both thinking levels. Without a saved choice, **Ask model** can suggest an approved model. Review the selection before sending a prompt.

The [session module](../../cmd/vroom_session/choices.v) resolves the prompt selection and confirmation in V. The dashboard stores only personal layout data. Shared settings follow the [Vroom’s revision and product permissions](../durable.md#shared-model-provider).

## Model defaults and prompt cache

Vroom uses your shared room preference first, then the product default. If neither is set, it suggests the first named model of the last eligible provider in the alphabetically sorted skill list. This gives Pi’s nearest-provider rule a stable order. Workers without model IDs keep the existing single-choice behavior. A missing or withdrawn preference appears as **Unavailable**. Choose a replacement explicitly.

Opening the picker leaves the room revision unchanged and sends no prompt. The CLI returns the suggestion separately in `suggestedModel`, with `suggestionSource` set to `policy` or `catalog`. Each read checks the signed-in actor’s access. Existing drafts and follow-ups retain their own settings.

To set a product default, add this fragment to the top level of `harness.json`, then review and approve the policy change.

```json
{
  "sessionDefaults": {
    "model": {
      "provider": "review_choice",
      "model": "qwen3:1.7b",
      "thinking": "medium"
    }
  }
}
```

Use `"model": null` to return to automatic selection. A product can also resolve a Pi provider reference by setting `"provider": {"thing": "pi.providers.local:dispatch"}` inside the model and `"providerKeys": {"pi.providers.local:dispatch": "review_choice"}` alongside `model`. A key can only select an approved skill. Store credentials in the system keystore.

### Set the cache lifetime

Opt in only after building a worker that accepts the [typed cache field](../../test/integration/model_policy_worker/main.v). Add this fragment to that worker’s extension declaration. Both IDs must be in its `modelIds` list.

```json
{
  "promptCache": {
    "retention": "long",
    "warm": false,
    "definitions": {
      "qwen3:0.6b": {"short": 300},
      "qwen3:1.7b": {"short": 300, "long": 3600}
    }
  }
}
```

Durations are integer seconds from 1 to 2,147,483,647. Here only the second model advertises a long lifetime. An unknown definition leaves the model selectable without a lifetime. A new approved snapshot replaces the old definitions. `promptCaches` lists distinct tiers per authorized provider and gives effective times in milliseconds. The picker shows seconds. A declared lifetime does not guarantee a cache hit.

An empty `promptCache` opts into short retention and permits warming. The refresh hint uses 90% of the lifetime with at least ten seconds left. The dashboard makes no background requests. A provider host can opt into the [V cache worker](#schedule-a-cache-refresh). Omit `promptCache` entirely for existing workers. The host validates the caller’s original input, then supplies `input.promptCache` with `retention` and `warm` to the opted-in worker. Keep those fields out of the caller’s input schema. Direct calls and summaries use `none` and `false`. Polls receive no cache options.

### Schedule a cache refresh

The [offline example](../../examples/vroom/cache-warming/main.v) shows the host integration. Run `.tools/v/v -cc gcc run examples/vroom/cache-warming`. It uses a simulated clock and no account.

1. Keep one `hashish.vroom_cache_worker()` per authorized conversation. Serialize events on its session loop. Use one monotonic millisecond clock. Call `interrupt` before a foreground request or compaction.
2. Call `sent` with the actual send time, canonical message strings, client session and selected cache tier. Pass its single-use receipt to `answer` with the stop reason and provider-reported input, read and write counts. Use the approved provider definition for the tier and prices. Prices are millionths of a US dollar per million tokens.
3. If `status().active`, schedule `tick` at `wake_at`. Read current permissions, live state and context from the session. Keep the new deadline armed while credentials resolve. The provider adapter retrieves credentials from the system keystore. Use opaque, non-secret identifiers for the harness, revision and destination. Keep keys, headers and signed addresses out of this worker.
4. Immediately before sending, call `authorize` with a fresh snapshot. Send only a returned dispatch, through that same provider binding. The request repeats just the original prefix with one output token, no retry and continuation disabled. Honor `cancelled()` during I/O. Call `failed` if no provider response arrived. Otherwise call `reply` and charge the response’s usage to the original session only when it returns true.
5. Reschedule after each transition. Call `run_ended` on the owner event and `reconcile` on grant or provider changes. Call `close` on logout, replacement or shutdown. No timers, credentials or prompts are restored at restart.

See the [provider replay and limits](quality.md#provider-transcript-and-coding-replays).

## Find tools in chat

On a Vroom panel with generation and context access, type `/tools find timings`. Check the product and room, then type `tools confirm` or `tools cancel`. Type `/tools` to see your selection. To start over, type `tools clear` and confirm. Changing panels, closing chat or sending another command cancels a pending change.

To use this information in one prompt, type `open` on mobile and choose **Ask model**. Select **Include selected tools for this prompt** and review the names. Your approved worker gets the [tool descriptions and input schemas](tool-search.md). It can describe inputs and suggest a next step. With a [read-enabled model](tool-search.md#allow-one-catalog-read), you can also allow one catalog read. On providers approved for [sequential reads](tool-search.md#allow-sequential-catalog-reads), check **Allow catalog reads for this prompt** and choose a maximum of one to four. Check the eligible names. The host rechecks your approval and the current catalog before sending a result. Leaving the read option off keeps the request limited to tool descriptions.

For [model tool discovery](tool-search.md#let-the-model-find-a-tool), leave **Include selected tools for this prompt** unchecked. Choose **Review available tools** and review the complete list. Check **Allow tool search for this prompt** and set **Maximum tool calls**. Each search or catalog read uses one call.

The model starts with the search tool alone by default. To offer [saved tools alongside search](tool-search.md#use-saved-tools-with-search), review the names under **Include saved catalog tools** and check the box. Those aliases are available immediately. This choice appears only when your branch has eligible catalog tools.

To keep new names as they load, check **[Save matches to my tools](tool-search.md#save-matches-for-later)**. This choice is independent of sharing saved tools. Changing the limit clears both choices. Type `/tools` to review your private selection for this branch and agent. Each new prompt starts with discovery, saving and tool access off.

## Choose a theme

Select the palette beside the saved indicator, or press **T** with a pane focused to cycle the five choices. **Paper**, **Midnight** and **Grove** stay fixed. Choose **System** to use Paper in light mode or **System · Grove** to use Grove. Both follow the device to Midnight in dark mode. Try `theme system` or `theme system grove` in the command bar.

Vroom saves the preference. Changing device mode updates the colors in place without writing a layout, adding an undo step or disturbing a draft. **Undo** can restore the previous preference. The [theme comparison](themes.md) covers Chord’s selection rules.

## Transcript detail

Open a Vroom and choose **Detail** in the conversation header. The setting follows your sign-in across products on the same primary map host. Another open page picks it up on the next map refresh, normally within 20 seconds while visible. Use **Refresh** to check immediately.

| Level | What you see |
| --- | --- |
| Compact | Expand **Activity** to see live status and pending tools. Adjacent run starts and tool events fold into a step count. |
| Standard | See live status and pending tools alongside the preview. Groups of tool events start open. This is the default. |
| Grouped | Expand **Thinking status** separately from pending tools. Groups of tool events start closed. |
| Expanded | See each available status and tool event on its own row. |

Messages and answers stay visible at every level. Thinking status reports progress only. No setting reveals private reasoning, tool arguments or a different person's live preview. If another page saves first, Vroom reloads the current setting and keeps your unsent draft.

The host checks direct map and Vroom read access on the primary product. Each authorized account has a separate revision per key in `.hashstack/personal-preferences.sqlite`. Two independent primary directories have separate stores. A missing or unreadable setting leaves the transcript at Standard. A newer schema prevents an older writer from replacing the saved value.

Use the globe in the map header to change [browser language and appearance](translations.md#browser-language-and-appearance). [Dashboard themes](#choose-a-theme) and the [terminal language](terminal.md#pick-a-language) retain their own settings.

### Read status and recovery

The dashboard saves the newest final answer you see while the conversation is visible and focused. Reading an older page leaves newer answers unread. Each account has a [separate read position](README.md#room-status).

If the connection drops, Vroom remembers the highest answer shown in the current room and can save it after reconnecting. An unreadable private store displays “Read status unavailable.” You can continue reading the conversation.

When you lose read access, Vroom removes the transcript and drafts. While you remain on the page with access to the product, the tab keeps the signed-in viewer, product and room identifiers in memory. If access returns, the next background refresh can open a fresh transcript. Navigating away, using the page or changing accounts cancels this recovery. See the [reader checks](quality.md#transcript-reading).

## Shortcuts

Click a tile to give the dashboard keyboard focus. Text fields retain their normal editing keys. When a pane cannot move or resize, Vroom shows a brief explanation and announces it to screen readers. Metric names include the product in the details view and screen-reader labels.

| Action | Keys |
| --- | --- |
| Select the nearest tile in a direction | Arrow keys |
| Move the selection in that direction | Shift + arrow |
| Inspect the focused tile | Enter |
| Add or find a tile | A |
| Split right or down and choose another tile | H or V |
| Move the nearest divider on that axis by 5 percentage points | Ctrl + Alt + arrow |
| Move the divider by 10 percentage points | Ctrl + Alt + Shift + arrow |
| Balance panes | B |
| Zoom or restore the selected pane | Z |
| Scroll records inside the selected pane | Page Up, Page Down, Home or End |
| Cycle size in Grid | R |
| Cycle Paper, Midnight and Grove | T |
| Undo a layout change | Ctrl + Z or Command + Z |
| Focus chat | / |
| Start or stop voice input | Alt + V |
| Close a dialog or return from chat | Escape |
| Show shortcuts | ? |

Each pane is a single keyboard target. Page Up and Page Down move through the records while the title and column labels stay in view. Home and End go to the first and last records. Tab skips the list inside each pane.

Tab to a divider and use arrow keys for a 5-point step, Shift + arrow for 10, Home or End for the limits, and Enter to center it. Double-clicking the divider also centers it. Large pane trees scroll within the workspace. Minimum window sizes can limit movement on small screens.

### Personal dashboard shortcuts

On desktop, open **Keyboard shortcuts** and choose **Customize shortcuts**. Find a command and assign a letter or number. Select **Unassigned** to remove it. Keys in use show their current action. Your choices follow your account on the same map and leave the built-in shortcuts available.

For example, assign C to **Focus chat**. Focus a tile, press Ctrl+Shift+K on Linux or Windows or ⌘⇧K on macOS, then press C within one second. Escape cancels. Moving focus or starting composition clears the pending key. The prefix only applies to the focused tile. Mobile keeps chat and swipe navigation.

Vroom saves each edit against the revision you saw. If someone edits the same account in another tab, review the reloaded assignments before retrying. The editor shows 15 dashboard actions. It leaves other plugin commands and private arguments out of the response.

## Check a registered SSH host

The [native connector](../../hashish/internal/roomssh/connection.v) authenticates one approved machine and returns its public host fingerprint after a fixed readiness check. Call `hashish.connect_vroom_ssh(target, authorize, tools)!` for each connection or reconnect.

1. Load the principal, product, room, machine, DNS name or IPv4 address, port, account and two public keys from the trusted host registry. Use canonical OpenSSH public keys without comments. Keep the private identity in the system SSH agent. The V connector never accepts a password or private key.
2. Supply a trusted absolute path to OpenSSH and the host's agent socket on Unix. Windows uses the default OpenSSH agent. The authorization callback must look up that exact destination and both approved fingerprints independently, verify current membership and Work permission, and supply a grant generation and expiry. Never approve an unknown key by reflecting the request.
3. The connector uses a private temporary directory with only the public identity and pinned host key. It disables SSH configuration inheritance, password prompts, multiplexing, forwarding and automatic host key changes. A successful `echo vroom-ready` and a second approval are required. Failures discard all peer output and diagnostics.
4. A replacement key needs independent owner approval in the registry before a retry. Reconnect always rechecks both identities.

The [local integration fixture](../../test/integration/ssh-host.mjs) uses an isolated agent and a temporary server with forwarding disabled. The readiness check does not open an interactive terminal or provision a remote worker. See the [verification record](quality.md#ssh-host-authentication).

## Signed-in browser testing

The [V testing module](plugin-testing.md#drive-signed-in-browser-sessions) supports independent browser contexts, navigation, typed input, page errors and cleanup. The Chromium checks use synthetic credentials and a phone viewport. The [accessibility tests](../../test/integration/room-accessibility.mjs) follow real keyboard focus through room creation, invalid input, the message composer, a failed context request, retry and closing the preview. Chromium exposes named dialogs, the room heading, a live error message and only the active dialog controls. The composer reached **Build Vroom context** in seven Tab presses on both test viewports. A Linux desktop screen reader also passed the test below. Mobile screen reader verification remains open.

## Desktop screen reader

On Debian 13, Orca 48.1 with AT-SPI 2.56.2, eSpeak NG 1.52 and Chromium 156 announced the product, creation form, invalid title, composer, context failure, retry result and return focus. The [runner](../../test/integration/room-orca.sh) uses real desktop keyboard input in a private Xvfb session with its own home directory, session bus and speech service. Browser traffic stays inside the synthetic fixture. The runner checks 12 phrases in Orca’s speech output in order and discards the private debug logs at exit.

The first desktop run exposed a missed announcement. A transcript refresh could interrupt the polite error status. The [browser adapter](../../hashish/internal/canvas/vroom.js) now associates the error with **Build Vroom context** when it restores focus to that button in the same room. Orca said “Context changed. Try again.” Enter opened **Vroom context** and read the room title and “Bounded queue” evidence. Escape returned focus to the button with the error description removed.

Removing that description alone left the old error in the live status region. Some runs announced it again when the report closed. The browser now clears that report’s error on success and keeps any newer notice. The [browser test](../../test/integration/room-accessibility.mjs) checks the status and accessibility tree after the dialog closes, plus an unrelated message validation error. The desktop runner closes Orca’s buffered log before it checks the final speech output. Some desktop runs missed the initial product announcement. A complete isolated run captured all 12 phrases in order. The test still fails on any missing phrase or a repeated retry prompt after return.

Run this optional test on Linux with Playwright installed under `test/integration`, a local Chromium executable, Orca, Xvfb, xauth, xdotool, xfwm4, D-Bus, AT-SPI, Speech Dispatcher and its eSpeak NG module. The runner uses Debian’s module and configuration directories. Set `ORCA_MODULES` and `ORCA_CONFIGS` for other installation paths.

```sh
CHROMIUM_PATH=/usr/bin/chromium bash test/integration/room-orca.sh
```

## Mobile screen reader

With a coarse pointer, creating a Vroom moves browser focus to the composer. An invalid title returns focus to the title field. **Build Vroom context** supplies its own button as the return target because touch and assistive activation may leave focus elsewhere. A report failure refreshes the session before it shows any error. If the user, product or room changes, access is withdrawn or the context plugin is disabled, the previous report cannot announce its error or reclaim focus.

The [phone tests](../../test/integration/room-accessibility.mjs) run at 390 × 844. They exercise a browser tap and a click that leaves the prior control focused. Both routes check the title alert, one successful creation, the composer, a rejected context request, a retry, the evidence and return focus. Two additional tests change the account or withdraw the grant during recovery. All four cases passed in Chromium 156 and WebKit 26.5 on Linux. A fifth test checks that a newer message validation error survives a successful retry.

To replay the five cases, install the integration dependencies and Playwright browsers, then run these commands from the repository root. The regular Chromium suite already includes these cases.

~~~sh
npm ci --prefix test/integration
(cd test/integration && npx playwright install chromium webkit)
node --test --test-name-pattern='Phone Vroom recovery|A successful report' test/integration/canvas-ui.mjs
HASHISH_ROOM_WEBKIT=1 node --test --test-name-pattern='Phone Vroom recovery|A successful report' test/integration/canvas-ui.mjs
~~~

### Replay the failure on a phone

The [V reader fixture](../../test/integration/room_reader/main.v) serves the embedded canvas on loopback. It accepts one synthetic room named **Queue reliability** under **Dispatch**. The first valid context request fails with “Context changed. Try again.” Retrying returns “Bounded queue”. The fixture has no access to a live product, provider or user account. The test session stays in memory for up to 15 minutes. Stop and restart for a fresh case.

~~~sh
v -cc gcc run test/integration/room_reader
~~~

Use the launch link in a private browser tab. On a test phone, forward the same port on the phone’s loopback interface to the test host’s loopback port through a trusted local connection. For an authorized Android device on USB, replace PORT with the printed port number in both arguments to `adb reverse tcp:PORT tcp:PORT`. Remove that mapping afterwards with `adb reverse --remove tcp:PORT`. On iOS use an approved local SSH port forward with the same bind and destination. Keep the link and its fragment private. Do not expose a public listener.

The [automated replay](../../test/integration/room-reader.mjs) runs against this V executable. It rejects a different product, stale revision, unknown room, archive and model request before checking recovery. It passed in Chromium and WebKit on Linux.

~~~sh
mkdir -p bin
v -cc gcc -o bin/room-reader test/integration/room_reader
node test/integration/room-reader.mjs
HASHISH_ROOM_WEBKIT=1 node test/integration/room-reader.mjs
~~~

[Check 16.02](acceptance.md) still needs observations from VoiceOver on iPhone and TalkBack on Android. A browser test can check DOM focus but cannot tell us what the phone announced or where the screen reader cursor moved. Use the synthetic fixture above. For each run, record the device, OS, browser and reader versions, the gestures used, the spoken words and the focus target at each step. Omit session links and credentials.

| Step | What to confirm on the phone |
| --- | --- |
| Select a product and activate **New Vroom** | The reader identifies the product, creation dialog and title field. |
| Submit three spaces | It reads the title error. The title field is ready for a correction. |
| Enter **Queue reliability** and create the room | It reaches **Vroom message** in the new room. |
| Activate **Build Vroom context** with a failed first request | It announces the failure. A retry is possible without searching for the button. |
| Retry and review the result | It identifies the context dialog, room title and product evidence. |
| Activate **Close dialog** | It returns to **Build Vroom context** without repeating the previous error. |

## Private port previews

A signed-in host can mount a private text preview with [`hashish.new_vroom_ports`](../../hashish/api.v). Supply one owner, product, room and machine, a fixed list of at most 64 loopback ports, and a callback that checks active membership and approval for that exact service. Advance the grant generation on any change of ownership or service. Keep the port list under the control of the host.

- Call `open(owner, port, name)` and show the returned relative route to the owner. Opening the port again with the same active grant updates the label. Pass `none` to retain its name.
- Mount `handle(actor, method, path)` behind authentication and the host's origin checks. Obtain the actor from the authenticated session. Never take a principal from the query or the request body. Only the signed-in owner can read the route.
- Use `list(owner)` for the current list. `close(owner, id)` removes the route. Call `shutdown()` on sign-out. A response in progress must pass the same route and approval checks again before release.

The reader sends a fixed HTTP `GET /` to 127.0.0.1. It accepts UTF-8 replies with status 200, an explicit length and at most 256 KiB. The size limit for headers is 8 KiB. It discards upstream headers and serves inert text under a sandbox policy. All rejections return the same 404. The [host example](../../hashish/ports_test.v) and [live test](../../hashish/internal/roomports/forwards_test.v) cover this SDK path. Public sharing, interactive web apps, agent tools and a dashboard settings panel remain separate work.

## Rex and mobile

[Rex](https://www.superlogical.com/rex/docs/what-is-rex) keeps terminal sessions on its server. Its [iOS pane actions](https://www.superlogical.com/rex/docs/reference/ios-actions) and [keyboard shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts) informed the split, resize, zoom and balance controls. Vroom renders a browser dashboard. Rex on iPhone or iPad can operate the **CLI** in a terminal on a trusted host.

1. Use a trusted Rex server with an existing [SSH connection](https://www.superlogical.com/rex/docs/linux/remote-access). The host needs Hashish, the product directory, an unlocked system keystore and an authorized signed-in user.
2. In a shell on that host, run `HASHISH_REX_STATUS=1 hashish vroom files <room-id>`. The optional [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status) reports `working` and then `done` or `error` via OSC 7501 on terminal stderr. The only other field is `app=vroom`. Redirection, a dumb terminal or leaving the variable unset disables the records.
3. Keep room text, credentials and loopback URLs out of shared terminal sessions. Scrollback can persist. Enabling status opens no port and grants no access. For touch controls use the dashboard in a browser.

## What persists

The native V host stores one personal layout per signed-in user and set of products in `.hashstack/dashboard.sqlite` in the primary product directory. It stores a scope digest, revision, theme and up to 48 unique tile IDs with sizes. Panes also store each tile’s path through a complete binary tree with at most 12 levels. Splits run from 10% through 90% in 5-point steps. Zoom, input drafts and chat history are temporary. Saving personal preferences does not change the shared product map. A stale revision triggers a reload so an older tab cannot silently overwrite the newer layout.

Each request checks every product through its own policy. Room tiles require `vroom.read` and case counts require `case.get`. Archived rooms and inaccessible tiles are hidden. They can return when access is restored unless the filtered layout has been saved in the meantime. Product, room and metric values come from refreshed map data. A saved tile grants no access to a source. Map dashboard operations appear in the normal authenticated trace.

The [two-product demo](../../products/README.md#board-storage-and-access) has a separate set of sample tiles. Try `why is Billing blocked?`, `add Billing` and **After fixes**. Layouts are personal there too. Only the service matrix's review marks and row order are shared. Native Vroom messages and credentials stay out of the demo.

## Grouped tabs

Open **Dashboard → Tabs** on a signed-in map or type `tabs` in chat. Every product on the map must allow the Layout plugin. The first visit puts the visible tiles in a single group. **Add tile** places a new tab in the selected group. Drag a tab near an edge to split, to the middle to merge, or before another tab to reorder. An inactive tab can be dragged. Dropping outside cancels.

Press **Ctrl + `;`** (**⌘ + `;`** on a Mac), release, then use one of these keys within two seconds. **Esc** cancels the prefix.

| Key | Result |
| --- | --- |
| Arrow | Focus the adjacent group and leave zoom if needed |
| Shift + arrow | Move the current tab to the adjacent group |
| `\` or `-` | Split right or down when the group has at least two tabs |
| `[` or `]` | Previous or next tab, wrapping at the ends |
| `1` through `9` | Switch to a numbered tab in the group |
| `Z` or `W` | Toggle zoom or close the current tab |

When a tab label has focus, use Left, Right, Home or End without a prefix. Use **Tab actions** for previews and for closing several tabs. Double-click the preview to keep it. The dashboard keeps at least one visible tab. On a divider, use the arrows to resize by five percentage points of the parent split, Shift with an arrow for ten, Home or End for the limits, and Enter for equal shares. On phones, switch with chat, swipes or keyboard shortcuts. Changing the mobile selection leaves the desktop layout intact.

The browser remembers only the mode in session storage. The V host loads the current user's authorized tree. A stale edit or lost reply triggers a read. Review the result before trying again. An unavailable plugin removes the grouped view and blocks reads and edits. Restoring access lets you reopen the saved tabs. **Grid** and **Panes** share a separate base layout. The theme applies across modes.

## Grouped panes in the map API

The grouped tree and the base layout have independent revisions in the primary product’s private `.hashstack/dashboard.sqlite`. A grouped layout belongs to one authenticated user and one set of products.

Send each example as a separate JSON body to the authenticated map endpoint (`POST /api`). This example assumes a new layout and access to the billing product. Read the current revision first, then use the revision returned by each save.

```json
{"tool":"dashboard.read","args":{"view":"panes"}}
```

```json
{"tool":"dashboard.save","args":{"view":"panes","revision":0,"edit":{"kind":"open","pane":"product:billing"}}}
```

```json
{"tool":"dashboard.save","args":{"view":"panes","revision":1,"edit":{"kind":"open","pane":"metric:billing:tools","anchor":"product:billing"}}}
```

The second save opens the tools metric to the right of the product. Responses include `revision`, `tree`, `focus`, `replaced`, `neighbours` and `dividers`. Each divider identifies the first group in each adjacent subtree, its bounds and whether it can move. Use the returned `paneGroup` IDs to identify groups. Each neighbour entry maps a direction to the active tab in the adjacent group with the longest shared edge. A corner alone does not count. On `Dashboard revision conflict`, reread the tree before deciding whether the edit still applies.

| Edit kind | Fields besides `kind` | Effect |
| --- | --- | --- |
| `seed` | `tabs` | Start at revision zero with an ordered list of distinct, authorized IDs |
| `tab` | `pane`, `paneGroup` | Append a new tile or focus its existing location |
| `focus` | `pane` | Activate the tab and end zoom if the focus leaves its group |
| `open` | `pane`, optional `anchor` | Activate an existing tab or open a new one outside the anchor’s group |
| `activate` | `pane` | Select a tab |
| `pending` | `pane`, `paneGroup` | Preview a tab, replacing a previous preview in that group |
| `mark`, `keep` | `pane` | Mark an existing tab as a preview or keep it open |
| `replace` | `pane`, `next` | Substitute another tile in the same position |
| `move` | `pane`, `paneGroup`, `before` | Move to the group before a tab or use `null` to append |
| `split` | `pane`, `paneGroup`, `edge` | Split at `left`, `right`, `top` or `bottom` |
| `resize` | `direction`, `first`, `second`, `share` | Divide the groups’ combined space along a `row` or `column`. The first group’s requested fraction is between 0 and 1 |
| `zoom` | `pane` | Zoom its group or pass `null` to reset |
| `close` | `closed`, optional `focused` | Close an array of tab IDs and return a focus suggestion |

The server derives tile access from current grants on every request. Clients submit one edit at a time. They cannot set the owner or supply a replacement tree. If a grant expires, reads hide the affected tabs. Edits that would add or remove a hidden tab are rejected, including replacing a hidden preview. Restoring access makes saved tabs visible again. The [V implementation](../../hashish/internal/dashboard/pane_store.v) limits a tree to 48 tabs, 95 nodes, depth 24 and 65,536 serialized bytes.

## Browser code in V

The [V tab module](../../cmd/vroom_tabs) runs as WebAssembly on signed-in dashboards. It maps keyboard events, computes tab positions, decides drop edges, clamps divider shares and checks reply revisions. The DOM adapter handles labels, pointer capture and focus. The native V host owns the tree, permissions and persistence.

The browser runs the [V canvas engine](../../cmd/vroom_canvas) as WebAssembly. It computes tree validation, grid conversion, splits, sibling promotion, divider limits, movement, directional focus, the chat command grammar, map coordinates, camera movement, link geometry, pointer gestures, theme selection, conversation scrolling, message shortcuts and read-position merging. A split tree accepts up to 48 tiles and 12 levels. The native V host independently validates saved layouts and product grants. Browser state never grants access.

The [V scroll module](../../cmd/vroom_canvas/scroll.v) uses the visible pane height minus its fixed headings to calculate the scroll distance. The browser measures the layout and applies the movement.

The [V shortcut handler](../../cmd/vroom_canvas/keys.v) chooses actions for tiles, dividers, text fields and the chat input. Its key list also generates the browser dictionary. The [shortcut tests](../../test/integration/pane-keys.test.mjs) compare the decisions and browser effects with the previous handler across 122,880 keyboard and focus combinations. The production WebAssembly build keeps the engine below 64 KiB.

An answer marked as read can reach the dashboard through a map refresh or a receipt first. V merges read positions and the dashboard updates the badge in place when the rest of the snapshot matches. The tile picker keeps your filter and focus. Removing room access closes the picker and removes the room.

The [reading module](../../cmd/vroom_canvas/reading.v) selects completion notices for normal stops, limited replies and empty receipts. The native host computes the [window advisory](completions.md) from the approved model policy and reported usage.

The [file mention module](../../cmd/vroom_mentions) runs when composing a model prompt in a room. V recognizes the text after `@`, ranks saved paths and moves the selection. The browser passes at most 66 UTF-16 units around the trigger and up to 64 paths through a numeric interface. The module receives no file bodies.

The [facet module](../../cmd/vroom_facets) checks registration, imports, export shape and product access for [approved actions](themes.md#approved-browser-scripts). The V server pins each script and serves its integrity metadata with the app. The [slot module](../../cmd/vroom_slots/page_slots.v) governs restoration, invalidation and visibility of the [Coding and Vrooms shortcuts](plugins.md#choose-map-shortcuts). Showing a shortcut grants no new permissions.

The JavaScript adapter still renders HTML and SVG, handles focus and speech APIs, measures the viewport, normalizes text, resolves tile names against the visible catalog, and coordinates requests and UI state. The transcript, file editor and several other views still use handwritten JavaScript. The private two-product demo also has a separate worker. The WebAssembly module exchanges numeric fields through two scratch-buffer functions. It has no network, credential or filesystem imports.

The signed-in host serves the module with the dashboard script. Its content security policy permits WebAssembly compilation with `'wasm-unsafe-eval'`. It disallows JavaScript string evaluation, inline scripts and external scripts. Use a browser that supports WebAssembly. The offline dashboard uses the same engine without a server or sign-in.

[Viltrum](https://github.com/vlang/v/blob/396bde5bf02b30ab3c3e5e7f01fbcc5078f25e92/vlib/viltrum/README.md) supplies V HTTP routes and middleware. Its serving engine currently requires Linux. Vroom keeps its [V loopback server](../../hashish/internal/canvas/server.v) for Linux, macOS and Windows. The pinned compiler's JavaScript generator supports a limited subset of V. The WebAssembly backend accepts the numeric decision functions used here.

## Verification

The [V contracts](../../hashish/internal/contracts/dashboard.v) cover routing, metric grants, layout validation, tile eligibility and revision transitions. Database I/O, rendering and speech recognition are outside these proofs. After building the CLI, use Node 24 with Playwright and Chromium for the optional browser checks.

```sh
.tools/v/v -cc gcc test hashish/internal/dashboard hashish/internal/canvas
bash scripts/verify.sh
node --test test/integration/canvas-ui.mjs
node --experimental-sqlite --test test/integration/dashboard-ui.mjs
```

After changing the V browser sources, regenerate the [pane engine](../../hashish/internal/canvas/tiling.js), [session decisions](../../hashish/internal/canvas/session.js) and [file mentions](../../hashish/internal/canvas/mentions.js) with the pinned compiler. Linux CI rebuilds all three and rejects drift. Every native job runs the packaged engine tests in Node.

```sh
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --write
.tools/v/v -cc gcc run scripts/build-vroom-canvas.v --check
for suite in test/integration/pane-*.test.mjs; do node "$suite" || exit 1; done
```

The browser tests intercept network requests and simulate speech recognition. They exercise the shipped UI with synthetic identities and data. Set `CHROMIUM_PATH` if you use a system Chromium binary.
