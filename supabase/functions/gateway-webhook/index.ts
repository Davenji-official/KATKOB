// Notification Freda Pay: on ne croit pas son contenu, on RE-VÉRIFIE le dépôt auprès de Freda avant tout crédit.
import { admin, json } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false }, 405);
  const reference = (await req.text()).match(/DEP-[A-Za-z0-9-]+/)?.[0];
  if (!reference) return json({ ok: true, ignored: true });
  const sb = admin();
  const { data: d } = await sb.from("deposit_requests").select("reference").eq("reference", reference).maybeSingle();
  if (!d) return json({ ok: true, ignored: true });
  const p = await gw.verifyPayment({ reference });
  if (p?.confirmed) {
    const { error } = await sb.rpc("confirm_deposit", { p_reference: reference, p_provider_ref: p.transactionId, p_paid: p.amount });
    if (error) return json({ ok: false }, 500);
  }
  return json({ ok: true });
});
