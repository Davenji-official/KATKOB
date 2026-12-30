// Aiguillage entre les deux passerelles. Le choix se fait dans Administration > Mes gains.
// Règle de sécurité: une opération commencée chez un prestataire reste chez lui, même après un changement.
import { admin } from "./util.ts";
import * as plop from "./plopplop.ts";
import * as freda from "./freda.ts";
export { GatewayRejected, MIN_DEPOSIT_HTG, normalizePhone } from "./plopplop.ts";
export type { PaymentState, PayoutOutcome } from "./plopplop.ts";
export const GATEWAY_REQUIRED: string[] = [];

type Kind = "deposit" | "withdrawal";
async function chosen(kind: Kind): Promise<"plopplop" | "freda"> {
  const { data, error } = await admin().from("application_settings").select("value").eq("key", "gateway_choice").maybeSingle();
  if (error) throw new Error("GATEWAY_CHOICE_UNREADABLE");
  return (data?.value as any)?.[kind] === "freda" ? "freda" : "plopplop";
}

export async function createPayment(p: { reference: string; amount: number; method: string; phone?: string }) {
  return (await chosen("deposit")) === "freda" ? freda.createPayment(p) : plop.createPayment(p);
}

export async function verifyPayment(q: { reference?: string; transactionId?: string }) {
  let id = q.transactionId;
  if (!id && q.reference) {
    const { data } = await admin().from("deposit_requests").select("provider_reference").eq("reference", q.reference).maybeSingle();
    id = data?.provider_reference ?? undefined;
  }
  return id?.startsWith("pay_") ? freda.verifyPayment({ reference: q.reference, transactionId: id }) : plop.verifyPayment(q);
}

export async function runPayout(w: { reference: string; amount: number; method: "moncash" | "natcash"; phone: string }) {
  let gateway: string;
  try {
    const sb = admin();
    const ins = await sb.from("gateway_routes").upsert({ reference: w.reference, gateway: await chosen("withdrawal") }, { onConflict: "reference", ignoreDuplicates: true });
    const got = await sb.from("gateway_routes").select("gateway").eq("reference", w.reference).single();
    if (ins.error || got.error) throw new Error("route");
    gateway = got.data.gateway;
  } catch { return { state: "retry" as const, message: "Service momentanément indisponible" }; }
  return gateway === "freda" ? freda.runPayout(w) : plop.runPayout(w);
}

export async function diagnose() {
  const out: { step: string; ok: boolean; detail: string }[] = [];
  for (const [name, m] of [["PlopPlop", plop], ["Freda", freda]] as const) {
    try { out.push(...(await m.diagnose()).map((x) => ({ ...x, step: `${name}: ${x.step}` }))); }
    catch (e) { out.push({ step: name, ok: false, detail: String((e as Error).message) }); }
  }
  return out;
}
