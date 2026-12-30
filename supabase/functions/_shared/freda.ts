// Passerelle de paiement KATKOB: Freda Pay (https://issuing.fredapay.com/docs). Seul secret requis: FREDA_SECRET_KEY.
import { admin, env } from "./util.ts";

import { GatewayRejected } from "./plopplop.ts";
export const MIN_DEPOSIT_HTG = 20;
export const normalizePhone = (p: string) => {
  const d = String(p ?? "").replace(/\D/g, "");
  return d.length === 8 ? "509" + d : d;
};

async function call(method: "GET" | "POST", path: string, body?: unknown): Promise<{ status: number; data: any }> {
  const r = await fetch(`https://api.fredapay.com/v1/${path}`, {
    method,
    headers: { Authorization: `Bearer ${env("FREDA_SECRET_KEY")}`, "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(25000),
  });
  return { status: r.status, data: await r.json().catch(() => ({})) };
}
const why = (d: any) => String(d?.error?.code ?? d?.code ?? "") + " " + String(d?.error?.message ?? d?.message ?? "").slice(0, 100);

export async function createPayment(p: { reference: string; amount: number; method: string; phone?: string }) {
  if (p.amount < MIN_DEPOSIT_HTG) throw new GatewayRejected(`Montant minimum: ${MIN_DEPOSIT_HTG} HTG`);
  const ussd = false; // pas d'invite sur téléphone avec Freda: page de paiement
  const method = ussd ? "moncash_ussd" : p.method === "kashpaw" ? "all" : p.method;
  const r = await call("POST", "payments", { amount: p.amount, method, reference: p.reference, ...(ussd ? { phone: normalizePhone(p.phone!) } : {}) });
  if ((r.status === 200 || r.status === 201) && r.data?.id) return { url: (r.data.checkout_url as string | null) ?? null, transactionId: String(r.data.id) };
  if (r.status >= 400 && r.status < 500 && r.status !== 429) throw new GatewayRejected(why(r.data));
  throw new Error("GATEWAY_UNAVAILABLE " + r.status);
}

export interface PaymentState { confirmed: boolean; amount: number; transactionId: string; reference: string }
export async function verifyPayment(q: { reference?: string; transactionId?: string }): Promise<PaymentState | null> {
  let id = q.transactionId;
  if (!id && q.reference) {
    const { data } = await admin().from("deposit_requests").select("provider_reference").eq("reference", q.reference).maybeSingle();
    id = data?.provider_reference ?? undefined;
  }
  if (!id?.startsWith("pay_")) return null;
  const r = await call("GET", `payments/${encodeURIComponent(id)}`);
  if (r.status === 404) return null;
  if (r.status !== 200) throw new Error("GATEWAY_UNAVAILABLE " + r.status);
  // La référence renvoyée doit être la nôtre: jamais de crédit sur le paiement d'un autre dépôt.
  if (q.reference && r.data.reference !== q.reference) return null;
  return { confirmed: r.data.status === "succeeded", amount: Number(r.data.amount), transactionId: String(r.data.id), reference: String(r.data.reference) };
}

export type PayoutOutcome =
  | { state: "confirmed"; providerRef: string; providerFee?: number }
  | { state: "failed"; message: string }
  | { state: "pending"; message: string }       // exécuté ou possiblement exécuté: ne PAS libérer les fonds
  | { state: "retry"; message: string };         // rien n'a été exécuté: réessayer plus tard

// Renvoyer la même référence renvoie le retrait existant: cet appel sert à créer ET à suivre, sans double envoi.
export async function runPayout(w: { reference: string; amount: number; method: "moncash" | "natcash"; phone: string }): Promise<PayoutOutcome> {
  let r;
  try {
    r = await call("POST", "payouts", { amount: w.amount, method: w.method, recipient: normalizePhone(w.phone), reference: w.reference });
  } catch { return { state: "pending", message: "Réponse non reçue, vérification en cours" }; }
  const st = r.data?.status;
  if (st === "success") return { state: "confirmed", providerRef: String(r.data.id), providerFee: Number(r.data.fee ?? 0) };
  if (st === "failed") return { state: "failed", message: String(r.data.failure_reason ?? "Retrait refusé") };
  if (st === "pending") return { state: "pending", message: "Retrait en cours d'envoi" };
  if (r.status >= 500) return { state: "pending", message: "Vérification en cours" };
  return { state: "retry", message: `Retrait non accepté [HTTP ${r.status} ${why(r.data)}]` };
}

export async function diagnose(): Promise<{ step: string; ok: boolean; detail: string }[]> {
  const out = [];
  try {
    const r = await call("GET", "balance");
    out.push({ step: "Clé Freda Pay et solde", ok: r.status === 200, detail: r.status === 200 ? `solde retirable: ${r.data?.gateway?.available} HTG` : `HTTP ${r.status} ${why(r.data)}` });
  } catch (e) { out.push({ step: "Connexion à Freda Pay", ok: false, detail: String((e as Error).message) }); }
  const on = Deno.env.get("GATEWAY_PAYOUT_ENABLED") === "true";
  out.push({ step: "Retraits activés (GATEWAY_PAYOUT_ENABLED)", ok: on, detail: on ? "oui" : "non" });
  return out;
}
