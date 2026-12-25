import { authUser, admin, json, preflight, configRequired, moduleState, missingEnv, touchProvider } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { provider, amount, currency, phone, target_currency, ussd } = await req.json().catch(() => ({}));
  const sb = admin();
  if (!["moncash", "natcash", "kashpaw", "carte", "all"].includes(provider)) return json({ ok: false, message: "Moyen de paiement invalide" }, 400);
  const miss = missingEnv(gw.GATEWAY_REQUIRED);
  if (miss.length || (await moduleState(sb, provider === "natcash" ? "natcash" : "moncash")) !== "operationnel") return configRequired(provider === "natcash" ? "NatCash" : "MonCash", miss.length ? ["configuration du service"] : ["activer le module dans l'administration"]);
  if (currency !== "HTG") return json({ ok: false, state: "indisponible", message: "Les dépôts se font en HTG." });
  if (Number(amount) < gw.MIN_DEPOSIT_HTG) return json({ ok: false, message: `Montant minimum: ${gw.MIN_DEPOSIT_HTG} HTG` }, 400);
  if (ussd && !phone) return json({ ok: false, message: "Numéro de téléphone requis pour l'invite sur téléphone." }, 400);

  const { data: dep, error } = await au.client.rpc("request_deposit", { p_provider: provider, p_amount: amount, p_currency: currency, p_phone: phone ?? null, p_target_currency: target_currency ?? null });
  if (error) return json({ ok: false, message: error.message }, 400);
  try {
    const pay = await gw.createPayment({ reference: dep.reference, amount: Number(dep.amount), method: provider, phone: ussd ? phone : undefined });
    await sb.rpc("mark_deposit", { p_reference: dep.reference, p_status: "en_attente", p_provider_ref: pay.transactionId, p_url: pay.url, p_error: null });
    await touchProvider(sb, "gateway");
    await sb.from("provider_events").insert({ provider: "gateway", event_type: "deposit_created", reference: dep.reference, payload: { method: provider, ussd: !!ussd, has_url: !!pay.url, transaction_id: pay.transactionId } });
    return json({ ok: true, reference: dep.reference, fee: dep.fee, credit_amount: dep.credit_amount, credit_currency: dep.credit_currency, rate: dep.rate, payment_url: pay.url, ussd: !pay.url });
  } catch (e) {
    if (e instanceof gw.GatewayRejected) {
      await sb.rpc("mark_deposit", { p_reference: dep.reference, p_status: "echouee", p_provider_ref: null, p_url: null, p_error: e.message });
      await touchProvider(sb, "gateway", e.message);
      return json({ ok: false, message: `La demande a été refusée par le service de paiement${e.code ? ` (code ${e.code})` : ""}. Aucun montant n'a été débité.` }, 422);
    }
    await touchProvider(sb, "gateway", String(e));
    return json({ ok: true, reference: dep.reference, pending_check: true, message: "Demande en cours de vérification. Si vous avez payé, votre solde sera crédité automatiquement." });
  }
});
