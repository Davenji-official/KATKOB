// Adaptateur MonCash (Digicel) — API « MonCash Button » (REST + OAuth2).
// À VÉRIFIER avec la documentation et le contrat Digicel de votre compte marchand avant la production.
import { env } from "./util.ts";

export const MONCASH_REQUIRED = ["MONCASH_API_URL", "MONCASH_CLIENT_ID", "MONCASH_CLIENT_SECRET"];
const base = () => env("MONCASH_API_URL").replace(/\/$/, ""); // ex: https://sandbox.moncashbutton.digicelgroup.com/Api  (prod: https://moncashbutton.digicelgroup.com/Api)

async function token(): Promise<string> {
  const r = await fetch(`${base()}/oauth/token`, {
    method: "POST",
    headers: { Authorization: "Basic " + btoa(`${env("MONCASH_CLIENT_ID")}:${env("MONCASH_CLIENT_SECRET")}`), Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" },
    body: "scope=read,write&grant_type=client_credentials",
  });
  if (!r.ok) throw new Error(`MONCASH_AUTH_${r.status}`);
  return (await r.json()).access_token;
}
export async function createPayment(amount: number, orderId: string) {
  const t = await token();
  const r = await fetch(`${base()}/v1/CreatePayment`, {
    method: "POST", headers: { Authorization: `Bearer ${t}`, Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({ amount, orderId }),
  });
  if (!r.ok) throw new Error(`MONCASH_CREATE_${r.status}`);
  const d = await r.json();
  const tk = d?.payment_token?.token;
  if (!tk) throw new Error("MONCASH_NO_TOKEN");
  const root = base().replace(/\/Api$/i, "");
  return { url: `${root}/Moncash-middleware/Payment/Redirect?token=${tk}` };
}
export async function retrieveOrder(orderId: string) {
  const t = await token();
  const r = await fetch(`${base()}/v1/RetrieveOrderPayment`, {
    method: "POST", headers: { Authorization: `Bearer ${t}`, Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({ orderId }),
  });
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`MONCASH_RETRIEVE_${r.status}`);
  const d = await r.json();
  const p = d?.payment;
  if (!p) return null;
  return { successful: String(p.message).toLowerCase() === "successful", amount: Number(p.cost), transactionId: String(p.transaction_id ?? p.reference ?? "") };
}
// Paiement sortant (API Transfer): nécessite une activation spécifique chez Digicel.
export async function transfer(amount: number, receiver: string, desc: string) {
  const t = await token();
  const r = await fetch(`${base()}/v1/Transfer`, {
    method: "POST", headers: { Authorization: `Bearer ${t}`, Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({ amount, receiver, desc }),
  });
  const body = await r.json().catch(() => ({}));
  return { status: r.status, ok: r.ok, body };
}
