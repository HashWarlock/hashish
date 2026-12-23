# Security guidance by lifecycle stage

Use the standards catalog to find a source. Use stage guidance to decide which evidence to collect for a particular workflow node or Vroom handoff. The guidance is advisory. It grants no capability, approves no outcome and changes none of the [enforced security rules](security.md).

## Find a control or review a node

```sh
hashish standards
hashish standards 'AC-2(1)'
hashish standards 'NIST account management'
hashish rules inspect result --stage verify --policy harness.json
hashish review
```

An exact ID such as `nist.ac-2` or `AC-2` returns the control followed by its enhancements. `AC-2(1)` selects `nist.ac-2.1`, Automated System Account Management. A family code such as `AC` filters by family. Other searches match all whitespace-separated terms across the ID, publisher, family, title and revision, ignoring ASCII case. Results are sorted by ID. Compare `matches` to the length of `items` and narrow the query when `truncated` is true.

Run `hashish rules <workflow> <node> --stage <stage>` to inspect another stage. The optional `--policy` selects a registry. Read the guidance alongside the executable checks in the policy review. In a Vroom, choose a stage and select authorized references for `vroom.handoff`. The returned packet includes the review questions, recommended guardrails and their sources.

| Stage | Default workflow node | First evidence to collect |
| --- | --- | --- |
| `plan` | `input` | Risk register entry and owner |
| `design` | `context` | Trust boundaries and enforcement points |
| `build` | `agent` | Source revision, tools and build record |
| `verify` | `security` | Control assessment for this version |
| `release` | `output` | Approved change and tested rollback |
| `operate` | `exit` | Monitoring coverage and alert delivery |
| `respond` | Select explicitly | Incident ownership, containment and recovery |
| `retire` | Select explicitly | Record retention approval and media sanitization |

For each applicable question, attach a dated evidence reference, identify its owner and check the proposed guardrail. Record why any item does not apply. If evidence conflicts or is missing, pause the handoff and escalate to the security owner. Escalation is a reviewer responsibility. A short list or a completed review never satisfies a missing policy gate.

## Request a specific control

Copy the full `id` returned by `hashish standards` and enclose it in square brackets. For example, use this Vroom handoff objective at the `verify` stage.

> Review how the team provisions and removes access. Check automated account management [nist.ac-2.1] and privileged sign-in [nist.ia-2.1].

The guidance keeps the stage and handoff checks, then includes both requested reviews. The account management enhancement uses an access control family question. The privileged sign-in enhancement has a dedicated question about multi-factor authentication. Both entries cite the exact control, revision and source URL.

The V API recognizes citations in the outcome and facts. Vroom passes the objective as the outcome and authorized reference excerpts as facts. For a workflow node that invokes a skill, an operator can add a citation to the skill description and review the resulting policy pin. Keep the existing workflow outcome identifier intact so executable mappings continue to match. Descriptions over 4,096 bytes are excluded and the review marks `omittedSkillDescription`.

Only a full catalog ID between brackets selects that exact entry. Matching ignores ASCII case. `[nist.ac-2]` selects only the base control. List each enhancement separately. Unknown IDs, partial IDs and search aliases such as `[AC-2(1)]` do not select a control. Each recognized ID counts once, even when repeated across excerpts. Compare `explicitMatches` with the number of distinct IDs you requested. Check `explicitSelected` and the returned IDs before relying on the list. Split large requests into groups of up to six additional controls.

An explicitly requested item has `explicit: true` and identifies its `citationSource` as `outcome` or `fact`. A control with a dedicated review also activates its associated topic. Other controls use a family prompt. Treat the catalog title and URL as reference metadata. The local review text supplies the instructions. A citation never activates a permission or executable check.

## How a decision is derived

The V module starts with a stage and node responsibility. It recognizes a fixed vocabulary of whole words and short codes in the outcome and supplied facts, including `PII`, `CUI`, `MFA`, `OAuth`, `API` and `SBOM`. Punctuation and underscores separate words. Repeated terms add no weight. A mention is a prompt to investigate. For example, a statement that a system holds no PII can still prompt a privacy question. Unrecognized terms supply no evidence either way. The guidance object includes only known topic names and curated text. The enclosing handoff may separately contain untrusted source excerpts.

Each round applies a fixed set of implications to the preceding round's topics. Topics only accumulate. The first applicable derivation for each new topic is recorded with its premises and round. When a round adds nothing, the result has reached a fixed point. The module returns an error if it has not converged after eight rounds. It performs no network calls or model inference.

For example, a `verify` review of an `output` with facts `OAuth` and `API` starts with assessment, projection, bearer and network topics.

| Round | Added topics | Reason for review |
| --- | --- | --- |
| 1 | Credential and egress | A bearer token is a credential and a projection can deliver data outside its source. |
| 2 | Identity and sensitive data | Check who can use the credential and how it is protected. |
| 3 | Authorization, disclosure and transport protection | Sensitive data crossing a boundary warrants checks on access, filtering and the connection. |
| 4 | Audit | An authorization decision should be attributable. |
| 5 | None | The topic set is stable. |

One resulting question from `nist.sc-8` asks which connection test demonstrates confidentiality and integrity for the complete transfer. A reviewer could reference an integration test that denies an invalid peer identity at each hop. Avoid including real tokens or private records in evidence.

The module reports `seeds`, the final `signals`, `derivations` and `iterations`. Each consideration cites one control and its triggering signal. At most eight distinct considerations are returned in decreasing priority. Control IDs sort in ascending order within each selection group. Priorities express review order only.

| Priority | Selection reason |
| --- | --- |
| 4 | Always include the current stage and node responsibilities. |
| 3 | Show citations in the outcome or objective first, then citations in facts, then other topics relevant to this stage. |
| 2 | A term in the supplied text directly suggests another topic. |
| 1 | A further topic follows from an implication. |

The `matches` count includes all eligible reviews before truncation. Narrow the task or review the remaining topics separately when `truncated` is true. Text can change prioritization. Keep mandatory checks in the active policy.

## Sources and limits

The embedded [catalog](../security/standards/catalog.json) contains 1,023 citations from NIST, NSA, CISA, DoD and IETF at this revision. The [manifest](../security/standards/manifest.json) records the source versions and digests. `catalogDigest` is the SHA-256 of the embedded catalog bytes with a `sha256:` prefix. The broker includes it in policy review. Rebuild and review the new policy pin after a catalog update.

Each catalog entry can be requested. The [32 dedicated reviews](../hashish/internal/guidance/reviews.v) use `reviewType: control`. Other entries share [family questions](../hashish/internal/guidance/families.v) and use `reviewType: family`. Their wording and [topic inferences](../hashish/internal/guidance/signals.v) are local engineering judgments. Consult the cited publication for scope, exceptions and the exact requirement. No publisher has certified these mappings.

The internal `catalog(query, limit)` API accepts up to 256 UTF-8 bytes and a result limit of 1 to 100. `decide(stage, kind, outcome, facts)` requires a nonblank UTF-8 outcome of up to 4,096 bytes and at most 64 UTF-8 facts of up to 4,096 bytes each. The caller enforces access and can apply tighter limits.

## Reproduce the checks

```sh
.tools/v/v verify hashish/internal/contracts/guidance.v
.tools/v/v -cc gcc test hashish/internal/guidance
HASHISH_GUIDANCE_BENCH=1 .tools/v/v -cc gcc hashish/internal/guidance/bench_test.v
```

Formal contracts cover request bounds, the loop continuation decision, citation precedence, priority selection and the eight-item cap. Tests request every catalog ID individually and check all 56 stage and node combinations, deterministic propagation, ordering and untrusted text handling. The benchmark reports the initial catalog query separately, then 200 measured samples after 20 warmups for catalog search, a three-fact handoff, one request citing the entire catalog and a full 256 KiB fact set. Times are in microseconds and exclude CLI startup, policy loading and JSON serialization.
