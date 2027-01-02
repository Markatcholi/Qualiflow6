// Current workflow presentation; deadlines are resolved by the database, never
// inferred from a prior response date or a hardcoded customer SLA.
import { V2_STAGE_LABELS } from "./scarV2Response";
import { V2_EFFECTIVENESS_LABELS } from "./scarV2Effectiveness";
import { V2_DELIVERY_LABELS } from "./scarV2Delivery";
import { V2_FINALIZATION_LABELS } from "./scarV2Finalization";
export const SCAR_PORTAL_STAGE_LABELS:Record<string,string>={
 draft:"Draft",plan_pending:"Corrective Action Plan Pending",plan_review:"Corrective Action Plan Under Review",
 implementation_pending:"Implementation Pending",implementation_review:"Implementation Under Review",
 effectiveness_pending:"Effectiveness Verification",closure_review:"Closure Review",closed:"Closed",withdrawn:"Withdrawn",
 ...V2_STAGE_LABELS,...V2_EFFECTIVENESS_LABELS,...V2_DELIVERY_LABELS,...V2_FINALIZATION_LABELS,
};
export type ScarResponsible="supplier"|"internal"|"none";
export type ScarCurrentWorkflow={current_deadline?:string|null;current_responsible?:ScarResponsible|null;current_overdue?:boolean;workflow_version?:number;withdrawn?:boolean};
export function scarStageLabel(stage:string|null|undefined){return stage?SCAR_PORTAL_STAGE_LABELS[stage]||stage.replace(/_/g," "):"—";}
export function scarResponsibleLabel(responsible:ScarResponsible|null|undefined){
 return responsible==="supplier"?"Supplier":responsible==="internal"?"Internal":"—";
}
export const SCAR_METRIC_LABELS:Record<string,string>={initial_response:"Initial Response",investigation:"Investigation and Corrective Action Proposal",v2_implementation:"Implementation",supplier_effectiveness:"Supplier Effectiveness Results"};
export type ScarPhaseMetric={phase:string;signed_count:number;on_time_count:number;late_count:number;pending_count:number;overdue_count:number};
export type ScarSupplierMetric={id:string;open_scars:number;overdue_scars:number;not_effective_scars:number};
export type ScarV2Metrics={case_count:number;closed_count:number;withdrawn_count?:number;average_closure_days:number|null;supplier_pending_count:number;supplier_overdue_count:number;internal_overdue_count:number;phases:ScarPhaseMetric[];supplier_counts:ScarSupplierMetric[]};
export function isScarV2Metrics(value:unknown):value is ScarV2Metrics {
 if(!value||typeof value!=="object")return false;
 const v=value as Record<string,unknown>;
 const unsigned=(x:unknown)=>typeof x==="number"&&Number.isSafeInteger(x)&&x>=0;
 const fields=["case_count","closed_count","supplier_pending_count","supplier_overdue_count","internal_overdue_count"];
 return fields.every(k=>unsigned(v[k]))&&(v.withdrawn_count===undefined||unsigned(v.withdrawn_count))&&(v.average_closure_days===null||typeof v.average_closure_days==="number"&&Number.isFinite(v.average_closure_days)&&v.average_closure_days>=0)
  &&Array.isArray(v.phases)&&v.phases.length===4&&v.phases.every(p=>p&&typeof p.phase==="string"&&SCAR_METRIC_LABELS[p.phase]&&["signed_count","on_time_count","late_count","pending_count","overdue_count"].every(k=>unsigned(p[k])))
  &&Array.isArray(v.supplier_counts)&&v.supplier_counts.every(p=>p&&typeof p.id==="string"&&["open_scars","overdue_scars","not_effective_scars"].every(k=>unsigned(p[k])));
}
