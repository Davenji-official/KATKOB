import { authUser, admin, json, preflight, configRequired, moduleState, missingEnv } from "../_shared/util.ts";
import { getIssuer, ISSUER_REQUIRED, IssuerRejected, CardIssuer } from "../_shared/issuer.ts";

type SB = ReturnType<typeof admin>;
const NOT_READY = "Aucun adaptateur d'émetteur installé (supabase/functions/_shared/issuer.ts). Aucune carte n'a été créée et aucun solde n'a été modifié.";

// ---- Étape création (idempotente, reprenable) ----
async function createStep(sb: SB, issuer: CardIssuer, r: Record<string, any>) {
  if (r.card_id) return { card_id: r.card_id as string };
  await sb.rpc("issuance_mark", { p_ref: r.reference, p_status: "creation_en_cours", p_provider_ref: null, p_error: null });
  let card = null;
  try {
    card = await issuer.findByReference(r.reference);                       // avant toute nouvelle émission (timeout précédent)
    if (!card) {
      const { data: prof } = await sb.from("profiles").select("full_name").eq("id", r.user_id).single();
      card = await issuer.issue({ holderName: prof?.full_name ?? "", currency: r.currency, brand: r.brand, reference: r.reference });
    }
  } catch (e) {
    if (e instanceof IssuerRejected) { await sb.rpc("issuance_creation_failed", { p_ref: r.reference, p_error: e.message }); return { failed: true, message: "Création refusée par l'émetteur. Aucun frais prélevé." }; }
    return { pending: true, message: "Création en cours de vérification chez l'émetteur. Réessayez dans un instant (aucun doublon ne sera créé)." };
  }
  const { data: row, error } = await sb.from("cards").insert({ user_id: r.user_id, brand: card.brand, kind: r.kind, last4: card.last4, expiry_month: card.expiryMonth, expiry_year: card.expiryYear, currency: r.currency, status: "active", issuer_card_token: card.token, holder_name: null }).select("id").single();
  if (error) return { pending: true, message: "Carte créée chez l'émetteur; enregistrement local à reprendre." };
  await sb.rpc("issuance_card_created", { p_ref: r.reference, p_card: row.id, p_provider_ref: card.token });
  return { card_id: row.id as string };
}

// ---- Étape financement initial ----
async function fundingStep(sb: SB, issuer: CardIssuer, r: Record<string, any>, cardId: string) {
  if (Number(r.initial_funding) <= 0) return { ok: true, status: "financee" };
  const { data: card } = await sb.from("cards").select("issuer_card_token").eq("id", cardId).single();
  await sb.rpc("issuance_mark", { p_ref: r.reference, p_status: "financement_en_cours", p_provider_ref: null, p_error: null });
  try {
    const f = await issuer.fund(card!.issuer_card_token, Number(r.initial_funding), r.currency, `${r.reference}:fund`);   // même référence à chaque tentative
    const { error } = await sb.rpc("issuance_funding_confirmed", { p_ref: r.reference, p_provider_ref: f.providerRef });
    if (error) return { ok: false, status: "financement_en_cours", message: "Financement confirmé chez l'émetteur; finalisation comptable à reprendre." };
    return { ok: true, status: "financee" };
  } catch (e) {
    if (e instanceof IssuerRejected) { await sb.rpc("issuance_mark", { p_ref: r.reference, p_status: "financement_echoue", p_provider_ref: null, p_error: e.message }); return { ok: false, status: "financement_echoue", message: "La carte existe mais son financement initial n'est pas confirmé. Vous pouvez réessayer." }; }
    return { ok: false, status: "financement_en_cours", message: "Financement en cours de vérification chez l'émetteur." };
  }
}

async function process(sb: SB, issuer: CardIssuer, reference: string) {
  const { data: r } = await sb.from("card_issuance_requests").select("*").eq("reference", reference).single();
  if (!r) return { ok: false, message: "Demande introuvable" };
  if (r.status === "financee") return { ok: true, status: "financee", card_id: r.card_id };
  if (["creation_echouee", "annulee", "financement_annule"].includes(r.status)) return { ok: false, status: r.status, message: "Demande clôturée." };
  const c: any = await createStep(sb, issuer, r);
  if (c.failed || c.pending) return { ok: !c.failed, status: c.failed ? "creation_echouee" : "creation_en_cours", message: c.message };
  const f = await fundingStep(sb, issuer, { ...r, card_id: c.card_id }, c.card_id);
  return { ok: f.ok, status: f.status, card_id: c.card_id, message: (f as any).message };
}

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const b = await req.json().catch(() => ({}));
  const sb = admin();
  const miss = missingEnv(ISSUER_REQUIRED);
  if (miss.length || (await moduleState(sb, "cards")) !== "operationnel") return configRequired("Cartes", miss.length ? miss : ["activer le module dans l'administration"]);
  const issuer = getIssuer();
  if (!issuer) return json({ ok: false, state: "configuration_requise", message: NOT_READY });

  const { data: prof } = await sb.from("profiles").select("kyc_status,kyc_level,status").eq("id", au.user.id).single();
  if (prof?.status !== "active") return json({ ok: false, message: "Compte restreint" }, 403);

  try {
    switch (b.action) {
      case "issue": {   // KYC, séquence, tarif et solde sont contrôlés par la base (request_card_issuance)
        const { data: reqd, error } = await au.client.rpc("request_card_issuance", { p_brand: b.brand, p_kind: b.kind ?? "virtual", p_idem: String(b.idem ?? "") });
        if (error) return json({ ok: false, message: error.message }, 400);
        return json(await process(sb, issuer, reqd.reference));
      }
      case "resume":
      case "retry_funding": {
        const { data: own } = await au.client.from("card_issuance_requests").select("reference").eq("reference", b.reference).maybeSingle();
        if (!own) return json({ ok: false, message: "Demande introuvable" }, 404);
        return json(await process(sb, issuer, b.reference));
      }
      case "fund": {
        const { data: t, error } = await au.client.rpc("request_card_fund", { p_card: b.card_id, p_amount: b.amount, p_idem: String(b.idem ?? "") });
        if (error) return json({ ok: false, message: error.message }, 400);
        if (t.replayed && t.status !== "en_attente") return json({ ok: t.status === "confirmee", status: t.status });
        const { data: card } = await sb.from("cards").select("issuer_card_token,currency").eq("id", b.card_id).single();
        try {
          const f = await issuer.fund(card!.issuer_card_token, Number(b.amount), card!.currency, t.reference);
          await sb.rpc("finalize_card_fund", { p_ref: t.reference, p_success: true, p_provider_ref: f.providerRef, p_error: null });
          return json({ ok: true, status: "confirmee" });
        } catch (e) {
          if (e instanceof IssuerRejected) { await sb.rpc("finalize_card_fund", { p_ref: t.reference, p_success: false, p_provider_ref: null, p_error: e.message }); return json({ ok: false, message: "Recharge refusée. Fonds libérés." }, 422); }
          await sb.from("card_transfers").update({ status: "en_traitement" }).eq("reference", t.reference);
          return json({ ok: true, status: "en_traitement", message: "Recharge en cours de vérification. Les fonds restent réservés." });
        }
      }
      case "withdraw": {
        const { data: t, error } = await au.client.rpc("request_card_withdraw", { p_card: b.card_id, p_amount: b.amount, p_idem: String(b.idem ?? "") });
        if (error) return json({ ok: false, message: error.message }, 400);
        if (t.replayed && t.status !== "en_attente") return json({ ok: t.status === "confirmee", status: t.status });
        const { data: card } = await sb.from("cards").select("issuer_card_token,currency").eq("id", b.card_id).single();
        try {
          const f = await issuer.withdraw(card!.issuer_card_token, Number(b.amount), card!.currency, t.reference);
          await sb.rpc("finalize_card_withdraw", { p_ref: t.reference, p_success: true, p_provider_ref: f.providerRef, p_error: null });   // le Wallet n'est crédité qu'après confirmation
          return json({ ok: true, status: "confirmee" });
        } catch (e) {
          if (e instanceof IssuerRejected) { await sb.rpc("finalize_card_withdraw", { p_ref: t.reference, p_success: false, p_provider_ref: null, p_error: e.message }); return json({ ok: false, message: "Retrait de carte refusé par l'émetteur." }, 422); }
          await sb.from("card_transfers").update({ status: "en_traitement" }).eq("reference", t.reference);
          return json({ ok: true, status: "en_traitement", message: "Retrait en cours de vérification. Aucun crédit tant que l'émetteur n'a pas confirmé." });
        }
      }
    }
    // actions de gestion
    const { data: card } = await sb.from("cards").select("*").eq("id", b.card_id).eq("user_id", au.user.id).maybeSingle();
    if (!card?.issuer_card_token) return json({ ok: false, message: "Carte introuvable" }, 404);
    switch (b.action) {
      case "freeze": await issuer.setStatus(card.issuer_card_token, "suspendue"); await sb.from("cards").update({ status: "suspendue" }).eq("id", card.id); break;
      case "unfreeze": await issuer.setStatus(card.issuer_card_token, "active"); await sb.from("cards").update({ status: "active" }).eq("id", card.id); break;
      case "close": if (Number(card.balance_confirmed) > 0) return json({ ok: false, message: "Retirez d'abord le solde de la carte vers votre portefeuille." }, 400); await issuer.setStatus(card.issuer_card_token, "fermee"); await sb.from("cards").update({ status: "fermee" }).eq("id", card.id); break;
      case "limits": await issuer.setLimits(card.issuer_card_token, { daily: b.daily, monthly: b.monthly, perTx: b.per_tx }); await sb.from("cards").update({ daily_limit: b.daily, monthly_limit: b.monthly, per_tx_limit: b.per_tx }).eq("id", card.id); break;
      case "controls": await issuer.setControls(card.issuer_card_token, b.controls); await sb.from("cards").update({ controls: b.controls }).eq("id", card.id); break;
      case "sync": if (issuer.balance) { const v = await issuer.balance(card.issuer_card_token); await sb.rpc("card_set_balance", { p_card: card.id, p_balance: v }); } break;
      default: return json({ ok: false, message: "Action inconnue" }, 400);
    }
    await sb.from("card_events").insert({ card_id: card.id, event: `user_${b.action}`, payload: b });
    return json({ ok: true });
  } catch (e) {
    return json({ ok: false, message: "Opération impossible pour le moment: " + String(e).slice(0, 120) }, 502);
  }
});
