module guidance

// Local interpretations. Each question names the evidence to collect and
// each guardrail gives the reviewer a specific check to perform.
struct Review {
	id        string
	topic     string
	stages    []string
	question  string
	guardrail string
	rationale string
}

const reviews = [
	// Lifecycle stages.
	Review{'nist.ra-3', 'risk', ['plan'], 'Which risk register entry names the affected assets, potential harm and accountable owner?', 'Record a treatment decision and review date for each material risk before funding the work.', 'Explicit impact and ownership let the team prioritize safeguards against business harm.'},
	Review{'nist.sa-8', 'architecture', ['design'], 'Where does the design show every trust boundary and the principal crossing it?', 'Mark the enforcement point and failure behavior on each crossing in the data flow diagram.', 'Unmarked crossings can let data or authority escape the intended boundary.'},
	Review{'nist.sa-15', 'development', ['build'], 'Which build record ties the source revision to the approved toolchain and review steps?', 'Pin build tools and record the completed checks beside the resulting artifact.', 'Tool changes can alter an artifact even when its source stays the same.'},
	Review{'nist.ca-2', 'assessment', ['verify'], 'Which assessment results cover the required controls on this exact version?', 'Record the test scope, assessor, negative cases and remediation owner for each failed check.', 'A successful happy path leaves denial and failure behavior untested.'},
	Review{'nist.cm-3', 'change', ['release'], 'Which change record binds the reviewed version to its approver and rollback plan?', 'Compare the deployment candidate with the approved change and rehearse rollback before promotion.', 'A late substitution can invalidate the original review.'},
	Review{'nist.si-4', 'monitoring', ['operate'], 'Which recent test event reached the on-call owner through the production monitoring path?', 'Test alert routing and flag missing event sources or stale sensors for investigation.', 'A quiet dashboard can reflect a broken collection path.'},
	Review{'nist.ir-4', 'incident', ['respond'], 'Which incident record identifies the affected systems, incident lead and containment status?', 'Follow the approved response playbook, preserve evidence and verify containment before recovery.', 'Premature recovery can spread the incident or destroy evidence.'},
	// Node responsibilities.
	Review{'nist.si-10', 'validation', ['build', 'verify'], 'Which test rejects unexpected fields, malformed values and oversized requests?', 'Validate type, length and allowed fields before invoking any downstream tool.', 'Invalid input can change the meaning or cost of a downstream action.'},
	Review{'nsa.zig-6-7-2', 'source', ['verify'], 'Which source ID, version and collection time support each context item?', 'Check each reference against the authorized source and label stale or disputed evidence.', 'Traceable context lets reviewers distinguish a source record from a generated inference.'},
	Review{'dod.zt-1-7-1', 'authorization', ['design', 'verify'], 'Which policy decision binds this principal to this action and resource?', 'Test that an absent grant, unknown principal or expired session stops the action.', 'A missing decision must never confer authority.'},
	Review{'nist.ac-6', 'delegation', ['design', 'build'], 'Which approved role and capability list cover the delegated step?', 'Limit the worker to required tools and test that an unrelated tool is denied.', 'Excess authority lets misleading context trigger unrelated actions.'},
	Review{'nist.si-15', 'projection', ['verify', 'release'], 'Which output contract lists the fields and encodings allowed at the destination?', 'Compare the actual result to that contract and reject unexpected fields before delivery.', 'A valid source record can contain data the recipient may never receive.'},
	Review{'cisa.cpg-2-t', 'completion', ['operate', 'respond'], 'Can the reviewer trace each required step to a success event in this run?', 'Correlate principal, run ID and node IDs and investigate missing or conflicting events.', 'An incomplete event trail can hide skipped gates.'},
	Review{'dod.zt-6-1-2', 'handoff', ['design', 'release'], 'Which recipient profile permits the selected messages, evidence and tools?', 'Check recipient access and limit the handoff to the approved task and context fields.', 'A receiving agent may have a narrower need to know than the sender.'},
	// Evidence-dependent topics.
	Review{'nist.pt-3', 'personal', ['plan', 'design'], 'Which documented purpose justifies processing each personal field?', 'Remove fields outside that purpose and obtain a fresh review before reuse.', 'Collecting unnecessary identifiers increases privacy impact.'},
	Review{'cisa.cpg-2-l', 'sensitive', ['plan', 'design', 'release'], 'Which data classification and handling instructions apply to the selected records?', 'Verify the approved protection and destination for each sensitive field before sharing.', 'Classification determines where the information may travel.'},
	Review{'nist.ac-2', 'identity', ['plan', 'operate'], 'Which account inventory shows the owner, current roles and last review?', 'Reconcile active accounts with approved owners and disable stale access under the account policy.', 'Unowned accounts can retain privileges after a role change.'},
	Review{'nist.ia-2.1', 'privileged', ['design', 'verify', 'operate'], 'Which sign-in test proves privileged user accounts require multiple factors?', 'Exercise privileged entry points and document any approved emergency access process.', 'Privileged sessions can change system protections.'},
	Review{'ietf.rfc6750', 'bearer', ['design', 'build', 'verify'], 'Which redacted request trace demonstrates protected bearer token transport?', 'Send bearer tokens only to the intended service over validated TLS and exclude them from URLs and logs.', 'Anyone who obtains a bearer token may use its permissions.'},
	Review{'nist.ia-5', 'credential', ['build', 'operate', 'respond'], 'Which inventory entry documents credential storage, rotation and revocation?', 'Use the approved secret store and verify revocation without copying any secret into evidence.', 'Copied credentials can outlive the systems they protect.'},
	Review{'nist.sc-7', 'network', ['design', 'operate'], 'Which boundary policy permits the destination, protocol and direction of this connection?', 'Compare observed traffic with the allowed paths and test that undeclared destinations are denied.', 'An unreviewed connection creates an additional data path.'},
	Review{'nist.ac-4', 'egress', ['design', 'release'], 'Which information flow rule authorizes this source and destination pair?', 'Verify that the destination and permitted data classes match the approved flow.', 'Authorization to read a record does not grant permission to redistribute it.'},
	Review{'nsa.zig-4-6-1', 'disclosure', ['verify', 'release', 'respond'], 'Which test shows the enforcement point blocking a restricted field at the delivery boundary?', 'Run a synthetic restricted record through the release path and verify that the recipient cannot read it.', 'An earlier filter may miss sensitive fields added during enrichment.'},
	Review{'nist.sc-8', 'transport-protection', ['design', 'verify', 'release'], 'Which connection test demonstrates confidentiality and integrity for the complete transfer?', 'Check each transport hop and confirm that invalid peer identities cause a failure.', 'One unprotected hop can expose a sensitive payload.'},
	Review{'nist.sc-28', 'storage-protection', ['design', 'build', 'operate'], 'Which storage policy covers primary data, replicas, snapshots and backups?', 'Verify access controls and required protection at rest on each copy using test data.', 'A backup may retain sensitive information after its primary record is removed.'},
	Review{'nist.sr-3', 'supplier', ['plan', 'build'], 'Which dependency inventory identifies the supplier, version and review status?', 'Compare the deployed dependency list to approved sources and review unrecognized components.', 'Indirect dependencies can introduce unreviewed code.'},
	Review{'nist.si-7', 'integrity', ['build', 'verify', 'release'], 'Which independently trusted record identifies the expected artifact digest?', 'Verify the candidate against the approved digest or signature and reject mismatches.', 'An artifact may change between build and use.'},
	Review{'nist.sr-4', 'provenance', ['build', 'release'], 'Which provenance record links the delivered component to its source and build?', 'Trace component versions to their supplier and retain the reviewed provenance with the release.', 'An unexplained component origin makes targeted remediation harder.'},
	Review{'nist.cp-10', 'recovery', ['operate', 'respond'], 'Which restore exercise recovered a known-good version within the service objective?', 'Test restoration in isolation and verify the recovered state before reconnecting users.', 'A successful backup job alone cannot establish recoverability.'},
	Review{'nist.ra-5', 'vulnerability', ['verify', 'operate', 'respond'], 'Which recent assessment covers the affected versions and open findings?', 'Assign each applicable finding an owner and deadline and verify the fix independently.', 'A closed ticket can leave an affected version in service.'},
	Review{'nist.au-3', 'audit', ['verify', 'operate', 'respond'], 'Which sample event identifies the actor, action, target, time and outcome?', 'Check required fields on success and denial events and redact secrets from both.', 'Missing actors or outcomes prevent reliable reconstruction.'},
	Review{'ietf.rfc8259', 'json', ['build', 'verify'], 'Which parser tests cover invalid UTF-8, excessive nesting and oversized payloads?', 'Apply explicit parse limits and reject ambiguous or malformed JSON at the boundary.', 'Different parsers may interpret the same ambiguous data differently.'},
]
