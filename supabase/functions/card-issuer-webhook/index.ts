// Notifications de l'émetteur (virtualcard.created.complete / withdrawal.success / transaction.declined.terminated).
// L'émetteur ne documente pas de signature: l'URL porte un jeton secret (?k=CARD_WEBHOOK_TOKEN) ET chaque événement est
// re-vérifié auprès de l'émetteur (détails de la carte) avant toute écriture comptable.
import { admin, json, safeEqual, env } from "../_shared/util.ts";
import { getIssuer } from "../_shared/issuer.ts";
import { completeIssuance } from "../_shared/cardflow.ts";

Deno.serve(async (req) => {
  const token = env("CARD_WEBHOOK_TOKEN");
  const k = new URL(req.url).searchParams.get("k") ?? "";
  const tokenOk = !!token && safeEqual(k, token);
  // Vérification d'URL (GET/HEAD/OPTIONS ou charge de test sans événement): toujours 200, aucune action exécutée.
  if (req.method !== "POST") return json({ ok: true, service: "katkob-card-webhook", token: tokenOk ? "ok" : (token ? "invalid" : "not_configured") });
  let ev: any; try { ev = await req.json(); } catch { ev = null; }
  if (!ev || typeof ev !== "object" || !ev.event) return json({ ok: true, note: "test", token: tokenOk ? "ok" : (token ? "invalid" : "not_configured") });
  // Événement réel: le jeton est obligatoire.
  if (!tokenOk) return json({ ok: false, reason: token ? "token_invalid" : "CARD_WEBHOOK_TOKEN_not_configured" }, 401);
  const issuer = getIssuer(); if (!issuer) return json({ ok: false, reason: "issuer_not_configured" }, 503);
  const sb = admin();
  const eventId = `${ev.id ?? ""}:${ev.event ?? ""}`;
  const { error: dup } = await sb.from("provider_webhooks").insert({ provider: "card_issuer", event_id: eventId, signature_valid: true, payload: ev });
  if (dup) return json({ ok: true, replay: true });
  await sb.from("provider_events").insert({ provider: "card_issuer", event_type: ev.event, reference: ev.reference ?? null, payload: { cardId: ev.cardId, amount: ev.amount, status: ev.status } });
  let err: string | undefined;
  try {
    const cardId = String(ev.cardId ?? "");
    if (ev.event === "virtualcard.created.complete") {
      const ref = (await sb.rpc("card_find_pending_issuance", { p_provider_ref: ev.reference ?? null, p_card: cardId, p_amount: Number(ev.amount ?? 0) })).data as string | null;
      if (!ref) err = "aucune demande correspondante (revue manuelle)";
      else {
        await sb.rpc("issuance_set_provider", { p_ref: ref, p_provider_ref: ev.reference ?? null, p_card: cardId });
        const { data: r } = await sb.from("card_issuance_requests").select("*").eq("reference", ref).single();
        await completeIssuance(sb, issuer, r, cardId);
      }
    } else if (ev.event === "virtualcard.withdrawal.success" || ev.event === "virtualcard.crossborder.fee" || ev.event === "virtualcard.transaction.declined.terminated") {
      const { data: card } = await sb.from("cards").select("*").eq("issuer_card_token", cardId).maybeSingle();
      if (card) {
        const d = await issuer.details(cardId);                                   // vérité = solde et statut réels
        if (ev.event.endsWith("terminated")) { await sb.from("cards").update({ status: d.status === "active" ? "active" : "fermee" }).eq("id", card.id); await sb.rpc("notify", { p_uid: card.user_id, p_type: "card", p_title: "Carte clôturée par l'émetteur", p_body: "Contactez l'assistance pour récupérer votre solde." }); }
        await sb.rpc("card_reconcile_balance", { p_card: card.id, p_balance: d.balance });   // ignoré si une opération est en cours
      }
    }
  } catch (e) { err = String(e).slice(0, 160); }
  await sb.from("provider_webhooks").update({ processed: !err }).eq("provider", "card_issuer").eq("event_id", eventId);
  return json({ ok: !err, note: err }, 200);   // 2xx: la réconciliation (process-pending) reprend le reste
});
