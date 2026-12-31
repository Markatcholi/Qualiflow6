"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { supabase } from "../../../lib/supabaseClient";
import { fetchScarAccess, hasScarPermission } from "../../../lib/scarAccess";
import { scarIssueDescription, scarIssuePreview } from "../../../lib/scarIssue";

export default function SupplierQualityScarsPage() {
  const [scars, setScars] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [canCreate,setCanCreate]=useState(false);
  const [enforced,setEnforced]=useState(false);
  const [accessError,setAccessError]=useState("");
  const [statusFilter, setStatusFilter] = useState("");
  const [riskFilter, setRiskFilter] = useState("");

  const fetchScars = async () => {
    setLoading(true);setCanCreate(false);setAccessError("");setScars([]);
    const tenantId=window.localStorage.getItem("qualisphere_active_tenant_id")||"";
    let portal=false;
    try{
      const access=await fetchScarAccess(tenantId);portal=access.enforced;setEnforced(portal);
      if(portal&&!hasScarPermission(access,"scar.view"))throw new Error("SCAR view permission required.");
      setCanCreate(!portal||hasScarPermission(access,"scar.create"));
    }catch(e:any){setAccessError(e?.message||"Unable to verify SCAR access.");setLoading(false);return;}
    let query = supabase
      .from("scars")
      .select("*")
      .eq("tenant_id",tenantId)
      .order("created_at", { ascending: false });
    if (riskFilter) query = query.eq("risk_level", riskFilter);

    const { data, error } = await query;

    if (error) {
      alert(error.message);
      setLoading(false);
      return;
    }

    let rows=data||[];
    if(portal){
      const state=await supabase.rpc("qualisphere_scar_register_state",{p_tenant_id:tenantId});
      if(state.error||!Array.isArray(state.data)){setAccessError("Unable to load current SCAR workflow stages.");setLoading(false);return;}
      const map=new Map<string,any>(state.data.map((r:any)=>[r.id,r]));
      if(rows.some(row=>row.portal_managed&&!map.has(row.id))){setAccessError("Unable to verify current SCAR workflow stages.");setLoading(false);return;}
      rows=rows.map(row=>row.portal_managed?{...row,status:map.get(row.id)?.stage||"draft",due_date:map.get(row.id)?.deadline||null}:row);
    }
    setScars(rows.filter(row=>!statusFilter||row.status===statusFilter));
    setLoading(false);
  };

  useEffect(() => {
    fetchScars();
  }, [statusFilter, riskFilter]);

  return (
    <main style={{ padding: "24px", fontFamily: "Arial" }}>
      <div style={{ display: "flex", justifyContent: "space-between", gap: "12px", flexWrap: "wrap" }}>
        <h1>Supplier Corrective Action Requests (SCARs)</h1>
        <div>
          <Link href="/supplier-quality-dashboard" style={{ marginRight: "12px" }}>Supplier Dashboard</Link>
          {canCreate&&<Link href="/supplier-quality/scars/new">Create SCAR</Link>}
        </div>
      </div>

      <section style={sectionStyle}>
        <h2>Filters</h2>

        <select value={statusFilter} onChange={(e) => setStatusFilter(e.target.value)} style={{ padding: "8px", marginRight: "10px" }}>
          <option value="">All Statuses</option>
          <option value="open">Open</option>
          {enforced&&<><option value="draft">Draft</option><option value="plan_pending">Supplier Plan Pending</option><option value="plan_review">Plan Review</option><option value="implementation_pending">Implementation Pending</option><option value="implementation_review">Implementation Review</option><option value="effectiveness_pending">Effectiveness Pending</option><option value="closure_review">Closure Review</option></>}
          <option value="supplier_response_pending">Supplier Response Pending</option>
          <option value="quality_review">Quality Review</option>
          <option value="effectiveness_check">Effectiveness Check</option>
          <option value="closed">Closed</option>
        </select>

        <select value={riskFilter} onChange={(e) => setRiskFilter(e.target.value)} style={{ padding: "8px", marginRight: "10px" }}>
          <option value="">All Risk Levels</option>
          <option value="low">Low</option>
          <option value="medium">Medium</option>
          <option value="high">High</option>
          <option value="critical">Critical</option>
        </select>

        <button onClick={() => { setStatusFilter(""); setRiskFilter(""); }}>Clear Filters</button>
      </section>

      {loading ? (
        <p>Loading SCARs...</p>
      ) : accessError ? <p role="alert">{accessError}</p> : scars.length === 0 ? (
        <p>No SCAR records found.</p>
      ) : (
        <section style={sectionStyle}>
          <table style={{ width: "100%", borderCollapse: "collapse" }}>
            <thead>
              <tr>
                <th style={thStyle}>SCAR Number</th>
                <th style={thStyle}>Supplier</th>
                <th style={thStyle}>Description</th>
                <th style={thStyle}>Status</th>
                <th style={thStyle}>Risk</th>
                <th style={thStyle}>Due Date</th>
                <th style={thStyle}>Linked NCMR</th>
                <th style={thStyle}>Open</th>
              </tr>
            </thead>
            <tbody>
              {scars.map((scar) => (
                <tr key={scar.id}>
                  <td style={tdStyle}>{scar.scar_number || "SCAR-PENDING"}</td>
                  <td style={tdStyle}>{scar.supplier_name || "N/A"}</td>
                  <td style={{...tdStyle,maxWidth:360,overflowWrap:"anywhere"}} title={scarIssueDescription(scar)}>{scarIssuePreview(scarIssueDescription(scar)) || "N/A"}</td>
                  <td style={tdStyle}>{scar.status || "open"}</td>
                  <td style={tdStyle}>{scar.risk_level || "N/A"}</td>
                  <td style={tdStyle}>{scar.due_date || "N/A"}</td>
                  <td style={tdStyle}>{scar.linked_ncmr_number || "N/A"}</td>
                  <td style={tdStyle}>
                    <Link href={`/supplier-quality/scars/${scar.id}`}>Open SCAR</Link>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </main>
  );
}

const sectionStyle: React.CSSProperties = { border: "1px solid #d1d5db", borderRadius: "10px", padding: "14px", marginBottom: "20px" };
const thStyle: React.CSSProperties = { border: "1px solid #d1d5db", padding: "10px", background: "#f3f4f6", textAlign: "left" };
const tdStyle: React.CSSProperties = { border: "1px solid #d1d5db", padding: "10px" };
