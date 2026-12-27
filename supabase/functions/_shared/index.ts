// Tâche planifiée (GitHub Actions toutes les 5 min): réconcilie les dépôts et traite la file des retraits.
// Protégée par l'en-tête x-cron-secret (secret CRON_SECRET). Un seul décaissement par passage (limite de cadence du service).
import { admin, json, env } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";
import { reconcileDeposit, applyOutcome } from "../_shared/payments.ts";
import { getIssuer } from "../_shared/issuer.ts";
import { AIRTIME_REQUIRED, processAirtimeOrder } from "../_shared/airtime.ts";
import { processIssuance, refreshCardKyc, reconcileTransfer } from "../_shared/cardflow.ts";

Deno.serve(async (req) => {
  const secret = env("CRON_SECRET");
  if (!secret || req.headers.get("x-cron-secret") !== secret) return json({ ok: false }, 401);
  const sb = admin();
  const gwOk = !gw.GATEWAY_REQUIRED.some((k) => !env(k));
  const out = { cards_kyc: 0, issuances: 0, transfers: 0, balances: 0, deposits_checked: 0, deposits_confirmed: 0, deposits_expired: 0, withdrawals_checked: 0, withdrawals_settled: 0, executed: 0 };

  if (gwOk) {
  const cutoff = new Date(Date.now() - 45_000).toISOString();
  const { data: deps } = await sb.from("deposit_requests").select("*").in("status", ["en_attente", "en_traitement", "initiee"]).lt("created_at", cutoff).order("created_at").limit(60);
  for (const d of deps ?? []) {
    out.deposits_checked++;
    try {
      const x = await reconcileDeposit(sb, d);
      if (x.status === "confirmee") out.deposits_confirmed++;
      else if (Date.now() - new Date(d.created_at).getTime() > 72 * 3600_000) { await sb.rpc("mark_deposit", { p_reference: d.reference, p_status: "echouee", p_provider_ref: null, p_url: null, p_error: "Expiré (non payé)" }); out.deposits_expired++; }
    } catch { /* on réessaiera au prochain passage */ }
  }

  const { data: wds } = await sb.from("withdrawal_requests").select("*").in("status", ["en_attente", "en_traitement"]).order("created_at").limit(30);
  let executedOne = false;
  // Retraits désactivés = aucun envoi automatique (permet de payer à la main sans double paiement).
  for (const w of Deno.env.get("GATEWAY_PAYOUT_ENABLED") === "true" ? (wds ?? []) : []) {
    out.withdrawals_checked++;
    if (w.status === "en_attente" && executedOne) continue;                          // cadence: 1 exécution / passage
    const o = await gw.runPayout({ reference: w.reference, amount: Number(w.amount), method: w.provider, phone: String(w.phone) });
    if (w.status === "en_attente") executedOne = true;
    if (o.state !== "retry") { await applyOutcome(sb, w.reference, o); out.withdrawals_settled++; }
    if (o.state === "confirmed" || o.state === "failed") out.executed++;
  }
  }

  if (!AIRTIME_REQUIRED.some((k) => !env(k))) {   // commandes de recharge en attente ou à vérifier
    try {
      const { data: os } = await sb.from("service_orders").select("reference,created_at").eq("kind", "airtime").in("status", ["en_attente", "en_traitement"]).lt("updated_at", new Date(Date.now() - 20_000).toISOString()).order("created_at").limit(15);
      for (const o of os ?? []) {
        try { await processAirtimeOrder(sb, o.reference); (out as any).orders = ((out as any).orders ?? 0) + 1; } catch { /* prochain passage */ }
        if (Date.now() - new Date(o.created_at).getTime() > 2 * 3600_000) await sb.from("provider_events").insert({ provider: "services", event_type: "order_stuck", reference: o.reference, payload: {} });
      }
    } catch { /* ne bloque pas la tâche */ }
  }
  try { (out as any).splits_expired = (await sb.rpc("expire_open_splits")).data ?? 0; } catch { /* prochain passage */ }
  const issuer = getIssuer();
  if (issuer) {
    try {
      const { data: ks } = await sb.from("card_kyc_profiles").select("user_id").eq("provider_status", "en_cours").limit(20);
      for (const k of ks ?? []) { try { await refreshCardKyc(sb, issuer, k.user_id); out.cards_kyc++; } catch { /* prochain passage */ } }
      const { data: rs } = await sb.from("card_issuance_requests").select("reference").in("status", ["paiement_reserve", "creation_en_cours", "creee", "financement_en_cours"]).order("created_at").limit(10);
      for (const r of rs ?? []) { try { await processIssuance(sb, issuer, r.reference); out.issuances++; } catch { /* idem */ } }
      const { data: ts } = await sb.from("card_transfers").select("*").in("status", ["en_attente", "en_traitement"]).lt("created_at", new Date(Date.now() - 30_000).toISOString()).limit(20);
      for (const t of ts ?? []) { try { await reconcileTransfer(sb, issuer, t); out.transfers++; } catch { /* idem */ } }
      const { data: cs } = await sb.from("cards").select("id,issuer_card_token").eq("status", "active").not("issuer_card_token", "is", null).order("balance_synced_at", { ascending: true, nullsFirst: true }).limit(15);
      for (const c of cs ?? []) { try { const d = await issuer.details(c.issuer_card_token); await sb.rpc("card_reconcile_balance", { p_card: c.id, p_balance: d.balance }); out.balances++; } catch { /* idem */ } }
    } catch { /* ne bloque pas la tâche */ }
  }
  return json({ ok: true, ...out });
});
