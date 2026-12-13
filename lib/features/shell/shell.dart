import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import 'dart:async';
import '../../shared/banners.dart';
import '../../shared/seasonal_fx.dart';
import '../../shared/seasonal_ribbon.dart';
import '../../shared/brand.dart';
import '../../shared/charts.dart';
import '../../shared/phase.dart';
import '../../shared/ui.dart';
import '../cards/cards_screen.dart';
import '../account/account_screens.dart';

bool _returnHandled = false;

class ShellScreen extends ConsumerStatefulWidget {
  const ShellScreen({super.key});
  @override
  ConsumerState<ShellScreen> createState() => _ShellState();
}

class _ShellState extends ConsumerState<ShellScreen> with WidgetsBindingObserver {
  RealtimeChannel? ch;
  Timer? beat;
  bool locked = false;
  bool get bioOn => !kIsWeb && (ref.read(prefsProvider).getBool('biometric') ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void> hb() async { try { await rpc('heartbeat'); } catch (_) {} }
    hb(); beat = Timer.periodic(const Duration(minutes: 2), (_) => hb());
    ch = sb.channel('katkob-${uid ?? 'x'}')
      ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'notifications', callback: (_) { ref.invalidate(notifsP); })
      ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'ledger_accounts', callback: (_) { ref.invalidate(balancesP); ref.invalidate(txP); })
      ..subscribe();
    final ret = Uri.base.queryParameters['refference_id'];
    if (ret != null && ret.isNotEmpty && !_returnHandled) {
      _returnHandled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final r = await callFn('verify-provider-transaction', {'reference': ret});
          if (mounted) { context.toast(r['status'] == 'confirmee' ? 'Paiement confirmé: votre solde a été crédité.' : 'Paiement en cours de vérification. Votre solde sera crédité automatiquement.'); refreshAll(ref); }
        } catch (_) {}
      });
    }
    if (bioOn) { locked = true; WidgetsBinding.instance.addPostFrameCallback((_) => _unlock()); }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    beat?.cancel();
    if (ch != null) sb.removeChannel(ch!);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused && bioOn) setState(() => locked = true);
    if (s == AppLifecycleState.resumed && locked) _unlock();
  }

  Future<void> _unlock() async {
    try {
      final a = LocalAuthentication();
      if (!await a.isDeviceSupported()) { setState(() => locked = false); return; }
      final ok = await a.authenticate(localizedReason: 'Déverrouiller KATKOB');
      if (ok && mounted) setState(() => locked = false);
    } catch (_) {/* reste verrouillé; l'utilisateur peut se déconnecter */}
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final tab = ref.watch(tabProvider);
    final mt = (ref.watch(brandingP).valueOrNull?['maintenance'] as Map?);
    final isAdm = (ref.watch(rolesP).valueOrNull ?? []).contains('admin');
    if (mt?['enabled'] == true && !isAdm) {
      return Scaffold(backgroundColor: p.bg, body: Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const KLogo(height: 56), const SizedBox(height: 22), Icon(Icons.construction_outlined, size: 48, color: p.primary), const SizedBox(height: 14),
        Text(s(mt?['message']).isEmpty ? 'Maintenance en cours.' : s(mt?['message']), textAlign: TextAlign.center, style: TextStyle(color: p.text, fontSize: 16, height: 1.4)),
        const SizedBox(height: 18), TextButton(onPressed: () => sb.auth.signOut(), child: Text(L.t('logout'), style: TextStyle(color: p.muted))),
      ]))));
    }
    if (locked) {
      return Scaffold(backgroundColor: p.bg, body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.lock_outline, size: 56, color: p.primary), const SizedBox(height: 16),
        Text('KATKOB est verrouillé', style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w700)), const SizedBox(height: 20),
        SizedBox(width: 240, child: KButton('Déverrouiller', onPressed: _unlock)), const SizedBox(height: 8),
        TextButton(onPressed: () => sb.auth.signOut(), child: Text(L.t('logout'), style: TextStyle(color: p.muted))),
      ])));
    }
    const tabs = [HomeTab(), StatsTab(), CardsTab(), SettingsTab()];
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: IndexedStack(index: tab, children: tabs)))),
      bottomNavigationBar: _NavBar(tab: tab),
    );
  }
}

// Barre de navigation « pilule » (design 5) avec bouton + central (design 2)
class _NavBar extends ConsumerWidget {
  final int tab;
  const _NavBar({required this.tab});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    // Indique aux décors de fête où se trouve la barre (ils se posent dessus au lieu de la recouvrir).
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    final reserve = visible ? 78.0 + MediaQuery.of(context).padding.bottom : 0.0;
    if (ref.read(navReserveProvider) != reserve) {
      Future.microtask(() { if (context.mounted) { ref.read(navReserveProvider.notifier).state = reserve; } });
    }
    Widget item(int i, IconData ic, String label) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(24), onTap: () => ref.read(tabProvider.notifier).state = i,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8), decoration: BoxDecoration(color: tab == i ? p.primary : Colors.transparent, borderRadius: BorderRadius.circular(24)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(ic, size: 22, color: tab == i ? p.onPrimary : p.muted), Text(label, style: TextStyle(fontSize: 11, color: tab == i ? p.onPrimary : p.muted, fontWeight: FontWeight.w600))]),
            ),
          ),
        );
    return SafeArea(
      child: SeasonalAdorn(child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10), padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(30)),
        child: Row(children: [
          item(0, Icons.home_rounded, L.t('home')), item(1, Icons.insights_rounded, L.t('stats')),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: GestureDetector(onTap: () => showPlusSheet(context), child: Container(width: 52, height: 52, decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle), child: Icon(Icons.add, color: p.dark ? p.bg : Colors.white, size: 30)))),
          item(2, Icons.credit_card_rounded, L.t('cards')), item(3, Icons.person_rounded, L.t('settings')),
        ]),
      )),
    );
  }
}

void showPlusSheet(BuildContext context) {
  final items = <(IconData, String, String)>[
    (Icons.north_east, L.t('send'), '/send'), (Icons.qr_code_2, L.t('receive'), '/receive'), (Icons.south_west, L.t('deposit'), '/deposit'), (Icons.account_balance, L.t('withdraw'), '/withdraw'),
    (Icons.qr_code_scanner, L.t('pay'), '/pay'), (Icons.request_page_outlined, L.t('request'), '/request'), (Icons.call_split, L.t('split'), '/split'), (Icons.bolt, L.t('services'), '/services'), (Icons.currency_exchange, 'Convertir', '/convert'), (Icons.local_offer_outlined, 'Code promo', '/coupon'),
    (Icons.autorenew, L.t('subscriptions'), '/subscriptions'), (Icons.emoji_events_outlined, L.t('rewards'), '/rewards'), (Icons.groups_outlined, L.t('referral'), '/referral'), (Icons.business_center_outlined, L.t('business'), '/business'),
  ];
  showModalBottomSheet(
    context: context, backgroundColor: Colors.transparent, isScrollControlled: true,
    builder: (_) => Consumer(builder: (ctx, ref, _) {
      final p = ref.watch(paletteProvider);
      return Container(
        padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: p.surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(32))),
        child: SafeArea(child: GridView.count(crossAxisCount: 4, shrinkWrap: true, mainAxisSpacing: 14, crossAxisSpacing: 8, childAspectRatio: .85, children: [
          for (final it in items)
            InkWell(borderRadius: BorderRadius.circular(18), onTap: () { Navigator.pop(ctx); context.push(it.$3); }, child: Column(children: [
              CircleAvatar(radius: 26, backgroundColor: p.surface2, child: Icon(it.$1, color: p.primary)), const SizedBox(height: 6),
              Text(it.$2, textAlign: TextAlign.center, maxLines: 2, style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w600)),
            ])),
        ])),
      );
    }),
  );
}

// ================= ACCUEIL =================
class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(currencyProvider);
    final prof = ref.watch(profileP);
    final unread = ref.watch(notifsP).valueOrNull?.where((e) => e['read'] == false).length ?? 0;
    final fullName = (prof.valueOrNull?['full_name'] ?? '').toString().trim();
    final greet = greetingFor(DateTime.now(), fullName, ref.watch(absenceDaysProvider), ref.watch(langProvider));
    return RefreshIndicator(
      onRefresh: () async => refreshAll(ref),
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        const SeasonalRibbon(),
        Row(children: [
          const KLogo(height: 34), const Spacer(),
          Stack(children: [
            IconButton(onPressed: () => context.push('/notifications'), icon: Icon(Icons.notifications_none, color: p.text)),
            if (unread > 0) Positioned(right: 8, top: 8, child: CircleAvatar(radius: 8, backgroundColor: p.negative, child: Text('$unread', style: const TextStyle(fontSize: 10, color: Colors.white)))),
          ]),
        ]),
        const SizedBox(height: 10),
        const BannerStrip(placement: 'home'),
        Row(children: [
          InkWell(borderRadius: BorderRadius.circular(40), onTap: () => context.push('/profile'), child: KAvatar(url: prof.valueOrNull?['avatar_url'] as String?, name: fullName, radius: 28)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(greet.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w800, height: 1.15)),
            const SizedBox(height: 2), Text(greet.subtitle, style: TextStyle(color: p.muted, fontSize: 12.5)),
          ])),
        ]),
        const SizedBox(height: 16),
        Chips(const ['HTG', 'USD'], cur, (v) => ref.read(currencyProvider.notifier).state = v),
        const SizedBox(height: 12),
        const BalanceCard(),
        const SizedBox(height: 16),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          _Action(Icons.north_east, L.t('send'), '/send'), _Action(Icons.qr_code_2, L.t('receive'), '/receive'), _Action(Icons.south_west, L.t('deposit'), '/deposit'), _Action(Icons.account_balance, L.t('withdraw'), '/withdraw'),
        ]),
        const LaunchBanner(),
        const QuickSend(),
        const SizedBox(height: 8),
        Row(children: [Expanded(child: const GoalsCard()), const SizedBox(width: 12), Expanded(child: const BudgetCard())]),
        const Section('Répartition des dépenses'),
        const SpendingDonut(),
        Section(L.t('recent'), trailing: TextButton(onPressed: () => context.push('/operations'), child: Text(L.t('see_all'), style: TextStyle(color: p.primary)))),
        asyncBody(ref.watch(txP), (rows) {
          final list = rows.where((t) => t['currency'] == cur).take(6).toList();
          if (list.isEmpty) return Padding(padding: const EdgeInsets.all(16), child: Text(L.t('empty'), style: TextStyle(color: p.muted)));
          return KCard(child: Column(children: [for (final t in list) TxTile(t, onTap: () => context.push('/receipt', extra: t))]));
        }),
      ]),
    );
  }
}

class _Action extends ConsumerWidget {
  final IconData icon;
  final String label, route;
  const _Action(this.icon, this.label, this.route);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return InkWell(borderRadius: BorderRadius.circular(20), onTap: () => context.push(route), child: SizedBox(width: 76, child: Column(children: [
      Container(width: 58, height: 58, decoration: BoxDecoration(color: p.surface, shape: BoxShape.circle), child: Icon(icon, color: p.primary)),
      const SizedBox(height: 6), Text(label, style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w600)),
    ])));
  }
}

// Carte du portefeuille KATKOB — même design que les cartes Visa/Mastercard, adapté à chaque style
class BalanceCard extends ConsumerWidget {
  const BalanceCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(currencyProvider);
    final prof = ref.watch(profileP).valueOrNull;
    final b = ref.watch(balancesP).valueOrNull?.where((e) => e['currency'] == cur).toList() ?? [];
    final row = b.isEmpty ? <String, dynamic>{} : b.first;
    final look = cardLook(p);
    Widget mini(String l, num v) => Text('$l ${money(v, cur)}', style: TextStyle(color: look.backText.withAlpha(190), fontSize: 11.5));
    return KatkobCard(
      label: '${L.t('available')} · $cur', amount: n(row['available']), currency: cur, name: s(prof?['full_name']).toUpperCase(),
      expiry: 'WALLET $cur',
      mark: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [mini(L.t('pending'), n(row['pending_in'])), const SizedBox(height: 2), mini(L.t('reserved'), n(row['reserved']))]),
    );
  }
}

// Envoi rapide (design 3) — destinataires récents issus de l'historique
class QuickSend extends ConsumerWidget {
  const QuickSend({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final rows = ref.watch(txP).valueOrNull ?? [];
    final seen = <String>{};
    final people = <Map<String, dynamic>>[];
    for (final t in rows) {
      final id = s(t['other_id']);
      if (t['type'] == 'transfer' && id.isNotEmpty && seen.add(id)) people.add(t);
      if (people.length >= 6) break;
    }
    if (people.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Section(L.t('quick_send')),
      SizedBox(height: 82, child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final t in people)
          Padding(padding: const EdgeInsets.only(right: 14), child: InkWell(onTap: () => context.push('/send', extra: s(t['other_id'])), child: Column(children: [
            CircleAvatar(radius: 28, backgroundColor: p.surface2, child: Text(s(t['other_name']).isEmpty ? '?' : s(t['other_name'])[0].toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 20))),
            const SizedBox(height: 4), SizedBox(width: 64, child: Text(s(t['other_name']).split(' ').first, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12))),
          ]))),
      ])),
    ]);
  }
}

// Objectifs (design 1)
class GoalsCard extends ConsumerWidget {
  const GoalsCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final g = ref.watch(goalsP).valueOrNull ?? [];
    final saved = g.fold<num>(0, (a, e) => a + n(e['saved']));
    final target = g.fold<num>(0, (a, e) => a + n(e['target_amount']));
    final reached = g.where((e) => e['status'] == 'atteint').length;
    final v = target == 0 ? 0.0 : (saved / target).toDouble();
    return KCard(onTap: () => context.push('/rewards'), child: Column(children: [
      Align(alignment: Alignment.centerLeft, child: Text(L.t('goals'), style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
      const SizedBox(height: 10),
      Ring(v, p.primary, p.surface2, size: 92, child: Text('${(v * 100).round()}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18))),
      const SizedBox(height: 8), Text('$reached/${g.length}', style: TextStyle(color: p.muted, fontSize: 12)),
    ]));
  }
}

// Budget mensuel (design 3)
class BudgetCard extends ConsumerWidget {
  const BudgetCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(currencyProvider);
    final bud = ref.watch(budgetP).valueOrNull ?? [];
    final b = bud.where((e) => e['currency'] == cur).toList();
    final limit = b.isEmpty ? 0 : n(b.first['monthly_limit']);
    final now = DateTime.now();
    final spent = (ref.watch(txP).valueOrNull ?? []).where((t) {
      final d = DateTime.tryParse('${t['created_at']}')?.toLocal();
      return d != null && d.year == now.year && d.month == now.month && t['currency'] == cur && t['direction'] == 'debit';
    }).fold<num>(0, (a, t) => a + n(t['net_amount']));
    final v = limit == 0 ? 0.0 : (spent / limit).toDouble();
    return KCard(
      onTap: () async {
        final x = await promptDialog(context, 'Budget mensuel ($cur)', type: const TextInputType.numberWithOptions(decimal: true));
        if (x == null || x.isEmpty) return;
        if (!context.mounted) return;
        await guard(context, () async { await rpc('set_budget', {'p_currency': cur, 'p_limit': num.parse(x)}); ref.invalidate(budgetP); }, ok: 'Budget enregistré');
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(L.t('budget'), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), const SizedBox(height: 12),
        Text(limit == 0 ? 'Définir' : money(limit - spent, cur), style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800)),
        Text(limit == 0 ? 'un budget' : 'restants ce mois', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 14),
        ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: c01(v), minHeight: 10, backgroundColor: p.surface2, color: v > 1 ? p.negative : p.primary)),
        const SizedBox(height: 6), Text(limit == 0 ? '' : '${money(spent, cur)} dépensés', style: TextStyle(color: p.muted, fontSize: 11)),
      ]),
    );
  }
}

final statsP = FutureProvider.autoDispose.family<M, String>((ref, key) async {
  final parts = key.split('|');
  final r = await rpc('spending_stats', {'p_from': parts[0], 'p_to': parts[1], 'p_currency': parts[2]});
  return Map<String, dynamic>.from(r as Map);
});

String _monthKey(String cur) {
  final now = DateTime.now();
  final from = DateTime(now.year, now.month, 1).toUtc().toIso8601String();
  final to = DateTime(now.year, now.month + 1, 1).toUtc().toIso8601String();
  return '$from|$to|$cur';
}

// Donut (design 6)
class SpendingDonut extends ConsumerWidget {
  const SpendingDonut({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(currencyProvider);
    return asyncBody(ref.watch(statsP(_monthKey(cur))), (st) {
      final by = (st['by_type'] as List).cast<Map>();
      final cols = [p.primary, p.accent, p.positive, p.negative, p.muted, p.surface2];
      return KCard(child: Row(children: [
        DonutK([for (final e in by) n(e['total']).toDouble()], cols, size: 130, center: Column(mainAxisSize: MainAxisSize.min, children: [Text(money(st['spending'], cur), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)), Text('ce mois', style: TextStyle(color: p.muted, fontSize: 10))])),
        const SizedBox(width: 16),
        Expanded(child: by.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
          for (var i = 0; i < by.length && i < 5; i++) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
            CircleAvatar(radius: 5, backgroundColor: cols[i % cols.length]), const SizedBox(width: 8),
            Expanded(child: Text(txLabel(s(by[i]['type'])), overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 12))),
            Text(money(by[i]['total'], cur), style: TextStyle(color: p.muted, fontSize: 12)),
          ])),
        ])),
      ]));
    });
  }
}

// ================= ANALYSES (designs 2 et 6) =================
class StatsTab extends ConsumerStatefulWidget {
  const StatsTab({super.key});
  @override
  ConsumerState<StatsTab> createState() => _StatsState();
}
class _StatsState extends ConsumerState<StatsTab> {
  String period = 'Mois';
  String key(String cur) {
    final now = DateTime.now();
    late DateTime from;
    if (period == 'Jour') { from = DateTime(now.year, now.month, now.day); }
    else if (period == 'Semaine') { from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6)); }
    else { from = DateTime(now.year, now.month, 1); }
    final to = DateTime(now.year, now.month, now.day + 1);
    return '${from.toUtc().toIso8601String()}|${to.toUtc().toIso8601String()}|$cur';
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(currencyProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(L.t('stats'), style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800)), const SizedBox(height: 12),
      Row(children: [Expanded(child: Chips(const ['Jour', 'Semaine', 'Mois'], period, (v) => setState(() => period = v))), Chips(const ['HTG', 'USD'], cur, (v) => ref.read(currencyProvider.notifier).state = v)]),
      const SizedBox(height: 14),
      asyncBody(ref.watch(statsP(key(cur))), (st) {
        final days = (st['by_day'] as List).cast<Map>();
        final outs = [for (final d in days) n(d['out']).toDouble()];
        final ins = [for (final d in days) n(d['in']).toDouble()];
        final by = (st['by_type'] as List).cast<Map>();
        final total = n(st['spending']);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Dépenses totales', style: TextStyle(color: p.muted)), Text(money(st['spending'], cur), style: TextStyle(color: p.text, fontSize: 30, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10), if (outs.length >= 2) LineChartK(outs, p.primary) else Text('Pas assez de données pour tracer la courbe.', style: TextStyle(color: p.muted, fontSize: 12)),
          ])),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Revenus', style: TextStyle(color: p.muted)), Text(money(st['income'], cur), style: TextStyle(color: p.positive, fontWeight: FontWeight.w800, fontSize: 18)), const SizedBox(height: 8), if (ins.isNotEmpty) BarsK(ins, outs, p.positive, p.negative, height: 70)]))),
            const SizedBox(width: 12),
            Expanded(child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Solde net', style: TextStyle(color: p.muted)), Text(money(n(st['income']) - n(st['spending']), cur), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)), const SizedBox(height: 8), Text('${days.length} jour(s) actifs', style: TextStyle(color: p.muted, fontSize: 12))]))),
          ]),
          const Section('Catégories'),
          if (by.isEmpty) Text(L.t('empty'), style: TextStyle(color: p.muted)),
          for (final e in by) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(children: [
            Row(children: [Icon(txIcon(s(e['type'])), color: p.primary), const SizedBox(width: 10), Expanded(child: Text(txLabel(s(e['type'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w600))), Text(money(e['total'], cur), style: TextStyle(color: p.text, fontWeight: FontWeight.w700))]),
            const SizedBox(height: 8), ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: total == 0 ? 0 : (n(e['total']) / total).toDouble(), minHeight: 8, backgroundColor: p.surface2, color: p.accent)),
          ]))),
        ]);
      }),
    ]);
  }
}
