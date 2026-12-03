# KATKOB — Guide de mise en route (navigateur uniquement)

## 0. Ce que contient ce projet
- `supabase/migrations/001…009` + `supabase/KATKOB_ALL.sql` : base de données complète (ledger à double entrée, RLS, fonctions).
- `supabase/functions/*` : Edge Functions (MonCash, webhooks, cartes, services, API entreprises).
- `lib/` : application Flutter (Android + Web), 7 styles visuels issus de vos 6 designs, FR / Kreyòl / EN.
- `.github/workflows/*` : GitHub Actions qui compilent le Web, l'APK et l'AAB sans ordinateur.

## 1. Supabase — base de données (5 minutes)
1. Supabase → votre projet → **SQL Editor** → New query.
2. Ouvrez `supabase/KATKOB_ALL.sql`, copiez tout, collez, **Run**. (Sur une base vide uniquement. Sur une base existante: sauvegardez d'abord.)
3. La dernière requête doit afficher `[]` (aucune anomalie d'intégrité).
4. **Authentication → Providers → Email** : activez. Pour tester vite, désactivez « Confirm email » ; en production, gardez-le activé.
5. **Authentication → URL Configuration** : Site URL = l'adresse de votre site (ex. `https://katkob.cash`), et ajoutez-la dans Redirect URLs.
6. Créez votre compte dans l'application, puis dans SQL Editor :
   `insert into user_roles(user_id,role) select id,'admin' from profiles where email='VOTRE_EMAIL';`
   (cela active l'onglet Administration).

## 2. Supabase — Edge Functions
**Option A (automatique)** : dans GitHub → Settings → Secrets → ajoutez `SUPABASE_ACCESS_TOKEN` (Supabase → Account → Access Tokens) et `SUPABASE_PROJECT_REF`. Puis Actions → « Déployer les Edge Functions » → Run.
**Option B (manuelle)** : Supabase → Edge Functions → créez chaque fonction et collez le `index.ts` + le dossier `_shared`.
Les secrets des prestataires se saisissent dans **Edge Functions → Secrets** (voir `.env.example`). Jamais dans GitHub ni dans Flutter.

## 3. GitHub
1. Créez/ouvrez le dépôt `Davenji-official/Katkob`. **Add file → Upload files** : déposez le contenu du ZIP décompressé (sans le dossier racine), commit sur `main`.
2. Settings → Secrets and variables → Actions → **Secrets** : `SUPABASE_URL`, `SUPABASE_ANON_KEY` (clé *anon* publique, jamais la service_role).
3. Settings → Pages → Source : **GitHub Actions**.
   Variables (onglet Variables) : `WEB_BASE_HREF` = `/` si vous utilisez le domaine katkob.cash, `CUSTOM_DOMAIN` = `katkob.cash`.
4. Onglet Actions → « CI — tests, Web, APK » (se lance au commit). À la fin : le site est publié sur Pages et l'APK/AAB sont dans **Artifacts**.
5. Signature de production (facultatif au début) : Actions → « Générer une clé de signature Android » → Run → téléchargez l'artifact, copiez les 3 valeurs dans les Secrets `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, puis **supprimez l'artifact**. Conservez la valeur `KEYSTORE_BASE64` en lieu sûr: perdre la clé = impossible de mettre à jour l'app sur le Play Store.

## 4. États des modules (ce qui est réellement opérationnel)
| Module | État initial | Pour l'activer |
|---|---|---|
| Inscription, wallet, ledger, transferts, demandes de paiement, split, épargne, cashback, fidélité, parrainage, entreprises, support, admin | Opérationnel (100 % base de données) | — |
| MonCash / NatCash dépôt | Configuration requise | Secrets `GATEWAY_*` (voir guide privé) → Admin › Prestataires › moncash / natcash = ON |
| MonCash / NatCash retrait | Configuration requise | + `GATEWAY_PAYOUT_ENABLED=true` |
| Cartes virtuelles USD | Configuration requise | Secrets `ISSUER_*` + `CARD_WEBHOOK_TOKEN` (voir guide privé) → Admin › Prestataires › cards = ON |
| KYC automatique | Configuration requise | Le KYC manuel (revue admin) fonctionne déjà |
| Recharges, factures, produits numériques | Configuration requise | Contrat fournisseur; adapter `service-order` puis `SERVICE_ADAPTER_READY=true` |
| SMS / Push | Configuration requise | Fournisseurs à choisir |

Aucune de ces fonctions n'affiche de succès fictif: sans configuration, elles répondent « Configuration requise » et ne touchent à aucun solde.

## 5. Avant d'ouvrir au public
- Faites valider licences, flux de fonds, frais, règles de parrainage (multi-niveaux) et conformité par des professionnels et vos partenaires.
- Les tarifs et plafonds fournis (`009_seed_integrity.sql`) sont des valeurs de départ modifiables dans Admin › Tarifs.
- Lancez Admin › Tableau › « rapprochement du ledger » régulièrement.
- Planifiez (Supabase → Database → Cron) : `select notify_subscriptions_due();` chaque jour.

## 6. Limites connues de cette version
- Non compilée ni testée ici (pas de Flutter/PostgreSQL dans l'environnement de génération): le premier run de GitHub Actions peut signaler des erreurs à corriger; envoyez-moi le log et je corrige.
- Scanner de QR par caméra non inclus (affichage du QR + paiement par code). iOS non traité.
- Push notifications et SMS: non branchés (notifications dans l'app + temps réel).
- Icône de lancement Android: icône Flutter par défaut.

---
## Mise à jour 2 — Wallet ↔ Cartes, taux de change, tarification des cartes, nouveau design

### À exécuter dans Supabase (SQL Editor), UNE fois, après 001–009
`supabase/migrations/010_fx_card_issuance_wallet_cards.sql` (ne touche pas aux données existantes).
Ensuite, dans l'application › Profil › Administration › **Cartes & Taux**:
1. Définir les 6 taux de change (MonCash/NatCash × dépôt/retrait). Sans taux, une conversion HTG↔USD est refusée (FX_RATE_MISSING).
2. Régler les tarifs de création, la recharge initiale (0 = aucune), « recharge incluse dans le prix » (oui/non) et le coût fournisseur.
3. Définir les frais de recharge/retrait de carte dans Admin › Tarifs (`card_fund`, `card_withdraw`).

### Fonctions Edge à (re)déployer
`card-action`, `request-deposit`, `request-withdrawal`, `card-issuer-webhook`, `service-order` et le dossier `_shared` (fichier `issuer.ts`).

---
## Mise à jour 3 — Passerelle de paiement (dépôts / retraits MonCash et NatCash)
- Exécuter `supabase/migrations/011_hide_providers_gateway.sql` (après 010).
- Fonctions Edge: `request-deposit`, `verify-provider-transaction`, `request-withdrawal`, `gateway-webhook`, `process-pending` + `_shared`. **Supprimer** `mobile-money-webhook` et `_shared/moncash.ts` s'ils existent déjà dans le dépôt.
- Secrets Edge Functions: `GATEWAY_BASE_URL`, `GATEWAY_CLIENT_ID`, `GATEWAY_CLIENT_SECRET`, `GATEWAY_PAYOUT_ENABLED`, `CRON_SECRET`.
- GitHub Secrets: `CRON_SECRET` (même valeur) — le workflow « Réconciliation des paiements » appelle `process-pending` toutes les 5 minutes.
- Les noms des prestataires ne figurent ni dans l'application, ni dans la base, ni dans ce dépôt. Les détails de configuration se trouvent dans le guide privé (à ne PAS publier).

---
## Mise à jour 4 — Cartes virtuelles USD (émetteur intégré)
- Exécuter `supabase/migrations/012_card_provider_integration.sql` (après 010 et 011).
- Fonctions Edge à redéployer: `card-action`, `card-issuer-webhook`, `process-pending` + `_shared` (issuer.ts, cardflow.ts).
- Secrets Edge Functions: `ISSUER_BASE_URL`, `ISSUER_PUBLIC_KEY`, `ISSUER_MODE` (`sandbox` pour tester, `live` en production), `CARD_WEBHOOK_TOKEN`.
- Une seule carte est proposée: virtuelle, USD (marque renvoyée par l'émetteur). Les plafonds et contrôles par canal ne sont pas disponibles et ne sont pas affichés.
- Parcours: KYC KATKOB approuvé → dossier carte (formulaire dans « Nouvelle carte ») → approbation → paiement depuis le portefeuille USD → carte créée avec sa recharge initiale confirmée d'après le solde réel.
