// Contrôle de compte par un administrateur: définir un nouveau mot de passe.
// (Suspendre, clôturer, restreindre, déconnecter... passent par les fonctions SQL admin_* déjà protégées.)
import { admin, authUser, json, preflight } from "../_shared/util.ts";

Deno.serve(async (req) => {
  const pf = preflight(req); if (pf) return pf;
  const a = await authUser(req);
  if (!a) return json({ ok: false, message: "Non connecté." }, 401);
  const { data: isAdm } = await a.client.rpc("is_admin");   // is_admin() lit l'utilisateur de la requête (code admin déverrouillé requis)
  if (isAdm !== true) return json({ ok: false, message: "Réservé aux administrateurs (déverrouillez le panneau)." }, 403);
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { return json({ ok: false, message: "Requête invalide." }, 400); }
  const uid = String(body.user_id ?? ""); const action = String(body.action ?? "");
  if (!/^[0-9a-f-]{36}$/i.test(uid)) return json({ ok: false, message: "Utilisateur invalide." }, 400);
  if (uid === a.user.id) return json({ ok: false, message: "Action impossible sur votre propre compte." }, 400);
  if (action !== "set_password") return json({ ok: false, message: "Action inconnue." }, 400);
  const pwd = String(body.password ?? ""); const reason = String(body.reason ?? "").trim();
  if (pwd.length < 10) return json({ ok: false, message: "Mot de passe trop court (10 caractères minimum)." }, 400);
  if (!reason) return json({ ok: false, message: "Justification obligatoire." }, 400);
  const sb = admin();
  const { error } = await sb.auth.admin.updateUserById(uid, { password: pwd });
  if (error) return json({ ok: false, message: "Échec: " + error.message.slice(0, 120) }, 400);
  await a.client.rpc("admin_log_action", { p_action: "set_password", p_target: uid, p_reason: reason });
  await a.client.rpc("admin_force_logout", { p_user: uid, p_reason: "Mot de passe modifié par un administrateur" });
  return json({ ok: true, message: "Mot de passe modifié. L'utilisateur a été déconnecté." });
});
