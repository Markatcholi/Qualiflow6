# SCAR enhanced workflow — agreed implementation contract

## Rollout and data protection

The successful SCAR0000007 portal invitation/session pilot is preserved. Do not rewrite existing SCARs, signatures, grants, dates or legacy records. The access enhancement applies to current authorized grants and new invitations without changing existing challenge expiry. Implement the revised stage model for newly initiated SCARs through explicit workflow versioning; finish existing portal cases on their original workflow. Do not activate any additional tenant. Stage changes must be enforced in the database and tested against authorized and unauthorized actors before resuming the full internal pilot. The SCAR Owner retains end-to-end accountability; Coordinator provides reassignment and oversight; optional delegated employee permissions remain tenant-scoped, not role-name based.

## Access enhancement

- New recipient's first staff-issued invitation expires after 30 days and can only be exchanged once; manual resends, stage notifications and self-service renewal links expire after 24 hours. No automatic extension of existing invitation expiry or 8-hour sessions.
- All new invitation/notification emails include a separate return link and the same opaque recovery reference in the invitation fragment. The return link is a locator, not a credential. A supplier can also copy it from an authorized portal session.
- Supplier types their assigned email, requests a fresh single-use link, and resumes the same case, draft and attachment history. The service matches the exact unrevoked case grant, activated module/company and recipient email; no email is sent to arbitrary input and no new grant is created.
- Generic responses avoid exposing case/email existence. A request is limited to once per five minutes and six per 24 hours per grant; at most twelve recovery emails per 24 hours across grants for the same recipient. Existing challenge validity and sessions are not invalidated by a public access request. Only token digests are persisted; existing reassign/revoke checks still apply. Closed cases remain read-only for their current authorized recipients. Overdue dates never revoke authorized access. If a pre-enhancement email has no return link and its session is gone, the owner can send a fresh invitation once.
- Provider failure is recorded on the challenge; supplier may retry after the cooldown. No new background email retry schedule is introduced for self-service access; normal stage notification outbox is unchanged. Recovery is not an employee login.

## Workflow for new SCARs

| Stage | Action and actor | Due By and gating |
|---|---|---|
| Draft and issue | SCAR Owner describes problem, selects supplier, enters contact email manually, sets Initial Response Due By and explicitly issues | Customer-selected calendar date, no 7/30/90-day hardcoded deadline |
| Initial response pending | Supplier documents immediate containment, correction, affected scope and supporting evidence; submits signed response | Initial Response Due By |
| Initial response review | Owner accepts initial response and enters Investigation Due By, or returns with supplier-visible feedback and revised Initial Response Due By | No automatically manufactured internal review due date |
| Investigation pending | Supplier documents investigation, root cause, proposed corrective actions and proposed completion date; signs and submits | Investigation Due By |
| Investigation review | Owner approves corrective action proposal, records accepted implementation Due By; or returns with feedback and revised Investigation Due By | Only signed accepted proposal advances |
| Effectiveness proposal pending | Supplier proposes supplier-side effectiveness check: method, measurable acceptance criteria, monitoring/sample scope where applicable, required evidence, and proposed Due By | After corrective action approval, not before. No arbitrary duration |
| Effectiveness proposal review/agreement | Owner confirms/revises supplier-side criteria and adds optional customer-side verification (incoming inspection/recurrence monitoring or other applicable method), acceptance criteria, required evidence and agreed check Due By | Owner signs proposal; supplier signs acceptance of the agreed version or returns comments; owner can revise and resubmit. Both sign same approved version before proceeding |
| Implementation pending/review | Supplier implements approved corrective actions, submits actual completion date and objective implementation evidence. Owner accepts or returns with feedback and revised Implementation Due By | Implementation Due By; acceptance is not effectiveness approval |
| Supplier effectiveness results | Supplier executes its agreed process checks after implementation, records actual date, measurements/results against criteria, outcome and evidence; signs | Agreed effectiveness Due By; accepted implementation and agreed proposal required |
| Customer effectiveness verification | SCAR Owner reviews supplier results and completes customer-side check where applicable or documents why not applicable; signed effective/ineffective determination | Agreed plan, objective evidence and customer check criteria when applicable. An ineffective result returns for additional action |
| Closure | Owner separately signs closure after all agreed checks are complete and effective; or returns with reason | Atomic closure; immutable histories; supplier receives read-only access |

A supplier may save unsigned drafts and attachments while a stage is pending. The supplier cannot edit an accepted submission, read internal notes, or exercise an internal employee role. The owner cannot alter signed supplier responses. Returns increment phase cycles, retain past signed versions, set a new customer-selected deadline when a supplier action is required and notify only the current authorized recipient. Changes to an agreed effectiveness protocol require new explicit agreement and cannot silently modify prior criteria. If rework changes the corrective action or check protocol, return to the appropriate proposal/review phase rather than silently reusing obsolete criteria. Signed implementation and effectiveness results are distinct. Customer-side checks are not mandatory for every SCAR, but final effectiveness approval and closure remain customer responsibilities.

## Performance tracking

Report independent initial response, investigation and action proposal, implementation, effectiveness and overall closure timing from immutable submission/decision timestamps and the applicable cycle's Due By date. Show overdue status and reminders for the current supplier action only; keep prior deadlines/returns traceable. Do not make customer-specific default days or change customers' frozen role definitions. Existing active pilot remains scope-limited to QualiSphere Internal.

## Delivery stages

1. Access renewal (this PR).
2. Versioned initial response / investigation stages and per-stage due dates.
3. Supplier effectiveness proposal, owner review and customer-side additions, supplier signed agreement.
4. Implementation evidence and effectiveness results; owner verification/closure gates, role/assignment and return cycles.
5. Stage notifications, reminders, workspace and register, metrics, integration and comprehensive acceptance tests. Do not enable the new version until all stages and runtime checks are complete.
