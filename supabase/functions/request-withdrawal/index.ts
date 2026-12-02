import { authUser, admin, json, preflight, configRequired, moduleState, env, touchProvider } from "../_shared/util.ts";
import * as moncash from "../_shared/moncash.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { provider, amount, currency, phone, source_currency } = await req.json().catch(() => ({}));
  const sb = admin();
  if (provider !== "moncash") return configRequired(provider === "natcash" ? "Retrait NatCash" : "Retrait Plop Plop", ["API et contrat du prestataire"]);
  const miss = [...moncash.MONCASH_REQUIRED].filter((k) => !env(k));
  if (env("MONCASH_PAYOUT_ENABLED") !== "true") miss.push("MONCASH_PAYOUT_ENABLED=true (API Transfer activée par Digicel)");
  if (miss.length || (await moduleState(sb, "moncash")) !== "operationnel") return configRequired("Retrait MonCash", miss.length ? miss : ["activer le module"]);
  if (currency !== "HTG") return json({ ok: false, state: "indisponible", message: "Retrait MonCash en HTG uniquement." });

  // Réserve les fonds (RPC avec JWT utilisateur)
  const { data: w, error } = await au.client.rpc("request_withdrawal", { p_provider: provider, p_amount: amount, p_currency: currency, p_phone: phone, p_source_currency: source_currency ?? null });
  if (error) return json({ ok: false, message: error.message }, 400);
  try {
    const r = await moncash.transfer(Number(w.amount), String(phone), `KATKOB ${w.reference}`);
    if (r.ok) {
      await sb.rpc("finalize_withdrawal", { p_reference: w.reference, p_success: true, p_provider_ref: String(r.body?.transfer?.transaction_id ?? ""), p_error: null });
      await touchProvider(sb, "moncash");
      return json({ ok: true, reference: w.reference, status: "confirmee" });
    }
    if (r.status >= 400 && r.status < 500) {  // refus explicite: libérer les fonds
      await sb.rpc("finalize_withdrawal", { p_reference: w.reference, p_success: false, p_provider_ref: null, p_error: `Refus prestataire (${r.status})` });
      return json({ ok: false, message: "Retrait refusé par le prestataire. Les fonds ont été libérés." }, 422);
    }
    throw new Error(`HTTP ${r.status}`);
  } catch (_e) {
    // Résultat incertain: on NE libère PAS les fonds. Rapprochement manuel/automatique requis.
    await sb.rpc("mark_withdrawal", { p_reference: w.reference, p_status: "en_traitement", p_provider_ref: null });
    await touchProvider(sb, "moncash", String(_e));
    return json({ ok: true, reference: w.reference, status: "en_traitement", message: "Retrait en cours de vérification. Les fonds restent réservés." });
  }
});
