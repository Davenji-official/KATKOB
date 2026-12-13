# KATKOB — Installation finale (tout en un)

## 1. Base de données (2 minutes)
Supabase > **SQL Editor** > collez **tout** le fichier `RUN_ALL_SQL_018_A_023.sql` > **Run**.
(Il regroupe 018 à 023. Les fichiers 001 à 017 doivent déjà avoir été exécutés.)

## 2. Code (GitHub)
Décompressez `katkob-fix.zip`. Copiez **tout son contenu** dans la racine du dépôt (les chemins sont déjà ceux du dépôt) : sur GitHub, « Add file > Upload files », glissez les dossiers `lib`, `supabase`, `web`, `docs`, `.github` et confirmez le commit. Les fichiers existants sont remplacés.

## 3. Secrets (une seule fois)
- GitHub > Settings > Secrets > Actions : `SUPABASE_ACCESS_TOKEN` (token `sbp_...`), `SUPABASE_PROJECT_REF` (20 caractères), `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `CRON_SECRET`.
- Supabase > Edge Functions > Secrets : `ISSUER_BASE_URL=https://www.ziiropay.com`, `ISSUER_PUBLIC_KEY`, `ISSUER_MODE=live`, `CARD_WEBHOOK_TOKEN`, `ISSUER_KYC_IMAGE_MODE=form`, `ISSUER_BALANCE_BUFFER_USD=5`, `CRON_SECRET`.
Détail complet : `GUIDE_DEPLOIEMENT_ZIIROPAY.md`.

## 4. Déploiement
GitHub > Actions : « Déployer les Edge Functions Supabase » (Run workflow) et le build web doivent être **verts**. Videz le cache du navigateur avant de tester.

## 5. Réglages admin (une fois) — Admin > Cartes et Tarifs
1. Cartes > **Taux de change par canal** : MonCash et NatCash, dépôt et retrait (les taux de test 125 / 120 sont créés par le SQL).
2. Cartes > **Conversion interne HTG/USD** : taux USD->HTG et HTG->USD.
3. Cartes > **Tarifs de création** : recharge initiale 0 pour les cartes 2 et suivantes si voulu.
4. Tarifs et taux : commissions par type (transfer, deposit, withdrawal, card_fund, convert...).
5. Promos et ambiance : choisir Automatique ou Désactivée.

## 6. Tests dans l'ordre (20 minutes)
| # | Test | Résultat attendu |
|---|---|---|
| 1 | « Nouvelle carte » | Tableau des prix (frais + recharge), pas d'erreur |
| 2 | Dépôt, portefeuille USD, saisir 10 USD | Gourdes à payer affichées selon le taux |
| 3 | Convertir 1 USD | Calcul correct, solde HTG augmente |
| 4 | Profil : nom d'utilisateur déjà pris | Suggestions affichées |
| 5 | Envoyer : taper 3 lettres d'un nom | Suggestions de personnes |
| 6 | Demander : créer, toucher la demande | QR, code, copier, WhatsApp |
| 7 | Admin > Vérifications > Tous | Vos dossiers KYC avec miniatures |
| 8 | Admin > Utilisateurs > fiche > Dossier complet | Page imprimable / PDF |
| 9 | Code promo : créer puis activer | Réduction visible dans les frais |
| 9b | Payer > « Scanner un QR avec la caméra » | Caméra, puis code rempli automatiquement |
| 10 | **Première carte réelle** (argent réel) avec le montant minimum | Carte active ; infos visibles avec l'œil |

## 6b. AVANT la première carte réelle : Admin > Cartes > « Tester la connexion ZiiroPay »
Doit afficher [OK] partout : secrets, mode (LIVE = argent réel), connexion et solde principal, module Cartes opérationnel, webhook joignable. Si un point est [ERREUR], corrigez-le avant d'essayer. Si une carte reste « en cours de création » (confirmation du webhook absente), utilisez « Relier une carte à une demande (secours) » avec la référence de la demande et le card_id vu dans ZiiroPay.

## 7. À savoir (limites actuelles)
- Scan de QR par la caméra : inclus via la page `web/scan.html` (aucune dépendance Flutter ajoutée). Fonctionne sur Chrome/Android (détecteur natif) et, ailleurs, via la bibliothèque jsQR chargée depuis cdnjs. Le code reste saisissable à la main.
- Création / recharge / gel / clôture de carte chez ZiiroPay : jamais exécutées en production, donc à valider au test 10. En cas d'échec, envoyez-moi le résultat de :
  `select created_at, event_type, payload from provider_events where provider='card_issuer' order by created_at desc limit 10;`
- Si le build GitHub échoue : copiez-moi le message d'erreur.
