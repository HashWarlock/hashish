# Dispatch · Solution architecture

A support agent needs to answer “Where was this parcel last seen?” without disclosing the recipient’s address. Dispatch is a prototype. Only the health endpoint is live. The following workflow is the proposed first release.

1. The support console submits a parcel ID over an authenticated session.
2. [[product:dispatch]] reads the latest confirmed scan from [[api:consumes:Carrier events]]. It keeps only the parcel ID, depot ID and timestamp.
3. [[mcp:consumes:Depot directory]] resolves the depot name. If the lookup fails, the agent can still see the confirmed scan time and depot ID.
4. The console displays when the scan happened. A scan records a past event. It cannot establish the current location.

The carrier remains authoritative for parcel history. Dispatch does not accept address changes, trigger delivery actions or use the depot directory to infer movement. Parcel Support owns escalation for missing scans.

See [[adr:0001-retain-confirmed-scans]] for the cache boundary and [[ddr:0002-show-scan-time]] for how old results are presented.
