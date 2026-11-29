// Recharges, factures, produits numériques, chargement de carte.
// Aucune API de fournisseur n'est inventée: SERVICE_ADAPTER_READY=true + SERVICE_PROVIDER_API_URL/KEY ne doivent être activés
// qu'après adaptation de l'appel ci-dessous au contrat réel de votre fournisseur.
import { authUser, admin, json, preflight, configRequired, moduleState, env } from "../_shared/util.ts";

const MODULE: Record<string, string> = { airtime: "airtime", bill: "bills", digital: "digital", card_load: "cards" };

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { kind, provider, target, amount, currency, meta } = await req.json().catch(() => ({}));
  if (!MODULE[kind]) return json({ ok: false, message: "Type invalide" }, 400);
  const sb = admin();
  const miss = ["SERVICE_PROVIDER_API_URL", "SERVICE_PROVIDER_API_KEY"].filter((k) => !env(k));
  if (env("SERVICE_ADAPTER_READY") !== "true") miss.push("SERVICE_ADAPTER_READY=true");
  if (miss.length || (await moduleState(sb, MODULE[kind])) !== "operationnel") return configRequired("Service", miss.length ? miss : ["activer le module"]);

  const { data: o, error } = await au.client.rpc("create_service_order", { p_kind: kind, p_provider: provider, p_target: target, p_amount: amount, p_currency: currency, p_meta: meta ?? {} });
  if (error) return json({ ok: false, message: error.message }, 400);
  try {
    const r = await fetch(`${env("SERVICE_PROVIDER_API_URL").replace(/\/$/, "")}/orders`, {  // ← À ADAPTER au contrat du fournisseur
      method: "POST", headers: { Authorization: `Bearer ${env("SERVICE_PROVIDER_API_KEY")}`, "Content-Type": "application/json" },
      body: JSON.stringify({ kind, provider, target, amount, currency, reference: o.reference }),
    });
    const body = await r.json().catch(() => ({}));
    if (r.ok) { await sb.rpc("finalize_service_order", { p_reference: o.reference, p_success: true, p_provider_ref: String(body.reference ?? ""), p_error: null }); return json({ ok: true, reference: o.reference }); }
    if (r.status >= 400 && r.status < 500) { await sb.rpc("finalize_service_order", { p_reference: o.reference, p_success: false, p_provider_ref: null, p_error: `Refus (${r.status})` }); return json({ ok: false, message: "Refusé par le fournisseur. Fonds libérés." }, 422); }
    throw new Error(`HTTP ${r.status}`);
  } catch (_e) {
    await sb.from("service_orders").update({ status: "en_traitement" }).eq("reference", o.reference);
    return json({ ok: true, reference: o.reference, status: "en_traitement", message: "Commande en cours de vérification. Fonds réservés." });
  }
});
