// Couche d'abstraction émetteur de cartes. AUCUNE API d'émetteur n'est inventée ici.
// Pour brancher un émetteur réel (ex. ZiiroPay): implémentez CardIssuer avec SA documentation officielle
// (création, fund, withdraw, statut, plafonds), puis retournez-le dans getIssuer().
// Règles: un refus explicite du fournisseur => throw new IssuerRejected(msg). Toute autre erreur (timeout, réseau, 5xx)
// est considérée INCERTAINE: on ne libère pas les fonds, on vérifie le statut avant toute nouvelle tentative.
import { env } from "./util.ts";

export class IssuerRejected extends Error {}
export interface IssuedCard { token: string; brand: "visa" | "mastercard"; last4: string; expiryMonth: number; expiryYear: number }
export interface CardIssuer {
  name: string;
  /** reference = notre référence d'idempotence (CIR-...). */
  issue(p: { holderName: string; currency: string; brand: string; reference: string }): Promise<IssuedCard>;
  /** Doit retrouver une émission déjà faite avec cette référence (anti-doublon après timeout). */
  findByReference(reference: string): Promise<IssuedCard | null>;
  fund(token: string, amount: number, currency: string, reference: string): Promise<{ providerRef: string }>;
  withdraw(token: string, amount: number, currency: string, reference: string): Promise<{ providerRef: string }>;
  balance?(token: string): Promise<number>;
  setStatus(token: string, status: "active" | "suspendue" | "bloquee" | "fermee"): Promise<void>;
  setLimits(token: string, l: { daily?: number; monthly?: number; perTx?: number }): Promise<void>;
  setControls(token: string, c: { online?: boolean; atm?: boolean; contactless?: boolean }): Promise<void>;
}
export const ISSUER_REQUIRED = ["CARD_ISSUER_API_URL", "CARD_ISSUER_API_KEY", "CARD_ISSUER_WEBHOOK_SECRET"];

export function getIssuer(): CardIssuer | null {
  // Exemple: if (env("CARD_ISSUER_NAME") === "ziiropay") return new ZiiroPayIssuer(env("CARD_ISSUER_API_URL"), env("CARD_ISSUER_API_KEY"));
  void env;
  return null; // aucun adaptateur installé
}
