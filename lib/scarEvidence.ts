export const SCAR_EVIDENCE_LIMIT = 3 * 1024 * 1024;
export const SCAR_EVIDENCE_MAX_FILES = 10;
export const SCAR_EVIDENCE_BUCKET = "scar-portal-evidence";
export const SCAR_EVIDENCE_ACCEPT = ".pdf,.png,.jpg,.jpeg,.docx,.xlsx";
export const SCAR_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export type ScarEvidencePhase = "plan" | "implementation" | "initial_response" | "investigation" | "effectiveness_proposal" | "v2_implementation" | "supplier_effectiveness";
export type ScarEvidence = { id:string;name:string;byte_size:number;state:"ready"|"pending";uploaded_at:string|null };
export function isEvidencePhase(value:unknown):value is ScarEvidencePhase {return value==="plan"||value==="implementation"||value==="initial_response"||value==="investigation"||value==="effectiveness_proposal"||value==="v2_implementation"||value==="supplier_effectiveness";}
export function validEvidenceCycle(value:unknown):value is number {return typeof value==="number"&&Number.isSafeInteger(value)&&value>0&&value<=2147483647;}
export function safeEvidenceName(name:string):boolean {
  return name.trim()===name&&name.length>0&&name.length<=200&&!/[\x00-\x1f\x7f/\\]/.test(name);
}
export function evidenceMediaType(name:string,bytes:Uint8Array):string|null {
  if(!safeEvidenceName(name)||bytes.length===0||bytes.length>SCAR_EVIDENCE_LIMIT)return null;
  const ext=name.toLowerCase().split(".").pop();
  const begins=(prefix:number[])=>prefix.every((v,i)=>bytes[i]===v);
  if(ext==="pdf"&&begins([37,80,68,70,45]))return "application/pdf";
  if(ext==="png"&&begins([137,80,78,71,13,10,26,10]))return "image/png";
  if((ext==="jpg"||ext==="jpeg")&&begins([255,216,255]))return "image/jpeg";
  if(begins([80,75,3,4])){
    // Office document parts are present as ZIP entry names. This rejects generic
    // renamed ZIP files; it is a format check, not malware scanning.
    const zipNames=new TextDecoder("latin1").decode(bytes);
    if(!zipNames.includes("[Content_Types].xml"))return null;
    if(ext==="docx"&&zipNames.includes("word/document.xml"))return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
    if(ext==="xlsx"&&zipNames.includes("xl/workbook.xml"))return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  }
  return null;
}
