// Dossier utilisateur complet (JSON) pour la page imprimable web/dossier.html.
// Sécurité: jeton à usage unique (15 min) créé par admin_dossier_token() (réservé aux administrateurs). Aucune clé n'est exposée.
import { admin, cors } from "../_shared/util.ts";

const H = { ...cors, "Cache-Control": "no-store", "Content-Type": "application/json; charset=utf-8", "X-Robots-Tag": "noindex" };
const out = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: H });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const t = new URL(req.url).searchParams.get("t") ?? "";
  if (!/^[a-f0-9]{48}$/.test(t)) return out({ ok: false, message: "Lien invalide." }, 400);
  const sb = admin();
  const { data, error } = await sb.rpc("admin_dossier_fetch", { p_token: t });
  if (error || !data) return out({ ok: false, message: "Lien expiré ou déjà utilisé. Générez-en un nouveau depuis le panneau d'administration." }, 410);
  // Pièces KYC: URL signées de 15 minutes (le stockage reste privé)
  const docs = Array.isArray(data.kyc_documents) ? data.kyc_documents : [];
  for (const d of docs) {
    const path = typeof d.storage_path === "string" ? d.storage_path : "";
    if (!path) continue;
    const { data: s } = await sb.storage.from("kyc").createSignedUrl(path, 900);
    if (s?.signedUrl) d.signed_url = s.signedUrl;
  }
  return out({ ok: true, data });
});
