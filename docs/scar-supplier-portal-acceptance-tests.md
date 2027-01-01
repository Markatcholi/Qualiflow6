# SCAR supplier portal — comprehensive acceptance test protocol

**Status: planned, not executed.** Execute after Phase 6B deployment and database smoke checks, using one explicitly approved pilot test company, controlled test addresses and separate internal identities. Never invite actual suppliers during readiness testing. Capture record numbers and actual evidence in the test record. No tenant-wide commercial go-live is implied.

## Preconditions

- Phase 1–6B and owner-governance migrations present and GitHub/Vercel builds successful. Confirm legacy SCAR count and histories unchanged, zero unintended tenant activations, SCAR storage private, app and cron environments correctly connected.
- Test tenant module enabled; verify stable functional permission assignments (renamed custom role, inactive role/employee, owner with verify/approve, coordinator, and optional delegated approver); record pilot activation approval. Do not change roles in a frozen customer production tenant.
- Establish separate employee and supplier test mailboxes, no shared credentials; verify owner, coordinator, optional delegated verifier/approver, viewer, unauthorized internal employee and second tenant test identity. Confirm Resend sender, existing cron and site URL. Use an explicitly approved test supplier and linked NCMR/Audit records.
- Document initial reminder schedule and applicable electronic-signature requirements. This protocol is functional testing, not formal regulatory validation.

| ID | Test | Expected result |
|---|---|---|
| SG-01 | Read/create via register as viewer, unauthorized employee, renamed custom creator and authorized creator; confirm one required description and no manual title, then try direct REST insert and cross-company supplier/NCMR/Audit link. | Stable permissions and tenant boundary, no role-name authorization; only same-company authorized draft creation. |
| SG-02 | Initiate linked SCAR from NCMR and Audit; attempt with missing destination create permission; select supplier on draft and change it before issuance. | Draft only, no email sent; unauthorized initiation fails, former contact cleared, no copied supplier response. |
| SG-03 | Direct PATCH status, root cause, supplier response, supplier linkage, tenant, identity, closed flag or DELETE on new portal draft and issued SCAR. | Denied even before assignment, after issuance, and after closure; legacy open/closed behavior separately verified. |
| SG-04 | Create draft, assign eligible owner manually; reject wrong-company, inactive or non-owner email; check workspace ownership task and authorized reassignment. | Correct one actionable task; role/tenant/assignment enforced, no generic task reassign. |
| SG-05 | Issue with typed contact; inspect email path, one-time token, expired/replayed/wrong token, wrong company and employee session isolation. | Supplier sees only authorized case; no employee account; invalid/replayed token denied. |
| SG-06 | Save supplier draft, optional plan evidence, sign plan, incorrect signature/attestation, simultaneous submit, returned plan and new cycle. | One immutable signed history entry per cycle; confidential notes not externally visible. |
| SG-07 | Accept plan and confirm owner review task clears; supplier sees accepted plan and implementation deadline; submit actual action/evidence. | Distinct implementation stage and deadline; evidence mandatory, signed implementation independent from plan. |
| SG-08 | Upload bad type/size, cross-case attachment, wrong recipient, unauthorized Storage read, corrupt hash, delete signed evidence. | Enforced private metadata/storage and no unauthorized download, mutation or public bucket access. |
| SG-09 | Return implementation, check cycle-specific draft/evidence, accept revised implementation. | Prior history preserved, latest cycle only actionable, verification requires accepted implementation. |
| SG-10 | Confirm verification automatically routes to eligible owner without separate assignment; test optional invalid delegation, date before actual completion, missing objective evidence, wrong actor/signature; record ineffective verification. | Only assigned eligible actor can verify; signed ineffective outcome requires supplier feedback and revised due date, restarts implementation. No automatic due date. |
| SG-11 | Complete additional implementation and effective verification as owner; confirm same owner automatically receives closure task and may approve. Test optional delegate, wrong actor, missing approval permission, and owner reassignment. | Same eligible assigned owner may verify and close; only assigned authorized approver can decide, including delegate when explicitly assigned. Ownership transfer moves owner-held tasks but retains distinct delegates. |
| SG-12 | Owner or assigned approver returns to verification and supplier rework branches; complete effective verification and approve closure with a separate signature. | Fresh cycles, open state until valid signed approval; atomic register closure, immutable histories. |
| SG-13 | Closed supplier access with new same-recipient one-time link; try new contact, write or edit draft/evidence. | Existing authorized recipient read-only, no new grant, no reopening. |
| SG-14 | Reassign supplier mid-workflow; test previous challenge/session/evidence, new recipient scope and existing grant retention. | Old grant revoked, replacement cannot read old recipient history; safe current instructions only. |
| SG-15 | Employee notifications for assignment, plan/implementation submission, verifier and approver; review due and role removal. | Current eligible employee notice, single derived actionable task, task clears at stage change. |
| SG-16 | Supplier return/acceptance, rework and closure email; verify outbox state, secure recipient, expiry, provider retry and duplicate claim attempts. | Correct generic link, same recipient/phase/cycle, idempotent retry, stale job superseded, no confidential content. |
| SG-17 | Run scheduled reminder with controlled test dates for before/due/overdue offsets and repeat same day; revoked or inactive tenant/case. | One message per offset/current grant/cycle, no stale or duplicate job, no unauthorized email. |
| SG-18 | Create interrupted/discarded unsigned uploads; test cleanup after age threshold; inspect signed file hashes and metadata retained. | Abandoned unsigned storage only removed, signed files and audit metadata preserved, retry failure recorded. |
| SG-19 | Repeat tenant isolation with another active company, viewer/no-role and inactive employee, test direct API and custom role rename. | All private supplier data/employee operations scoped by active company and stable functional permissions. |
| SG-20 | Inspect legacy SCAR register, supplier profile, existing roles, linked records, workspace tasks and dashboards. | Baseline intact; no legacy conversion, no unwanted role or employee assignment, KPI parity reviewed. |
| SG-21 | Pause test tenant/module and check access tokens, current sessions, pending emails; return to controlled test state only if authorized. | Access and notification stop, existing portal history remains locked. |

Record pass/fail, actual result, test account/record IDs, timestamp and evidence for each. Stop on a security or data-integrity failure; do not activate another tenant. Full customer rollout requires formal approval beyond this pilot.

## Access renewal extension

| ID | Test | Expected result |
|---|---|---|
| SG-22 | Issue a new test SCAR after renewal migration; inspect delivery and challenge expiry. | First recipient link is valid 30 days; one-time exchange; session remains eight hours. Existing challenge expiry is unchanged. |
| SG-23 | Save a valid draft, sign out, open the return link, enter exact recipient email, use fresh email link. | Generic response; fresh 24-hour single-use link; same grant, same draft/evidence, no employee membership. |
| SG-24 | Request with wrong email or random reference, repeat within five minutes, exceed per-case/email limit. | No unauthorized delivery or grant, generic response, bounded recovery attempts; valid existing invitation/session not invalidated. |
| SG-25 | Test recovery after recipient reassignment, company/module deactivation, overdue deadline, closed case and delivery failure. | Revoked/disabled access denied; overdue authorized case available; closed read-only; failure logged and retriable after cooldown. |

The enhanced stage workflow is separately described in `docs/scar-supplier-portal-enhanced-workflow.md`; execute its full test plan on a new case after the complete workflow is deployed. Preserve the original pilot.

## Enhanced workflow (V2) — activation and acceptance checklist

Only start after the Phase 5A application deployment and staged integration migration have been verified. Do not enable any customer tenant. An existing pilot record is not a V2 test record.

### Database acceptance before activation

- Verify activation is empty, the existing pilot remains V1 with its original stage/contact/grant, and private activation/marker tables are inaccessible to browser roles.
- In an isolated rollback-only transaction, use a synthetic new draft created before temporary tenant activation and a new draft created after it. Assign the owner to both; verify V1 versus V2 selection at creation, not assignment. Roll back fixtures, activation, notifications, outbox jobs, generated numbers and test evidence metadata. No external email dispatch or storage uploads from the database fixture.
- With the actual stable permission checks, exercise separate initial response, review/return, investigation, action approval, supplier proposal, owner agreement version, return and re-signing, implementation evidence, review, supplier effectiveness result, customer verification, and separate signed closure. Reject skipped stage, stale cycle, wrong agreement, failed applicable check, missing required evidence, incorrect signature, invalid session, unauthorized internal user and wrong-tenant access. Include both customer-check-required and N/A paths; verify return to internal verification, implementation and investigation. Use the browser acceptance to test actual file upload/download, not merely database evidence metadata.
- Confirm the stage-derived workspace task has the assigned employee, no generic reassign/duplicate task, disappears when awaiting the supplier, and changes correctly after a return. Verify queue events target only the active grant and are invalidated when stage/cycle/deadline or grant changes. Confirm reminders exclude undated steps and reviews. Verify signed cycles are measured separately against their original Due By, and the public register closes atomically. Verify all test records and temporary activation are rolled back before enabling the internal tenant.

### User end-to-end acceptance in QualiSphere Internal

1. Create a new SCAR with a description, supplier, manually entered test contact, severity/risk and chosen Initial Response Due By. Assign yourself as SCAR Owner. Issue explicitly. Verify invitation specifies 30 days and one use; save the secure return link. Open it as the test supplier, verify no internal company navigation or confidential notes.
2. Complete/save the initial response, submit signed, confirm owner review task and notification. Return once with feedback and revised due date; confirm supplier receives current status and resubmits. Accept with chosen Investigation Due By.
3. Submit signed investigation and proposed actions. Owner approves with chosen Implementation Due By. Confirm implementation cannot start yet. Supplier submits proposed effectiveness criteria, method, scope and evidence. Owner adds customer-side incoming inspection/recurrence criteria (or justified N/A for an alternate test); supplier returns a proposal once, then accepts exact revised signed version.
4. Supplier implements approved action, uploads objective files, signs actual completion. Owner reviews and accepts. Verify supplier performs signed effectiveness check only after accepted implementation. Submit measured results and evidence.
5. Test an ineffective result: owner cannot select effective on failed supplier/customer outcome; return for rework with explicit due date and feedback. Test changed implementation schedule requiring new agreement, or revised investigation requiring reapproval. Verify history and attachments remain read-only.
6. For effective results, owner completes agreed customer-side check and attaches evidence (or confirms agreed N/A). Sign effectiveness separately, then sign closure. Verify supplier gets read-only closed access, no further edit, and correct closure appears in the register.
7. Verify the register, My Workspace and Supplier Governance Dashboard reflect current stage/actor, current Due By and overdue status. Signed prior cycles retain original due dates and timeliness. Check notification delivery status, recovery after link consumption/expiry, and current recipient-only access. Confirm other tenants and original V1 record remain unchanged.

Record pass/fail per step and report discrepancies before customer-account beta testing. Actual delivery, attachment downloads and UI acceptance are not proved by static code regression tests.
