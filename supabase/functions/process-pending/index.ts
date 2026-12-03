// Tâche planifiée (GitHub Actions toutes les 5 min): réconcilie les dépôts et traite la file des retraits.
// Protégée par l'en-tête x-cron-secret (secret CRON_SECRET). Un seul décaissement par passage (limite de cadence du service).
import { admin, json, env } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";
import { reconcileDeposit, applyOutcome } from "../_shared/payments.ts";

Deno.serve(async (req) => {
  const secret = env("CRON_SECRET");
  if (!secret || req.headers.get("x-cron-secret") !== secret) return json({ ok: false }, 401);
  if (gw.GATEWAY_REQUIRED.some((k) => !env(k))) return json({ ok: false, state: "configuration_requise" }, 503);
  const sb = admin();
  const out = { deposits_checked: 0, deposits_confirmed: 0, deposits_expired: 0, withdrawals_checked: 0, withdrawals_settled: 0, executed: 0 };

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
  for (const w of wds ?? []) {
    out.withdrawals_checked++;
    if (w.status === "en_attente" && executedOne) continue;                          // cadence: 1 exécution / passage
    const o = await gw.runPayout({ reference: w.reference, amount: Number(w.amount), method: w.provider, phone: String(w.phone) });
    if (w.status === "en_attente") executedOne = true;
    if (o.state !== "retry") { await applyOutcome(sb, w.reference, o); out.withdrawals_settled++; }
    if (o.state === "confirmed" || o.state === "failed") out.executed++;
  }
  return json({ ok: true, ...out });
});
