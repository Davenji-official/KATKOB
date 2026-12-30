import '../shared/seasonal_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'i18n.dart';
import 'theme.dart';

final prefsProvider = Provider<SharedPreferences>((_) => throw UnimplementedError());

class StyleNotifier extends StateNotifier<KStyle> {
  final SharedPreferences p;
  StyleNotifier(this.p) : super(KStyle.values.firstWhere((x) => x.name == p.getString('style'), orElse: () => KStyle.azur));
  void set(KStyle v) { state = v; p.setString('style', v.name); }
  /// Apparence par défaut choisie par l'administrateur: appliquée seulement si l'utilisateur n'a encore rien choisi.
  void applyDefault(String? name) {
    if (p.containsKey('style') || name == null) return;
    final m = KStyle.values.where((x) => x.name == name);
    if (m.isNotEmpty && state != m.first) state = m.first;
  }
}
final styleProvider = StateNotifierProvider<StyleNotifier, KStyle>((ref) => StyleNotifier(ref.read(prefsProvider)));
final seasonalEventProvider = Provider<SeasonalEvent?>((ref) => resolveSeasonal(ref.watch(settingsP).valueOrNull?['seasonal_theme'], DateTime.now()));
final paletteProvider = Provider<KPalette>((ref) => tintPalette(palettes[ref.watch(styleProvider)]!, ref.watch(seasonalEventProvider)));

class LangNotifier extends StateNotifier<String> {
  final SharedPreferences p;
  LangNotifier(this.p) : super(p.getString('lang') ?? 'fr') { L.lang = state; }
  void set(String v) { L.lang = v; state = v; p.setString('lang', v); }
}
final langProvider = StateNotifierProvider<LangNotifier, String>((ref) => LangNotifier(ref.read(prefsProvider)));

final absenceDaysProvider = StateProvider<int>((_) => 0);
final tabProvider = StateProvider<int>((_) => 0);
final currencyProvider = StateProvider<String>((_) => 'HTG');

String? get uid => sb.auth.currentUser?.id;

final profileP = FutureProvider.autoDispose<M>((ref) async {
  var r = await sb.from('profiles').select().eq('id', uid!).maybeSingle();
  if (r == null) {   // compte créé avant l'installation de la base: le profil est recréé automatiquement
    await rpc('ensure_profile');
    r = await sb.from('profiles').select().eq('id', uid!).maybeSingle();
  }
  if (r == null) throw 'Profil introuvable. Contactez l\'assistance.';
  return r;
});
final rolesP = FutureProvider.autoDispose<List<String>>((ref) async {
  final r = await sb.from('user_roles').select('role').eq('user_id', uid!);
  return r.map((e) => '${e['role']}').toList();
});
final balancesP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('wallet_balances').select().eq('user_id', uid!).order('currency'));
final txP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('v_my_transactions').select().order('created_at', ascending: false).limit(200));
final gatewayP = FutureProvider.autoDispose<String>((ref) async => '${await rpc('active_gateway')}');
final clearedP = FutureProvider.autoDispose<String?>((ref) async => (await sb.from('ui_cleared').select('history_at').eq('user_id', uid!).maybeSingle())?['history_at'] as String?);
Rows visibleHistory(WidgetRef ref, Rows rows) {
  final c = DateTime.tryParse(ref.watch(clearedP).valueOrNull ?? '');
  return c == null ? rows : rows.where((t) => DateTime.parse('${t['created_at']}').isAfter(c)).toList();
}
final notifsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('notifications').select().eq('user_id', uid!).order('created_at', ascending: false).limit(100));
final cardsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('cards').select().eq('user_id', uid!).order('created_at', ascending: false));
final cardTxP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('card_transactions').select().eq('user_id', uid!).order('occurred_at', ascending: false).limit(50));
final goalsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('savings_goals').select().eq('user_id', uid!).order('created_at', ascending: false));
final subsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('user_subscriptions').select().eq('user_id', uid!).order('next_due'));
final subAlertsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('subscription_alerts').select().eq('user_id', uid!).order('created_at', ascending: false).limit(30));
final settingsP = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final r = await sb.from('application_settings').select();
  return {for (final e in r) '${e['key']}': e['value']};
});
final campaignsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('cashback_campaigns').select().eq('active', true));
final cashbackP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('cashback_transactions').select().eq('user_id', uid!).order('created_at', ascending: false).limit(50));
final loyaltyP = FutureProvider.autoDispose<M?>((ref) async => await sb.from('loyalty_accounts').select().eq('user_id', uid!).maybeSingle());
final missionsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('gamification_missions').select().eq('active', true));
final userMissionsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('user_missions').select().eq('user_id', uid!));
final rewardsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('reward_catalog').select().eq('active', true).order('cost_points'));
final boardP = FutureProvider.autoDispose<List<dynamic>>((ref) async => (await rpc('leaderboard')) as List);
final refDashP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('referral_dashboard') as Map));
final commissionsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('referral_commissions').select().eq('beneficiary_id', uid!).order('created_at', ascending: false).limit(50));
final businessesP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('businesses').select().order('created_at'));
final ticketsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('support_tickets').select().eq('user_id', uid!).order('updated_at', ascending: false));
final kycP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('user_kyc').select().eq('user_id', uid!).order('submitted_at', ascending: false));
final depositsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('deposit_requests').select().eq('user_id', uid!).order('created_at', ascending: false).limit(20));
final withdrawalsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('withdrawal_requests').select().eq('user_id', uid!).order('created_at', ascending: false).limit(20));
final payReqP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('payment_requests').select().or('merchant_id.eq.${uid!},paid_by.eq.${uid!}').order('created_at', ascending: false).limit(30));
final splitsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('split_payments').select('*, split_participants(*)').order('created_at', ascending: false));
final budgetP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('budgets').select().eq('user_id', uid!));
final productsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('digital_products').select().eq('available', true));

String moduleState(Map<String, dynamic>? settings, String key) {
  final m = settings?['modules_state'];
  if (m is Map) return '${m[key] ?? 'configuration_requise'}';
  return 'configuration_requise';
}

final issuanceReqP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('card_issuance_requests').select().eq('user_id', uid!).order('created_at', ascending: false).limit(10));
final cardTransfersP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('card_transfers').select().eq('user_id', uid!).order('created_at', ascending: false).limit(20));
final fxRatesP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('fx_rates').select().eq('active', true));
final cardKycP = FutureProvider.autoDispose<M?>((ref) async => await sb.from('card_kyc_profiles').select().eq('user_id', uid!).maybeSingle());
final feePhaseP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('fee_phase_info') as Map));
final networkP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('my_referral_network') as Map));
final brandingP = FutureProvider<M>((ref) async {
  try { return Map<String, dynamic>.from(await rpc('public_branding') as Map); } catch (_) { return <String, dynamic>{}; }
});
final ordersP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('service_orders').select().eq('user_id', uid!).order('created_at', ascending: false).limit(20));
