// Recharges et factures — 100 % automatique avec un fournisseur réel branché. Aucun mode manuel.
//  • Recharges: fournisseur d'API de recharges (secrets AIRTIME_*), module « airtime » sur ON.
//  • Factures: aucun fournisseur confirmé pour Haïti -> service indisponible tant qu'un contrat/API réel n'existe pas.
// Produits numériques: voir la fonction SQL purchase_digital_product (livraison instantanée depuis le stock).
import { authUser, admin, json, preflight, moduleState, configRequired, unavailable, missingEnv } from "../_shared/util.ts";
import { AIRTIME_REQUIRED, processAirtimeOrder } from "../_shared/airtime.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { kind, target, amount, currency } = await req.json().catch(() => ({}));
  const sb = admin();
  if (kind === "bill") return unavailable("Le paiement de factures n'est pas encore disponible: aucun fournisseur autorisé n'est branché.");
  if (kind !== "airtime") return json({ ok: false, message: "Type invalide" }, 400);
  const miss = missingEnv(AIRTIME_REQUIRED);
  if (miss.length || (await moduleState(sb, "airtime")) !== "operationnel") return configRequired("Recharges", miss.length ? ["configuration du fournisseur"] : ["activer le module dans l'administration"]);
  if (currency !== "HTG") return json({ ok: false, message: "Les recharges se commandent en HTG." }, 400);
  if (!(Number(amount) > 0)) return json({ ok: false, message: "Montant invalide" }, 400);

  const { data: o, error } = await au.client.rpc("create_service_order", { p_kind: "airtime", p_provider: "auto", p_target: String(target), p_amount: amount, p_currency: "HTG", p_meta: {} });
  if (error) return json({ ok: false, message: error.message }, 400);
  const r = await processAirtimeOrder(sb, o.reference);
  return json({ ...r, reference: o.reference }, r.ok || r.status === "echouee" ? 200 : 200);
});
