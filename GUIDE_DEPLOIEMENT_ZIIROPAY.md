# KATKOB × ZiiroPay — correctif du parcours KYC carte

## Ce qui a été trouvé dans le code

1. **Le message « Vérification d'identité requise » est générique.** Il vient de `lib/core/api.dart` (code `KYC_REQUIRED`).
   `errMsg()` testait les codes dans l'ordre, et `CARD_KYC_REQUIRED` (dossier carte) contient le texte `KYC_REQUIRED` :
   un blocage « dossier carte » s'affichait donc comme « identité requise ». → corrigé (le code le plus précis est testé d'abord).
2. **« J'ai fait la vérification » ≠ « vérifié ».** Dans KATKOB, l'envoi des documents passe seulement `profiles.kyc_status` à `en_cours`.
   Il ne passe à `verifie` qu'après décision de l'équipe (`admin_review_kyc`). Tant que ce n'est pas `verifie`, les cartes restent bloquées.
   L'écran affiche maintenant l'état exact à chaque étape.
3. **Envoi de l'image KYC.** La doc ZiiroPay liste `id_front_image` (Base64) parmi les *Query Params*. Une image Base64 de plusieurs centaines de Ko
   ne tient pas dans une URL. Le code envoie maintenant les champs texte en paramètres de requête (comme la doc) et l'image en corps
   `application/x-www-form-urlencoded` (mode `form`, par défaut). **ZiiroPay ne documente pas ce point : à confirmer avec eux** (voir « Test »).
4. **Les erreurs techniques marquaient le client « refusé ».** Une clé API fausse (401/403) ou une requête trop grosse (413/414)
   devenaient un refus de dossier. Ce sont maintenant des erreurs techniques (journalisées dans `provider_events`), le dossier reste réessayable.
5. **Le statut réel du fournisseur est consulté** : à la soumission (si le client existe déjà chez ZiiroPay, on le récupère), au bouton « Vérifier le statut »,
   et avant d'échouer une création de carte (`processIssuance`).
6. **Champs obligatoires** : ZiiroPay exige tous les champs du dossier. Ils sont contrôlés avant l'envoi, avec un message précis.
7. `issuance_quote` (SQL 017) ne lève plus jamais d'exception KYC : les blocages sont renvoyés dans `reasons`.

## ⚠ Cause réelle du « solde insuffisant » / « vérification requise »
`22P02 malformed array literal` : bug SQL dans `issuance_quote` (`reasons || 'TEXTE'`). Exécutez **`018_fix_issuance_quote_array.sql`** dans Supabase (c'est la correction décisive).

## Fichiers à remplacer (même chemin dans le dépôt)

| Fichier | Action |
|---|---|
| `supabase/functions/_shared/issuer.ts` | remplacer |
| `supabase/functions/_shared/cardflow.ts` | remplacer |
| `supabase/functions/card-action/index.ts` | remplacer |
| `lib/core/api.dart` | remplacer |
| `supabase/functions/card-issuer-webhook/index.ts` | remplacer |
| `lib/features/cards/issuance_screen.dart` | remplacer |
| `supabase/migrations/017_card_kyc_flow_fix.sql` | nouveau fichier (corrigé) |
| `supabase/migrations/018_fix_issuance_quote_array.sql` | **nouveau fichier — à exécuter** |
| `.env.example` | remplacer (valeur `form`) |

## SQL à exécuter

Supabase → SQL Editor → coller et exécuter **`017_card_kyc_flow_fix.sql`** (après 001–016 ; relançable sans risque).
Si vous utilisez `KATKOB_ALL.sql`, ajoutez simplement le contenu de 017 à la fin.

## Secrets (Supabase → Edge Functions → Secrets)

| Nom | Valeur |
|---|---|
| `ISSUER_BASE_URL` | `https://www.ziiropay.com` |
| `ISSUER_PUBLIC_KEY` | votre clé : ziiropay.com → connexion → **Apikey** |
| `ISSUER_MODE` | **`live`** (ou ne pas définir le secret) — vous êtes en production. `sandbox` seulement pour des essais sans argent réel |
| `CARD_WEBHOOK_TOKEN` | une longue chaîne aléatoire (ex. `openssl rand -hex 32`) |
| `ISSUER_KYC_IMAGE_MODE` | `form` (défaut). Si ZiiroPay répond que l'image manque : essayer `json`, puis `query` |
| `ISSUER_BALANCE_BUFFER_USD` | `5` |

Attention : vous utilisez ZiiroPay en **production (argent réel)**. Vérifiez que le secret `ISSUER_MODE` n'est PAS `sandbox`. Ne laissez jamais `sandbox` avec une clé de production.

## Redéployer

```bash
supabase functions deploy card-action card-issuer-webhook process-pending
```
(ou poussez sur GitHub si `deploy-supabase-functions.yml` est actif), puis reconstruisez l'application Flutter (le correctif d'affichage est côté app).

Webhook à déclarer chez ZiiroPay (page Webhook de leur doc) :
`https://<PROJECT_REF>.supabase.co/functions/v1/card-issuer-webhook?k=<CARD_WEBHOOK_TOKEN>`

## Test, dans cet ordre

1. Diagnostic SQL (en commentaire à la fin de 017) : `kyc_status` du client doit être `verifie`. Sinon, approuvez-le dans le panneau admin (ou, si vous avez vérifié la pièce vous-même, avec l'`update` fourni).
2. App → Nouvelle carte : l'écran « Étapes pour obtenir votre carte » doit refléter la réalité.
3. Remplir « Dossier carte » → « Envoyer ». Résultats possibles :
   - « Dossier transmis… en cours d'examen » → OK, attendre la décision, puis « Vérifier le statut ».
   - « Problème technique… » → regarder `select * from provider_events where provider='card_issuer' order by created_at desc limit 10;`
     (401/403 = clé ou mode ; `REQUEST_TOO_LARGE` ou message « image manquante » = changer `ISSUER_KYC_IMAGE_MODE`).
   - « Votre dossier nécessite une correction : … » → message renvoyé par ZiiroPay.
4. Une fois « approuvé », le bouton « Payer et créer ma carte » s'active.

## À confirmer auprès de ZiiroPay (support)

- Format attendu pour `id_front_image` (corps form-data, JSON ou paramètre d'URL) et taille maximale.
- Délai/relecture de l'approbation KYC, et si le webhook notifie aussi les décisions KYC (la doc ne le dit pas).
- Valeurs exactes du champ `status` de `cardkycstatus` (seul `approved` est documenté ; les autres sont traitées comme « en cours » ou « refusé »).
- La réutilisation du document déjà validé par KATKOB : l'API exige l'image à chaque soumission, KATKOB la relit donc depuis son stockage privé (le client ne la renvoie pas).

## Diagnostic « solde insuffisant / prix absent » (SQL à lancer dans le projet Supabase utilisé par l'app)

```sql
-- 1) Une seule fonction issuance_quote doit exister (une ligne):
select n.nspname, p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where p.proname='issuance_quote';
-- 2) Un tarif actif doit exister pour la carte n°1:
select kind, rank, brand, creation_fee, extra_fee, initial_funding, funding_included, active, version from card_pricing order by rank, version desc;
-- 3) Le portefeuille USD du client doit exister:
select p.email, w.currency, a.balance, a.reserved from profiles p left join wallets w on w.user_id=p.id and w.currency='USD' left join ledger_accounts a on a.id=w.account_id where p.email='VOTRE_EMAIL';
```
Dans l'app, l'écran « Nouvelle carte » affiche maintenant « Détail technique » et « Serveur » quand le calcul du prix échoue.
Le « Serveur » doit être EXACTEMENT le projet Supabase où vous avez exécuté le SQL 017 (secret GitHub SUPABASE_URL).


## Production (argent réel) — points d'attention

- Chaque carte créée est réelle : la recharge initiale est prélevée sur le **solde principal de votre compte ZiiroPay** (KATKOB le vérifie avant de créer la carte). Approvisionnez ce solde avant les premiers clients.
- Faites le premier essai vous-même avec le tarif minimal, puis contrôlez dans ziiropay.com que la carte est bien une carte **réelle** et non de test.
- Les pages « cartes » de la doc indiquent « mode : Defaults to sandbox » alors que la page KYC dit de retirer `mode` pour la production. Si votre première carte apparaît comme carte de test, ajoutez le secret `ISSUER_LIVE_MODE_PARAM=live` (après confirmation de ZiiroPay) et redéployez.
- Les clients doivent déposer de vrais USD dans leur portefeuille KATKOB (pas de dépôt « sandbox »).

## Déploiement GitHub → Supabase en échec (« Invalid access token », erreur 401)

Les Edge Functions NE SONT PAS déployées tant que ce workflow est rouge : Supabase exécute encore l'ancien code (donc aucun de mes correctifs `card-action`, `issuer`, `cardflow`, `webhook` n'est actif).
1. supabase.com → avatar → **Account → Access Tokens** → *Generate new token* (commence par `sbp_`). Ce n'est PAS la clé anon ni service_role.
2. GitHub → dépôt KATKOB → **Settings → Secrets and variables → Actions** → modifier `SUPABASE_ACCESS_TOKEN` avec ce token (sans espace ni retour à la ligne).
3. Vérifier `SUPABASE_PROJECT_REF` : uniquement les 20 caractères de l'URL du projet (`https://supabase.com/dashboard/project/<REF>`), pas l'URL complète. Ce projet doit être celui de `SUPABASE_URL`.
4. Onglet **Actions → Déployer les Edge Functions Supabase → Run workflow**. Il doit devenir vert.

---
# SPRINT 019 — nouveautés (à installer après les correctifs précédents)

## Ordre d'installation
1. **SQL** (Supabase > SQL Editor), dans cet ordre, si ce n'est pas déjà fait : `018_fix_issuance_quote_array.sql`, puis `019_sprint_usernames_convert_admin.sql`.
2. **Fichiers** : remplacez/ajoutez sur GitHub tous les fichiers du dossier `katkob-fix` (mêmes chemins). Nouveaux : `convert_screen.dart`, `issued_card.dart`, `web/dossier.html`, `functions/admin-dossier`, `functions/admin-user-control`, `019_...sql`, `docs/...pdf`.
3. **Edge Functions** : le workflow « Déployer les Edge Functions » doit être vert (token `sbp_`). Les deux nouvelles fonctions se déploient avec les autres. `supabase/config.toml` déclare `admin-dossier` sans JWT (jeton à usage unique).
4. **Build web** : le workflow CI recompile l'app et copie `web/dossier.html` dans le site.

## Ce que fait ce sprint
| Fonction | Où |
|---|---|
| Nom d'utilisateur unique + suggestions si pris | Profil > Mes informations |
| Recherche de personnes par nom / @utilisateur avec suggestions | Envoyer |
| Convertir HTG <-> USD (taux + commission modifiables) | « + » > Convertir ; Admin > Cartes > Conversion interne ; Admin > Tarifs (type `convert`) |
| Demandes de paiement : détail avec QR, code, copier, WhatsApp, SMS, annuler | Demander > Mes demandes (toucher une demande) |
| Carte Visa émise (design sobre) avec afficher/masquer les infos sensibles | Cartes |
| Verso obligatoire pour carte d'identité/permis (pas pour le passeport) | Vérification d'identité |
| Notification au parrain à chaque commission | automatique (déclencheur SQL) |
| Dossier complet imprimable / PDF d'un utilisateur | Admin > Utilisateurs > fiche > Dossier complet |
| Définir un mot de passe, restreindre, clôturer un compte | Admin > Utilisateurs > fiche |
| Manuel PDF du panneau d'administration | `docs/KATKOB_Manuel_Panneau_Admin.pdf` |
| Listes personnelles filtrées par utilisateur (fuite d'historique corrigée) | toute l'app |

## Paramétrage conseillé (une fois)
- Admin > Cartes > **Tarifs de création** : mettre « recharge initiale » à 0 pour « deuxième » et « suivantes » si seule la 1re carte doit être rechargée (vérifier que ZiiroPay accepte un montant de 0).
- Admin > Cartes > **Conversion interne** : fixer les deux taux (ex. USD->HTG 130, HTG->USD 145) et laisser activée.
- Admin > **Tarifs & taux** : régler la commission du type `convert` (0 par défaut).
- Admin > Cartes > **Taux de change par canal** : taux de dépôt et de retrait différents (déjà possible).

## Test rapide (5 minutes)
1. Profil : choisir un nom d'utilisateur déjà pris -> suggestions affichées.
2. Envoyer : taper 3 lettres d'un nom -> liste de suggestions.
3. Convertir : saisir 10 USD, vérifier le calcul avant de valider.
4. Demander : créer une demande, la toucher -> QR, code, partage.
5. Admin > Utilisateurs > un client > « Dossier complet » -> bouton Imprimer / Enregistrer en PDF.

---
# SPRINT 020 — taux de change, saisie en USD, codes promo, ambiance de saison

## ⚠ À exécuter dans l'ordre
1. SQL : `018`, `019`, puis **`020_fx_usd_entry_coupons_seasonal.sql`** (Supabase > SQL Editor).
2. GitHub : remplacer/ajouter tous les fichiers du zip (mêmes chemins), puis attendre le build vert.

## « Taux de change non configuré pour ce canal »
Cause : aucun taux actif pour MonCash / NatCash (dépôt et retrait).
- Le SQL 020 crée des taux **de test** s'il n'en existe pas : dépôt 125, retrait 120 (HTG pour 1 USD).
- Pour les changer à tout moment : Admin > **Cartes** > « Taux de change HTG/USD par canal » > touchez la ligne **MonCash Dépôt**, **MonCash Retrait**, **NatCash Dépôt**, **NatCash Retrait** > saisissez le taux > justification.
- Exemple : dépôt 125 et retrait 120 pour tester, puis par exemple 145 / 130.

## Saisie en USD
Sur « Dépôt » et « Retrait », choisissez le portefeuille **USD** : vous saisissez les USD voulus et l'écran affiche les gourdes à payer (dépôt) ou à recevoir (retrait) selon le taux réglé dans l'admin. Portefeuille HTG : inchangé (montant en gourdes). Les gourdes sont toujours des montants entiers.

## Correction importante incluse dans le 020
`admin_set_setting` refusait les réglages « convert_rates » (taux de conversion) et « seasonal_theme » (ambiance) : ils sont maintenant autorisés. Sans le 020, la modification des taux de conversion dans l'admin renvoyait « Réglage non autorisé ».

## Codes promo
- Admin > **Promos & ambiance** > Nouveau code promo (code, % de réduction sur les FRAIS, services, durée, nombre d'activations).
- Client : « + » > Code promo. La réduction s'applique automatiquement (elle passe par `quote_fee`).

## Ambiance de saison
Admin > Promos & ambiance : Désactivée / Automatique (calendrier) / Manuelle (choix de la fête). Change les couleurs principales de l'app et affiche un bandeau sur l'accueil.

---
# SPRINT 021 — Centre KYC (retrouver et traiter les pièces d'identité)

## Pourquoi vous ne trouviez pas vos pièces
L'ancien écran admin n'affichait que les dossiers « en attente ». Un dossier déjà décidé (vérifié, refusé) ou un statut « complément » n'apparaissait plus nulle part, et la fiche utilisateur ne montrait pas les pièces. Le client voyait seulement un statut, sans ses documents ni le motif.

## Ce qui est livré
| Où | Ce que vous voyez |
|---|---|
| Admin > Vérifications > **Vérifications d'identité** | Tous les dossiers, filtres En attente / Complément / Vérifiés / Refusés / Tous, recherche par nom ou e-mail, miniatures des pièces (recto, verso, selfie, justificatif), historique des décisions, boutons Approuver niveau 1 ou 2, Complément, Refuser |
| Admin > Utilisateurs > fiche d'un client | Section « Vérification d'identité » avec ses dossiers, pièces et décisions |
| Client > Vérification d'identité > Historique | Chaque envoi avec ses documents, son statut en français et le motif de l'équipe |
| SQL 021 | Un client déjà vérifié qui renvoie des pièces garde son statut « vérifié » pendant l'examen (avant, il repassait « en cours » et perdait l'accès aux cartes) |

## Installation
1. SQL : `021_kyc_resubmit_keeps_status.sql`.
2. Fichiers : `lib/shared/kyc_docs.dart` (nouveau), `lib/features/admin/admin_kyc.dart` (nouveau), `admin_screen.dart`, `admin_panel.dart`, `account_screens.dart`.

## Si vos pièces restent introuvables
Lancez les requêtes de diagnostic en commentaire à la fin du fichier 021 (dossiers existants, fichiers du stockage, et récupération de fichiers envoyés sans dossier).

---
# SPRINT 022 — Scan QR et outils de diagnostic ZiiroPay
- `web/scan.html` : scan par caméra (Payer > « Scanner un QR avec la caméra »). Le QR d'une demande contient `katkob://pay/CODE` ; la page renvoie vers l'app avec le code (`#/pay?code=CODE`) et la recherche se lance seule.
- `card-action` : nouvelles actions administrateur `diagnose` (test de connexion sans dépense) et `link_card` (relier une demande bloquée à l'identifiant de carte ZiiroPay). Lecture de la réponse de création plus tolérante (`cardId`, `data.cardId`...).
- Admin > Cartes : boutons « Tester la connexion ZiiroPay » et « Relier une carte à une demande (secours) ».
- Redéployer les Edge Functions après le push.

---
# SPRINT 023 — Ambiances animées, chargement plus rapide, scanner corrigé

## Ambiances (Admin > Promos & ambiance)
Chaque ambiance active maintenant : guirlande de lumières qui scintillent sur les 4 bords, décor suspendu en haut (guirlande de sapin, glaçons, fanions, cœurs, feuilles, toiles et araignées), particules animées (neige, flocons, pétales, cœurs, confettis, feuilles, chauves-souris, étiquettes, papillons, bulles), scènes dans les coins (sapin, bonhomme de neige, maison en pain d'épices, cadeaux / citrouilles, chaudron, potions / ballons cœur / lapin, œufs, tulipes / palmier, soleil, vagues / drapeaux...), ornements sur les boutons et les cartes, neige sur les cartes et le portefeuille KATKOB (Noël, Hiver).
Passages spéciaux toutes les 5 minutes (1er passage 12 s après l'ouverture) : Père Noël et ses rennes qui lâche des cadeaux et dit « Ho Ho Ho ! », sorcière sur son balai avec chauves-souris, cupidon qui lance des cœurs, lapin de Pâques qui saute en déposant des œufs. Feux d'artifice pour Réveillon, Nouvel an et Fête du drapeau.
Nouvelle ambiance : **Pâques** (date mobile calculée automatiquement).
Bouton « Voir le passage spécial maintenant » pour tester tout de suite. Le client peut couper les animations avec l'icône étincelle du bandeau (réglage mémorisé). Les animations respectent aussi l'option « réduire les animations » du téléphone.
Tout est dessiné par l'application (aucune image, aucune police d'emojis à télécharger).

## Lenteur au chargement : causes corrigées
1. L'application attendait l'initialisation (préférences + session Supabase, qui peut contacter le réseau) AVANT d'afficher le moindre écran. Elle affiche maintenant tout de suite un écran de démarrage KATKOB.
2. Le bandeau d'ambiance utilisait des emojis : sur le web, chaque appareil devait télécharger une très grosse police d'emojis. Remplacé par des dessins vectoriels.
3. Un écran de chargement HTML apparaît dès l'ouverture du site (avant même Flutter) : `tools/add_splash.py`, branché dans `.github/workflows/ci.yml`.

## Scanner de QR
La page de scan était plus haute que l'écran : les boutons de sortie étaient poussés hors de l'écran et la page semblait figée. Les boutons « Retour », « ✕ » et « Saisir le code à la main » sont maintenant fixes et toujours visibles.

## Fichiers de ce sprint
`lib/main.dart`, `lib/shared/seasonal_fx.dart` (nouveau), `seasonal_data.dart`, `seasonal_ribbon.dart`, `ui.dart`, `brand.dart`, `lib/features/admin/admin_promos.dart`, `web/scan.html`, `tools/add_splash.py` (nouveau), `.github/workflows/ci.yml`.


---
# SPRINT 024 — Musique d'ambiance + correction du build rouge

## Build rouge (CI #300)
Cause : `lib/shared/seasonal_fx.dart` utilisait `ValueListenable` sans l'importer. Corrigé (import de `package:flutter/foundation.dart`).

## Musique d'ambiance (Admin > Promos & ambiance > « Musique d'ambiance »)
- Choisissez l'ambiance (Noël, Halloween...), puis **Ajouter une musique depuis mon appareil** (MP3, M4A, OGG, WAV; 15 Mo maximum). Elle est envoyée dans le stockage Supabase « ambiance-audio ».
- Pour chaque musique : **Écouter / Arrêter**, **Activer / Désactiver**, **Volume** (0 à 100), **Supprimer** (efface aussi le fichier). Vous pouvez en ajouter autant que vous voulez par ambiance; la première musique active est jouée en boucle.
- Côté clients : la musique joue en boucle sur le **site web** tant que l'ambiance est active. Les navigateurs interdisent le son avant un premier toucher : elle démarre au premier toucher de l'écran. Chaque client peut la couper avec l'icône note du bandeau d'accueil (mémorisé).
- Dans l'application Android installée, la musique n'est pas jouée (lecture prévue pour le site web uniquement).
- Installation : exécuter le SQL `022_ambiance_music.sql` (inclus dans `RUN_ALL_SQL_018_A_022.sql`), ajouter les fichiers du zip, **`pubspec.yaml` inclus** (nouvelle dépendance `web`). Le build GitHub télécharge les nouvelles dépendances tout seul.

## Fichiers de ce sprint
`pubspec.yaml`, `lib/shared/seasonal_fx.dart`, `seasonal_ribbon.dart`, `ambient_music.dart` (nouveau), `ambient_audio_stub.dart` (nouveau), `ambient_audio_web.dart` (nouveau), `lib/features/admin/admin_promos.dart`, `supabase/migrations/022_ambiance_music.sql` (nouveau).


---
# CORRECTIF BUILD ANDROID (CI #310)
Le build web était réussi; le build APK a échoué à cause du plugin `file_picker` (incompatible avec la configuration Android actuelle: « compile against version 36 »).
`file_picker` est retiré. Le choix du fichier audio se fait maintenant avec le sélecteur du navigateur (aucun plugin natif): **l'ajout d'une musique se fait depuis le site web** (panneau d'administration ouvert dans le navigateur, y compris celui du téléphone).
Fichiers: `pubspec.yaml` (sans file_picker), `lib/features/admin/admin_promos.dart`, `lib/shared/picked_audio.dart`, `audio_picker.dart`, `audio_picker_stub.dart`, `audio_picker_web.dart` (nouveaux).


---
# SPRINT 025 — Ambiances plus pro et fluides, musiques en liste, partage multi-participants

## Décors qui ne gênent plus
- La barre du bas (Accueil, Analyse, +, Cartes, Profil) n'est plus recouverte : plus aucune lumière ni décor dessus. Les scènes (sapin, citrouilles, trophée...) se posent **sur** la barre, et la neige s'accumule sur son bord (Noël, Hiver). Sur les écrans sans barre (envoi, paiement...), les scènes disparaissent : il reste les lumières fines des bords, les particules et les passages spéciaux.
## Fluidité
- Les dessins réutilisent leurs pinceaux au lieu d'en recréer des centaines à chaque image, moins de lumières, et une **qualité adaptative** : si l'appareil tombe sous ~22 images/s pendant 2 s, les effets s'allègent automatiquement (2 niveaux).
## Musique
- Plusieurs musiques par ambiance : lecture **dans l'ordre d'ajout** ou **au hasard** (choix dans Admin > Promos & ambiance > Musique d'ambiance).
- Fondu d'entrée et de sortie : plus de coupure brusque, ni au bout d'une piste ni quand la liste est rechargée.
- **Reprise exacte** : chaque appareil mémorise la piste et la position et reprend là où l'écoute s'est arrêtée.
- **Pause automatique** quand l'utilisateur change d'application, verrouille l'écran ou quitte l'onglet ; reprise en douceur au retour.
## Nouvelles ambiances spéciales (manuelles)
Tempête / alerte météo (pluie, vent, éclairs discrets, nuages), Catastrophe / solidarité (ambiance sobre : bougies, ruban noir, lumières douces), Sport, Champion, Coupe du monde, Championnat (ballons, trophées, projecteurs, feux d'artifice, confettis). À activer en mode Manuel.
## Partage de paiement
- Participants trouvés par **nom, @utilisateur, e-mail ou téléphone**, avec suggestions pendant la frappe.
- **Plusieurs participants**, **parts égales** ou **montants personnalisés** (la somme doit être égale au total ; bouton « Répartir également »).
## Installation
SQL `023_split_multi_music_modes.sql` (inclus dans `RUN_ALL_SQL_018_A_023.sql`), puis les fichiers du zip : `shell.dart`, `payments_screens.dart`, `admin_promos.dart`, `api.dart`, `seasonal_fx.dart`, `seasonal_data.dart`, `ambient_audio_web.dart`, `ambient_audio_stub.dart`, `ambient_music.dart`.
