export const SCAR_NOTIFICATION_LABELS: Record<string,string> = {
 plan_returned:"Action plan returned",
 plan_accepted:"Action plan accepted",
 implementation_returned:"Implementation returned",
 implementation_accepted:"Implementation accepted",
 effectiveness_ineffective:"Additional implementation required",
 closure_rework:"Additional implementation required",
 closed:"SCAR closed",
 deadline_reminder:"Supplier response reminder",
};
type Message = {kind:string;company_name:string;scar_number:string;due_date:string|null};
export function scarNotificationEmail(row:Message,link:string,returnLink?:string|null){
 const label=SCAR_NOTIFICATION_LABELS[row.kind];
 if(!label)throw new Error("Invalid SCAR notification kind.");
 const text=row.kind==="closed"
  ? "Your SCAR has been closed. You may view your authorized response history in read-only mode."
  : row.kind==="deadline_reminder"
   ? "A response is due for your assigned SCAR. Please check the current portal instructions."
   : "An update is available for your assigned SCAR. Please sign in to view the current status and any action required.";
 return {
  subject:"QualiSphere — "+label,
  text:row.company_name+" — "+row.scar_number+"\n\n"+text+
   (row.due_date?"\n\nResponse deadline: "+row.due_date:"")+
   "\n\nSecure supplier portal: "+link+"\n\nThis one-time access link expires 24 hours after it was first prepared."+(returnLink?"\n\nTo request another link later: "+returnLink:""),
 };
}
