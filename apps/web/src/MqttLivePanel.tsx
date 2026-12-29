import { useEffect, useState } from "react";
import { Activity, RefreshCw, Wifi, WifiOff } from "lucide-react";

type Reading = {
  id: string; device_code: string; device_name: string; channel_code: string;
  channel_name: string; value: number | boolean | null; unit: string | null;
  quality: string; recorded_at: string; received_at: string;
};
const API_URL = (import.meta.env.VITE_API_URL ?? "http://localhost:3000").replace(/\/$/, "");

export default function MqttLivePanel() {
  const [rows, setRows] = useState<Reading[]>([]);
  const [online, setOnline] = useState(false);
  const [error, setError] = useState("");
  const [updatedAt, setUpdatedAt] = useState<Date | null>(null);

  useEffect(() => {
    let active = true;
    const load = async () => {
      try {
        const response = await fetch(`${API_URL}/api/v1/mqtt-telemetry/latest?limit=50`);
        if (!response.ok) throw new Error(`Backend вернул HTTP ${response.status}`);
        const data = (await response.json()) as Reading[];
        if (!active) return;
        setRows(data); setOnline(true); setError(""); setUpdatedAt(new Date());
      } catch (e) {
        if (!active) return;
        setOnline(false); setError(e instanceof Error ? e.message : "Не удалось получить данные");
      }
    };
    void load();
    const timer = window.setInterval(() => void load(), 3000);
    return () => { active = false; window.clearInterval(timer); };
  }, []);

  return (
    <section className="panel" style={{ marginBottom: 24, padding: 22 }}>
      <div className="panel-heading" style={{ marginBottom: 16 }}>
        <div><h2>Входящая телеметрия MQTT</h2><p>Последние измерения из Backend · обновление каждые 3 секунды</p></div>
        <span className={`status-label ${online ? "online" : "critical"}`} style={{ display: "inline-flex", alignItems: "center", gap: 6 }}>
          {online ? <Wifi size={15} /> : <WifiOff size={15} />}{online ? "Backend доступен" : "Нет связи с Backend"}
        </span>
      </div>
      {error && <p role="alert" style={{ color: "#f87171", marginBottom: 12 }}>{error}. Проверь, запущен ли API на {API_URL}.</p>}
      {!error && rows.length === 0 && <p style={{ color: "#94a3b8", padding: "12px 0" }}><Activity size={16} style={{ verticalAlign: "middle", marginRight: 8 }} />Пока измерений нет. Запусти датчик или MQTT-симулятор.</p>}
      {rows.length > 0 && <div style={{ overflowX: "auto" }}>
        <table style={{ width: "100%", borderCollapse: "collapse", textAlign: "left", fontSize: 13 }}>
          <thead><tr style={{ color: "#94a3b8", borderBottom: "1px solid #334155" }}>{["Время получения", "Устройство", "Канал", "Значение", "Качество"].map((h) => <th key={h} style={{ padding: "10px 8px", whiteSpace: "nowrap" }}>{h}</th>)}</tr></thead>
          <tbody>{rows.map((r) => <tr key={r.id} style={{ borderBottom: "1px solid #26364a" }}>
            <td style={{ padding: "11px 8px", whiteSpace: "nowrap" }}>{new Date(r.received_at).toLocaleString()}</td>
            <td style={{ padding: "11px 8px" }}><strong>{r.device_code}</strong><div style={{ color: "#94a3b8" }}>{r.device_name}</div></td>
            <td style={{ padding: "11px 8px" }}>{r.channel_code}<div style={{ color: "#94a3b8" }}>{r.channel_name}</div></td>
            <td style={{ padding: "11px 8px", fontWeight: 700 }}>{String(r.value ?? "—")} {r.unit ?? ""}</td>
            <td style={{ padding: "11px 8px" }}><span className={`status-label ${r.quality === "GOOD" ? "online" : "warning"}`}>{r.quality}</span></td>
          </tr>)}</tbody>
        </table>
      </div>}
      <div style={{ color: "#64748b", fontSize: 12, marginTop: 12, display: "flex", alignItems: "center", gap: 6 }}><RefreshCw size={13} />{updatedAt ? `Последнее обновление: ${updatedAt.toLocaleTimeString()}` : "Ожидание данных"} · записи из PostgreSQL</div>
    </section>
  );
}
