// Recharges téléphoniques (Digicel, Natcom Haïti) via une API d'agrégation de recharges.
// Le fournisseur n'est pas nommé: URLs et identifiants sont des secrets Edge Functions.
// Endpoints utilisés (documentation publique de l'API de recharges): OAuth2 client_credentials, détection automatique de l'opérateur
// (GET /operators/auto-detect/phone/{numéro}/countries/HT), envoi (POST /topups) avec customIdentifier = notre référence, statut.
// ⚠ À valider en SANDBOX avant toute activation réelle (AIRTIME_API_BASE = URL sandbox du fournisseur).
import { admin, env, touchProvider } from "./util.ts";

export const AIRTIME_REQUIRED = ["AIRTIME_API_BASE", "AIRTIME_AUTH_URL", "AIRTIME_CLIENT_ID", "AIRTIME_CLIENT_SECRET", "AIRTIME_SENDER_PHONE", "AIRTIME_ACCEPT_HEADER"];
type SB = ReturnType<typeof admin>;
const base = () => env("AIRTIME_API_BASE").replace(/\/+$/, "");
const accept = () => env("AIRTIME_ACCEPT_HEADER") || "application/json";
let cached: { t: string; exp: number } | null = null;
const msgOf = (d: any) => String(d?.message ?? d?.error ?? d?.errorCode ?? "").slice(0, 140);
export const phone509 = (p: string) => { const d = String(p ?? "").replace(/\D/g, ""); return d.length === 8 ? "509" + d : d; };

async function token(): Promise<string> {
  if (cached && cached.exp > Date.now() + 30_000) return cached.t;
  const r = await fetch(env("AIRTIME_AUTH_URL"), { method: "POST", headers: { "Content-Type": "application/json" }, signal: AbortSignal.timeout(20000),
    body: JSON.stringify({ client_id: env("AIRTIME_CLIENT_ID"), client_secret: env("AIRTIME_CLIENT_SECRET"), grant_type: "client_credentials", audience: base() }) });
  const d = await r.json().catch(() => ({}));
  if (!r.ok || !d.access_token) throw new Error(`AIRTIME_AUTH_${r.status}`);
  cached = { t: d.access_token, exp: Date.now() + Number(d.expires_in ?? 3000) * 1000 };
  return cached.t;
}
async function call(method: "GET" | "POST", path: string, body?: unknown) {
  const r = await fetch(`${base()}${path}`, { method, signal: AbortSignal.timeout(30000), headers: { Authorization: `Bearer ${await token()}`, Accept: accept(), "Content-Type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
  return { status: r.status, data: await r.json().catch(() => ({})) as any };
}

export type Outcome =
  | { state: "confirmed"; providerRef: string; operator?: string }
  | { state: "failed"; message: string }
  | { state: "pending"; providerRef?: string; message: string }   // possiblement exécuté: ne PAS libérer les fonds
  | { state: "retry"; message: string };                          // rien d'exécuté: réessayer plus tard

const map = (s: string): "confirmed" | "failed" | "pending" => { const v = String(s ?? "").toUpperCase(); return v === "SUCCESSFUL" ? "confirmed" : v === "FAILED" || v === "REFUNDED" ? "failed" : "pending"; };

/** Envoie une recharge. Appelée UNE seule fois par commande (verrou atomique en base). */
export async function sendTopup(o: { reference: string; target: string; amount: number }): Promise<Outcome> {
  try {
    const num = phone509(o.target);
    if (!/^509\d{8}$/.test(num)) return { state: "failed", message: "Numéro invalide (509 + 8 chiffres)" };
    const det = await call("GET", `/operators/auto-detect/phone/${num}/countries/HT`);
    if (det.status === 401 || det.status === 429 || det.status >= 500) return { state: "retry", message: "Service momentanément indisponible" };
    const operatorId = det.data?.operatorId ?? det.data?.id;
    if (det.status !== 200 || !operatorId) return { state: "failed", message: "Opérateur non reconnu pour ce numéro" };
    const sender = phone509(env("AIRTIME_SENDER_PHONE"));
    const r = await call("POST", "/topups", { operatorId, amount: o.amount, useLocalAmount: true, customIdentifier: o.reference, recipientPhone: { countryCode: "HT", number: num }, senderPhone: { countryCode: "HT", number: sender } });
    const code = String(r.data?.errorCode ?? "");
    if (r.status >= 200 && r.status < 300) {
      const st = map(r.data?.status), ref = String(r.data?.transactionId ?? "");
      if (st === "confirmed") return { state: "confirmed", providerRef: ref, operator: String(det.data?.name ?? "") };
      if (st === "failed") return { state: "failed", message: msgOf(r.data) || "Recharge refusée par l'opérateur" };
      return { state: "pending", providerRef: ref, message: "Recharge en cours de traitement" };
    }
    if (r.status === 401 || r.status === 429 || /BALANCE|INSUFFICIENT/i.test(code + msgOf(r.data))) return { state: "retry", message: "Service momentanément indisponible" };
    if (r.status >= 400 && r.status < 500) return { state: "failed", message: msgOf(r.data) || "Recharge refusée" };
    return { state: "pending", message: "Résultat en cours de vérification" };
  } catch { return { state: "pending", message: "Résultat en cours de vérification" }; }   // incertain: contrôlé ensuite par statut
}

/** Contrôle du statut chez le fournisseur (source de vérité pour clore une commande incertaine). */
export async function topupStatus(providerRef: string): Promise<Outcome | null> {
  if (!providerRef) return null;
  const r = await call("GET", `/topups/${providerRef}/status`);
  if (r.status !== 200) return null;
  const st = map(r.data?.status ?? r.data?.content?.status);
  return st === "confirmed" ? { state: "confirmed", providerRef } : st === "failed" ? { state: "failed", message: "Recharge non aboutie" } : { state: "pending", providerRef, message: "En cours" };
}

/** Exécute le cycle complet d'une commande de recharge (idempotent). */
export async function processAirtimeOrder(sb: SB, reference: string): Promise<{ ok: boolean; status: string; message?: string }> {
  const { data: o } = await sb.from("service_orders").select("*").eq("reference", reference).single();
  if (!o) return { ok: false, status: "inconnue" };
  if (["confirmee", "echouee", "annulee"].includes(o.status)) return { ok: o.status === "confirmee", status: o.status };
  let out: Outcome | null = null;
  if (!o.submitted) {
    const { data: got } = await sb.rpc("service_order_mark_submitted", { p_ref: reference });
    if (!got) return { ok: true, status: "en_traitement", message: "Commande déjà en cours." };
    out = await sendTopup({ reference, target: o.target, amount: Number(o.amount) });
    if (out.state === "retry") await sb.rpc("service_order_reset", { p_ref: reference });
    if (out.state === "pending" && out.providerRef) await sb.rpc("service_order_set_provider", { p_ref: reference, p_provider_ref: out.providerRef, p_status: "PENDING" });
  } else {
    try { out = await topupStatus(o.provider_reference); } catch { out = null; }
    if (!out) return { ok: true, status: "en_traitement", message: "Vérification en cours." };
  }
  if (out.state === "confirmed") { await sb.rpc("finalize_service_order", { p_reference: reference, p_success: true, p_provider_ref: out.providerRef, p_error: null }); await touchProvider(sb, "services"); return { ok: true, status: "confirmee", message: "Recharge effectuée." }; }
  if (out.state === "failed") { await sb.rpc("finalize_service_order", { p_reference: reference, p_success: false, p_provider_ref: null, p_error: out.message }); return { ok: false, status: "echouee", message: out.message + " Fonds libérés." }; }
  if (out.state === "retry") { await touchProvider(sb, "services", out.message); return { ok: true, status: "en_attente", message: "Votre recharge est en file d'attente et sera exécutée automatiquement." }; }
  return { ok: true, status: "en_traitement", message: out.message };
}

export async function diagnoseAirtime(): Promise<{ step: string; ok: boolean; detail: string }[]> {
  const out: { step: string; ok: boolean; detail: string }[] = [];
  const miss = AIRTIME_REQUIRED.filter((k) => !env(k));
  out.push({ step: "Recharges: secrets", ok: miss.length === 0, detail: miss.length ? `manquants: ${miss.join(", ")}` : "tous présents" });
  if (miss.length) return out;
  try { await token(); out.push({ step: "Recharges: authentification", ok: true, detail: "identifiants acceptés" }); }
  catch (e) { out.push({ step: "Recharges: authentification", ok: false, detail: String(e).slice(0, 100) }); return out; }
  try { const r = await call("GET", "/accounts/balance"); out.push({ step: "Recharges: solde du compte fournisseur", ok: r.status === 200, detail: r.status === 200 ? `${r.data?.balance} ${r.data?.currencyCode ?? ""}` : `HTTP ${r.status}: ${msgOf(r.data)}` }); }
  catch (e) { out.push({ step: "Recharges: solde", ok: false, detail: String(e).slice(0, 100) }); }
  out.push({ step: "Environnement", ok: true, detail: /sandbox/i.test(base()) ? "SANDBOX (aucune vraie recharge)" : "PRODUCTION (recharges réelles)" });
  return out;
}
