# Retain confirmed scans for 30 days

Status: Proposed

The carrier sometimes times out during a support call. Querying it on every attempt leaves the agent without any evidence. Replicating parcel history would retain addresses we never need.

Store only the latest [[data:Handoff]] per parcel. Retain it for 30 days from the scan timestamp. Enforce expiry on read and delete expired records daily. A refresh must never extend the original expiry.

Test the boundary at exactly 30 days and verify that carrier timeouts cannot resurrect expired scans. Revisit the window after measuring how often agents need older evidence.
