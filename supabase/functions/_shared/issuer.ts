// Adaptateur de l'émetteur de cartes virtuelles USD. Le fournisseur n'est jamais nommé dans l'application:
// URL, clé et mode sont des secrets Edge Functions. Conforme à la documentation officielle de l'émetteur:
// authentification par paramètre de requête, endpoints REST, mode "sandbox" pour les tests (omis en production).
import { env } from "./util.ts";

export class IssuerRejected extends Error {}
export const ISSUER_REQUIRED = ["ISSUER_BASE_URL", "ISSUER_PUBLIC_KEY", "CARD_WEBHOOK_TOKEN"];
export const ID_TYPES = ["national_id", "passport", "drivers_license", "voters_card"];

type Resp = { status: number; data: any };
const pick = (o: any, ...paths: string[]) => { for (const p of paths) { let v = o; for (const k of p.split(".")) v = v?.[k]; if (v !== undefined && v !== null && v !== "") return v; } return undefined; };

export interface CardDetails { cardId: string; status: string; brand: string; last4: string; expiryMonth: number | null; expiryYear: number | null; balance: number; holder: string; number?: string; cvv?: string; expiryText?: string }

export class HttpCardIssuer {
  private base = env("ISSUER_BASE_URL").replace(/\/+$/, "");
  private key = env("ISSUER_PUBLIC_KEY");
  private sandbox = (env("ISSUER_MODE") || "live").toLowerCase() === "sandbox";
  /** true = environnement de test ZiiroPay (aucun argent réel). */
  get isSandbox() { return this.sandbox; }

  private async call(method: "GET" | "POST", path: string, params: Record<string, string | number> = {}, body?: unknown, form?: Record<string, string>): Promise<Resp> {
    const u = new URL(`${this.base}/${path}`);
    u.searchParams.set("public_key", this.key);
    for (const [k, v] of Object.entries(params)) u.searchParams.set(k, String(v));
    // Doc: "sandbox" pour tester, paramètre omis en production (page KYC). Les pages cartes indiquent "Defaults to sandbox":
    // si ZiiroPay confirme qu'il faut envoyer mode=live pour les cartes, définir le secret ISSUER_LIVE_MODE_PARAM=live.
    if (this.sandbox) u.searchParams.set("mode", "sandbox");
    else if (env("ISSUER_LIVE_MODE_PARAM")) u.searchParams.set("mode", env("ISSUER_LIVE_MODE_PARAM"));
    const headers: Record<string, string> = { Accept: "application/json" };
    let payload: string | undefined;
    if (form) { headers["Content-Type"] = "application/x-www-form-urlencoded"; payload = new URLSearchParams(form).toString(); }
    else if (body) { headers["Content-Type"] = "application/json"; payload = JSON.stringify(body); }
    const r = await fetch(u, { method, signal: AbortSignal.timeout(60000), headers, body: payload });
    const text = await r.text();
    let data: any = {}; try { data = JSON.parse(text); } catch { data = { raw: text.slice(0, 200) }; }
    return { status: r.status, data };
  }
  /** 4xx ou success=false => refus explicite. 5xx / réseau => incertain (Error simple). */
  private check(r: Resp, what: string) {
    if (r.status >= 500 || r.status === 429) throw new Error(`ISSUER_UNCERTAIN_${r.status}`);
    // Erreurs de configuration/transport: ce n'est PAS un refus du dossier du client (ne jamais marquer "refusé").
    if (r.status === 401 || r.status === 403) throw new Error(`ISSUER_AUTH_${r.status}: clé API ou mode (sandbox/live) invalide`);
    if (r.status === 413 || r.status === 414 || r.status === 431) throw new Error(`ISSUER_REQUEST_TOO_LARGE_${r.status}: changer ISSUER_KYC_IMAGE_MODE`);
    if (r.status >= 400 || r.data?.success === false || r.data?.status === false) throw new IssuerRejected([pick(r.data, "message", "error"), r.data?.errors ? JSON.stringify(r.data.errors) : r.data?.data?.errors ? JSON.stringify(r.data.data.errors) : null].filter(Boolean).join(" ").slice(0, 300) || `${what} (HTTP ${r.status})`);
    return r.data;
  }

  // --- KYC carte ---
  /** Documentation ZiiroPay: tous les champs (dont id_front_image en Base64) sont listés comme paramètres de requête.
   *  Une image Base64 (100–500 Ko) ne tient pas dans une URL (limite des serveurs ~8 Ko), donc par défaut:
   *   - champs texte  -> paramètres de requête (comme la doc)
   *   - id_front_image -> corps application/x-www-form-urlencoded (équivalent PHP/Laravel d'un paramètre de requête)
   *  ISSUER_KYC_IMAGE_MODE = form (défaut) | json | query (image dans l'URL, uniquement si ZiiroPay l'exige ET si l'image est petite). */
  async kycSubmit(p: Record<string, string>, imageBase64: string) {
    const mode = (env("ISSUER_KYC_IMAGE_MODE") || "form").toLowerCase();
    const path = "api/bitvcard/cardkyc";
    let r: Resp;
    if (mode === "query") r = await this.call("POST", path, { ...p, id_front_image: imageBase64 });
    else if (mode === "json") r = await this.call("POST", path, p, { id_front_image: imageBase64 });
    else r = await this.call("POST", path, p, undefined, { id_front_image: imageBase64 });
    return this.check(r, "KYC refusé");
  }
  /** Statut réel du dossier chez ZiiroPay (clé = e-mail). "inconnu" = aucun dossier trouvé (ou réponse non exploitable). */
  async kycStatus(email: string): Promise<{ status: "approuve" | "refuse" | "en_cours" | "inconnu"; customerId?: string; raw?: string }> {
    const r = await this.call("GET", "api/bitvcard/cardkycstatus", { email });
    if (r.status === 404) return { status: "inconnu" };
    if (r.status >= 500 || r.status === 429) throw new Error(`ISSUER_UNCERTAIN_${r.status}`);
    if (r.status === 401 || r.status === 403) throw new Error(`ISSUER_AUTH_${r.status}`);
    if (r.status >= 400 || r.data?.success === false) return { status: "inconnu", raw: String(pick(r.data, "message") ?? "").slice(0, 160) };
    const s = String(pick(r.data, "data.status", "status") ?? "").toLowerCase();
    const customerId = pick(r.data, "data.customer_id", "customer_id") as string | undefined;
    if (["approved", "approve", "verified", "active", "success"].includes(s)) return customerId ? { status: "approuve", customerId } : { status: "en_cours", raw: "approved sans customer_id" };
    if (["rejected", "declined", "failed", "refused", "denied"].includes(s)) return { status: "refuse", raw: s };
    if (!s) return { status: "inconnu" };
    return { status: "en_cours", customerId, raw: s };   // pending, processing, under_review, submitted...
  }

  // --- Carte ---
  /** La création inclut la recharge initiale (paramètre amount). Réponse: champs lus de façon tolérante; à valider en sandbox. */
  async createCard(p: { name: string; customerId: string; amount: number }) {
    const d = this.check(await this.call("POST", "api/bitvcard/create-nfc-card", { name: p.name, customer_id: p.customerId, amount: p.amount.toFixed(2) }), "Création refusée");
    return { cardId: pick(d, "card_id", "cardId", "data.card_id", "data.cardId", "response.card_id", "response.cardId", "response.card_detail.card_id", "data.card.card_id", "response.card.card_id") as string | undefined, reference: pick(d, "reference", "data.reference", "response.reference", "response.card_detail.reference") as string | undefined, raw: d };
  }
  async details(cardId: string): Promise<CardDetails> {
    const d = this.check(await this.call("GET", "api/bitvcard/fetch-nfccard-detail", { card_id: cardId }), "Carte introuvable");
    const c = pick(d, "response.card_detail", "data.card_detail", "card_detail") ?? {};
    const exp = String(c.expiry ?? ""); const m = exp.match(/(\d{2})\/(\d{2,4})/);
    return { cardId: String(c.card_id ?? cardId), status: String(c.card_status ?? "").toLowerCase(), brand: String(c.card_brand ?? "visa").toLowerCase(), last4: String(c.last4 ?? ""), expiryMonth: m ? Number(m[1]) : null, expiryYear: m ? (m[2].length === 2 ? 2000 + Number(m[2]) : Number(m[2])) : null, balance: Number(c.balance ?? 0), holder: String(c.card_holder_name ?? ""), number: c.card_number, cvv: c.cvv, expiryText: exp };
  }
  async fundWithdraw(cardId: string, amount: number, type: "fund" | "withdraw") { return this.check(await this.call("POST", "api/bitvcard/fund-withdraw-nfccard", { card_id: cardId, amount: amount.toFixed(2), type }), "Opération refusée"); }
  async setStatus(cardId: string, status: "active" | "frozen") { return this.check(await this.call("POST", "api/bitvcard/nfc-cards/status", { card_id: cardId, status }), "Opération refusée"); }
  async terminate(cardId: string) { return this.check(await this.call("POST", "api/bitvcard/cards/terminate", { card_id: cardId }), "Opération refusée"); }
  async history(cardId: string): Promise<any[]> {
    const d = this.check(await this.call("GET", "api/bitvcard/nfc-card-transactions", { card_id: cardId }), "Historique indisponible");
    const arr = pick(d, "response.transactions", "data.transactions", "transactions", "response", "data");
    return Array.isArray(arr) ? arr : [];
  }
  /** Liquidités (solde principal USD du compte marchand). */
  async mainBalance(): Promise<number> {
    const r = await this.call("GET", "api/wallet/balance/USD");
    if (r.status !== 200) throw new Error(`ISSUER_UNCERTAIN_${r.status}`);
    return Number(r.data?.balance ?? 0);
  }
}

export function getIssuer(): HttpCardIssuer | null {
  return ISSUER_REQUIRED.some((k) => !env(k)) ? null : new HttpCardIssuer();
}
