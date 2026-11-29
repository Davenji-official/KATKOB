import { authUser, admin, json, preflight, configRequired, moduleState, missingEnv } from "../_shared/util.ts";
import { getIssuer, ISSUER_REQUIRED } from "../_shared/issuer.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const au = await authUser(req); if (!au) return json({ ok: false, message: "Non authentifié" }, 401);
  const b = await req.json().catch(() => ({}));
  const sb = admin();
  const miss = missingEnv(ISSUER_REQUIRED);
  if (miss.length || (await moduleState(sb, "cards")) !== "operationnel") return configRequired("Cartes", miss.length ? miss : ["activer le module"]);
  const issuer = getIssuer();
  if (!issuer) return json({ ok: false, state: "configuration_requise", message: "Aucun adaptateur d'émetteur installé (supabase/functions/_shared/issuer.ts). Aucune carte n'a été créée." });

  const { data: prof } = await sb.from("profiles").select("full_name,kyc_status,status").eq("id", au.user.id).single();
  if (prof?.status !== "active") return json({ ok: false, message: "Compte restreint" }, 403);

  if (b.action === "issue") {
    if (prof.kyc_status !== "verifie") return json({ ok: false, message: "Vérification d'identité (KYC) requise pour demander une carte." }, 403);
    const brand = b.brand === "mastercard" ? "mastercard" : "visa";
    const c = await issuer.issue({ holderName: prof.full_name ?? "", currency: b.currency ?? "USD", brand });
    const { data: card, error } = await sb.from("cards").insert({ user_id: au.user.id, brand: c.brand, last4: c.last4, expiry_month: c.expiryMonth, expiry_year: c.expiryYear, holder_name: prof.full_name, label: b.label ?? null, currency: b.currency ?? "USD", status: "active", issuer_card_token: c.token }).select().single();
    if (error) return json({ ok: false, message: error.message }, 500);
    return json({ ok: true, card_id: card.id });
  }

  const { data: card } = await sb.from("cards").select("*").eq("id", b.card_id).eq("user_id", au.user.id).maybeSingle();
  if (!card?.issuer_card_token) return json({ ok: false, message: "Carte introuvable" }, 404);
  switch (b.action) {
    case "freeze": await issuer.setStatus(card.issuer_card_token, "suspendue"); await sb.from("cards").update({ status: "suspendue" }).eq("id", card.id); break;
    case "unfreeze": await issuer.setStatus(card.issuer_card_token, "active"); await sb.from("cards").update({ status: "active" }).eq("id", card.id); break;
    case "close": await issuer.setStatus(card.issuer_card_token, "fermee"); await sb.from("cards").update({ status: "fermee" }).eq("id", card.id); break;
    case "limits": await issuer.setLimits(card.issuer_card_token, { daily: b.daily, monthly: b.monthly, perTx: b.per_tx }); await sb.from("cards").update({ daily_limit: b.daily, monthly_limit: b.monthly, per_tx_limit: b.per_tx }).eq("id", card.id); break;
    case "controls": await issuer.setControls(card.issuer_card_token, b.controls); await sb.from("cards").update({ controls: b.controls }).eq("id", card.id); break;
    default: return json({ ok: false, message: "Action inconnue" }, 400);
  }
  await sb.from("card_events").insert({ card_id: card.id, event: `user_${b.action}`, payload: b });
  return json({ ok: true });
});
