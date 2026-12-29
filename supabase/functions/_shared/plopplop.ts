// Passerelle de paiement (encaissements et décaissements MonCash / NatCash).
// Le fournisseur n'est jamais nommé dans l'application: URL et identifiants sont des secrets Edge Functions.
import { env, hmacHex, safeEqual } from "./util.ts";

export const GATEWAY_REQUIRED = ["GATEWAY_BASE_URL", "GATEWAY_CLIENT_ID", "GATEWAY_CLIENT_SECRET"];
export class GatewayRejected extends Error { code?: string; constructor(m: string, code?: string) { super(m); this.code = code; } }
const msgOf = (d: any) => String(d?.message ?? d?.error ?? d?.raw ?? "").slice(0, 140);

const base = () => env("GATEWAY_BASE_URL").replace(/\/+$/, "");
type Resp = { status: number; data: any };

// Requête HTTP/1.1 écrite à la main: l'en-tête part exactement sous la forme "Authorization" (fetch le met en minuscules).
async function exactCase(method: string, url: string, body: unknown, bearer: string): Promise<Resp> {
  const u = new URL(url);
  const enc = new TextEncoder(), dec = new TextDecoder();
  const payload = body === undefined ? new Uint8Array() : enc.encode(JSON.stringify(body));
  const conn = await Deno.connectTls({ hostname: u.hostname, port: Number(u.port || 443) });
  const timer = setTimeout(() => { try { conn.close(); } catch { /* déjà fermée */ } }, 25000);
  try {
    const head = enc.encode(`${method} ${u.pathname}${u.search} HTTP/1.1\r\nHost: ${u.host}\r\nAuthorization: Bearer ${bearer}\r\nContent-Type: application/json\r\nAccept: application/json\r\nAccept-Encoding: identity\r\nContent-Length: ${payload.length}\r\nConnection: close\r\n\r\n`);
    for (const part of [head, payload]) {
      for (let o = 0; o < part.length;) o += await conn.write(part.subarray(o));
    }
    let text = "";
    const buf = new Uint8Array(8192);
    // latin1: un caractère par octet, pour découper correctement avant de décoder en UTF-8
    while (true) {
      const n = await conn.read(buf);
      if (n === null) break;
      for (let i = 0; i < n; i++) text += String.fromCharCode(buf[i]);
    }
    const cut = text.indexOf("\r\n\r\n");
    const headers = text.slice(0, cut).toLowerCase();
    let raw = text.slice(cut + 4);
    if (headers.includes("transfer-encoding: chunked")) {
      let out = "";
      while (raw.length) {
        const eol = raw.indexOf("\r\n");
        const size = parseInt(raw.slice(0, eol), 16);
        if (!size) break;
        out += raw.slice(eol + 2, eol + 2 + size);
        raw = raw.slice(eol + 4 + size);
      }
      raw = out;
    }
    let data: any = {};
    try { data = JSON.parse(dec.decode(Uint8Array.from(raw, (c) => c.charCodeAt(0)))); } catch { /* réponse non JSON */ }
    const status = Number(text.split(" ")[1]);
    if (!status) throw new Error("GATEWAY_NO_RESPONSE");
    return { status, data };
  } finally {
    clearTimeout(timer);
    try { conn.close(); } catch { /* déjà fermée */ }
  }
}

async function call(method: "GET" | "POST", path: string, body?: unknown, bearer?: string): Promise<Resp> {
  const r = await fetch(`${base()}/${path}`, {
    method, signal: AbortSignal.timeout(25000),
    headers: { "Content-Type": "application/json", Accept: "application/json", ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await r.json().catch(() => ({}));
  // 401 = rien n'a été exécuté: un second essai est sans risque de doublon.
  if (r.status === 401 && bearer) return await exactCase(method, `${base()}/${path}`, body, bearer);
  return { status: r.status, data };
}

export const normalizePhone = (p: string) => {
  const d = String(p ?? "").replace(/\D/g, "");
  if (d.length === 8) return "509" + d;
  return d;
};
export const MIN_DEPOSIT_HTG = 20;

// ===== ENCAISSEMENT =====
export async function createPayment(p: { reference: string; amount: number; method: string; phone?: string }) {
  if (p.amount < MIN_DEPOSIT_HTG) throw new GatewayRejected(`Montant minimum: ${MIN_DEPOSIT_HTG} HTG`);
  const ussd = !!p.phone;
  const body: Record<string, unknown> = { client_id: env("GATEWAY_CLIENT_ID"), refference_id: p.reference, montant: p.amount, payment_method: ussd ? `${p.method}_ussd` : p.method };
  if (ussd) body.phone_number = normalizePhone(p.phone!);
  const r = await call("POST", "api/paiement-marchand", body);
  if (r.status === 200 && r.data?.status === true) return { url: (r.data.url as string | null) ?? null, transactionId: String(r.data.transaction_id) };
  if ([400, 404, 405].includes(r.status)) throw new GatewayRejected(`HTTP ${r.status}: ${msgOf(r.data) || "demande refusée"}`, String(r.status));
  throw new Error(`GATEWAY_UNCERTAIN_${r.status}`);       // 429 / 503 / autre: incertain
}

export interface PaymentState { confirmed: boolean; amount: number; transactionId: string; reference: string }
/** null = transaction introuvable. */
export async function verifyPayment(q: { reference?: string; transactionId?: string }): Promise<PaymentState | null> {
  const body: Record<string, unknown> = { client_id: env("GATEWAY_CLIENT_ID") };
  if (q.transactionId) body.transaction_id = q.transactionId; else body.refference_id = q.reference;
  const r = await call("POST", "api/paiement-verify", body);
  if (r.status === 404 || (r.status === 200 && r.data?.status === false)) return null;
  if (r.status !== 200) throw new Error(`GATEWAY_UNCERTAIN_${r.status}`);
  return { confirmed: String(r.data.trans_status).toLowerCase() === "ok", amount: Number(r.data.montant), transactionId: String(r.data.transaction_id), reference: String(r.data.refference_id ?? q.reference ?? "") };
}

// Signature des webhooks: en-tête X-Webhook-Signature = "sha256=" + HMAC-SHA256(corps brut, client_secret)
export async function webhookSignatureOk(raw: string, header: string | null) {
  const secret = env("GATEWAY_CLIENT_SECRET");
  if (!secret || !header) return false;
  return safeEqual(header.trim().toLowerCase(), "sha256=" + (await hmacHex(secret, raw)));
}

// ===== DÉCAISSEMENT (3 étapes + signature) =====
async function auth(): Promise<string> {
  const r = await call("POST", "api/auth/marchand", { client_id: env("GATEWAY_CLIENT_ID"), client_secret: env("GATEWAY_CLIENT_SECRET") });
  if (r.status === 200 && r.data?.token) return r.data.token as string;
  throw new Error(`GATEWAY_AUTH_${r.status}`);
}
export async function availableBalance(token?: string): Promise<number> {
  const t = token ?? await auth();
  const r = await call("GET", "api/marchand/balance", undefined, t);
  if (r.status !== 200) throw new Error(`GATEWAY_BALANCE_${r.status}`);
  return Number(r.data?.data?.available_balance ?? 0);
}
export type PayoutOutcome =
  | { state: "confirmed"; providerRef: string; providerFee?: number }
  | { state: "failed"; message: string }
  | { state: "pending"; message: string }       // exécuté ou possiblement exécuté: ne PAS libérer les fonds
  | { state: "retry"; message: string };         // rien n'a été exécuté: réessayer plus tard

function mapWithdrawStatus(s: string, ref: string, fee?: number): PayoutOutcome {
  const v = String(s).toLowerCase();
  if (v === "success") return { state: "confirmed", providerRef: ref, providerFee: fee };
  if (v === "failed" || v.startsWith("rembours")) return { state: "failed", message: "Retrait non abouti" };
  return { state: "pending", message: "Retrait en cours de traitement" };
}
export async function verifyWithdrawal(token: string, reference: string): Promise<PayoutOutcome | null> {
  const r = await call("POST", "api/withdraw/marchand/verify", { reference }, token);
  if (r.status === 404) return null;
  if (r.status !== 200) throw new Error(`GATEWAY_UNCERTAIN_${r.status}`);
  return mapWithdrawStatus(r.data?.data?.status, String(r.data?.data?.transaction_id ?? ""), undefined);
}

export async function runPayout(w: { reference: string; amount: number; method: "moncash" | "natcash"; phone: string }): Promise<PayoutOutcome> {
  let token: string;
  try { token = await auth(); } catch { return { state: "retry", message: "Service momentanément indisponible" }; }
  // 1) La référence existe-t-elle déjà ? (reprise après timeout, aucun doublon possible)
  try { const ex = await verifyWithdrawal(token, w.reference); if (ex) return ex; } catch (e) { return { state: "retry", message: "Vérification impossible pour le moment [" + String((e as Error).message).slice(0, 60) + "]" }; }
  // 2) Trésorerie suffisante ? (marge pour les frais du prestataire)
  try {
    const margin = Number(env("GATEWAY_PAYOUT_MARGIN_PCT") || "5") / 100;
    if (await availableBalance(token) < w.amount * (1 + margin)) return { state: "retry", message: "Liquidités du service insuffisantes pour le moment" };
  } catch { /* solde illisible: le prestataire refuse lui-même un retrait sans provision (INSUFFICIENT_BALANCE) */ }
  // 3) Jeton signé puis exécution
  const recipient = normalizePhone(w.phone);
  const ts = Math.floor(Date.now() / 1000);
  const sig = await hmacHex(env("GATEWAY_CLIENT_SECRET"), [w.amount, w.method, recipient, w.reference, ts].join("|"));
  const body = { amount: w.amount, method: w.method, recipient, reference: w.reference };
  try {
    const t2 = await call("POST", "api/auth/marchand/withdrawal-token", { ...body, timestamp: ts, withdrawal_signature: sig }, token);
    if (t2.status !== 200 || !t2.data?.withdrawal_token) return { state: "retry", message: `Autorisation de retrait refusée [HTTP ${t2.status} ${t2.data?.error_code ?? ""} ${String(t2.data?.message ?? "").slice(0, 80)}]` };
    const r = await call("POST", "api/withdraw/marchand", body, t2.data.withdrawal_token);
    const code = String(r.data?.error_code ?? "");
    if (r.status === 200 && r.data?.success) return { state: "confirmed", providerRef: String(r.data.data?.transaction_id ?? ""), providerFee: Number(r.data.data?.fee ?? 0) };
    if (r.status === 429 || code === "WITHDRAWAL_COOLDOWN") return { state: "retry", message: "File d'attente: traitement dans quelques minutes" };
    if (code === "INSUFFICIENT_BALANCE" || code === "METHOD_NOT_CONFIGURED" || code === "TOKEN_ALREADY_USED" || r.status === 401) return { state: "retry", message: `Service momentanément indisponible [HTTP ${r.status} ${code}]` };
    if (r.status === 409 || code === "DUPLICATE_REFERENCE") { const ex = await verifyWithdrawal(token, w.reference); return ex ?? { state: "pending", message: "Vérification en cours" }; }
    if (r.status === 400 && (code === "API_TRANSFER_FAILED" || r.data?.data?.status === "failed")) return { state: "failed", message: "Numéro invalide ou transfert refusé" };
    return { state: "pending", message: "Résultat en cours de vérification" };
  } catch {
    // incertain: on contrôle par référence, sinon on laisse en traitement (fonds réservés)
    try { const ex = await verifyWithdrawal(token, w.reference); if (ex) return ex; } catch { /* ignore */ }
    return { state: "pending", message: "Résultat en cours de vérification" };
  }
}

/** Test pas à pas de la passerelle (aucun secret n'est renvoyé). Utilisé par le panneau d'administration. */
export async function diagnose(): Promise<{ step: string; ok: boolean; detail: string }[]> {
  const out: { step: string; ok: boolean; detail: string }[] = [];
  const miss = GATEWAY_REQUIRED.filter((k) => !env(k));
  out.push({ step: "Secrets de la passerelle", ok: miss.length === 0, detail: miss.length ? `manquants: ${miss.join(", ")}` : "tous présents" });
  if (miss.length) return out;
  let token = "";
  try {
    const r = await call("POST", "api/auth/marchand", { client_id: env("GATEWAY_CLIENT_ID"), client_secret: env("GATEWAY_CLIENT_SECRET") });
    token = r.data?.token ?? "";
    out.push({ step: "Authentification marchand (Client ID + secret)", ok: r.status === 200 && !!token, detail: r.status === 200 && token ? "identifiants acceptés" : `HTTP ${r.status}: ${msgOf(r.data)}` });
  } catch (e) { out.push({ step: "Authentification marchand", ok: false, detail: "service injoignable: " + String(e).slice(0, 100) }); }
  if (token) {
    try {
      const r = await call("GET", "api/marchand/balance", undefined, token);
      const d = r.data?.data;
      out.push({ step: "Solde prépayé (liquidités pour les retraits)", ok: r.status === 200, detail: r.status === 200 ? `disponible: ${d?.available_balance} ${d?.currency}${d?.is_active === false ? " — compte inactif" : ""}` : `HTTP ${r.status}: ${msgOf(r.data)}` });
    } catch (e) { out.push({ step: "Solde prépayé", ok: false, detail: String(e).slice(0, 100) }); }
  }
  try {
    const r = await call("POST", "api/paiement-verify", { client_id: env("GATEWAY_CLIENT_ID"), refference_id: "KATKOB-DIAG-0" });
    out.push({ step: "Vérification des paiements (Client ID)", ok: [200, 404].includes(r.status), detail: [200, 404].includes(r.status) ? "Client ID reconnu (référence de test introuvable: normal)" : `HTTP ${r.status}: ${msgOf(r.data)}` });
  } catch (e) { out.push({ step: "Vérification des paiements", ok: false, detail: String(e).slice(0, 100) }); }
  out.push({ step: "Retraits activés (GATEWAY_PAYOUT_ENABLED)", ok: env("GATEWAY_PAYOUT_ENABLED") === "true", detail: env("GATEWAY_PAYOUT_ENABLED") === "true" ? "oui" : "non: mettre true pour ouvrir les retraits" });
  return out;
}
