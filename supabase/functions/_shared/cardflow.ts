import { admin, env, touchProvider } from "./util.ts";
import { HttpCardIssuer, IssuerRejected } from "./issuer.ts";

type SB = ReturnType<typeof admin>;
export type Flow = { ok: boolean; status: string; message?: string; card_id?: string };

/** Termine une émission: carte enregistrée (sans PAN/CVV), frais de création comptabilisés, financement confirmé d'après le solde RÉEL. */
export async function completeIssuance(sb: SB, issuer: HttpCardIssuer, r: Record<string, any>, providerCardId: string): Promise<Flow> {
  const d = await issuer.details(providerCardId);
  if (d.status !== "active") return { ok: true, status: "creation_en_cours", message: "Carte en cours d'activation chez l'émetteur." };
  let cardId = r.card_id as string | null;
  if (!cardId) {
    const { data: ex } = await sb.from("cards").select("id").eq("issuer_card_token", providerCardId).maybeSingle();
    cardId = ex?.id ?? null;
  }
  if (!cardId) {
    const { data: ins, error } = await sb.from("cards").insert({ user_id: r.user_id, brand: d.brand === "mastercard" ? "mastercard" : "visa", kind: "virtual", last4: d.last4, expiry_month: d.expiryMonth, expiry_year: d.expiryYear, currency: r.currency, status: "active", issuer_card_token: providerCardId }).select("id").single();
    if (error) return { ok: false, status: "creation_en_cours", message: "Enregistrement de la carte à reprendre." };
    cardId = ins.id;
  }
  await sb.rpc("issuance_card_created", { p_ref: r.reference, p_card: cardId, p_provider_ref: providerCardId });
  if (Number(r.initial_funding) <= 0) return { ok: true, status: "financee", card_id: cardId! };
  if (d.balance <= 0) return { ok: false, status: "creee", card_id: cardId!, message: "Carte créée: le financement initial n'est pas encore confirmé." };
  const { error } = await sb.rpc("issuance_funding_confirmed", { p_ref: r.reference, p_provider_ref: providerCardId, p_amount: d.balance });
  if (error) return { ok: false, status: "creee", card_id: cardId!, message: "Financement confirmé chez l'émetteur; finalisation à reprendre." };
  await sb.rpc("card_set_balance", { p_card: cardId, p_balance: d.balance });
  return { ok: true, status: "financee", card_id: cardId! };
}

/** Machine d'états de l'émission. Idempotente: ne soumet JAMAIS deux fois la création. */
export async function processIssuance(sb: SB, issuer: HttpCardIssuer, reference: string): Promise<Flow> {
  const { data: r } = await sb.from("card_issuance_requests").select("*").eq("reference", reference).single();
  if (!r) return { ok: false, status: "inconnue", message: "Demande introuvable" };
  if (r.status === "financee") return { ok: true, status: "financee", card_id: r.card_id };
  if (["creation_echouee", "annulee", "financement_annule"].includes(r.status)) return { ok: false, status: r.status, message: "Demande clôturée." };

  if (!r.submitted) {
    let { data: kyc } = await sb.from("card_kyc_profiles").select("provider_status,provider_customer_id").eq("user_id", r.user_id).maybeSingle();
    if (kyc && (kyc.provider_status !== "approuve" || !kyc.provider_customer_id)) {   // l'approbation a pu arriver chez le fournisseur sans être synchronisée: on consulte le statut RÉEL
      try { await refreshCardKyc(sb, issuer, r.user_id); } catch { /* indisponible: on garde l'état local */ }
      ({ data: kyc } = await sb.from("card_kyc_profiles").select("provider_status,provider_customer_id").eq("user_id", r.user_id).maybeSingle());
    }
    if (kyc?.provider_status !== "approuve" || !kyc.provider_customer_id) { await sb.rpc("issuance_creation_failed", { p_ref: reference, p_error: "Vérification carte non approuvée" }); return { ok: false, status: "creation_echouee", message: "Vérification carte requise. Aucun frais prélevé." }; }
    try {   // liquidités du compte marchand chez l'émetteur
      const { data: pfs } = await sb.from("application_settings").select("value").eq("key", "card_provider_fees").maybeSingle();
      const pf = (pfs?.value ?? {}) as Record<string, unknown>;
      const provFee = Number(pf.creation_fixed ?? 2.5) + Number(pf.creation_percent ?? 2) / 100 * Number(r.initial_funding);   // frais de création facturés par ZiiroPay
      const need = Number(r.initial_funding) + provFee + Number(env("ISSUER_BALANCE_BUFFER_USD") || "5");
      if (!issuer.isSandbox && await issuer.mainBalance() < need) { await touchProvider(sb, "card_issuer", "Liquidités insuffisantes pour créer une carte"); return { ok: true, status: "paiement_reserve", message: "Votre demande est en file d'attente. Elle sera traitée dès que possible." }; }
    } catch { return { ok: true, status: "paiement_reserve", message: "Service momentanément indisponible. Votre demande est en file d'attente." }; }
    const { data: prof } = await sb.from("profiles").select("full_name").eq("id", r.user_id).single();
    const { data: got } = await sb.rpc("issuance_mark_submitted", { p_ref: reference });
    if (!got) return { ok: true, status: "creation_en_cours", message: "Création déjà en cours." };
    try {
      const c = await issuer.createCard({ name: prof?.full_name ?? "KATKOB", customerId: kyc.provider_customer_id, amount: Number(r.initial_funding) });
      await sb.from("provider_events").insert({ provider: "card_issuer", event_type: "create_response", reference, payload: { card_id: c.cardId ?? null, reference: c.reference ?? null } });
      await sb.rpc("issuance_set_provider", { p_ref: reference, p_provider_ref: c.reference ?? null, p_card: c.cardId ?? null });
      if (c.cardId) return await completeIssuance(sb, issuer, r, c.cardId);
      return { ok: true, status: "creation_en_cours", message: "Création en cours chez l'émetteur. Confirmation automatique dans un instant." };
    } catch (e) {
      if (e instanceof IssuerRejected) { await sb.rpc("issuance_creation_failed", { p_ref: reference, p_error: e.message }); return { ok: false, status: "creation_echouee", message: "Création refusée par l'émetteur. Aucun frais prélevé." }; }
      await touchProvider(sb, "card_issuer", String(e));
      return { ok: true, status: "creation_en_cours", message: "Création en cours de vérification. Aucun doublon ne sera créé." };
    }
  }
  // déjà soumise: on ne recrée rien, on vérifie
  if (r.card_provider_id) { try { return await completeIssuance(sb, issuer, r, r.card_provider_id); } catch { return { ok: true, status: r.status, message: "Vérification en cours." }; } }
  return { ok: true, status: "creation_en_cours", message: "En attente de confirmation de l'émetteur." };
}

export async function refreshCardKyc(sb: SB, issuer: HttpCardIssuer, userId: string) {
  const { data: p } = await sb.from("profiles").select("email").eq("id", userId).single();
  const r = await issuer.kycStatus(p!.email);
  if (r.status === "approuve" && r.customerId) await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "approuve", p_customer: r.customerId, p_error: null });
  else if (r.status === "refuse") await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "refuse", p_customer: null, p_error: "Dossier refusé par le fournisseur" + (r.raw ? ` (${r.raw})` : "") });
  return { ok: true, status: r.status };
}

/** Règle un mouvement Wallet<->Carte resté en traitement, d'après le solde réel de la carte. */
export async function reconcileTransfer(sb: SB, issuer: HttpCardIssuer, t: Record<string, any>) {
  if (t.provider_balance_before === null || t.provider_balance_before === undefined) return;
  const { data: c } = await sb.from("cards").select("id,issuer_card_token").eq("id", t.card_id).single();
  if (!c?.issuer_card_token) return;
  const d = await issuer.details(c.issuer_card_token);
  const before = Number(t.provider_balance_before), amt = Number(t.amount);
  const done = t.direction === "fund" ? d.balance >= before + amt - 0.01 : d.balance <= before - amt + 0.01;
  if (done) { await sb.rpc(t.direction === "fund" ? "finalize_card_fund" : "finalize_card_withdraw", { p_ref: t.reference, p_success: true, p_provider_ref: null, p_error: null }); await sb.rpc("card_set_balance", { p_card: c.id, p_balance: d.balance }); }
}
