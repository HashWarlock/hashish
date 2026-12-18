# Show the scan time beside the depot

Status: Proposed

A map pin can imply that a parcel is still at the depot. Use a timestamped text label such as “Last confirmed at Central Depot on 14 June at 10:15 UTC.” If [[mcp:consumes:Depot directory]] is unavailable, substitute the depot identifier.

If the carrier is unavailable, prefix the label with “Saved scan”. After expiry, show “No confirmed scan available” with the escalation action. Test these states against [[adr:0001-retain-confirmed-scans]].
