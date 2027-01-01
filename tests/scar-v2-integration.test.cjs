const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
function load(p,deps={}){const h={};vm.runInNewContext(ts.transpileModule(read(p),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h,require:n=>deps[n]});return h;}
const response=load('lib/scarV2Response.ts'),effect=load('lib/scarV2Effectiveness.ts',{'./scarV2Response':response}),delivery=load('lib/scarV2Delivery.ts',{'./scarV2Response':response}),final=load('lib/scarV2Finalization.ts',{'./scarV2Response':response});
const presentation=load('lib/scarWorkflowPresentation.ts',{'./scarV2Response':response,'./scarV2Effectiveness':effect,'./scarV2Delivery':delivery,'./scarV2Finalization':final});
const notify=load('lib/scarNotificationContent.ts'),sql=read('docs/staged/scar-portal-v2-integration.sql');
function fn(name){const i=sql.toLowerCase().indexOf('function '+name+'(');assert.ok(i>=0,name);const sub=sql.slice(i),marker=sub.match(/AS (\$\$|\$function\$)/i)?.[1];assert.ok(marker,name);const start=sub.indexOf(marker);return sub.slice(0,sub.indexOf(marker,start+marker.length)+marker.length);}
test('V2 activation is dormant and version is immutably selected when the public record is created, not assigned',()=>{
 const mark=fn('qualisphere_supplier_portal.mark_v2_scar_initiation'),assign=fn('public.qualisphere_scar_assign_owner');
 assert.match(sql,/create table qualisphere_supplier_portal.scar_v2_activation/);
 assert.match(sql,/references public.scar_permission_activation\(tenant_id\)/);
 assert.match(sql,/create trigger scar_mark_v2_initiation after insert on public.scars/);
 assert.match(mark,/new.portal_managed and exists\(select 1 from qualisphere_supplier_portal.scar_v2_activation/);
 assert.match(mark,/values\(new.id,new.tenant_id\)/);
 assert.match(assign,/scar_v2_initiated v where v.scar_id=s.id and v.tenant_id=s.tenant_id/);
 assert.match(assign,/on conflict\(scar_id\) do update set owner_email=excluded.owner_email/);
 assert.doesNotMatch(assign,/set workflow_version|scar_v2_activation/);
 assert.doesNotMatch(sql,/insert into qualisphere_supplier_portal.scar_v2_activation|insert into public.scar_permission_activation|update public.scars\s+set|set workflow_version\s*=/i);
 assert.match(sql,/scar_v2_activation enable row level security/);assert.match(sql,/scar_v2_initiated enable row level security/);
 assert.match(sql,/revoke all on table qualisphere_supplier_portal.scar_v2_activation,qualisphere_supplier_portal.scar_v2_initiated from public,anon,authenticated,service_role/);
});
test('every private stage has one cycle, current responsible party and deadline; no artificial date for reviews or proposals',()=>{
 const f=fn('qualisphere_supplier_portal.scar_stage_context');
 const rows=[...f.matchAll(/\('([^']+)',([^,]+),([^,]+),'(supplier|internal|none)'\)/g)];
 const mapped=new Map(rows.map(m=>[m[1],{cycle:m[2],date:m[3],responsible:m[4]}]));
 const expected=['draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review','v2_effectiveness_proposal_pending','v2_effectiveness_proposal_review','v2_effectiveness_agreement_pending','v2_effectiveness_agreement_review','v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending','v2_closure_review','closed'];
 assert.equal(rows.length,expected.length);
 for(const stage of expected){assert.ok(mapped.has(stage),stage);assert.ok(presentation.SCAR_PORTAL_STAGE_LABELS[stage],stage);}
 for(const [stage,due] of [['v2_initial_pending','initial_response_due_date'],['v2_investigation_pending','investigation_due_date'],['v2_implementation_pending','implementation_due_date'],['v2_supplier_effectiveness_pending','effectiveness_due_date']]){
  assert.equal(mapped.get(stage).date,'(c).'+due);assert.equal(mapped.get(stage).responsible,'supplier');
 }
 for(const stage of ['v2_initial_review','v2_investigation_review','v2_effectiveness_proposal_pending','v2_effectiveness_proposal_review','v2_effectiveness_agreement_pending','v2_effectiveness_agreement_review','v2_implementation_review','closed'])assert.equal(mapped.get(stage).date,'null::date',stage);
 assert.equal(mapped.get('v2_customer_effectiveness_pending').date,'(c).customer_verification_due_date');
 assert.equal(mapped.get('v2_closure_review').date,'(c).closure_due_date');
 assert.equal(mapped.get('closed').responsible,'none');
});
test('notification dispatch rechecks current active grant, tenant, stage, cycle and selected date',()=>{
 const f=fn('qualisphere_supplier_portal.notification_current');
 assert.match(f,/g.id=\(n\).grant_id and g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null/);
 assert.match(f,/c.stage=\(n\).expected_stage/);assert.match(f,/\(n\).expected_cycle=ctx.cycle/);
 assert.match(f,/\(n\).due_date is not distinct from ctx.deadline/);assert.match(f,/ctx.responsible='supplier'/);
 assert.match(f,/t.status='active'/);assert.match(f,/scar_permission_activation/);assert.match(f,/m.module_code='scar' and m.is_enabled/);
 assert.match(f,/c.stage='closed' and \(n\).kind='closed'/);
});
test('all supplier action events queue current-grant, stage-scoped mail; no supplier email on internal-only repeat',()=>{
 const f=fn('qualisphere_supplier_portal.route_v2_scar_event');
 for(const [event,kind] of [['v2_initial_response_returned','v2_initial_returned'],['v2_initial_response_accepted','v2_initial_accepted'],['v2_investigation_returned','v2_investigation_returned'],['v2_investigation_accepted','v2_investigation_accepted'],['v2_effectiveness_agreement_proposed','v2_effectiveness_agreement_proposed'],['v2_effectiveness_agreement_accepted','v2_effectiveness_agreement_accepted'],['v2_implementation_returned','v2_implementation_returned'],['v2_implementation_accepted','v2_implementation_accepted'],['v2_effectiveness_ineffective','v2_effectiveness_ineffective'],['v2_closure_approved','closed']]){
  assert.ok(f.includes("when '"+event+"' then '"+kind+"'"),event);
  assert.ok(notify.SCAR_NOTIFICATION_LABELS[kind],kind);
  const msg=notify.scarNotificationEmail({kind,company_name:'Test Company',scar_number:'SCARTEST',due_date:null},'https://example.invalid/secure','https://example.invalid/return');
  assert.ok(msg.text.includes('24 hours'));assert.ok(msg.text.includes('request another link'));assert.ok(!msg.text.includes('Response deadline:'));
 }
 assert.match(f,/when 'v2_closure_returned' then case when ctx.responsible='supplier' then 'v2_closure_rework'/);
 assert.match(f,/revoked_at is null/);assert.match(f,/on conflict\(grant_id,dedupe_key\) do nothing/);
 assert.match(f,/email_kind,c.stage,ctx.cycle,ctx.deadline/);
 const payload=f.slice(f.indexOf('insert into qualisphere_supplier_portal.supplier_notifications'),f.indexOf('end if;\n end if;'));
 assert.doesNotMatch(payload,/internal_notes|supplier_feedback|protocol|customer_findings/);
 assert.match(fn('qualisphere_supplier_portal.route_portal_event'),/if c.workflow_version=2 then perform qualisphere_supplier_portal.route_v2_scar_event\(new\);return new; end if/);
});
test('reminders only apply to the dated current supplier action, with original deduplication and cadence',()=>{
 const f=fn('public.qualisphere_scar_enqueue_due_reminders');
 assert.match(f,/ctx.responsible='supplier' and ctx.deadline is not null/);
 assert.match(f,/d.deadline-current_date\) in \(7,3,1,0,-1,-3,-7\)/);
 assert.match(f,/'due:'\|\|d.stage\|\|':'\|\|d.cycle::text\|\|':'\|\|d.deadline::text/);
 assert.match(f,/on conflict\(grant_id,dedupe_key\) do nothing/);
});
test('internal notifications and workspace task routing agree on eligible owner, verifier or approver, without supplier tasks',()=>{
 const f=fn('public.qualisphere_scar_workspace'),e=fn('qualisphere_supplier_portal.route_v2_scar_event');
 assert.match(f,/where c.tenant_id=p_tenant_id and ctx.responsible='internal'/);
 for(const stage of ['v2_initial_review','v2_investigation_review','v2_effectiveness_proposal_review','v2_effectiveness_agreement_review','v2_implementation_review','v2_customer_effectiveness_pending','v2_closure_review'])assert.ok(f.includes(stage),stage);
 assert.match(f,/c.owner_email=actor and c.owner_eligible and c.owner_can_review/);
 assert.match(f,/c.effectiveness_owner_email=actor and perms @> array\['scar.verify'\]/);
 assert.match(f,/c.closure_approver_email=actor and perms @> array\['scar.approve'\]/);
 assert.match(f,/c.stage_cycle as task_cycle/);assert.match(f,/c.stage_deadline/);
 assert.match(f,/r.scar_id::text\|\|':'\|\|r.task_type\|\|':'\|\|r.task_cycle::text/);
 assert.match(f,/from routed r where r.actionable/);assert.doesNotMatch(f,/insert into public.approval_tasks/);
 assert.match(e,/target_email:=c.effectiveness_owner_email;target_permission:='scar.verify'/);
 assert.match(e,/target_email:=c.closure_approver_email;target_permission:='scar.approve'/);
 assert.match(e,/m.tenant_id=c.tenant_id and m.membership_status='active'/);
 assert.match(e,/public.qualisphere_scar_assignee_eligible\(c.tenant_id,m.user_email,'scar.coordinate'\)/);
});
test('register and supplier view use current due date; no private customer deadline leaked to supplier',()=>{
 const reg=fn('public.qualisphere_scar_register_state'),emp=fn('public.qualisphere_scar_portal_internal_state'),sup=fn('public.qualisphere_supplier_session_view');
 assert.match(reg,/ctx.deadline,'overdue',coalesce\(ctx.deadline<current_date,false\)/);
 assert.match(reg,/s.tenant_id=p_tenant_id and s.portal_managed/);
 assert.match(emp,/'current_deadline',ctx.deadline/);
 assert.match(sup,/'current_supplier_deadline',case when ctx.responsible='supplier' then ctx.deadline end/);
 assert.match(sup,/'supplier_action_pending',ctx.responsible='supplier'/);
 assert.match(sup,/'effectiveness_due_date',case when c.workflow_version=2 then c.effectiveness_due_date end/);
 assert.doesNotMatch(sup,/customer_verification_due_date|closure_due_date|effectiveness_owner_email|closure_approver_email/);
 assert.match(read('app/supplier-portal/page.tsx'),/Current Supplier Due By/);
 assert.match(read('app/supplier-quality/scars/page.tsx'),/Action Due By/);
});
test('historical signed cycle metrics are measured against immutable snapshots and overall elapsed closure time',()=>{
 const f=fn('public.qualisphere_scar_v2_metrics'),risk=fn('qualisphere_supplier_portal.scar_supplier_counts'),recalc=fn('public.recalculate_supplier_risk');
 assert.match(f,/s.submitted_at::date<=s.response_due_date/);
 assert.match(f,/s.submitted_at::date>s.response_due_date/);
 assert.match(f,/c.tenant_id=p_tenant_id and c.workflow_version=2/);
 assert.match(f,/c.responsible='supplier'/);assert.match(f,/closed_at-issued_at/);
 assert.match(f,/scar.view/);assert.match(sql,/grant execute on function public.qualisphere_scar_v2_metrics\(uuid\) to authenticated/);
 assert.match(risk,/ctx.responsible='supplier' and ctx.deadline<current_date/);
 assert.match(risk,/sp.tenant_id=p_tenant_id/);assert.match(recalc,/scar_supplier_counts\(v_tenant,p_supplier_id\)/);
 assert.match(recalc,/v_score:=\(v_open_scars\*10\)\+\(v_overdue_scars\*15\)\+\(v_not_effective_scars\*20\)/);
});
test('metrics projection parser fails closed on malformed or missing data',()=>{
 const valid={case_count:1,closed_count:0,average_closure_days:null,supplier_pending_count:1,supplier_overdue_count:0,internal_overdue_count:0,phases:Object.keys(presentation.SCAR_METRIC_LABELS).map(phase=>({phase,signed_count:0,on_time_count:0,late_count:0,pending_count:0,overdue_count:0})),supplier_counts:[{id:'test',open_scars:1,overdue_scars:0,not_effective_scars:0}]};
 assert.equal(presentation.isScarV2Metrics(valid),true);assert.equal(presentation.isScarV2Metrics(null),false);
 assert.equal(presentation.isScarV2Metrics({...valid,case_count:-1}),false);assert.equal(presentation.isScarV2Metrics({...valid,phases:[]}),false);
 assert.equal(presentation.isScarV2Metrics({...valid,supplier_counts:[{id:'test'}]}),false);
 assert.equal(presentation.scarResponsibleLabel('supplier'),'Supplier');
});
test('signed internal reviews kick only existing scoped dispatch and dashboard is tenant scoped',()=>{
 for(const name of ['ScarPortalV2ResponseReview','ScarPortalV2EffectivenessReview','ScarPortalV2DeliveryReview','ScarPortalV2Finalization'])assert.match(read('app/supplier-quality/scars/[id]/'+name+'.tsx'),/await dispatchScarUpdate\(tenantId,scarId\)/);
 const dash=read('app/scar/dashboard/page.tsx');
 assert.match(dash,/from\("suppliers"\).select\("id"\).eq\("tenant_id",tenantId\)/);
 assert.match(dash,/qualisphere_scar_v2_metrics/);assert.match(dash,/counts.get\(row.id\)/);
 assert.equal((sql.match(/\$\$/g)||[]).length%2,0);
});
