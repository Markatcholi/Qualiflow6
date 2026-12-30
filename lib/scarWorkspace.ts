// Stage-derived SCAR tasks are not rows in approval_tasks and must never be
// reassigned using the generic workspace task mutation.
export type ScarWorkspaceState = {
 enforced:boolean;
 canView:boolean;
 legacyIds:string[];
 tasks:Array<Record<string,unknown>>;
};
export const deniedScarWorkspace:ScarWorkspaceState={enforced:true,canView:false,legacyIds:[],tasks:[]};
export const legacyScarWorkspace:ScarWorkspaceState={enforced:false,canView:false,legacyIds:[],tasks:[]};
export function normalizeScarWorkspace(value:unknown):ScarWorkspaceState {
 if(!value||typeof value!=="object")return deniedScarWorkspace;
 const v=value as Record<string,unknown>;
 if(v.enforced===false)return legacyScarWorkspace;
 if(v.enforced!==true||v.can_view!==true||!Array.isArray(v.legacy_ids)||!Array.isArray(v.tasks))return deniedScarWorkspace;
 return {enforced:true,canView:true,legacyIds:v.legacy_ids.filter((id):id is string=>typeof id==="string"),
  tasks:v.tasks.filter((t):t is Record<string,unknown>=>!!t&&typeof t==="object"&&t.scar_portal_task===true&&t.entity_type==="scar"&&typeof t.id==="string"&&typeof t.entity_id==="string")};
}
export function legacyScarTaskAllowed(state:ScarWorkspaceState,item:{entity_type?:unknown;workspace_item_type?:unknown;entity_id?:unknown;id?:unknown},owned=false):boolean{
 const isScar=String(item.entity_type||"").trim().toLowerCase()==="scar"||item.workspace_item_type==="owned_scar";
 if(!isScar)return true;
 if(!state.enforced)return true;
 return state.canView&&state.legacyIds.includes(String(owned?item.id:item.entity_id));
}
