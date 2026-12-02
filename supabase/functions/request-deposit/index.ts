import { authUser, admin, json, preflight, configRequired, moduleState, missingEnv, touchProvider } from "../_shared/util.ts";
import * as moncash from "../_shared/moncash.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { provider, amount, currency, phone, target_currency } = await req.json().catch(() => ({}));
  const sb = admin();
  if (!["moncash", "natcash", "plopplop"].includes(provider)) return json({ ok: false, message: "Prestataire invalide" }, 400);

  // 1) Vérifier la configuration AVANT de créer quoi que ce soit
  if (provider === "moncash") {
    const miss = missingEnv(moncash.MONCASH_REQUIRED);
    if (miss.length || (await moduleState(sb, "moncash")) !== "operationnel") return configRequired("MonCash", miss.length ? miss : ["activer le module dans l'administration"]);
    if (currency !== "HTG") return json({ ok: false, state: "indisponible", message: "MonCash ne gère que les dépôts en HTG." });
  } else {
    return configRequired(provider === "natcash" ? "NatCash" : "Pay'm Plop Plop", [provider === "natcash" ? "NATCASH_API_URL" : "PLOPPLOP_API_URL", "contrat et API du prestataire"]);
  }

  // 2) Créer la demande (RPC avec le JWT de l'utilisateur: limites, frais, KYC appliqués côté serveur)
  const { data: dep, error } = await au.client.rpc("request_deposit", { p_provider: provider, p_amount: amount, p_currency: currency, p_phone: phone ?? null, p_target_currency: target_currency ?? null });
  if (error) return json({ ok: false, message: error.message }, 400);

  // 3) Appeler le prestataire
  try {
    const pay = await moncash.createPayment(Number(dep.amount), dep.reference);
    await sb.rpc("mark_deposit", { p_reference: dep.reference, p_status: "en_attente", p_provider_ref: null, p_url: pay.url, p_error: null });
    await touchProvider(sb, "moncash");
    return json({ ok: true, reference: dep.reference, fee: dep.fee, credit_amount: dep.credit_amount, credit_currency: dep.credit_currency, rate: dep.rate, payment_url: pay.url });
  } catch (e) {
    await sb.rpc("mark_deposit", { p_reference: dep.reference, p_status: "echouee", p_provider_ref: null, p_url: null, p_error: String(e) });
    await touchProvider(sb, "moncash", String(e));
    return json({ ok: false, message: "Le prestataire n'a pas accepté la demande. Aucun montant n'a été débité." }, 502);
  }
});
