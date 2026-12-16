# NCMR functional permission cutover
Do not merge or activate in isolation. Reuse Receiving Inspection registry, role mapping and editor. No changes to Receiving Inspection.
## Required before release
- Review all NCMR entry points including Receiving Inspection linked initiation; preserve its workflow, and explicitly resolve whether initiator permission is required for that path.
- Verify tenant resolution precedes owner guard; validate draft creation and owner reassignment atomicity.
- Reconcile existing open owners and pending tasks using explicit role IDs; do not grant by name or silently change historical records.
- Complete read permission enforcement, direct mutation allowlists, legacy collaboration task purpose, owner workspace and role-name UI dependencies.
- Verify MRB special VP Quality rules and independent verification requirements.
- Review staged SQL dependencies and RPC grants, build TypeScript, test in isolated environment, then prepare atomic migration and rollback.
## Acceptance
Positive and negative tests for each of seven permissions; renamed role; combined roles; disabled role/module/company; cross-tenant actor and assignee; direct API bypass; existing investigation collaboration; returned Rework same ID and attachments; MRB rejection and superseded cycle; owner verification and closure; Receiving Inspection regression.
No tests claimed passed by this checklist.
