// Notifications de la passerelle (transaction.created / transaction.status_changed).
// Sécurité: signature HMAC vérifiée, anti-rejeu, puis RE-VÉRIFICATION auprès de la passerelle avant tout crédit.
import { admin, json } from "../_shared/util.ts";
import * as gw from "../_shared/gateway.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false }, 405);
  if (!Deno.env.get("GATEWAY_CLIENT_SECRET")) return json({ ok: false, state: "configuration_requise" }, 503);
  const raw = await req.text();
  const sigHeader = req.headers.get("x-webhook-signature");
  const valid = await gw.webhookSignatureOk(raw, sigHeader);
  let ev: any;
  try { ev = JSON.parse(raw); } catch { return json({ ok: false }, 400); }
  const sb = admin();
  const t = ev?.transaction ?? {};
  const eventId = `${t.transaction_id}:${ev?.event}:${t.new_status ?? t.status ?? ""}:${ev?.timestamp ?? ""}`;
  const { error: dup } = await sb.from("provider_webhooks").insert({ provider: "gateway", event_id: eventId, signature_valid: valid, payload: ev });
  if (dup) return json({ ok: true, replay: true });
  // La signature n'est envoyée que si un secret est configuré côté passerelle: absente => on continue (re-vérification directe plus bas); présente mais fausse => refus.
  if (sigHeader && !valid) return json({ ok: false, message: "Signature invalide" }, 401);

  const reference = String(t.reference_id ?? "");
  if (!reference.startsWith("DEP-")) return json({ ok: true, ignored: true });
  let err: string | undefined;
  try {
    if (ev.event === "transaction.status_changed" && t.new_status === "ok") {
      const { data: d } = await sb.from("deposit_requests").select("*").eq("reference", reference).maybeSingle();
      if (!d) return json({ ok: true, ignored: true });
      const p = await gw.verifyPayment({ reference });                      // confirmation indépendante
      if (p?.confirmed) err = (await sb.rpc("confirm_deposit", { p_reference: reference, p_provider_ref: p.transactionId, p_paid: p.amount })).error?.message;
      else err = "non confirmé par la vérification";
    } else if (ev.event === "transaction.status_changed" && t.new_status === "failed") {
      await sb.rpc("mark_deposit", { p_reference: reference, p_status: "echouee", p_provider_ref: String(t.transaction_id ?? ""), p_url: null, p_error: "Paiement échoué" });
    }
  } catch (e) { err = String(e); }
  await sb.from("provider_webhooks").update({ processed: !err }).eq("provider", "gateway").eq("event_id", eventId);
  return err ? json({ ok: false, message: err }, 202) : json({ ok: true });      // 2xx: évite les rejeux inutiles, la réconciliation reprend
});
