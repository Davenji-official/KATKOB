// API entreprises. Auth: header x-api-key. Routes: POST /business-api/payments, GET /business-api/payments/{code}
import { admin, json, preflight } from "../_shared/util.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const key = req.headers.get("x-api-key") ?? "";
  if (!key.startsWith("ktk_live_")) return json({ error: "API_KEY_INVALID" }, 401);
  const sb = admin();
  const { data: a, error: ae } = await sb.rpc("api_auth", { p_key: key });
  if (ae) return json({ error: ae.message }, ae.message.includes("RATE_LIMIT") ? 429 : 401);
  const parts = new URL(req.url).pathname.split("/").filter(Boolean);
  const i = parts.indexOf("payments");
  if (i < 0) return json({ error: "NOT_FOUND" }, 404);
  if (req.method === "POST" && parts.length === i + 1) {
    const b = await req.json().catch(() => ({}));
    const { data, error } = await sb.rpc("api_create_payment", { p_business: a.business_id, p_key: a.key_id, p_amount: b.amount, p_currency: b.currency, p_note: b.note ?? null, p_ext: b.external_ref ?? null });
    return error ? json({ error: error.message }, 400) : json(data, 201);
  }
  if (req.method === "GET" && parts.length === i + 2) {
    const { data, error } = await sb.rpc("api_get_payment", { p_business: a.business_id, p_key: a.key_id, p_code: parts[i + 1] });
    return error ? json({ error: error.message }, 404) : json(data);
  }
  return json({ error: "METHOD_NOT_ALLOWED" }, 405);
});
