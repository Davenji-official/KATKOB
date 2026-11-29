import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-api-key, x-katkob-signature",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};
export const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
export const preflight = (req: Request) => (req.method === "OPTIONS" ? new Response("ok", { headers: cors }) : null);

export const admin = (): SupabaseClient =>
  createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

export const userClient = (req: Request): SupabaseClient =>
  createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    auth: { persistSession: false },
  });

export async function authUser(req: Request) {
  const c = userClient(req);
  const { data, error } = await c.auth.getUser();
  if (error || !data.user) return null;
  return { user: data.user, client: c };
}

// Réponses d'état standard (jamais de succès fictif)
export const configRequired = (what: string, missing: string[]) =>
  json({ ok: false, state: "configuration_requise", message: `${what}: configuration requise (${missing.join(", ")}). Aucune opération n'a été exécutée.`, missing });
export const unavailable = (msg: string) => json({ ok: false, state: "indisponible", message: msg });

export const env = (k: string) => Deno.env.get(k) ?? "";
export const missingEnv = (keys: string[]) => keys.filter((k) => !env(k));

export async function hmacHex(secret: string, body: string) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
export function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}
export async function moduleState(sb: SupabaseClient, key: string): Promise<string> {
  const { data } = await sb.from("application_settings").select("value").eq("key", "modules_state").maybeSingle();
  return (data?.value as Record<string, string> | undefined)?.[key] ?? "configuration_requise";
}
export async function touchProvider(sb: SupabaseClient, provider: string, error?: string) {
  await sb.from("payment_providers").update({ last_sync: new Date().toISOString(), last_error: error ?? null }).eq("provider", provider);
}
