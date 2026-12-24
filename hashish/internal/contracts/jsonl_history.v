module contracts

// Pi DocumentPoint uses a separate current selector, represented by -1.
// Positive commit sequences let us reserve 0 for an open-ended lifetime.
pub fn jsonl_document_alive(created i64, retired i64, at i64) bool
	ensures
		result == ((at == -1 && retired == 0)
			|| (at >= 0 && created <= at && (retired == 0 || at < retired)))
{
	if at == -1 { return retired == 0 }
	if at < 0 || at < created { return false }
	return retired == 0 || at < retired
}
