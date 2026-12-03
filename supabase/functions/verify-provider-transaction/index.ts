// Vérifie auprès de la passerelle (source de vérité) puis confirme le dépôt une seule fois (idempotent).
import { authUser, admin, json, preflight, configRequired, missingEnv, touchProvider } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";
import { reconcileDeposit } from "../_shared/payments.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const miss = missingEnv(gw.GATEWAY_REQUIRED);
  if (miss.length) return configRequired("Paiements", ["configuration du service"]);
  const { reference, all } = await req.json().catch(() => ({}));
  const sb = admin();
  try {
    if (all) {
      const { data: isAdm } = await au.client.rpc("is_admin");
      if (!isAdm) return json({ ok: false, message: "Interdit" }, 403);
      const { data: list } = await sb.from("deposit_requests").select("*").in("status", ["en_attente", "en_traitement", "initiee"]).limit(100);
      let confirmed = 0;
      for (const d of list ?? []) { const x = await reconcileDeposit(sb, d); if (x.status === "confirmee") confirmed++; }
      await touchProvider(sb, "gateway");
      return json({ ok: true, checked: list?.length ?? 0, confirmed });
    }
    const { data: own } = await au.client.from("deposit_requests").select("*").eq("reference", reference).maybeSingle();
    if (!own) return json({ ok: false, message: "Dépôt introuvable" }, 404);
    const res = await reconcileDeposit(sb, own);
    await touchProvider(sb, "gateway");
    return json({ ok: true, ...res });
  } catch (e) {
    await touchProvider(sb, "gateway", String(e));
    return json({ ok: false, message: "Vérification impossible pour le moment. Réessayez." }, 502);
  }
});
