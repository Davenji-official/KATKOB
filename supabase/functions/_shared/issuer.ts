// Couche d'abstraction émetteur de cartes. Aucune API d'émetteur n'est inventée ici.
// Pour brancher un émetteur réel: implémentez l'interface CardIssuer avec SA documentation, puis retournez-le dans getIssuer().
import { env } from "./util.ts";

export interface IssuedCard { token: string; brand: "visa" | "mastercard"; last4: string; expiryMonth: number; expiryYear: number }
export interface CardIssuer {
  name: string;
  issue(p: { holderName: string; currency: string; brand: string }): Promise<IssuedCard>;
  setStatus(token: string, status: "active" | "suspendue" | "bloquee" | "fermee"): Promise<void>;
  setLimits(token: string, l: { daily?: number; monthly?: number; perTx?: number }): Promise<void>;
  setControls(token: string, c: { online?: boolean; atm?: boolean; contactless?: boolean }): Promise<void>;
  load(token: string, amount: number, currency: string, reference: string): Promise<{ providerRef: string }>;
}
export const ISSUER_REQUIRED = ["CARD_ISSUER_API_URL", "CARD_ISSUER_API_KEY", "CARD_ISSUER_WEBHOOK_SECRET"];

export function getIssuer(): CardIssuer | null {
  // Exemple: if (env("CARD_ISSUER_NAME") === "mon-emetteur") return new MonEmetteur(env("CARD_ISSUER_API_URL"), env("CARD_ISSUER_API_KEY"));
  void env;
  return null; // aucun adaptateur d'émetteur installé
}
