// Vérifie auprès du prestataire (source de vérité) puis confirme le dépôt une seule fois (idempotent).
import { authUser, admin, json, preflight, configRequired, missingEnv, touchProvider } from "../_shared/util.ts";
import * as moncash from "../_shared/moncash.ts";

async function verifyOne(sb: ReturnType<typeof admin>, reference: string) {
  const { data: d } = await sb.from("deposit_requests").select("*").eq("reference", reference).maybeSingle();
  if (!d) return { ok: false, message: "Dépôt introuvable" };
  if (d.status === "confirmee") return { ok: true, status: "confirmee" };
  if (d.provider !== "moncash") return { ok: false, state: "configuration_requise", message: "Vérification non disponible pour ce prestataire" };
  const p = await moncash.retrieveOrder(d.reference);
  if (!p) return { ok: true, status: d.status, message: "Paiement non encore trouvé chez MonCash" };
  if (!p.successful) return { ok: true, status: d.status, message: "Paiement non réussi chez MonCash" };
  const { error } = await sb.rpc("confirm_deposit", { p_reference: d.reference, p_provider_ref: p.transactionId, p_paid: p.amount });
  if (error) return { ok: false, message: error.message };
  return { ok: true, status: "confirmee" };
}

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const miss = missingEnv(moncash.MONCASH_REQUIRED);
  if (miss.length) return configRequired("MonCash", miss);
  const { reference, all } = await req.json().catch(() => ({}));
  const sb = admin();
  try {
    if (all) {  // rapprochement des dépôts en attente (administrateurs)
      const { data: isAdm } = await au.client.rpc("is_admin");
      if (!isAdm) return json({ ok: false, message: "Interdit" }, 403);
      const { data: list } = await sb.from("deposit_requests").select("reference").in("status", ["en_attente", "en_traitement", "initiee"]).eq("provider", "moncash").limit(100);
      let confirmed = 0;
      for (const r of list ?? []) { const x = await verifyOne(sb, r.reference); if (x.status === "confirmee") confirmed++; }
      await touchProvider(sb, "moncash");
      return json({ ok: true, checked: list?.length ?? 0, confirmed });
    }
    // utilisateur: seulement ses propres dépôts
    const { data: own } = await au.client.from("deposit_requests").select("reference").eq("reference", reference).maybeSingle();
    if (!own) return json({ ok: false, message: "Dépôt introuvable" }, 404);
    const res = await verifyOne(sb, reference);
    await touchProvider(sb, "moncash");
    return json(res);
  } catch (e) {
    await touchProvider(sb, "moncash", String(e));
    return json({ ok: false, message: "Vérification impossible pour le moment. Réessayez." }, 502);
  }
});
