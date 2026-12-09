// Test de la passerelle de paiement (administrateurs déverrouillés uniquement).
import { authUser, json, preflight } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";
import { diagnoseAirtime } from "../_shared/airtime.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const { data: isAdm } = await au.client.rpc("is_admin");
  if (!isAdm) return json({ ok: false, message: "Interdit" }, 403);
  return json({ ok: true, steps: [...(await gw.diagnose()), ...(await diagnoseAirtime())] });
});
