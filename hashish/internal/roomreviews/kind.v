module roomreviews

import hashish.internal.contracts
import hashish.internal.roomroles

// Discovery describes the role thresholds. The host still checks item
// access, agent approval and session permission for every operation.
pub struct DocumentKind {
pub:
	plugin string
	name   string
	people string
	agents string
}

fn min_role(operation int) string {
	for rank, role in roomroles.ranks {
		if contracts.document_role(rank, operation) { return role }
	}
	return ''
}

pub fn document_kind() DocumentKind {
	return DocumentKind{'pi.markdown-documents', 'pi.markdown-documents.document',
		min_role(3), min_role(3)}
}

// The send method is discoverable with read access. It is accepted
// separately, only for a person allowed to prompt the home session.
pub fn document_members(role string) []string {
	rank := roomroles.ranks.index(role)
	if !contracts.document_role(rank, 1) { return []string{} }
	mut members := ['read', 'readText', 'send', 'text', 'textCursors', 'textOpen', 'textSelect']
	if contracts.document_role(rank, 2) {
		members << ['edit', 'textEdit', 'write', 'writeText']
	}
	return members
}
