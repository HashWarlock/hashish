# Generate security rules for a node outcome

An operator selects versioned security packs in [harness.json](../harness.json). The security agent compiles their mappings into a graph and produces a ruleset for each declared node. The orchestrator runs those checks on the actual result before storing it for subsequent nodes. The same compiled rules apply to CLI and MCP execution.

## Review a release decision

Use [stage guidance](standards-guidance.md) alongside the mandatory rules. The [weekly checks](standards-sources.md) cover selected publications from NIST, NSA, DoD, CISA and IETF. The embedded catalog hash contributes to the approval digest. Rebuild and obtain a fresh policy review when it changes. The publisher monitoring manifest alone does not affect the executable policy.

`hashish review` reports `guidanceCatalog` and every node's default guidance. Each `rules` report exposes the mandatory `rulesetDigest`, the operator's `approvalDigest` and a `decisionDigest` over the report before that last field is added. Changing the requested stage can change the guidance while the mandatory rules remain the same. The unrestricted master also receives stage questions in the `hashish.dev/advisoryStages` metadata on workflow tools through CLI or MCP discovery. Workflow-only clients receive the workflow interface without internal stage hints.

```sh
./bin/hashish rules inspect result
./bin/hashish rules inspect briefing --stage design
./bin/hashish review
```

Here `inspect` is the workflow and `result` is the node ID. An operator can inspect a single node without touching live data. Review the full policy to see all pack contents, unmatched mappings, principals, workflow definitions, directives and denials. Protect the output as configuration data.

```mermaid
flowchart LR
  P[Selected pack] --> C[Cited control]
  C --> R[Local rule]
  R -->|kind and outcome| N[Workflow node]
  N --> V{Result passes every check?}
  V -->|Yes| D[Release to dependents]
  V -->|No| S[Stop the run]
  V --> A[Record rule ID and decision]
```

The active context graph includes `standard:nist`, `control:nist/si-15`, `rule:outcome/nist.release-page` and `outcome:inspect/result`. An authorized context reader can search or fetch those IDs. A bounded context brief can omit rules for space. Enforcement always uses the complete compiled ruleset.

## Profile included with hashish

These are operator-reviewable interpretations of selected sources. Each citation identifies the upstream control or guidance. Each statement and executable predicate is a local engineering decision. The pack version identifies the mapping, independently of the publication’s revision. No agency has certified this profile. It covers a record inspection workflow. A full compliance assessment requires additional evidence.

| Pack | Source and scope | Local application |
| --- | --- | --- |
| [NIST](../security/packs/nist.json) | [SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), release 5.2.0, SI-10, SI-7, AC-3, SI-15 | Validate the query, bind a record to evidence, restrict output fields, verify the page and require positive decisions. |
| [NSA](../security/packs/nsa.json) | Zero Trust Implementation Guidelines, implementation tasks for [6.7.2](https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/Automation-and-Orchestration/#section-6-7-2) and [4.6.1](https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/Data/#section-4-6-1) | Adapt source attribution and enforcement-point guidance to context enrichment and output screening. |
| [CISA](../security/packs/cisa.json) | [Cross-Sector Cybersecurity Performance Goals v1.0.1](https://raw.githubusercontent.com/cisagov/cset/7f9df390da40e872704e590fc12aee2991dfd027/CSETWebApi/CSETWeb_Api/CSETWeb_ApiCore/Documents/CISA_CPG_REPORT_v1.0.1_FINAL.pdf), March 2023, 2.L and 2.T | Screen context for likely credentials and verify prior node success events at exit. Central log management remains a deployment responsibility. |
| [DoD](../security/packs/dod.json) | Defense Zero Trust Framework activities [1.7.1](https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/User/#section-1-7-1) and [6.1.2](https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/Automation-and-Orchestration/#section-6-1-2), using the framework tables reproduced in NSA ZIG | Require explicit authorization and limit the inspection task to one query and a first page of up to 4096 bytes. |
| [IETF](../security/packs/ietf.json) | [RFC 8259 §§8.1, 9–10](https://www.rfc-editor.org/rfc/rfc8259.html#section-8.1), [RFC 6750 §5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3), [RFC 9700 §4.3.2](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.3.2) | Validate UTF-8, cap encoded context at 65536 bytes and screen for credentials. The URI token restriction is extended to query text. |

The [example workflow](workflows.md) selects 24 rules across 13 controls. For example, the output named `released-record` has six checks. A changed page fails `nist.release-page` even if the field type and hash label look correct. A missing success record for a prior node fails `cisa.recorded-steps` at exit.

## Install a local pack

1. Read the applicable standard and identify a testable requirement. Copy [department.json](../examples/harness/department.json) into `security/packs/department.json` **under the product root**. This fictional example limits a released page to 1024 bytes. Use your own publisher, version, citation and HTTPS reference in production.
2. Extend the policy’s `securityPacks` list and keep the other required mappings enabled.

```json
{
  "securityPacks": [
    "builtin:nist", "builtin:nsa", "builtin:cisa",
    "builtin:dod", "builtin:ietf", "local:department"
  ]
}
```

3. Run `hashish rules inspect result` and confirm that `department.page-limit` appears alongside the built-in checks. Inspect the full `hashish review` report and negative test cases. Set the new approved `HASHSTACK_POLICY_SHA256` in the trusted launcher. Existing sessions with the old pin reject the modified policy.
4. For a different outcome, add a rule with the exact `kind` and `outcome` of the new node. A new outcome selects its own rules. Copy any baseline requirements that should also apply to that outcome. Review the generated list for gaps.

Use `--root` to select a product and `--policy` to select a registry. Local pack paths are independent of the registry file location. A local ID cannot shadow a built-in authority. Packs contain data only. No network fetches, script execution or arbitrary file paths are available to a pack. Editing a built-in source requires rebuilding the executable.

## What the compiler accepts

The [pack schema](../schemas/security-pack.schema.json) describes the format. Native validation additionally checks identifier uniqueness, operand types, limits, source identity, citations and node coverage. Every pack contains a list of cited controls with one or more named rules. A rule selects a node by exact `kind` and `outcome` and supplies a check. Every workflow node needs coverage. Every selected pack must match at least one node. A pack may also contain rules for other workflows. Check the `inactiveRules` array in the review for unexpected omissions or misspelled selectors. Checks accumulate and never grant or override a capability.

The compiler accepts 1–16 packs per workflow policy, up to 256 KiB, 128 controls and 256 rules per pack, and at most 128 applicable rules per node. IDs begin with a lowercase ASCII letter and use lowercase letters, digits, underscores and hyphens, up to 48 characters. Checks run in sorted pack-key order and then declaration order. A failing check stops the node and all subsequent work.

A check requires an `op` and `path`. Use `$` for the whole result, `evidence.0.hash` for the first evidence hash or `evidence.*.source` for every source in a nonempty array. A selector supports up to 32 segments. Missing fields, empty wildcard selections and incompatible values fail. Only the last four operations in this table take a `value` property.

| Operation | Condition |
| --- | --- |
| `nonempty` | Nonblank string, nonempty object or nonempty array |
| `sha256` | String with a sha256 prefix, colon and 64 lowercase hexadecimal digits |
| `utf8` | Valid UTF-8 for nested keys and text values |
| `noControls` | String without ASCII controls or DEL |
| `noCredentials` | No recognized credential keys, token markers or bearer patterns in nested text |
| `evidenceMatch` | Whole agent or output record has the first context item’s ID, source and digest |
| `pageMatch` | Whole output matches a completed context read on ID, source, hash, page text and total byte count |
| `recordedSteps` | Exit only. Successful node events for this principal and trace match all prior steps |
| `maxBytes` | Raw string bytes or canonical JSON bytes at most the supplied positive limit, up to 16777216 |
| `minItems` | Array with at least the supplied positive item count, up to 65536 |
| `equals` | Exact match to a boolean, string or safe JSON integer |
| `allowedFields` | Nonempty object whose keys are a subset of a supplied list of 1–128 distinct field names |

## Audit and limits

Each run records the policy digest and each evaluated rule’s ID, security agent, node, timing and decision. Inspect `hashish activity --trace '<trace-id>' --limit 100` and match the `policy.sha256:…` event to a saved review. A denied rule is reported without the value that failed. Control IDs and pack metadata must be safe for disclosure to authorized context readers. Keep configuration, launcher and log files protected.

Credential screening is heuristic and may miss encoded, split or unfamiliar secrets, or block innocuous text. Use source permissions, explicit projections and secret management. Provenance checks establish consistency within a run. They cannot establish the truth of the source. Workflows are read-only, but external reads can contact approved services. Restrict principals to `workflowOnly` when direct skill access would bypass required node checks. See [activity storage and retention](observability.md).
