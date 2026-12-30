# Control plugin test map

Each of the 134 direct test declarations in the 14 pinned control files has one matching replay entry. The check matches file, title, order, revision and entry count. Array positions start at zero. A match identifies the test input. Run the linked comparisons and V suites to check behavior.

See the [replay guide](plugin-testing.md#replay-plugin-rollouts), [test scope](quality.md#plugin-rollout-recovery) and [bundle index](bundled-replay.md). Test adapters supply local sessions, fixture code and process supervision. These results cover selected behavior of the production interfaces.

## agent-apply-replaced.test.ts

[Comparison](../../scripts/vroom-agent-control-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-agent-control.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [59](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-apply-replaced.test.ts#L59) | says its answer was lost, as no failure, and the apply goes on to its record | `cases[13]` |

## agent-e2e.test.ts

[Comparison](../../scripts/vroom-agent-control-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-agent-control.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [167](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-e2e.test.ts#L167) | applies a plugin edited in the user root from a session's script; its own worker reloads meanwhile | `sessions[0]` |
| [189](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-e2e.test.ts#L189) | restarts a supervised server from a session's script, and the run goes on after it | `sessions[1]` |

## agent-tools.test.ts

[Comparison](../../scripts/vroom-agent-control-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-agent-control.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [193](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L193) | applies an edited plugin and answers the record, a failure with its located lines | `cases[0]` |
| [220](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L220) | answers a web facet importing a name its host package lacks as the page's build failure, file, line and name | `cases[1]` |
| [243](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L243) | reads the errors pages hit, the newest first, one plugin's when named; an apply names the plugins it touched with some | `cases[2]` |
| [272](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L272) | refuses apply and restart while the agents hold no Work on This device, saying so | `cases[3]` |
| [299](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L299) | installs a folder plugin source and lists it; a removal of a source not listed is an error result | `cases[4]` |
| [317](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L317) | makes a new plugin in a new folder and installs it as a folder source; refuses a taken folder, name or plugin root | `cases[5]` |
| [360](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L360) | refuses a restart in a subagent's conversation: the main agent's only (scope main) | `cases[6]` |
| [394](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L394) | reads the config files, checked, showing nothing of a value its file doesn't let show | `cases[7]` |
| [424](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L424) | reads this Pi's mcp.json through its display: each server's name present, the keeper's records value-free | `cases[8]` |
| [458](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L458) | refuses a restart where no supervisor runs the server, saying why | `cases[9]` |
| [467](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L467) | lists a plugin with its switch and state, turns it off and on again | `cases[10]` |
| [497](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L497) | answers a refused switch as an error result, its refusal the value | `cases[11]` |
| [516](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/agent-tools.test.ts#L516) | ends its call interrupted, never run again and claiming nothing; the owner's plugin-list says off | `cases[12]` |

## answer.test.ts

[Comparison](../../scripts/vroom-control-answers-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-control-answers.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [36](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L36) | is the record, with one line per host and each failure's lines indented under it | `cases[0]` |
| [75](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L75) | names each failed plugin as the server names it: its manifest's name beside its Chord name | `cases[1]` |
| [97](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L97) | names the step that stopped the apply, with its error's lines | `cases[2]` |
| [106](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L106) | names the base files that need a restart, and a base not compared with why | `cases[3]` |
| [131](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L131) | says the server restarted, and the starts that died before it served with the log that says why | `cases[4]` |
| [152](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L152) | an install applied with every host reloaded: its line and the record's, not failed | `cases[5]` |
| [172](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L172) | fails on a refusal, a failure, a pending outcome, an owed rollout and a failing host; listed already doesn't | `cases[6]` |
| [198](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L198) | passes a rollout one of whose hosts stopped during it: the one rule every surface reads | `cases[7]` |
| [220](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L220) | fails an install whose switch turning its requirements on was refused or owed, saying why | `cases[8]` |
| [260](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L260) | says an update that found nothing newer changed nothing, and doesn't fail | `cases[9]` |
| [268](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L268) | names the plugins needing a removed one | `cases[10]` |
| [284](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/answer.test.ts#L284) | say each source's label, version running and state, its last check or that it's pinned | `cases[11]` |

## cards.test.tsx

[Comparison](../../scripts/vroom-control-cards-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-control-cards.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [25](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/cards.test.tsx#L25) | names one plugin or counts them, on or off, running or done; a failure or cut arguments say so | `cases[0]` |
| [51](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/cards.test.tsx#L51) | name the source the call gives, running and done; a failure, or no source (Update all), say it plainly | `cases[1]` |

## new-plugin.test.ts

[Comparison](../../scripts/vroom-source-publication-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-plugin-creation.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [65](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/new-plugin.test.ts#L65) | installs the made folder as dir:&lt;its path&gt; once; applied is no failure | `cases[0]` |
| [77](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/new-plugin.test.ts#L77) | an owed rollout, a pending outcome and a refusal are failures, the made folder kept in each | `cases[1]` |
| [91](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/new-plugin.test.ts#L91) | an install whose answer was lost is not_known, a failure naming the made folder; the make isn't tried again | `cases[2]` |
| [111](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/new-plugin.test.ts#L111) | refuses a target in each owner root and the sources root though inactive, and keeps a made folder its install refuses | `cases[3]` |

## page-error-lines.test.ts

[Comparison](../../scripts/vroom-plugin-failures-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-plugin-failures.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [30](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/page-error-lines.test.ts#L30) | give each error a head line and its stack, the dropped counted; none says so | `controlCases[0]` |
| [49](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/page-error-lines.test.ts#L49) | names the plugins it touched with page errors and the errors tool; none without | `controlCases[1]` |

## plugin-states.test.ts

[Comparison](../../scripts/vroom-plugin-control-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-control.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [49](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L49) | are every running host's current failures, each plugin once | `tests[0]` |
| [53](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L53) | are none while every running host reports none | `tests[1]` |
| [69](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L69) | needs install first, also when it fails and is dirty | `tests[2]` |
| [74](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L74) | needs install by a restart when its install is one only a restart loads | `tests[3]` |
| [79](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L79) | is failed, changed since when it is also dirty (a failed build Chord keeps dirty) | `tests[4]` |
| [84](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L84) | is changed when dirty and not failing, else loaded | `tests[5]` |
| [125](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L125) | is none when nothing changed, failed or needs a restart | `tests[6]` |
| [129](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L129) | counts changed plugins and those needing install, each once | `tests[7]` |
| [148](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L148) | says a restart is needed over changed plugins | `tests[8]` |
| [154](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L154) | says a restart is needed for an install only a restart loads, which an Apply doesn't count | `tests[9]` |
| [163](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L163) | says the apply failed while a running host has a failing plugin, over a restart needed and changes | `tests[10]` |
| [179](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L179) | counts plugin sources with an update last, after every other status | `tests[11]` |
| [187](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L187) | says a restart is needed when the device policy over plugins changed, over changed plugins | `tests[12]` |
| [193](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L193) | says the device policy has a problem over a restart needed, below a failure | `tests[13]` |
| [199](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L199) | counts what an Apply would take: each plugin owed by name (its row's, or its name with no row) and each owed repository's plugins (the repository itself with none) | `tests[14]` |
| [216](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L216) | lists what an Apply would take, each change once with every reason it has, the same changes it counts | `tests[15]` |
| [274](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L274) | is refused, or refused but still running while a kind runs its folder | `tests[16]` |
| [286](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L286) | is shadowed, never borrowing the failures and marks of its winner of the same Chord name | `tests[17]` |
| [298](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L298) | is off while its switch is off, off not removed everywhere yet or on not running everywhere yet while owed | `tests[18]` |
| [313](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L313) | counts the requirements switched off | `tests[19]` |
| [329](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L329) | lists each folder by Chord name then root, with its manifest's display fields and how many warnings | `tests[20]` |
| [356](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugin-states.test.ts#L356) | tells two single-file plugins of one root apart by Chord name: one running leaves the other refused | `tests[21]` |

## plugins-e2e.test.ts

[Comparison](../../scripts/vroom-deployment-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-deployment.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [178](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L178) | shows a cold boot, a saved plugin as changed, a failing build with its lines until a good apply, and the command's same record | `cases[0]` |
| [279](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L279) | shows a plugin failing at the server's start until an apply repairs it, and the record across a restart | `cases[1]` |
| [316](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L316) | shows a running worker with its failing plugin, and nothing of it once it exited | `cases[2]` |
| [333](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L333) | counts a failure of the last run's apply no more once a fresh server started healthy: the record stays history | `cases[3]` |
| [356](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L356) | keeps a facet that is still broken failing across an apply of another plugin | `cases[4]` |
| [372](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L372) | counts a worker's failure no more once the session's next worker started with the repair | `cases[5]` |
| [394](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L394) | keeps the base server's failures apart from those of a session named server | `cases[6]` |
| [417](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L417) | keeps the failure of a worker that started during an apply with the shipped bytes and failed them | `cases[7]` |
| [463](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L463) | clears a worker that runs a rollback's bytes, skipped by the step, while another worker fails them | `cases[8]` |
| [498](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L498) | clears an uninstalled plugin from a worker restarted before the workers step, which reported it at its start | `cases[9]` |
| [553](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L553) | keeps sessions named server and web apart from the base through a crash and a replacement during an apply | `cases[10]` |
| [611](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L611) | keeps a crashed worker's peer failing until a repair, then shows both workers clean | `cases[11]` |
| [636](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L636) | records an apply that reloads the control plugin itself, and the owner's page follows the new object | `cases[12]` |
| [671](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L671) | ships only the folder checked again, an unrelated edit left for Apply and a removed plugin running until it | `cases[13]` |
| [724](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L724) | lists a server plugin whose setup failed at the start again at the next reload, an apply of another plugin | `cases[14]` |
| [741](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L741) | lists a server plugin whose setup failed at a reload again at the next one, also with nothing changed | `cases[15]` |
| [755](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L755) | lists a worker plugin whose setup failed at the worker's start again at its next reload | `cases[16]` |
| [771](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L771) | lists every failed web build in each publication, also when nothing changed | `cases[17]` |
| [800](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L800) | keeps a session's newer worker when a wrap delivers the older one's ready and exit after the successor is ready | `cases[18]` |
| [856](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L856) | publishes nothing when a healthy worker's successor is ready before the worker's exit arrives | `cases[19]` |
| [909](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-e2e.test.ts#L909) | publishes nothing for a clean apply with nothing edited | `cases[20]` |

## plugins-object.test.ts

[Comparison](../../scripts/vroom-owner-panel-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-owner-panel.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [220](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L220) | is the owner's: every other person, an agent and the server are refused | `owners[0]` |
| [241](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L241) | follows each base value live, starts the bases' recording, and detaches everything at its release | `owners[1]` |
| [332](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L332) | windows the plugin folders: more grows the window, and a later holder gets the grown one | `owners[2]` |
| [362](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L362) | reads one listed plugin's details, texts and topics; an unknown row and an unlisted topic refused | `owners[3]` |
| [417](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L417) | applies through the base's one apply path and answers the record's number, which arrives as lastApply | `owners[4]` |
| [430](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L430) | says the server is not supervised and refuses a restart there, which would only stop it | `owners[5]` |
| [447](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L447) | restarts a supervised server once its answer is out | `owners[6]` |
| [467](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L467) | refuses a restart onto a checkout the server would not start on, saying each problem; it keeps running | `owners[7]` |
| [492](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L492) | refuses a restart while the start would refuse the device policy's file, saying each problem; it keeps running | `owners[8]` |
| [516](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/plugins-object.test.ts#L516) | refuses a topic the plugin doesn't list before reading anything, also one longer than a file name | `owners[9]` |

## sources-e2e.test.ts

[Comparison](../../scripts/vroom-source-publication-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-source-publication.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [71](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-e2e.test.ts#L71) | offers a requirement that is switched off, and turns it on with the install | `cases[0]` |
| [83](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-e2e.test.ts#L83) | refuses the install of a preview whose requirement was switched since | `cases[1]` |
| [96](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-e2e.test.ts#L96) | refuses the preview of a plugin named as one installed, before any ticket | `cases[2]` |
| [106](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-e2e.test.ts#L106) | takes a source by the folder that added it, relative to the command's working folder | `cases[3]` |
| [121](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-e2e.test.ts#L121) | judges its updates as one batch: one giving up a name another takes in the same batch | `cases[4]` |

## sources-object.test.ts

[Comparison](../../scripts/vroom-source-control-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-source-control.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [150](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L150) | a lookup answers the inert preview and its ticket; the install takes the ticket and adds the staged copy | `cases[0]` |
| [175](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L175) | a newer lookup of the same source discards the waiting ticket's copy | `cases[1]` |
| [192](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L192) | a cancel drops a waiting ticket and discards its copy at once; a ticket gone or taken is nothing | `cases[2]` |
| [207](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L207) | a lookup whose caller left while it staged discards the copy | `cases[3]` |
| [234](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L234) | an add whose caller left while it staged discards the copy | `cases[4]` |
| [260](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L260) | a source listed already is answered listed, a text that is no source refused; nothing staged | `cases[5]` |
| [269](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L269) | an install turning on a plugin its preview didn't offer is refused, its copy discarded | `cases[6]` |
| [282](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L282) | an install turning on what its preview offered asks the switch after its rollout, its answer carried | `cases[7]` |
| [301](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L301) | an install that didn't go through asks no switch | `cases[8]` |
| [318](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L318) | add looks up and installs in one call | `cases[9]` |
| [328](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L328) | the object's end discards a waiting ticket's copy | `cases[10]` |
| [339](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L339) | lists the rows in their member's order, by key, whatever order the base lists them in | `cases[11]` |
| [353](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L353) | a removal submits the listed revision and names the plugins needing its own | `cases[12]` |
| [368](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L368) | a removal names who needed its plugins as they were before it, and nobody when it wasn't removed | `cases[13]` |
| [397](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L397) | an update stages exactly what the last check found and submits it | `cases[14]` |
| [412](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L412) | an update of one source with no update known resolves it now: newer submitted, the same discarded, pinned none | `cases[15]` |
| [441](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L441) | an update staged against a newer record than its target was chosen from is refused, its copy discarded | `cases[16]` |
| [457](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L457) | an update of one source running nothing (its copy lost, not recoverable) resolves it now and submits it | `cases[17]` |
| [473](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L473) | Retry of a ready source running what its list asks fetches nothing and says there is nothing to retry | `cases[18]` |
| [491](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L491) | Retry follows the source: a stage for a changed one, none for a dropped one | `cases[19]` |
| [514](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L514) | an unshadowed source follows without a fetch when its approved artifact runs, and without it when the fetch fails | `cases[20]` |
| [538](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L538) | a source whose request changed while its follow ran gets an attempt at the newer request once it settles | `cases[21]` |
| [569](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L569) | an owner's source that needs work gets one stage and one follow; an admin's, a failed and a pending one none | `cases[22]` |
| [593](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L593) | ask only sources that follow something, are admitted and run what their request asks; a result shows while it judged the list | `cases[23]` |
| [622](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L622) | run once at a start of the server: a store that never ran is due at once | `cases[24]` |
| [630](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L630) | their own runs switched off stay off after the store is closed and opened again | `cases[25]` |
| [655](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L655) | their own runs can't be switched while pi.json sets them | `cases[26]` |
| [662](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L662) | the chip counts the sources with an update available | `cases[27]` |
| [688](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L688) | an install without asking adds the source, answering its lines and whether it failed | `cases[28]` |
| [708](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/sources-object.test.ts#L708) | refuses arguments that aren't the command's, and lists the sources | `cases[29]` |

## switches.test.ts

[Comparison](../../scripts/vroom-owner-panel-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-owner-panel.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [40](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L40) | turns a plugin off: delivered, and its code leaves the server | `switches[0]` |
| [57](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L57) | counts what an Apply would take: an edited plugin's change, none once applied | `switches[1]` |
| [73](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L73) | answers a switched plugin whose folder is refused now with that state, a manifest unread too | `switches[2]` |
| [108](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L108) | refuses a name no plugin has, nothing written | `switches[3]` |
| [122](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L122) | counts a requirement no plugin has as needed: the list, the details and the page's count agree | `switches[4]` |
| [146](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L146) | says nothing of a plugin turned off whose registry another plugin contributes to | `switches[5]` |
| [163](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L163) | refuses a plugin others need, saying what to add to the same command; --only switches it alone | `switches[6]` |
| [182](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L182) | refuses arguments that are no switch at the socket's boundary | `switches[7]` |
| [188](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/switches.test.ts#L188) | lists each plugin with its switch, its state, what it requires and what of that is off | `switches[8]` |

## tool-names.test.ts

[Comparison](../../scripts/vroom-plugin-failures-conformance.mjs) · [Recorded inputs](../../hashish/internal/roomplugins/testdata/pi-plugin-failures.json)

| Pi line | Test | Replay entry |
| ---: | --- | --- |
| [22](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/control/test/tool-names.test.ts#L22) | are apply, restart, config, errors, the six plugin source tools and new, under pi__control__plugins | `catalog[0]` |
