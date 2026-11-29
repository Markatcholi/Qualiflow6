import type { ReactNode } from "react";

export default function MasterDataSection({ title, id, children }: {
  title: string;
  id?: string;
  children: ReactNode;
}) {
  return (
    <details id={id} style={{
      marginBottom: 12,
      border: "1px solid #cbd5e1",
      borderRadius: 10,
      background: "#fff",
    }}>
      <summary style={{
        cursor: "pointer",
        padding: "14px 16px",
        fontSize: 16,
        fontWeight: 700,
        color: "#1e293b",
      }}>
        {title}
      </summary>
      <div style={{ padding: "4px 16px 16px" }}>{children}</div>
    </details>
  );
}
