import { authUser, admin, env, json, preflight, configRequired, moduleState, missingEnv, touchProvider } from "../_shared/util.ts";
import { getIssuer, ISSUER_REQUIRED, IssuerRejected, HttpCardIssuer, ID_TYPES } from "../_shared/issuer.ts";
import { completeIssuance, processIssuance, refreshCardKyc } from "../_shared/cardflow.ts";

type SB = ReturnType<typeof admin>;
const bytesToB64 = (b: Uint8Array) => { let s = ""; for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000)); return btoa(s); };

const REQUIRED_LABELS: Record<string, string> = { first_name: "prénom", last_name: "nom", id_number: "numéro de la pièce", email: "e-mail", phone_number: "téléphone", date_of_birth: "date de naissance", line1: "adresse", state: "département", postal_code: "code postal", city: "ville", occupation: "profession", employment_status: "situation professionnelle", account_purpose: "usage prévu", annual_salary: "revenu annuel", expected_monthly_volume: "volume mensuel prévu", place_of_birth: "lieu de naissance" };

async function logIssuerError(sb: SB, stage: string, e: unknown) {
  const msg = String(e).slice(0, 300);
  try { await sb.from("provider_events").insert({ provider: "card_issuer", event_type: stage, reference: null, payload: { error: msg } }); } catch { /* journal best-effort */ }
  await touchProvider(sb, "card_issuer", msg);
}

/** Étape "Vérification par le fournisseur": soumet le dossier carte, ou se synchronise s'il existe déjà chez ZiiroPay. */
async function kycSubmit(sb: SB, issuer: HttpCardIssuer, userId: string) {
  const { data: p } = await sb.from("profiles").select("full_name,email,phone,birth_date,kyc_status").eq("id", userId).single();
  const { data: k } = await sb.from("card_kyc_profiles").select("*").eq("user_id", userId).maybeSingle();
  if (p?.kyc_status !== "verifie") return { ok: false, status: "identite_requise", message: p?.kyc_status === "en_cours" ? "Votre identité est en attente d'approbation par l'équipe KATKOB." : "Votre identité doit d'abord être approuvée." };
  if (!k) return { ok: false, status: "formulaire_requis", message: "Complétez d'abord le formulaire carte." };
  if (k.provider_status === "approuve") return { ok: true, status: "approuve" };
  if (k.provider_status === "en_cours") {   // déjà transmis: on consulte le statut réel au lieu de répondre à l'aveugle
    try { const r = await refreshCardKyc(sb, issuer, userId); return { ok: true, status: r.status === "inconnu" ? "en_cours" : r.status, message: r.status === "approuve" ? "Votre vérification fournisseur est approuvée." : "Votre dossier est en cours d'examen chez le fournisseur." }; }
    catch (e) { await logIssuerError(sb, "kyc_status_error", e); return { ok: true, status: "en_cours", message: "Votre dossier est en cours d'examen." }; }
  }
  if (!ID_TYPES.includes(k.id_type)) return { ok: false, message: "Type de pièce invalide." };

  // Le client a peut-être déjà un dossier chez ZiiroPay (e-mail identique): on le récupère au lieu de le recréer.
  try {
    const st = await issuer.kycStatus(p.email);
    if (st.status === "approuve" && st.customerId) { await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "approuve", p_customer: st.customerId, p_error: null }); return { ok: true, status: "approuve", message: "Votre vérification fournisseur est approuvée." }; }
    if (st.status === "en_cours") { await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "en_cours", p_customer: null, p_error: null }); return { ok: true, status: "en_cours", message: "Votre dossier est déjà en cours d'examen chez le fournisseur." }; }
  } catch (e) { await logIssuerError(sb, "kyc_status_error", e); /* statut illisible: on tente la soumission */ }

  const { data: doc } = await sb.from("kyc_documents").select("storage_path").eq("user_id", userId).eq("kind", "id_front").order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (!doc) return { ok: false, status: "document_requis", message: "Document d'identité introuvable. Renvoyez votre pièce dans Vérification d'identité." };
  const dl = await sb.storage.from("kyc").download(doc.storage_path);
  if (dl.error || !dl.data) return { ok: false, message: "Lecture du document impossible." };
  const img = bytesToB64(new Uint8Array(await dl.data.arrayBuffer()));
  const parts = String(p.full_name ?? "").trim().split(/\s+/).filter(Boolean); const first = parts.shift() ?? ""; const last = parts.join(" ") || first;
  let digits = String(p.phone ?? "").replace(/\D/g, ""); if (digits.length === 8) digits = "509" + digits;
  const params: Record<string, string> = {
    first_name: first, last_name: last, id_number: String(k.id_number ?? ""), email: String(p.email ?? ""), phone_number: digits, date_of_birth: String(p.birth_date ?? ""), dial_code: "+509",
    line1: String(k.line1 ?? ""), state: String(k.state ?? ""), postal_code: String(k.postal_code ?? "") || "0000", city: String(k.city ?? ""), country: "HTI", id_type: k.id_type,
    occupation: String(k.occupation ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, ""), employment_status: String(k.employment_status ?? ""), account_purpose: String(k.account_purpose ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, ""), annual_salary: String(k.annual_salary ?? ""),
    expected_monthly_volume: String(k.expected_monthly_volume ?? ""), place_of_birth: String(k.place_of_birth ?? ""),
  };
  // ZiiroPay déclare tous ces champs obligatoires: on les contrôle avant d'envoyer (message précis au client, aucun appel inutile).
  const missing = Object.keys(REQUIRED_LABELS).filter((f) => !String(params[f] ?? "").trim());
  if (missing.length) return { ok: false, status: "formulaire_requis", message: "Champs manquants: " + missing.map((f) => REQUIRED_LABELS[f]).join(", ") + "." };
  try {
    // Rattachement à un client ZiiroPay existant: identifiant posé uniquement par l'administrateur (SQL), après vérification d'identité.
    if (k.provider_customer_id) (params as Record<string, string>).customer_id = String(k.provider_customer_id);
    await issuer.kycSubmit(params, img);
    await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "en_cours", p_customer: null, p_error: null });
    try { await refreshCardKyc(sb, issuer, userId); } catch { /* la décision peut prendre un moment */ }
    const { data: now } = await sb.from("card_kyc_profiles").select("provider_status").eq("user_id", userId).single();
    return now?.provider_status === "approuve"
      ? { ok: true, status: "approuve", message: "Votre vérification fournisseur est approuvée." }
      : { ok: true, status: now?.provider_status ?? "en_cours", message: "Votre dossier a été transmis au fournisseur. Il est en cours d'examen." };
  } catch (e) {
    if (e instanceof IssuerRejected) { await sb.rpc("card_kyc_set_status", { p_user: userId, p_status: "refuse", p_customer: null, p_error: e.message }); return { ok: false, status: "refuse", message: "Votre dossier nécessite une correction: " + e.message }; }
    await logIssuerError(sb, "kyc_submit_error", e);   // clé API invalide, URL trop longue, panne...: PAS un refus du client
    return { ok: false, status: "erreur_technique", message: "Transmission impossible pour le moment (problème technique, votre dossier n'est pas refusé). Réessayez plus tard." };
  }
}


/** Diagnostic de l'intégration ZiiroPay pour l'administrateur (aucune dépense, aucun secret renvoyé). */
// deno-lint-ignore no-explicit-any
async function diagnose(au: { client: any }, sb: SB) {
  const { data: isAdm } = await au.client.rpc("is_admin");
  if (isAdm !== true) return { ok: false, message: "Interdit (déverrouillez le panneau administrateur)." };
  const checks: { name: string; ok: boolean; detail: string }[] = [];
  const miss = missingEnv(ISSUER_REQUIRED);
  checks.push({ name: "Secrets ZiiroPay (ISSUER_BASE_URL, ISSUER_PUBLIC_KEY)", ok: miss.length === 0, detail: miss.length ? "Manquants: " + miss.join(", ") : "Présents" });
  const mode = (env("ISSUER_MODE") || "live").toLowerCase();
  checks.push({ name: "Mode", ok: true, detail: mode === "sandbox" ? "SANDBOX: environnement de test (argent fictif)" : "LIVE: production (argent réel)" + (env("ISSUER_LIVE_MODE_PARAM") ? ` · paramètre mode=${env("ISSUER_LIVE_MODE_PARAM")}` : "") });
  checks.push({ name: "Token du webhook (CARD_WEBHOOK_TOKEN)", ok: !!env("CARD_WEBHOOK_TOKEN"), detail: env("CARD_WEBHOOK_TOKEN") ? "Défini" : "Manquant" });
  const st = await moduleState(sb, "cards");
  checks.push({ name: "Module Cartes (administration)", ok: st === "operationnel", detail: "État: " + String(st) });
  const issuer = getIssuer();
  if (issuer) {
    try { const bal = await issuer.mainBalance(); checks.push({ name: "Connexion ZiiroPay (solde principal USD)", ok: true, detail: `Solde: ${bal.toFixed(2)} USD` }); }
    catch (e) { checks.push({ name: "Connexion ZiiroPay (solde principal USD)", ok: false, detail: String(e).slice(0, 200) }); }
  }
  try {
    const u = `${env("SUPABASE_URL")}/functions/v1/card-issuer-webhook?k=${encodeURIComponent(env("CARD_WEBHOOK_TOKEN"))}`;
    const r = await fetch(u, { signal: AbortSignal.timeout(8000) });
    const j = await r.json().catch(() => ({} as Record<string, unknown>));
    checks.push({ name: "Webhook cartes joignable", ok: r.status === 200 && j.token === "ok", detail: `HTTP ${r.status} · token: ${String(j.token ?? "?")}` });
  } catch (e) { checks.push({ name: "Webhook cartes joignable", ok: false, detail: String(e).slice(0, 120) }); }
  const { data: reqs } = await sb.from("card_issuance_requests").select("reference,status,created_at").order("created_at", { ascending: false }).limit(5);
  const { data: evs } = await sb.from("provider_events").select("created_at,event_type").eq("provider", "card_issuer").order("created_at", { ascending: false }).limit(8);
  return { ok: true, checks, recent_requests: reqs ?? [], recent_events: evs ?? [] };
}

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const b = await req.json().catch(() => ({}));
  const sb = admin();
  if (b.action === "diagnose") return json(await diagnose(au, sb));   // fonctionne même si la configuration est incomplète
  const miss = missingEnv(ISSUER_REQUIRED);
  if (miss.length || (await moduleState(sb, "cards")) !== "operationnel") return configRequired("Cartes", miss.length ? ["configuration du service"] : ["activer le module dans l'administration"]);
  const issuer = getIssuer()!;
  const uid = au.user.id;
  const { data: prof } = await sb.from("profiles").select("status,kyc_status").eq("id", uid).single();
  if (prof?.status !== "active") return json({ ok: false, message: "Compte restreint" }, 403);

  try {
    switch (b.action) {
      case "kyc_submit": return json(await kycSubmit(sb, issuer, uid));
      case "kyc_status": return json(await refreshCardKyc(sb, issuer, uid));
      case "issue": {   // KYC, KYC carte, marque, séquence, tarif et solde sont contrôlés par la base
        const { data: reqd, error } = await au.client.rpc("request_card_issuance", { p_brand: b.brand ?? "visa", p_kind: "virtual", p_idem: String(b.idem ?? "") });
        if (error) return json({ ok: false, message: error.message }, 400);
        return json(await processIssuance(sb, issuer, reqd.reference));
      }
      case "resume":
      case "retry_funding": {
        const { data: own } = await au.client.from("card_issuance_requests").select("reference").eq("reference", b.reference).maybeSingle();
        if (!own) return json({ ok: false, message: "Demande introuvable" }, 404);
        return json(await processIssuance(sb, issuer, b.reference));
      }
      case "link_card": {   // secours administrateur: relier une demande en attente à l'identifiant de carte visible chez ZiiroPay
        const { data: isAdm } = await au.client.rpc("is_admin");
        if (isAdm !== true) return json({ ok: false, message: "Interdit" }, 403);
        const reference = String(b.reference ?? ""); const pcid = String(b.provider_card_id ?? "").trim();
        if (!reference || !/^[A-Za-z0-9-]{8,}$/.test(pcid)) return json({ ok: false, message: "Référence ou identifiant de carte invalide" }, 400);
        const { data: rq } = await sb.from("card_issuance_requests").select("*").eq("reference", reference).maybeSingle();
        if (!rq) return json({ ok: false, message: "Demande introuvable" }, 404);
        if (!["creation_en_cours", "creee", "financement_en_cours"].includes(String(rq.status))) return json({ ok: false, message: "Statut incompatible: " + rq.status }, 400);
        await sb.rpc("issuance_set_provider", { p_ref: reference, p_provider_ref: rq.provider_ref ?? null, p_card: pcid });
        const done = await completeIssuance(sb, issuer, rq, pcid);
        await au.client.rpc("admin_log_action", { p_action: "link_card", p_target: rq.user_id, p_reason: `Carte ${pcid} reliée à la demande ${reference}` });
        return json(done);
      }
      case "balance": {   // liquidités du compte chez l'émetteur (administrateurs)
        const { data: isAdm } = await au.client.rpc("is_admin");
        if (!isAdm) return json({ ok: false, message: "Interdit" }, 403);
        return json({ ok: true, balance: await issuer.mainBalance() });
      }
    }
    // --- actions sur une carte du client ---
    const { data: card } = await sb.from("cards").select("*").eq("id", b.card_id).eq("user_id", uid).maybeSingle();
    if (!card?.issuer_card_token) return json({ ok: false, message: "Carte introuvable" }, 404);
    const cid = card.issuer_card_token as string;

    if (b.action === "fund" || b.action === "withdraw") {
      const fn = b.action === "fund" ? "request_card_fund" : "request_card_withdraw";
      const { data: t, error } = await au.client.rpc(fn, { p_card: b.card_id, p_amount: b.amount, p_idem: String(b.idem ?? "") });
      if (error) return json({ ok: false, message: error.message }, 400);
      if (t.replayed && t.status !== "en_attente") return json({ ok: t.status === "confirmee", status: t.status });
      const fin = b.action === "fund" ? "finalize_card_fund" : "finalize_card_withdraw";
      const amount = Number(b.amount);
      let before = 0;
      try {
        before = (await issuer.details(cid)).balance;
        await sb.from("card_transfers").update({ provider_balance_before: before, status: "en_traitement" }).eq("reference", t.reference);
        await issuer.fundWithdraw(cid, amount, b.action);
        const after = (await issuer.details(cid)).balance;
        const done = b.action === "fund" ? after >= before + amount - 0.01 : after <= before - amount + 0.01;   // contrôle par le solde réel
        if (done) { await sb.rpc(fin, { p_ref: t.reference, p_success: true, p_provider_ref: null, p_error: null }); await sb.rpc("card_set_balance", { p_card: card.id, p_balance: after }); return json({ ok: true, status: "confirmee" }); }
        return json({ ok: true, status: "en_traitement", message: "Opération en cours de confirmation. Les fonds restent réservés jusqu'à confirmation." });
      } catch (e) {
        if (e instanceof IssuerRejected) { await sb.rpc(fin, { p_ref: t.reference, p_success: false, p_provider_ref: null, p_error: e.message }); return json({ ok: false, message: "Opération refusée. Aucun montant n'a été déplacé." }, 422); }
        await touchProvider(sb, "card_issuer", String(e));
        return json({ ok: true, status: "en_traitement", message: "Opération en cours de vérification. Aucun doublon ne sera créé." });
      }
    }
    switch (b.action) {
      case "freeze": await issuer.setStatus(cid, "frozen"); await sb.from("cards").update({ status: "suspendue" }).eq("id", card.id); break;
      case "unfreeze": await issuer.setStatus(cid, "active"); await sb.from("cards").update({ status: "active" }).eq("id", card.id); break;
      case "close": {
        const d = await issuer.details(cid);
        if (d.balance > 0.009) return json({ ok: false, message: "Retirez d'abord le solde de la carte vers votre portefeuille." }, 400);
        await issuer.terminate(cid); await sb.from("cards").update({ status: "fermee" }).eq("id", card.id); break;
      }
      case "sync": {
        const d = await issuer.details(cid);
        const diff = await sb.rpc("card_reconcile_balance", { p_card: card.id, p_balance: d.balance });
        const st = d.status === "active" ? "active" : d.status === "frozen" ? "suspendue" : card.status;
        await sb.from("cards").update({ status: st, last4: d.last4 || card.last4 }).eq("id", card.id);
        return json({ ok: true, balance: d.balance, diff: diff.data });
      }
      case "reveal": {   // données sensibles: transmises une seule fois, JAMAIS stockées ni journalisées
        const d = await issuer.details(cid);
        await sb.from("card_events").insert({ card_id: card.id, event: "details_revealed", payload: {} });
        return json({ ok: true, number: d.number, cvv: d.cvv, expiry: d.expiryText, holder: d.holder });
      }
      case "history": {
        const rows = await issuer.history(cid);
        let n = 0;
        for (const t of rows) {
          const amount = Math.abs(Number(t.amount ?? t.amount_usd ?? t.value ?? NaN)); const ext = String(t.id ?? t.reference ?? t.transaction_id ?? "");
          if (!isFinite(amount) || !ext) continue;
          const { error } = await sb.from("card_transactions").insert({ card_id: card.id, user_id: uid, merchant_name: String(t.merchant ?? t.narrative ?? t.description ?? t.type ?? "Carte").slice(0, 80), amount, currency: "USD", status: "autorisee", external_ref: `${cid}:${ext}`, occurred_at: t.created_at ?? t.date ?? new Date().toISOString() });
          if (!error) n++;
        }
        return json({ ok: true, imported: n, seen: rows.length });
      }
      default: return json({ ok: false, message: "Action inconnue" }, 400);
    }
    await sb.from("card_events").insert({ card_id: card.id, event: `user_${b.action}`, payload: {} });
    return json({ ok: true });
  } catch (e) {
    if (e instanceof IssuerRejected) return json({ ok: false, message: "Opération refusée: " + e.message }, 422);
    return json({ ok: false, message: "Service momentanément indisponible. Réessayez." }, 502);
  }
});
