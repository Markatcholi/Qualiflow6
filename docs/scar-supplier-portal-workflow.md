# SCAR supplier portal — implementation contract

## Scope and rollout

SCAR remains the existing supplier quality module and record register. This incremental rollout must not expose external accounts to QMS or change existing SCAR histories. Phase 1 adds configurable permissions, manual contact email entry and private storage only. No supplier is invited, no new permission enforcement is enabled, and existing roles and records remain operational. Subsequent phases implement commands, email delivery, supplier portal, internal review/task integration, and activation after readiness checks. Test the complete flow together after implementation.

## Roles and assignments

Use stable permission codes, scoped to the active company. Internal employees enter an email in a text input, not an employee selector; validate active membership, employee status and the specific functional permissions on the server. Supplier selected from supplier register; contact email typed for each SCAR, never inherited from supplier profile or automatically selected. Supplier profile is unchanged. A supplier recipient is neither a regular employee nor a tenant membership.

- Coordinator: view, coordinate, create, own, issue, review, verify.
- Owner: view, create, own, issue, review, verify.
- Approver: view, approve assigned closure.
- Viewer: view.
- Legacy SCAR User remains a view-only preset; legacy administrator retirement is deferred until activation readiness.
- Customer roles may combine permissions. No role name or job title authorizes a workflow operation.

## Workflow

| Stage | Actor | Required action / next state |
|---|---|---|
| Draft | SCAR owner | Document issue; select supplier; assign internal owner; enter supplier contact email and plan response deadline. |
| Plan pending | Supplier | Immediate containment/correction, root cause, proposed corrective actions, planned completion date, supporting evidence, electronic submission. |
| Plan review | SCAR owner | Accept plan (implementation pending) or return with supplier-visible feedback; new plan cycle. |
| Implementation pending | Supplier | Document completed actions, actual implementation dates, evidence, electronically submit. Plan snapshot remains read-only. |
| Implementation review | SCAR owner | Accept implementation (effectiveness pending) or return with feedback; new implementation cycle. |
| Effectiveness pending | Assigned internal employee | Record verification method, outcome and objective evidence; ineffective result must route for additional action. |
| Closure review | Assigned authorized approver | Review completed record, approve with electronic signature or return for additional action. |
| Closed | System | Lock history and notify supplier; supplier sees only its authorized closed SCAR and its own response history. |

Each supplier submission has an immutable phase/cycle snapshot, identity, timestamp and signature meaning. Return feedback visible to supplier is distinct from confidential internal notes. Owner must not edit the supplier's submitted response. Accepting an action plan is not accepting completed implementation. The server will enforce stage transitions; direct changes to legacy status fields must not bypass them after activation. Existing linked Audit/NCMR initiation paths must respect SCAR initiation permission and must not send automatically.

## External access and evidence

Supplier authentication will use dedicated, SCAR-scoped, server-side one-time email challenge and short-lived session credentials (not general Supabase Auth employee sessions, and no employee membership). Use cryptographically random tokens, store SHA-256 digests only, expire/consume the challenge atomically, and validate current unrevoked grant and active issuing tenant on every operation. Session cookie must be Secure, HttpOnly, SameSite and limited to the vendor portal path. Reassignment revokes old grants, challenges and sessions. Do not return the token in logs or analytics; exchange it for a cookie and remove it from the URL. Rate-limit initiation and verification and give generic invalid/expired responses. No public listing or broad supplier-wide grant is inferred from email or supplier organization. A dashboard may eventually list only separately authenticated/authorized assignments.

Private schema `qualisphere_supplier_portal` has no privileges for anon, authenticated or service_role and RLS is enabled. Later, narrowly scoped server-only database commands must use explicit grants, check the caller/session, validate tenant/record relationships, and return only the supplier-visible projection. Internal QMS commands must use the signed-in internal employee and functional permission checks, not trust a submitted email. No general table access or public storage bucket. Evidence uploads/downloads must be private, authorization checked per record, phase, cycle and attachment, and tied to immutable submission metadata. Internal notes never appear in the external projection.

Email notifications use existing server-side Resend infrastructure, after database issuance/return/closure transaction commits; issuance and delivery status must be distinguishable and retryable without duplicating access grants. Supplier response due reminders, submission routed to internal workspace, effectiveness assignments and closure decisions will be wired in later phases.

## Final activation checklist

- Configure roles and assignment eligibility; ensure independent assigned approver.
- Validate legacy records and pending tasks without rewriting previously signed evidence.
- Test direct/API access, tenant boundaries, revoked/expired/replayed tokens, unauthorized files, wrong recipients, return cycles, immutable history, email retries, assignment validation, and closure gating.
- Confirm new-company inheritance and existing-company rollout readiness before activating.

## Phase 3 deployment notes

Phase 3 introduces the supplier plan form, save-draft and signed submission, immutable phase/cycle history, owner/coordinator accept or return, and implementation deadline from the accepted plan. The supplier signs using the authenticated recipient email, typed name and explicit submission attestation; server records timestamp and signature meaning. This is the submission attestation, not a claim that final electronic-signature validation is complete. Returned plans create a new cycle. Prior submissions stay read-only; confidential internal notes are returned only through the employee-authorized RPC. A recipient replacement does not transfer the old grant's draft or submission history.

Apply `docs/staged/scar-portal-plan.sql` after Phase 3 is merged and the Phase 2 SQL is applied. Retain the activation hold: no tenant or supplier is enabled by this migration. Private attachment handling for both the plan and implementation phases is scheduled with Phase 4, and no external access is permitted before that work and full security verification. Phase 6 owns employee workspace tasks, reminders/notifications, legacy status enforcement and activation. No existing SCAR or supplier record is changed by this migration.

## Phase 4 deployment notes

Phase 4 adds plan supporting evidence, required implementation evidence, the supplier's completed actions and actual completion date, signed implementation submission, immutable response/attachment history and owner/coordinator acceptance or return. Acceptance advances to effectiveness verification; return increments only the implementation response cycle. The current recipient sees accepted corrective actions and the committed deadline as case work instructions; a replacement recipient does not gain access to the former recipient's drafts, signatures, submission history or attachments. Confidential notes are restricted to authorized internal viewers.

Private bucket `scar-portal-evidence` is server-only. Each attachment reservation binds tenant, SCAR, grant, phase and cycle; the server computes SHA-256, uploads without overwrite, and confirms the reserved object's size before marking it ready. Evidence is bound to the signed response in the same database transaction; submitted files cannot be removed through the portal. Downloads are authorized per attachment, proxied as attachment-only no-store responses, and hash-verified. Phase 4 supports PDF, PNG, JPEG, DOCX and XLSX up to 3 MiB (ten files per response cycle); the cap accommodates the current serverless request/response limit. Format checks are not an antivirus or malware scan. Abandoned or interrupted uploads remain inaccessible; add monitored orphan storage cleanup and evaluate larger-file/malware controls before commercial activation. Supporting evidence is optional at plan stage and at least one confirmed evidence file is required to sign implementation.

Apply `docs/staged/scar-portal-implementation-evidence.sql` after Phase 4 merges and Phase 3 is installed. It creates a dedicated bucket; existing storage policies and records are otherwise unchanged. Do not activate tenants yet. Runtime testing must include file-type and size rejection, direct Storage/API denial, revoked and cross-record sessions, current-cycle upload/delete/download, incomplete upload recovery, evidence-required implementation, sign/return history, hash integrity, and correct stage transitions. Phase 5 adds internal effectiveness verification, assigned approval and closure; Phase 6 handles notifications, task routing, legacy write enforcement, activation and final tests.

## Phase 5 deployment notes

Phase 5 adds separately assigned internal effectiveness verification and independent closure approval. Owner/Coordinator enters the assignee's email, due date and reason; server validates functional permissions, active membership and current cycle. The verifier records actual verification date (not before implementation), method, findings, objective evidence reference, effective/ineffective outcome and optional private evidence attachments. Verification evidence uses the existing dedicated server-only SCAR bucket and is hash-verified, cycle-scoped and locked to the signed verification. A signed effective result advances to closure review only. An ineffective result requires supplier-visible feedback and a revised implementation deadline, starts a new supplier implementation cycle and preserves the signed verification. No automatic closure occurs.

The independent closure approver must be distinct from the owner, assigned verifier, and current accepted plan/implementation reviewer; eligibility is checked again at decision. Approve locks the portal record and mirrors the closed status and actor/time to the SCAR register in one transaction. Return requires a reason and may request further supplier implementation (supplier feedback and revised deadline) or a new internal verification, retaining every prior signed cycle. Only explicitly supplier-visible rework feedback, deadline and closure date are added to the external projection; verification findings, internal attachments and closure comments remain internal.

Internal signature confirmation uses the signed-in employee identity, typed matching email, explicit fixed-meaning attestation and server timestamp, consistent with current QMS approval workflow. It is not password re-authentication or a claim of Part 11 compliance; electronic signature validation remains required before commercial activation. A narrow transaction-authorized database guard blocks direct status/closure changes and deletion for activated portal cases, and legacy edit controls are hidden or read-only for portal-managed records. Phase 6 must complete legacy initiation/write protection, task routing, notifications, expired-session/revocation and closed read-only re-invitation handling, abandoned-file cleanup, role/config validation, and comprehensive testing before activating any tenant.

Apply `docs/staged/scar-portal-effectiveness-closure.sql` after Phase 5 merge and Phase 4 installation. Do not activate tenants as part of this migration. Verification and approval are intentionally unavailable until activation. Existing SCAR histories and supplier profiles remain unchanged.

## Phase 6A deployment notes

Phase 6A derives current employee My Workspace work directly from the activated tenant's private SCAR case stage, cycle and eligible assignee. SCAR owner issuance/review, verification and independent approval are actionable only while their respective stage is pending; missing or invalid finalization assignments route to the owner or eligible coordinator. Closing, returning or reassignment changes the derived task automatically. No duplicate generic approval-task rows are generated, and the generic workspace reassign action is disabled for these tasks. Activated tenant legacy workspace entries are retained only for non-portal records in the selected company, and unactivated tenants continue legacy behavior. Active tenant SCAR access fails closed if the task projection cannot load. Where no internal review SLA was specified, no artificial due date is manufactured.

A closed portal SCAR can receive a fresh read-only access link for its same current authorized recipient. Owner/Coordinator must have stable ownership and issue permissions. The grant cannot be changed or recreated on a closed case; stage, signatures and closure history remain unchanged. The email identifies read-only access, and does not expose internal findings. No external email is sent merely by staging or applying this migration.

Apply `docs/staged/scar-portal-workspace-closed-access.sql` only after the corrected Phase 5 migration is successfully installed. Phase 6B still needs supplier event/deadline delivery, legacy initiation/write restrictions, abandoned-file cleanup, controlled activation and comprehensive runtime verification. Do not activate any tenant yet.
