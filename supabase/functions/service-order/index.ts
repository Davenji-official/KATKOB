// Recharges, factures, produits numériques.
// Parcours: le client commande -> les fonds du portefeuille sont RÉSERVÉS -> livraison -> débit définitif (ou libération si refus).
//  • Mode AUTOMATIQUE: si un fournisseur est branché (SERVICE_ADAPTER_READY=true + SERVICE_PROVIDER_API_URL/KEY), l'appel part immédiatement.
//  • Mode ASSISTÉ (par défaut): la commande est enregistrée et traitée par l'équipe (Administration › Opérations › Commandes à traiter).
import { authUser, admin, json, preflight, moduleState, unavailable, env } from "../_shared/util.ts";

const MODULE: Record<string, string> = { airtime: "airtime", bill: "bills", digital: "digital" };

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { kind, provider, target, amount, currency, meta } = await req.json().catch(() => ({}));
  if (!MODULE[kind]) return json({ ok: false, message: "Type invalide" }, 400);
  const sb = admin();
  if ((await moduleState(sb, MODULE[kind])) !== "operationnel") return unavailable("Ce service est momentanément désactivé.");

  const { data: o, error } = await au.client.rpc("create_service_order", { p_kind: kind, p_provider: provider, p_target: target, p_amount: amount, p_currency: currency, p_meta: meta ?? {} });
  if (error) return json({ ok: false, message: error.message }, 400);

  const automatic = env("SERVICE_ADAPTER_READY") === "true" && !!env("SERVICE_PROVIDER_API_URL") && !!env("SERVICE_PROVIDER_API_KEY");
  if (!automatic) return json({ ok: true, mode: "assisted", reference: o.reference, message: "Commande enregistrée. Les fonds sont réservés; notre équipe la traite et vous notifie dès la livraison. En cas de refus, ils sont libérés." });

  try {
    const r = await fetch(`${env("SERVICE_PROVIDER_API_URL").replace(/\/$/, "")}/orders`, {  // ← à adapter au contrat réel du fournisseur
      method: "POST", headers: { Authorization: `Bearer ${env("SERVICE_PROVIDER_API_KEY")}`, "Content-Type": "application/json" },
      body: JSON.stringify({ kind, provider, target, amount, currency, reference: o.reference }),
    });
    const body = await r.json().catch(() => ({}));
    if (r.ok) { await sb.rpc("finalize_service_order", { p_reference: o.reference, p_success: true, p_provider_ref: String(body.reference ?? ""), p_error: null }); return json({ ok: true, mode: "automatic", reference: o.reference, message: "Commande exécutée." }); }
    if (r.status >= 400 && r.status < 500) { await sb.rpc("finalize_service_order", { p_reference: o.reference, p_success: false, p_provider_ref: null, p_error: `Refus (${r.status})` }); return json({ ok: false, message: "Refusé par le fournisseur. Fonds libérés." }, 422); }
    throw new Error(`HTTP ${r.status}`);
  } catch (_e) {
    // incertain: la commande reste en attente (fonds réservés) et passe en traitement assisté
    return json({ ok: true, mode: "assisted", reference: o.reference, message: "Commande en cours de vérification. Les fonds restent réservés." });
  }
});
