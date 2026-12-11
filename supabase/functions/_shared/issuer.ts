import { env } from "./util.ts";

export class IssuerRejected extends Error {}

export const ISSUER_REQUIRED = [
  "ISSUER_BASE_URL",
  "ISSUER_PUBLIC_KEY",
];

export const ID_TYPES = [
  "national_id",
  "passport",
  "drivers_license",
  "voters_card",
];

type Resp = { status: number; data: any };

const pick = (o: any, ...paths: string[]) => {
  for (const p of paths) {
    let v = o;
    for (const k of p.split(".")) v = v?.[k];
    if (v !== undefined && v !== null && v !== "") return v;
  }
  return undefined;
};

export interface CardDetails {
  cardId: string;
  status: string;
  brand: string;
  last4: string;
  expiryMonth: number | null;
  expiryYear: number | null;
  balance: number;
  holder: string;
  number?: string;
  cvv?: string;
  expiryText?: string;
}

export class HttpCardIssuer {
  private base = env("ISSUER_BASE_URL").replace(/\/+$/, "");
  private key = env("ISSUER_PUBLIC_KEY");

  private sandbox =
    (env("ISSUER_MODE") || "live").toLowerCase() === "sandbox";

  private async call(
    method: "GET" | "POST",
    path: string,
    params: Record<string, string | number> = {},
    body?: unknown,
  ): Promise<Resp> {
    const u = new URL(`${this.base}/${path}`);

    u.searchParams.set("public_key", this.key);

    for (const [k, v] of Object.entries(params)) {
      if (v !== undefined && v !== null) {
        u.searchParams.set(k, String(v));
      }
    }

    if (this.sandbox) {
      u.searchParams.set("mode", "sandbox");
    }

    const r = await fetch(u, {
      method,
      signal: AbortSignal.timeout(30000),
      headers: {
        Accept: "application/json",
        ...(body
          ? { "Content-Type": "application/json" }
          : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });

    const responseText = await r.text();

    let data: any;

    try {
      data = JSON.parse(responseText);
    } catch {
      data = { raw: "Non-JSON response" };
    }

    return {
      status: r.status,
      data,
    };
  }

  private check(r: Resp, what: string) {
    if (r.status >= 500 || r.status === 429) {
      throw new Error(`ISSUER_UNCERTAIN_${r.status}`);
    }

    if (
      r.status >= 400 ||
      r.data?.success === false ||
      r.data?.status === false
    ) {
      throw new IssuerRejected(
        String(
          pick(r.data, "message", "error") ?? what,
        ).slice(0, 160),
      );
    }

    return r.data;
  }

  // KYC : tous les champs, y compris l'image Base64,
  // sont transmis en Query Params conformément à la documentation.
  async kycSubmit(
    params: Record<string, string>,
    imageBase64: string,
  ) {
    const required = [
      "first_name",
      "last_name",
      "id_number",
      "email",
      "phone_number",
      "date_of_birth",
      "dial_code",
      "line1",
      "state",
      "postal_code",
      "city",
      "country",
      "id_type",
      "occupation",
      "employment_status",
      "account_purpose",
      "annual_salary",
      "expected_monthly_volume",
      "place_of_birth",
    ];

    for (const field of required) {
      if (!String(params[field] ?? "").trim()) {
        throw new IssuerRejected(
          `Champ KYC obligatoire manquant : ${field}`,
        );
      }
    }

    if (!imageBase64.trim()) {
      throw new IssuerRejected(
        "Document d'identité manquant",
      );
    }

    const payload = {
      ...params,
      id_front_image: imageBase64,
    };

    return this.check(
      await this.call(
        "POST",
        "api/bitvcard/cardkyc",
        payload,
      ),
      "Soumission KYC refusée",
    );
  }

  async kycStatus(
    email: string,
  ): Promise<{
    status: "approuve" | "refuse" | "en_cours" | "inconnu";
    customerId?: string;
  }> {
    const r = await this.call(
      "GET",
      "api/bitvcard/cardkycstatus",
      { email },
    );

    if (r.status === 404) {
      return { status: "inconnu" };
    }

    const d = this.check(r, "Consultation KYC impossible");

    const s = String(
      pick(d, "data.status", "status") ?? "",
    ).toLowerCase();

    const customerId = pick(
      d,
      "data.customer_id",
      "customer_id",
    ) as string | undefined;

    if (s === "approved" && customerId) {
      return {
        status: "approuve",
        customerId,
      };
    }

    if (
      ["rejected", "declined", "failed", "refused"].includes(s)
    ) {
      return { status: "refuse" };
    }

    return {
      status: "en_cours",
      customerId,
    };
  }

  // Création de carte
  async createCard(p: {
    name: string;
    customerId: string;
    amount: number;
  }) {
    const d = this.check(
      await this.call(
        "POST",
        "api/bitvcard/create-nfc-card",
        {
          name: p.name,
          customer_id: p.customerId,
          amount: p.amount.toFixed(2),
        },
      ),
      "Création refusée",
    );

    return {
      cardId: pick(
        d,
        "card_id",
        "data.card_id",
        "response.card_id",
        "response.card_detail.card_id",
        "data.card.card_id",
      ) as string | undefined,

      reference: pick(
        d,
        "reference",
        "data.reference",
        "response.reference",
        "response.card_detail.reference",
      ) as string | undefined,

      raw: d,
    };
  }

  async details(cardId: string): Promise<CardDetails> {
    const d = this.check(
      await this.call(
        "GET",
        "api/bitvcard/fetch-nfccard-detail",
        { card_id: cardId },
      ),
      "Carte introuvable",
    );

    const c =
      pick(
        d,
        "response.card_detail",
        "data.card_detail",
        "card_detail",
      ) ?? {};

    const exp = String(c.expiry ?? "");
    const m = exp.match(/(\d{2})\/(\d{2,4})/);

    return {
      cardId: String(c.card_id ?? cardId),
      status: String(c.card_status ?? "").toLowerCase(),
      brand: String(c.card_brand ?? "visa").toLowerCase(),
      last4: String(c.last4 ?? ""),
      expiryMonth: m ? Number(m[1]) : null,
      expiryYear: m
        ? m[2].length === 2
          ? 2000 + Number(m[2])
          : Number(m[2])
        : null,
      balance: Number(c.balance ?? 0),
      holder: String(c.card_holder_name ?? ""),
      number: c.card_number,
      cvv: c.cvv,
      expiryText: exp,
    };
  }

  async fundWithdraw(
    cardId: string,
    amount: number,
    type: "fund" | "withdraw",
  ) {
    return this.check(
      await this.call(
        "POST",
        "api/bitvcard/fund-withdraw-nfccard",
        {
          card_id: cardId,
          amount: amount.toFixed(2),
          type,
        },
      ),
      "Opération refusée",
    );
  }

  async setStatus(
    cardId: string,
    status: "active" | "frozen",
  ) {
    return this.check(
      await this.call(
        "POST",
        "api/bitvcard/nfc-cards/status",
        { card_id: cardId, status },
      ),
      "Opération refusée",
    );
  }

  async terminate(cardId: string) {
    return this.check(
      await this.call(
        "POST",
        "api/bitvcard/cards/terminate",
        { card_id: cardId },
      ),
      "Opération refusée",
    );
  }

  async history(cardId: string): Promise<any[]> {
    const d = this.check(
      await this.call(
        "GET",
        "api/bitvcard/nfc-card-transactions",
        { card_id: cardId },
      ),
      "Historique indisponible",
    );

    const arr = pick(
      d,
      "response.transactions",
      "data.transactions",
      "transactions",
      "response",
      "data",
    );

    return Array.isArray(arr) ? arr : [];
  }

  async mainBalance(): Promise<number> {
    const r = await this.call(
      "GET",
      "api/wallet/balance/USD",
    );

    if (r.status !== 200) {
      throw new Error(`ISSUER_UNCERTAIN_${r.status}`);
    }

    return Number(r.data?.balance ?? 0);
  }
}

export function getIssuer(): HttpCardIssuer | null {
  return ISSUER_REQUIRED.some((k) => !env(k))
    ? null
    : new HttpCardIssuer();
}
