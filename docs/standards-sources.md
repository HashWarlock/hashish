# Reviewing standards sources

The [standards catalog](../security/standards/catalog.json) supplies searchable citations to V guidance. Each entry has a publisher, family, title, source URL and revision. The ID `nist.ac-2.1` identifies AC-2(1). [Executable packs](security.md) require a separate policy review. Source refreshes have no authority to approve a tool, issue a grant, write a rule or change an approved workflow.

## Publication coverage

The [manifest](../security/standards/manifest.json) records the exact catalog SHA-256, active and withdrawn counts, NIST release tag, resolved commit, source bytes digest and the hashes of ten source projections. The initial import used [NIST OSCAL content v1.6.0](https://github.com/usnistgov/oscal-content/releases/tag/v1.6.0), SP 800-53 Revision 5.2.0. It includes 300 active base controls and 714 active enhancements across 20 families. The importer excluded 182 withdrawn items. Nine additional citations cover the other four publishers' reviewed pack references. Those nine entries cover only the cited guidance.

| Publisher | What the weekly job checks |
| --- | --- |
| NIST | The latest stable release in [usnistgov/oscal-content](https://github.com/usnistgov/oscal-content/releases), the SP 800-53 Rev. 5 JSON at its resolved commit, and the planning note on the [publication page](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) |
| NSA | The implementation task tables for ZIG activities 6.7.2 and 4.6.1 at the URLs in [the NSA pack](../security/packs/nsa.json) |
| DoD | The framework activity tables containing Expected Outcomes for 1.7.1 and 6.1.2 as reproduced in NSA ZIG, matching [the DoD pack](../security/packs/dod.json) |
| CISA | The SHA-256 of the [pinned CPG v1.0.1 PDF](../security/packs/cisa.json) in CISA's CSET repository, plus CPG PDF names and Git blob IDs in the current [CSET document directory](https://github.com/cisagov/cset/tree/develop/CSETWebApi/CSETWeb_Api/CSETWeb_ApiCore/Documents) |
| IETF | The full RFC Editor text of [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750.txt), [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.txt) and [RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.txt) |

CISA publishes material outside CSET. The index check can miss documents published elsewhere or under unrelated names. RFC text checks do not discover a successor RFC or separate errata. For NSA and DoD the catalog's `pack-…` revision identifies the local citation selection. The manifest records the online table fingerprints. For CISA and IETF the revision is the cited CPG version or RFC number. A changed source hash calls for checking that the existing citation and its interpretation still apply.

## Review workflow

[Review standards sources](../.github/workflows/standards.yml) runs Mondays at 06:17 UTC. To run it manually, choose **Actions → Review standards sources → Run workflow** on the default branch. It uses the repository's short-lived GitHub token for publication and needs no additional secret. It requests repository contents and pull request write permissions. Only the publication step passes the token to GitHub CLI. Checkout disables persisted credentials.

1. The job verifies the reviewed snapshots and runs offline tests. The [importer](../scripts/standards.mjs) fetches fixed HTTPS targets without credentials or redirects. Each response has a 30-second timeout and a size cap. It resolves both annotated and lightweight release tags. A changed previously pinned release, rollback, missing citation, invalid shape, missing control family or unavailable source fails the job before publication.
2. The job compares normalized text for the cited HTML sections and RFCs. It excludes unrelated navigation and HTML attributes. The NIST control digest covers the groups, parameters, statements, guidance and assessments. It omits UUIDs, links and publication metadata and normalizes whitespace. Packaging changes with identical controls and revision retain the reviewed pin. A revised statement can change the manifest even if the title and ID stay the same.
3. Unchanged files produce no branch or PR update. Changes rerun offline checks and the V guidance tests against the candidate catalog before publishing. The [publication helper](../scripts/standards-pr.sh) stages only `security/standards/catalog.json` and `security/standards/manifest.json`. It reuses `automation/standards` and updates an existing open PR by updating its branch. Keep that branch dedicated to generated data. The helper checks the previous tip's author and uses a Git lease to reject concurrent updates.
4. Review the source, changes in IDs and counts, and every changed source fingerprint. Revisit guidance referencing retired or revised controls. Rebuild the harness to embed a reviewed catalog. Any change to an executable pack follows the normal [security review](security.md).

GitHub may suppress additional workflow triggers for pushes and PRs made with `GITHUB_TOKEN`. The updater checks the candidate directly for this reason. Use the native workflow's manual trigger on the proposed branch when a full matrix run is required.

If permitted by the organization, enable **Settings → Actions → General → Workflow permissions → Allow GitHub Actions to create and approve pull requests** for automatic PR creation. The bot never approves or merges a PR. If GitHub denies creation after the push, the run reports an error and keeps the review branch. Use the comparison link in the step summary to open the PR manually. A later run can retry creation without another commit.

The hosted job uses its temporary GitHub token for the NIST and CISA GitHub API lookups. Publication sites and raw file downloads receive no credential. Redirects are rejected. Local refreshes do not require an account.

## Reproduce the checks

From the repository root use Node.js 24 and the [pinned V compiler](platforms.md). The first three commands work offline with the toolchain installed. The final command fetches public sources and updates only the local snapshots when they change.

```sh
node scripts/standards.mjs check
node --test test/integration/standards.test.mjs
.tools/v/v -cc gcc test hashish/internal/guidance
node scripts/standards.mjs refresh
```

The [offline tests](../test/integration/standards.test.mjs) exercise extraction, malformed inputs, release resolution, packaging noise, citation changes, byte limits and no-op writes. On Linux simulated Git and GitHub CLI calls cover branch reuse, concurrent-update protection and denied PR creation. The [native CI workflow](../.github/workflows/native.yml) also runs the offline checks on Linux.
