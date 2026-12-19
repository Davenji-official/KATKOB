// Prise de contrôle d'un compte client par un administrateur (comme si le client utilisait la plateforme).
// Garde-fous: administrateur déverrouillé, justification obligatoire, journal d'audit, refus pour les comptes administrateurs,
// durée limitée (30 min, bannière visible côté application).
import { admin, authUser, json, preflight } from "../_shared/util.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const a = await authUser(req);
  if (!a) return json({ ok: false, message: "Non connecté." }, 401);
  const { data: isAdm } = await a.client.rpc("is_admin");
  if (isAdm !== true) return json({ ok: false, message: "Réservé aux administrateurs (déverrouillez le panneau)." }, 403);
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return json({ ok: false, message: "Requête invalide." }, 400); }
  const uid = String(b.user_id ?? ""); const reason = String(b.reason ?? "").trim();
  if (!/^[0-9a-f-]{36}$/i.test(uid)) return json({ ok: false, message: "Utilisateur invalide." }, 400);
  if (uid === a.user.id) return json({ ok: false, message: "Action impossible sur votre propre compte." }, 400);
  if (!reason) return json({ ok: false, message: "Justification obligatoire." }, 400);
  const sb = admin();
  const { data: roles } = await sb.from("user_roles").select("role").eq("user_id", uid);
  if ((roles ?? []).some((r: { role: string }) => r.role === "admin")) return json({ ok: false, message: "Impossible de prendre le contrôle d'un compte administrateur." }, 403);
  const { data: prof } = await sb.from("profiles").select("full_name,email").eq("id", uid).maybeSingle();
  if (!prof?.email) return json({ ok: false, message: "Compte introuvable." }, 404);
  // 1) journal d'abord (si l'écriture échoue, rien n'est généré)
  const { data: impId, error: e1 } = await a.client.rpc("admin_impersonation_start", { p_user: uid, p_reason: reason });
  if (e1) return json({ ok: false, message: "Journal impossible: " + e1.message.slice(0, 100) }, 400);
  // 2) lien de connexion à usage unique (aucun e-mail n'est envoyé au client)
  const { data: link, error } = await sb.auth.admin.generateLink({ type: "magiclink", email: String(prof.email) });
  const hashed = link?.properties?.hashed_token;
  if (error || !hashed) return json({ ok: false, message: "Connexion au compte impossible: " + (error?.message ?? "jeton absent").slice(0, 100) }, 500);
  return json({ ok: true, token_hash: hashed, imp_id: impId, name: prof.full_name ?? "", minutes: 30 });
});
