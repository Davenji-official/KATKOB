import { authUser, admin, json, preflight, configRequired, moduleState, missingEnv, env, touchProvider } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";
import { applyOutcome } from "../_shared/payments.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { provider, amount, currency, phone, source_currency } = await req.json().catch(() => ({}));
  const sb = admin();
  if (!["moncash", "natcash"].includes(provider)) return json({ ok: false, message: "Moyen de paiement invalide" }, 400);
  const miss = missingEnv(gw.GATEWAY_REQUIRED);
  if (env("GATEWAY_PAYOUT_ENABLED") !== "true") miss.push("retraits");
  if (miss.length || (await moduleState(sb, provider)) !== "operationnel") return configRequired(provider === "natcash" ? "Retrait NatCash" : "Retrait MonCash", miss.length ? ["configuration du service"] : ["activer le module dans l'administration"]);
  if (currency !== "HTG") return json({ ok: false, state: "indisponible", message: "Les retraits sont versés en HTG." });

  const { data: w, error } = await au.client.rpc("request_withdrawal", { p_provider: provider, p_amount: amount, p_currency: currency, p_phone: phone, p_source_currency: source_currency ?? null });
  if (error) return json({ ok: false, message: error.message }, 400);
  const o = await gw.runPayout({ reference: w.reference, amount: Number(w.amount), method: provider, phone: String(phone) });
  await applyOutcome(sb, w.reference, o);
  await touchProvider(sb, "gateway", o.state === "confirmed" ? undefined : (o as any).message);
  if (o.state === "confirmed") return json({ ok: true, reference: w.reference, status: "confirmee" });
  if (o.state === "failed") return json({ ok: false, message: "Retrait refusé (" + o.message + "). Les fonds ont été libérés." }, 422);
  return json({ ok: true, reference: w.reference, status: o.state === "pending" ? "en_traitement" : "en_attente", message: "Votre retrait est en cours de traitement. Les fonds restent réservés jusqu'à confirmation." });
});
