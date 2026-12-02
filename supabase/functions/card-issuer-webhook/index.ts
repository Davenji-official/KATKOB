// Webhook émetteur (format normalisé KATKOB — adaptez le parsing à la documentation réelle de votre émetteur).
// Header x-katkob-signature = HMAC-SHA256 hex du corps avec CARD_ISSUER_WEBHOOK_SECRET.
import { admin, json, hmacHex, safeEqual, env } from "../_shared/util.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false }, 405);
  const secret = env("CARD_ISSUER_WEBHOOK_SECRET");
  if (!secret) return json({ ok: false, state: "configuration_requise" }, 503);
  const raw = await req.text();
  if (!safeEqual(req.headers.get("x-katkob-signature") ?? "", await hmacHex(secret, raw))) return json({ ok: false, message: "Signature invalide" }, 401);
  const ev = JSON.parse(raw);
  const sb = admin();
  const { data: card } = await sb.from("cards").select("id,user_id").eq("issuer_card_token", ev.card_token).maybeSingle();
  if (!card) return json({ ok: false, message: "Carte inconnue" }, 404);
  await sb.from("provider_events").insert({ provider: "card_issuer", event_type: ev.type, reference: ev.event_id ?? null, payload: ev });
  await sb.from("card_events").insert({ card_id: card.id, event: ev.type, payload: ev });
  if (ev.type === "card.transaction") {
    const { error } = await sb.from("card_transactions").insert({ card_id: card.id, user_id: card.user_id, merchant_name: ev.merchant ?? "Inconnu", mcc: ev.mcc ?? null, amount: ev.amount, currency: ev.currency, status: ev.status ?? "autorisee", is_recurring: !!ev.recurring, external_ref: ev.event_id });
    if (error && !String(error.message).includes("duplicate")) return json({ ok: false, message: error.message }, 500);
    if (!error) {
      if ((ev.status ?? "autorisee") === "autorisee") await sb.rpc("card_record_spend", { p_card: card.id, p_ext_ref: ev.event_id, p_amount: ev.amount, p_currency: ev.currency });
      await sb.rpc("notify", { p_uid: card.user_id, p_type: "card", p_title: "Transaction carte", p_body: `${ev.merchant ?? ""} ${ev.amount} ${ev.currency}` });
    }
  } else if (ev.type === "card.balance") {
    await sb.rpc("card_set_balance", { p_card: card.id, p_balance: ev.balance });
  } else if (ev.type === "card.status") {
    await sb.from("cards").update({ status: ev.status }).eq("id", card.id);
  }
  return json({ ok: true });
});
