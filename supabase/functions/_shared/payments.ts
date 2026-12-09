import { admin } from "./util.ts";
import * as gw from "./gateway.ts";

type SB = ReturnType<typeof admin>;

/** Vérifie un dépôt auprès de la passerelle et le confirme une seule fois (idempotent). */
export async function reconcileDeposit(sb: SB, d: Record<string, any>) {
  if (d.status === "confirmee") return { status: "confirmee" };
  const p = await gw.verifyPayment({ reference: d.reference });
  if (!p) return { status: d.status, message: "Paiement non encore trouvé" };
  if (!p.confirmed) return { status: d.status, message: "Paiement non encore confirmé" };
  const { error } = await sb.rpc("confirm_deposit", { p_reference: d.reference, p_provider_ref: p.transactionId, p_paid: p.amount });
  if (error) {
    await sb.from("deposit_requests").update({ error: String(error.message).slice(0, 200) }).eq("reference", d.reference);
    await sb.from("provider_events").insert({ provider: "gateway", event_type: "confirm_error", reference: d.reference, payload: { error: error.message, paid_amount: p.amount, expected: d.amount } });
    if (String(error.message).includes("DEPOSIT_CLOSED")) await sb.from("provider_events").insert({ provider: "gateway", event_type: "late_payment_on_closed_deposit", reference: d.reference, payload: p });
    return { status: d.status, message: error.message };
  }
  return { status: "confirmee" };
}

/** Applique le résultat d'un décaissement au grand livre. */
export async function applyOutcome(sb: SB, reference: string, o: gw.PayoutOutcome) {
  if (o.state === "confirmed") {
    await sb.rpc("finalize_withdrawal", { p_reference: reference, p_success: true, p_provider_ref: o.providerRef, p_error: null });
    if (o.providerFee) await sb.from("provider_events").insert({ provider: "gateway", event_type: "payout_fee", reference, payload: { fee: o.providerFee } });
  } else if (o.state === "failed") {
    await sb.rpc("finalize_withdrawal", { p_reference: reference, p_success: false, p_provider_ref: null, p_error: o.message });
  } else if (o.state === "pending") {
    await sb.rpc("mark_withdrawal", { p_reference: reference, p_status: "en_traitement", p_provider_ref: null });
  }
  // "retry": reste en file d'attente (en_attente), repris par process-pending
}
