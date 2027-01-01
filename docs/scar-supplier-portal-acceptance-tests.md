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
