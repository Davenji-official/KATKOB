import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get sb => Supabase.instance.client;
typedef M = Map<String, dynamic>;
typedef Rows = List<Map<String, dynamic>>;

num n(dynamic v) => v is num ? v : (num.tryParse('${v ?? 0}') ?? 0);
String s(dynamic v) => v == null ? '' : '$v';

Future<dynamic> rpc(String fn, [M? params]) => sb.rpc(fn, params: params);

Future<M> callFn(String name, M body) async {
  final r = await sb.functions.invoke(name, body: body);
  final d = r.data;
  if (d is Map) return Map<String, dynamic>.from(d);
  return {'ok': false, 'message': 'Réponse invalide du serveur'};
}

final _f = NumberFormat('#,##0.00', 'en_US');
String money(dynamic v, String cur) {
  final sym = cur == 'USD' ? r'$' : 'G ';
  return '$sym${_f.format(n(v))}';
}

String shortDate(dynamic iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  if (d == null) return '';
  return DateFormat('dd MMM yyyy, HH:mm').format(d);
}

const _codes = <String, String>{
  'INSUFFICIENT_FUNDS': 'Solde disponible insuffisant.',
  'USERNAME_TAKEN': 'Ce nom d\'utilisateur est déjà pris.',
  'USERNAME_INVALID': 'Nom invalide: 3 à 20 caractères (lettres minuscules, chiffres, _ et .).',
  'CONVERT_DISABLED': 'La conversion est temporairement indisponible.',
  'CONVERT_UNAVAILABLE': 'Taux de conversion non défini. Réessayez plus tard.',
  'WALLET_NOT_FOUND': 'Portefeuille introuvable.',
  'BALANCE_NOT_ZERO': 'Le solde du compte doit être à zéro avant la clôture.',
  'TOKEN_INVALID': 'Lien expiré ou déjà utilisé.',
  'SPLIT_SUM_MISMATCH': 'La somme des parts doit être égale au total.',
  'COUPON_INVALID': 'Code promo invalide.',
  'COUPON_EXPIRED': 'Ce code promo n\'est plus valable.',
  'COUPON_EXHAUSTED': 'Ce code promo a atteint sa limite d\'utilisation.',
  'COUPON_ALREADY_USED': 'Vous avez déjà utilisé ce code promo.',
  'INVALID_SETTING': 'Réglage non autorisé.',
  'INSUFFICIENT_SAVINGS': 'Épargne insuffisante dans cet objectif.',
  'INSUFFICIENT_POINTS': 'Points insuffisants.',
  'RECIPIENT_NOT_FOUND': 'Bénéficiaire introuvable. Vérifiez l\'e-mail, le téléphone ou l\'identifiant.',
  'SELF_TRANSFER': 'Vous ne pouvez pas vous envoyer de l\'argent.',
  'INVALID_AMOUNT': 'Montant invalide (2 décimales maximum).',
  'ACCOUNT_RESTRICTED': 'Votre compte est restreint. Contactez l\'assistance.',
  'LIMIT_EXCEEDED': 'Plafond dépassé pour votre niveau de vérification.',
  'KYC_REQUIRED': 'Vérification d\'identité requise pour cette opération.',
  'AUTH_REQUIRED': 'Veuillez vous reconnecter.',
  'FORBIDDEN': 'Action non autorisée.',
  'PAYMENT_REQUEST_CLOSED': 'Cette demande de paiement n\'est plus valide.',
  'PAYMENT_REQUEST_NOT_FOUND': 'Code de paiement introuvable.',
  'SPLIT_CLOSED': 'Ce partage est clos.',
  'REFERRAL_CODE_INVALID': 'Code de parrainage invalide.',
  'REFERRAL_ALREADY_SET': 'Vous avez déjà un parrain.',
  'SELF_REFERRAL': 'Vous ne pouvez pas utiliser votre propre code.',
  'REFERRAL_CYCLE': 'Ce parrainage créerait une boucle.',
  'NOTHING_TO_CLAIM': 'Aucun gain disponible.',
  'BUSINESS_NOT_VERIFIED': 'Entreprise non vérifiée. Attendez la validation.',
  'SECOND_APPROVER_REQUIRED': 'Un second approbateur est requis.',
  'MISSION_NOT_CLAIMABLE': 'Mission non réclamable.',
  'REASON_REQUIRED': 'Une justification est obligatoire.',
  'PARTICIPANTS_REQUIRED': 'Ajoutez au moins un participant.',
  'PHONE_REQUIRED': 'Numéro de téléphone requis.',
  'REQUEST_IN_PROGRESS': 'Une demande de carte est déjà en cours. Terminez-la avant d\'en créer une autre.',
  'CARD_LIMIT_REACHED': 'Nombre maximal de cartes atteint.',
  'CREATION_DISABLED': 'La création de cartes est temporairement désactivée.',
  'NO_PRICING': 'Tarif de carte non configuré.',
  'FX_RATE_MISSING': 'Taux de change non configuré pour ce canal. Contactez l\'assistance.',
  'INSUFFICIENT_CARD_BALANCE': 'Solde de carte confirmé insuffisant.',
  'CARD_NOT_ACTIVE': 'Cette carte n\'est pas active.',
  'CARD_KYC_REQUIRED': 'Votre dossier carte doit d\'abord être complété et approuvé.',
  'BRAND_UNAVAILABLE': 'Ce type de carte n\'est pas disponible.',
  'PROFILE_INCOMPLETE': 'Complétez votre téléphone et votre date de naissance dans Mes informations.',
  'CARD_KYC_LOCKED': 'Votre dossier carte est déjà transmis ou approuvé.',
  'INVALID_INPUT': 'Certains champs obligatoires sont vides.',
  'MAINTENANCE': 'KATKOB est en maintenance. Les opérations reprendront bientôt.',
  'LAST_ADMIN': 'Impossible: il doit rester au moins un administrateur.',
  'ORDER_CLOSED': 'Cette commande est déjà clôturée.',
  'FUNDING_EXCEEDS_PRICE': 'La recharge incluse ne peut pas dépasser le prix.',
};

/// Texte technique brut (code + message + détails) pour le diagnostic.
String rawErr(Object e) {
  if (e is PostgrestException) return '${e.code ?? '-'} · ${e.message}${e.details == null ? '' : ' · ${e.details}'}${e.hint == null ? '' : ' · ${e.hint}'}';
  return '$e';
}

String errMsg(Object e) {
  var m = e.toString();
  if (e is PostgrestException) m = e.message;
  if (e is AuthException) m = e.message;
  if (e is FunctionException) {
    final d = e.details;
    m = d is Map && d['message'] != null ? '${d['message']}' : '${d ?? e.reasonPhrase ?? e.status}';
  }
  final keys = _codes.keys.toList()..sort((a, b) => b.length.compareTo(a.length));   // code le plus précis d'abord (CARD_KYC_REQUIRED avant KYC_REQUIRED)
  for (final k in keys) {
    if (m.contains(k)) return _codes[k]!;
  }
  return m;
}

String longDate(dynamic iso) {
  final d = DateTime.tryParse('$iso');
  if (d == null) return '';
  const m = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
  return '${d.day} ${m[d.month - 1]} ${d.year}';
}
String pct(dynamic v) => '${n(v).toString().replaceAll('.', ',')} %';
