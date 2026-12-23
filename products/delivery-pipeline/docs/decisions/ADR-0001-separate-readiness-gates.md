# Evaluate security and quality independently for each service

## Decision

Build an API operation table once, then use the same operation indexes for gateway routes and backend bindings. Run the [[component:Security gate]] and [[component:Quality gate]] on the planned service. Keep all findings and require both sets of checks to pass before a service is ready.

## Rationale

A single portfolio average can obscure a service with failing tests. Stopping at the first finding makes a reviewer repeat the run to discover independent problems. Keeping service results separate gives each owner a complete set of corrective actions without losing evidence from the rest of the portfolio.

## Consequences

A service with 99 percent coverage can still fail on a critical finding. A portfolio containing that service remains blocked even if every other service passes. The report records the applied policy and source digest so a later reviewer can distinguish a changed declaration from changed release criteria.

The release owner must still verify the test and security evidence against the actual build. An advisory control reference in a stage record grants no permission to deploy.
