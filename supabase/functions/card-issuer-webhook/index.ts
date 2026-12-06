
// KATKOB — ZiiroPay card issuer webhook
// ZiiroPay accepte GET et POST pour la vérification.
// Aucun secret ni signature personnalisée n'est fourni par ZiiroPay.
// Les événements réels sont contrôlés auprès de l'API de l'émetteur.

import { admin, json } from "../_shared/util.ts";
import { getIssuer } from "../_shared/issuer.ts";
import { completeIssuance } from "../_shared/cardflow.ts";

const CARD_EVENTS = new Set([
  "virtualcard.created.complete",
  "virtualcard.withdrawal.success",
  "virtualcard.transaction.declined.terminated",
]);

Deno.serve(async (req) => {
  // Vérification initiale GET : réponse HTTP 200, sans traitement.
  if (req.method !== "POST") {
    return json({ ok: true });
  }

  // Lecture du JSON.
  let ev: any;

  try {
    ev = await req.json();
  } catch {
    return json({ ok: true, verification: true });
  }

  const event = typeof ev?.event === "string" ? ev.event : "";

  // Les tests et événements inconnus ne déclenchent aucune opération.
  if (!CARD_EVENTS.has(event)) {
    return json({ ok: true, verification: true, ignored: true });
  }

  const cardId = String(ev?.cardId ?? ev?.card_id ?? "").trim();

  if (!cardId) {
    return json({ ok: true, ignored: true });
  }

  // Le secret reste requis pour les appels internes à l'émetteur,
  // mais n'est plus exigé dans la requête de vérification ZiiroPay.
  const issuer = getIssuer();

  if (!issuer) {
    return json({
      ok: false,
      state: "configuration_requise"
    }, 503);
  }

  const sb = admin();
  const reference =
    typeof ev?.reference === "string" ? ev.reference : null;

  const eventId = String(
    ev?.id ??
    `${event}:${cardId}:${reference ?? "sans-reference"}`
  );

  // Ne conserver que les champs utiles.
  const safePayload = {
    id: ev?.id ?? null,
    event,
    reference,
    cardId,
    amount: ev?.amount ?? null,
    status: ev?.status ?? null,
  };

  const { error: insertError } = await sb
    .from("provider_webhooks")
    .insert({
      provider: "card_issuer",
      event_id: eventId,
      signature_valid: false,
      payload: safePayload,
    });

  if (insertError) {
    if (insertError.code === "23505") {
      return json({ ok: true, replay: true });
    }

    return json({
      ok: false,
      state: "journalisation_indisponible"
    }, 503);
  }

  await sb.from("provider_events").insert({
    provider: "card_issuer",
    event_type: event,
    reference,
    payload: safePayload,
  });

  let err: string | undefined;

  try {
    // Vérification indépendante auprès de l'émetteur.
    const details = await issuer.details(cardId);

    if (String(details.cardId) !== cardId) {
      throw new Error("Identifiant de carte non confirmé");
    }

    if (event === "virtualcard.created.complete") {
      // Association uniquement par référence ou identifiant de carte.
      // Le montant du webhook n'est pas utilisé pour associer une demande.
      const { data: ref, error: matchError } = await sb.rpc(
        "card_find_pending_issuance",
        {
          p_provider_ref: reference,
          p_card: cardId,
          p_amount: -1,
        }
      );

      if (matchError) {
        throw new Error("Recherche de demande impossible");
      }

      if (!ref) {
        err = "Aucune demande correspondante : revue manuelle nécessaire";
      } else {
        const { error: setError } = await sb.rpc(
          "issuance_set_provider",
          {
            p_ref: ref,
            p_provider_ref: reference,
            p_card: cardId,
          }
        );

        if (setError) {
          throw new Error("Association de la carte impossible");
        }

        const { data: request, error: requestError } = await sb
          .from("card_issuance_requests")
          .select("*")
          .eq("reference", ref)
          .single();

        if (requestError || !request) {
          throw new Error("Demande de création introuvable");
        }

        const result = await completeIssuance(
          sb,
          issuer,
          request,
          cardId
        );

        if (!result.ok) {
          err = result.message ?? "Finalisation à reprendre";
        }
      }
    }

    if (
      event === "virtualcard.withdrawal.success" ||
      event === "virtualcard.transaction.declined.terminated"
    ) {
      const { data: card, error: cardError } = await sb
        .from("cards")
        .select("*")
        .eq("issuer_card_token", cardId)
        .maybeSingle();

      if (cardError) {
        throw new Error("Recherche de carte impossible");
      }

      if (!card) {
        err = "Carte non associée à KATKOB : revue manuelle nécessaire";
      } else {
        // Le statut et le solde viennent de l'API de l'émetteur.
        if (
          event === "virtualcard.transaction.declined.terminated"
        ) {
          const { error: statusError } = await sb
            .from("cards")
            .update({
              status: details.status === "active"
                ? "active"
                : "fermee"
            })
            .eq("id", card.id);

          if (statusError) {
            throw new Error("Mise à jour du statut impossible");
          }

          await sb.rpc("notify", {
            p_uid: card.user_id,
            p_type: "card",
            p_title: "Carte clôturée par l'émetteur",
            p_body: "Contactez l'assistance pour récupérer votre solde.",
          });
        }

        const { error: reconcileError } = await sb.rpc(
          "card_reconcile_balance",
          {
            p_card: card.id,
            p_balance: details.balance,
          }
        );

        if (reconcileError) {
          throw new Error("Synchronisation du solde à reprendre");
        }
      }
    }
  } catch (e) {
    err = String(e).slice(0, 160);
  }

  await sb
    .from("provider_webhooks")
    .update({ processed: !err })
    .eq("provider", "card_issuer")
    .eq("event_id", eventId);

  // Réponse HTTP 200 pour les événements reçus et journalisés.
  return json({
    ok: !err,
    note: err ?? null
  }, 200);
});
