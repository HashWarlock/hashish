module guidance

// Family prompts ask for evidence against the exact citation. They cannot
// establish that a control or enhancement has been implemented. All prose
// is local, independent of the title and URL supplied by the catalog.
struct FamilyReview {
	question  string
	guardrail string
	rationale string
}

const family_prompts = {
	'AC':  FamilyReview{
		question:  'Which account or permission record demonstrates the cited access control for the affected users?'
		guardrail: 'Map the required access condition to its enforcement point and test a denied or revoked entitlement.'
		rationale: 'An approved access request can differ from effective permissions.'
	}
	'AT':  FamilyReview{
		question:  'Which training record covers the people, material and schedule required by this citation?'
		guardrail: 'Compare the assigned population to current completion records and follow up on overdue training.'
		rationale: 'Completion totals can hide gaps among people with specialized duties.'
	}
	'AU':  FamilyReview{
		question:  'Which sample audit trail and collection settings demonstrate the cited audit requirement?'
		guardrail: 'Trace a synthetic event from its source to the retained record and check access to the record.'
		rationale: 'Missing or mutable records weaken incident reconstruction.'
	}
	'CA':  FamilyReview{
		question:  'Which assessment or authorization record covers this control and the current system boundary?'
		guardrail: 'Compare scope, dates and findings with the active deployment and assign open findings to an owner.'
		rationale: 'A prior approval can cover a different system configuration.'
	}
	'CM':  FamilyReview{
		question:  'Which baseline and change history show how the cited configuration requirement is applied?'
		guardrail: 'Compare a live configuration sample to its approved baseline and record any unresolved drift.'
		rationale: 'Untracked configuration changes can bypass a reviewed safeguard.'
	}
	'CP':  FamilyReview{
		question:  'Which contingency exercise tested the cited requirement for this service and its dependencies?'
		guardrail: 'Compare exercise results with recovery objectives and retest failed steps before relying on the plan.'
		rationale: 'Untested dependencies can delay service restoration.'
	}
	'IA':  FamilyReview{
		question:  'Which identity or authenticator lifecycle record demonstrates the cited condition?'
		guardrail: 'Use a test identity to check the required behavior and verify that invalid credentials fail safely.'
		rationale: 'An alternate sign-in path can bypass the expected identity checks.'
	}
	'IR':  FamilyReview{
		question:  'Which exercise or incident timeline shows the cited response capability in use?'
		guardrail: 'Walk the relevant playbook step with its owner and confirm escalation times against the response plan.'
		rationale: 'An unassigned response step can delay containment.'
	}
	'MA':  FamilyReview{
		question:  'Which maintenance record identifies the authorized personnel, tools and affected equipment?'
		guardrail: 'Check a recent service event against the approved procedure and confirm temporary access was removed.'
		rationale: 'Maintenance access can survive after the service task ends.'
	}
	'MP':  FamilyReview{
		question:  'Which media inventory or custody record covers the data and handling step in this control?'
		guardrail: 'Trace a sample medium through its authorized handling and verify any required disposal evidence.'
		rationale: 'Copies outside normal storage can retain sensitive data.'
	}
	'PE':  FamilyReview{
		question:  'Which facility inspection or access record demonstrates this physical or environmental safeguard?'
		guardrail: 'Check the affected site, equipment and inspection date against the cited requirement.'
		rationale: 'Controls at a primary site may leave other locations exposed.'
	}
	'PL':  FamilyReview{
		question:  'Where does the current security or privacy plan address the cited requirement?'
		guardrail: 'Check the plan against deployed boundaries, responsible roles and the current approval date.'
		rationale: 'An obsolete plan can assign safeguards to the wrong system owner.'
	}
	'PM':  FamilyReview{
		question:  'Which program decision identifies the accountable owner, resources and measures for this requirement?'
		guardrail: 'Review the latest oversight record and assign a deadline for each unresolved program gap.'
		rationale: 'Missing ownership makes recurring controls difficult to sustain.'
	}
	'PS':  FamilyReview{
		question:  'Which authorized personnel record demonstrates the cited condition for the affected roles?'
		guardrail: 'Confirm the required screening or role-change action with the responsible office using a redacted reference.'
		rationale: 'Personnel changes can leave outdated privileges in place.'
	}
	'PT':  FamilyReview{
		question:  'Which privacy record covers the personal data, processing authority and purpose addressed here?'
		guardrail: 'Compare actual use, disclosures and retention to the approved processing terms and escalate deviations.'
		rationale: 'Processing can expand beyond the purpose originally communicated.'
	}
	'RA':  FamilyReview{
		question:  'Which current assessment records the risk, affected assets and impact relevant to this citation?'
		guardrail: 'Verify the assessment scope and assign an owner and review date to each unresolved risk.'
		rationale: 'Changed exposure can invalidate an earlier risk decision.'
	}
	'SA':  FamilyReview{
		question:  'Which acquisition requirement or engineering acceptance record covers the cited condition?'
		guardrail: 'Trace the requirement from the specification to acceptance evidence for the delivered version.'
		rationale: 'A supplier commitment may differ from the delivered implementation.'
	}
	'SC':  FamilyReview{
		question:  'Which architecture record and test demonstrate the cited system or communications safeguard?'
		guardrail: 'Identify the affected component or path and test the required protection under normal and failure conditions.'
		rationale: 'A secondary path can bypass protection on the primary path.'
	}
	'SI':  FamilyReview{
		question:  'Which integrity or monitoring record demonstrates the cited safeguard on the running version?'
		guardrail: 'Verify a representative integrity check and trace a failure through the approved remediation process.'
		rationale: 'An unhandled integrity failure can leave corrupted data or code in use.'
	}
	'SR':  FamilyReview{
		question:  'Which supplier or component record demonstrates the cited supply chain requirement?'
		guardrail: 'Trace a delivered component to its approved origin and document the disposition of any discrepancy.'
		rationale: 'Unknown suppliers and substitutions can undermine reviewed controls.'
	}
	'RFC': FamilyReview{
		question:  'Which protocol trace or interoperability test demonstrates the behavior in the cited section?'
		guardrail: 'Check the exact requirement against a conforming exchange and a rejected invalid exchange using synthetic data.'
		rationale: 'Two compatible implementations can still accept a prohibited message.'
	}
}

fn family_review(control Control) !Review {
	prompt := family_prompts[control.family] or { return error('Missing standards family review') }
	return Review{control.id, 'catalog-citation', [], prompt.question, prompt.guardrail, prompt.rationale}
}
