// Webhook NORMALISÉ KATKOB pour NatCash / Plop Plop / autres.
// Chaque prestataire a son propre format et sa propre signature: adaptez le bloc "parse" à la documentation réelle.
// Contrat normalisé: header x-katkob-signature = HMAC-SHA256(hex) du corps brut avec MOBILE_MONEY_WEBHOOK_SECRET
// Corps: { provider, event_id, type: deposit.confirmed|deposit.failed|withdrawal.confirmed|withdrawal.failed, reference, provider_reference, amount }
import { admin, json, hmacHex, safeEqual, env } from "../_shared/util.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false }, 405);
  const secret = env("MOBILE_MONEY_WEBHOOK_SECRET");
  if (!secret) return json({ ok: false, state: "configuration_requise", message: "MOBILE_MONEY_WEBHOOK_SECRET manquant" }, 503);
  const raw = await req.text();
  const sig = req.headers.get("x-katkob-signature") ?? "";
  const valid = safeEqual(sig, await hmacHex(secret, raw));
  let ev: Record<string, unknown> = {};
  try { ev = JSON.parse(raw); } catch { return json({ ok: false }, 400); }
  const sb = admin();
  const eventId = String(ev.event_id ?? "");
  if (!eventId) return json({ ok: false, message: "event_id requis" }, 400);
  // Anti-rejeu: (provider, event_id) unique
  const { error: dup } = await sb.from("provider_webhooks").insert({ provider: String(ev.provider ?? "unknown"), event_id: eventId, signature_valid: valid, payload: ev });
  if (dup) return json({ ok: true, replay: true });
  if (!valid) return json({ ok: false, message: "Signature invalide" }, 401);
  const ref = String(ev.reference ?? ""), pref = ev.provider_reference ? String(ev.provider_reference) : null;
  let err: string | undefined;
  switch (ev.type) {
    case "deposit.confirmed": err = (await sb.rpc("confirm_deposit", { p_reference: ref, p_provider_ref: pref, p_paid: ev.amount ?? null })).error?.message; break;
    case "deposit.failed": err = (await sb.rpc("mark_deposit", { p_reference: ref, p_status: "echouee", p_provider_ref: pref, p_url: null, p_error: "Refusé par le prestataire" })).error?.message; break;
    case "withdrawal.confirmed": err = (await sb.rpc("finalize_withdrawal", { p_reference: ref, p_success: true, p_provider_ref: pref, p_error: null })).error?.message; break;
    case "withdrawal.failed": err = (await sb.rpc("finalize_withdrawal", { p_reference: ref, p_success: false, p_provider_ref: pref, p_error: "Échec prestataire" })).error?.message; break;
    default: err = "type inconnu";
  }
  await sb.from("provider_webhooks").update({ processed: !err }).eq("provider", String(ev.provider ?? "unknown")).eq("event_id", eventId);
  return err ? json({ ok: false, message: err }, 422) : json({ ok: true });
});
