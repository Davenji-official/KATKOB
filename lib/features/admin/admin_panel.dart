import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api.dart';
import '../../core/config.dart';
import 'admin_kyc.dart';
import '../../shared/banner_media.dart';
import 'impersonation.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../shared/brand.dart';
import '../../shared/charts.dart';
import '../../shared/ui.dart';

final overviewP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_overview') as Map));
final financeP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_finance') as Map));
final refOverviewP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_referral_overview') as Map));
final adminsP = FutureProvider.autoDispose<List>((ref) async => (await rpc('admin_list_admins')) as List);
final bannersAdminP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('banners').select().order('created_at', ascending: false));

// Rafraîchit un provider à intervalle régulier (effet « moniteur »)
mixin LiveRefresh<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Timer? _t;
  void live(Duration every, void Function() tick) { _t = Timer.periodic(every, (_) { if (mounted) tick(); }); }
  @override
  void dispose() { _t?.cancel(); super.dispose(); }
}

class _Pulse extends StatefulWidget {
  final Color color;
  const _Pulse(this.color);
  @override
  State<_Pulse> createState() => _PulseState();
}
class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);
  @override
  void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: c, builder: (_, __) => Container(width: 10, height: 10, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle, boxShadow: [BoxShadow(color: widget.color.withAlpha((160 * c.value).round()), blurRadius: 10, spreadRadius: 2 * c.value)])));
}

// Graphique interactif: toucher/glisser affiche la valeur du point
class TapChart extends ConsumerStatefulWidget {
  final List<double> values;
  final List<String> labels;
  final String unit;
  final Color color;
  const TapChart(this.values, this.labels, this.color, {super.key, this.unit = ''});
  @override
  ConsumerState<TapChart> createState() => _TapChartState();
}
class _TapChartState extends ConsumerState<TapChart> {
  int? sel;
  void pick(double dx, double w) {
    final n = widget.values.length;
    if (n < 2) return;
    setState(() => sel = ((dx / w) * (n - 1)).round().clamp(0, n - 1));
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LayoutBuilder(builder: (c, bc) => GestureDetector(
        onTapDown: (d) => pick(d.localPosition.dx, bc.maxWidth), onHorizontalDragUpdate: (d) => pick(d.localPosition.dx, bc.maxWidth),
        child: LineChartK(widget.values, widget.color, height: 130))),
      const SizedBox(height: 4),
      Text(sel == null || sel! >= widget.labels.length ? 'Touchez le graphique pour lire une valeur' : '${widget.labels[sel!]} · ${widget.values[sel!].toStringAsFixed(widget.values[sel!] == widget.values[sel!].roundToDouble() ? 0 : 2)} ${widget.unit}', style: TextStyle(color: p.muted, fontSize: 11.5)),
    ]);
  }
}

Widget kpi(WidgetRef ref, String label, dynamic value, IconData icon, {VoidCallback? onTap, Color? color}) {
  final p = ref.watch(paletteProvider);
  return KCard(onTap: onTap, pad: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: color ?? p.primary, size: 20), const SizedBox(height: 8),
    Text('$value', style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w800)), Text(label, style: TextStyle(color: p.muted, fontSize: 11.5)),
  ]));
}

Widget kpiGrid(List<Widget> items) => GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.7, children: items);

// ============================ MONITEUR EN TEMPS RÉEL ============================
class AdminMonitor extends ConsumerStatefulWidget {
  final void Function(String filter) onUsers;
  final void Function(int section) onGo;
  const AdminMonitor({super.key, required this.onUsers, required this.onGo});
  @override
  ConsumerState<AdminMonitor> createState() => _MonitorState();
}
class _MonitorState extends ConsumerState<AdminMonitor> with LiveRefresh<AdminMonitor> {
  @override
  void initState() { super.initState(); live(const Duration(seconds: 8), () => ref.invalidate(overviewP)); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final async = ref.watch(overviewP);
    final d = async.valueOrNull;
    if (d == null) return asyncBody(async, (_) => const SizedBox());
    final hourly = (d['hourly'] as List).cast<Map>();
    final signups = (d['signups'] as List).cast<Map>();
    final byType = (d['by_type'] as List).cast<Map>();
    final feed = (d['feed'] as List).cast<Map>();
    final cols = [p.primary, p.accent, p.positive, p.negative, p.muted, p.surface2, p.text, p.card.first];
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [const _Pulse(Color(0xFF2ECC71)), const SizedBox(width: 8), Text('En direct · actualisation toutes les 8 s', style: TextStyle(color: p.muted, fontSize: 12)), const Spacer(), Text('${d['online_now']} en ligne', style: TextStyle(color: p.positive, fontWeight: FontWeight.w800))]),
      const SizedBox(height: 12),
      kpiGrid([
        kpi(ref, 'Utilisateurs', d['users'], Icons.groups_outlined, onTap: () => widget.onUsers('all')),
        kpi(ref, 'En ligne (5 min)', d['online_now'], Icons.wifi_tethering, color: p.positive, onTap: () => widget.onUsers('online')),
        kpi(ref, 'Actifs 24 h', d['active_24h'], Icons.bolt_outlined, onTap: () => widget.onUsers('active30')),
        kpi(ref, 'Actifs 30 j', d['active_30d'], Icons.trending_up, onTap: () => widget.onUsers('active30')),
        kpi(ref, 'Inactifs 30 j', d['inactive_30d'], Icons.person_off_outlined, color: p.negative, onTap: () => widget.onUsers('inactive30')),
        kpi(ref, 'Nouveaux aujourd\'hui', d['new_today'], Icons.person_add_alt_1_outlined),
        kpi(ref, 'Opérations 24 h', d['tx_24h'], Icons.swap_horiz),
        kpi(ref, 'KYC en attente', d['kyc_pending'], Icons.badge_outlined, color: n(d['kyc_pending']) > 0 ? p.negative : p.primary, onTap: () => widget.onGo(4)),
        kpi(ref, 'Dépôts en attente', d['pending_deposits'], Icons.south_west, onTap: () => widget.onGo(3)),
        kpi(ref, 'Retraits en attente', d['pending_withdrawals'], Icons.north_east, onTap: () => widget.onGo(3)),
        kpi(ref, 'Commandes à traiter', d['pending_orders'], Icons.shopping_bag_outlined, color: n(d['pending_orders']) > 0 ? p.negative : p.primary, onTap: () => widget.onGo(3)),
        kpi(ref, 'Cartes actives', d['cards_active'], Icons.credit_card, onTap: () => widget.onGo(7)),
      ]),
      const Section('Opérations par heure (24 h)'),
      KCard(child: TapChart([for (final h in hourly) n(h['n']).toDouble()], [for (final h in hourly) '${h['h']}'], p.primary, unit: 'op.')),
      const Section('Volume HTG par heure'),
      KCard(child: TapChart([for (final h in hourly) n(h['htg']).toDouble()], [for (final h in hourly) '${h['h']}'], p.accent, unit: 'HTG')),
      const Section('Volume USD par heure'),
      KCard(child: TapChart([for (final h in hourly) n(h['usd']).toDouble()], [for (final h in hourly) '${h['h']}'], p.positive, unit: 'USD')),
      const Section('Inscriptions (14 jours)'),
      KCard(child: TapChart([for (final s in signups) n(s['n']).toDouble()], [for (final s in signups) '${s['d']}'], p.primary, unit: 'inscrits')),
      const Section('Répartition des opérations (7 jours)'),
      KCard(child: Row(children: [
        DonutK([for (final t in byType) n(t['n']).toDouble()], cols, size: 120),
        const SizedBox(width: 14),
        Expanded(child: Column(children: [for (var i = 0; i < byType.length; i++) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [CircleAvatar(radius: 5, backgroundColor: cols[i % cols.length]), const SizedBox(width: 8), Expanded(child: Text(txLabel(s(byType[i]['type'])), style: TextStyle(color: p.text, fontSize: 12))), Text('${byType[i]['n']}', style: TextStyle(color: p.muted, fontSize: 12))]))])),
      ])),
      const Section('Flux en direct'),
      KCard(child: Column(children: [
        if (feed.isEmpty) Text('Aucune opération.', style: TextStyle(color: p.muted)),
        for (final t in feed) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(txIcon(s(t['type'])), color: p.primary, size: 20),
          title: Text('${txLabel(s(t['type']))} · ${money(t['amount'], s(t['currency']))}', style: TextStyle(color: p.text, fontSize: 13)),
          subtitle: Text('${t['who']} · ${shortDate(t['at'])}${n(t['fee']) > 0 ? ' · frais ${money(t['fee'], s(t['currency']))}' : ''}', style: TextStyle(color: p.muted, fontSize: 11))),
      ])),
    ]);
  }
}

// ============================ FINANCES ============================
class AdminFinance extends ConsumerStatefulWidget {
  const AdminFinance({super.key});
  @override
  ConsumerState<AdminFinance> createState() => _FinanceState();
}
class _FinanceState extends ConsumerState<AdminFinance> with LiveRefresh<AdminFinance> {
  @override
  void initState() { super.initState(); live(const Duration(seconds: 20), () => ref.invalidate(financeP)); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final async = ref.watch(financeP);
    final d = async.valueOrNull;
    if (d == null) return asyncBody(async, (_) => const SizedBox());
    final by = Map<String, dynamic>.from(d['by_currency'] as Map);
    final feesType = (d['fees_by_type_30d'] as List).cast<Map>();
    final cards = d['cards'] as Map;
    final top = (d['top_wallets'] as List).cast<Map>();
    Widget row(String l, dynamic v, String cur, {bool strong = false, String? hint}) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l, style: TextStyle(color: strong ? p.text : p.muted, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, fontSize: 13)), if (hint != null) Text(hint, style: TextStyle(color: p.muted.withAlpha(170), fontSize: 10.5))])),
      Text(money(v, cur), style: TextStyle(color: p.text, fontWeight: strong ? FontWeight.w800 : FontWeight.w600, fontSize: strong ? 16 : 13))]));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [const _Pulse(Color(0xFF2ECC71)), const SizedBox(width: 8), Text('Chiffres calculés depuis le grand livre · actualisation 20 s', style: TextStyle(color: p.muted, fontSize: 12))]),
      for (final cur in ['HTG', 'USD']) if (by[cur] != null) ...[
        Section('Devise $cur'),
        Builder(builder: (_) {
          final c = Map<String, dynamic>.from(by[cur] as Map);
          return Column(children: [
            KCard(gradient: LinearGradient(colors: cardLook(p).front), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Revenu brut de KATKOB (frais perçus)', style: TextStyle(color: cardLook(p).frontText.withAlpha(190), fontSize: 12)),
              Text(money(c['gross_fees_all'], cur), style: TextStyle(color: cardLook(p).frontText, fontSize: 30, fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              Text('Aujourd\'hui ${money(c['gross_fees_today'], cur)} · 7 j ${money(c['gross_fees_7d'], cur)} · 30 j ${money(c['gross_fees_30d'], cur)}', style: TextStyle(color: cardLook(p).frontText.withAlpha(210), fontSize: 11.5)),
            ])),
            const SizedBox(height: 10),
            KCard(child: Column(children: [
              row('Argent des clients (tous portefeuilles)', c['customer_funds'], cur, strong: true, hint: 'Somme des soldes: ce que KATKOB doit à ses clients'),
              row('dont réservé (retraits, commandes…)', c['reserved'], cur),
              row('Fonds clients sur cartes', c['card_funds'], cur, hint: 'Argent des clients détenu chez l\'émetteur de cartes'),
              row('Escrow (partages en cours)', c['escrow'], cur),
              const Divider(),
              row('Revenu net KATKOB (après commissions)', c['net_revenue_account'], cur, strong: true),
              row('Commissions de parrainage générées', c['commissions_generated'], cur),
              row('… dont à verser (non réclamées)', c['commissions_unclaimed'], cur),
              row('… dont déjà versées', c['commissions_paid'], cur),
              row('Cashback et récompenses dépensés', -n(c['cashback_pool']), cur),
              const Divider(),
              row('Encaissements nets des prestataires', -n(c['provider_settlement']), cur, hint: 'Argent reçu moins argent versé via les prestataires'),
              row('Position de change', c['fx_position'], cur),
              row('Volume des 30 derniers jours', c['volume_30d'], cur),
            ])),
          ]);
        }),
      ],
      const Section('Frais par type (30 jours)'),
      KCard(child: Column(children: [
        if (feesType.isEmpty) Text('Aucun frais perçu.', style: TextStyle(color: p.muted)),
        for (final f in feesType) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [Expanded(child: Text('${txLabel(s(f['type']))} (${f['n']})', style: TextStyle(color: p.text, fontSize: 13))), Text(money(f['fees'], s(f['currency'])), style: TextStyle(color: p.primary, fontWeight: FontWeight.w700))])),
      ])),
      const Section('Cartes'),
      KCard(child: Column(children: [
        row('Revenu des créations de cartes', cards['creation_revenue_usd'], 'USD'),
        row('Coût fournisseur estimé', cards['provider_cost_est_usd'], 'USD'),
        row('Marge brute cartes (estimée)', n(cards['creation_revenue_usd']) - n(cards['provider_cost_est_usd']), 'USD', strong: true),
      ])),
      const Section('Plus gros portefeuilles'),
      KCard(child: Column(children: [for (final w in top) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(s(w['name']), style: TextStyle(color: p.text)), trailing: Text(money(w['balance'], s(w['currency'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)))])),
    ]);
  }
}

// ============================ UTILISATEURS ============================
class AdminUsers extends ConsumerStatefulWidget {
  final String initialFilter;
  const AdminUsers({super.key, this.initialFilter = 'all'});
  @override
  ConsumerState<AdminUsers> createState() => _UsersState2();
}
class _UsersState2 extends ConsumerState<AdminUsers> with LiveRefresh<AdminUsers> {
  final q = TextEditingController();
  late String filter = widget.initialFilter;
  List rows = [];
  bool loading = false;
  @override
  void initState() { super.initState(); load(); live(const Duration(seconds: 15), load); }
  @override
  void didUpdateWidget(covariant AdminUsers old) { super.didUpdateWidget(old); if (old.initialFilter != widget.initialFilter) { filter = widget.initialFilter; load(); } }
  Future<void> load() async {
    try {
      final r = await rpc('admin_users_v2', {'p_search': q.text.trim(), 'p_filter': filter, 'p_limit': 60, 'p_offset': 0}) as List;
      if (mounted) setState(() { rows = r; loading = false; });
    } catch (e) { if (mounted) { setState(() => loading = false); context.toast(errMsg(e)); } }
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    const filters = {'all': 'Tous', 'online': 'En ligne', 'active30': 'Actifs 30 j', 'inactive30': 'Inactifs 30 j', 'restricted': 'Restreints', 'kyc_pending': 'KYC en attente', 'admins': 'Admins'};
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [Expanded(child: KField(q, 'Rechercher (nom, e-mail, téléphone, code parrain)', icon: Icons.search, onChanged: (_) => load())), IconButton(onPressed: load, icon: Icon(Icons.refresh, color: p.primary))]),
      Chips(filters.keys.toList(), filter, (v) { setState(() { filter = v; loading = true; }); load(); }, labelOf: (v) => filters[v]!),
      const SizedBox(height: 6), Text('${rows.length} résultat(s)', style: TextStyle(color: p.muted, fontSize: 12)),
      for (final u in rows.cast<Map>()) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(
        pad: const EdgeInsets.all(12),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdminUserDetail(userId: s(u['id'])))).then((_) => load()),
        child: Row(children: [
          KAvatar(url: u['avatar_url'] as String?, name: s(u['name']), radius: 24), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [if (u['last_seen'] != null && DateTime.tryParse('${u['last_seen']}')!.isAfter(DateTime.now().subtract(const Duration(minutes: 5)))) const Padding(padding: EdgeInsets.only(right: 6), child: _Pulse(Color(0xFF2ECC71))), Flexible(child: Text(s(u['name']).isEmpty ? '(sans nom)' : s(u['name']), overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w700)))]),
            Text(s(u['email']), overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 11.5)),
            const SizedBox(height: 4),
            Wrap(spacing: 4, runSpacing: 2, children: [
              _chip(p, 'KYC ${u['kyc_status']}', u['kyc_status'] == 'verifie' ? p.positive : p.muted),
              if (u['status'] != 'active') _chip(p, s(u['status']), p.negative),
              _chip(p, u['active30'] == true ? 'actif' : 'inactif', u['active30'] == true ? p.positive : p.muted),
              for (final r in (u['roles'] as List).where((r) => r != 'user')) _chip(p, '$r', p.primary),
            ]),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [for (final e in (u['balances'] as Map).entries) Text(money(e.value, '${e.key}'), style: TextStyle(color: p.text, fontSize: 11.5, fontWeight: FontWeight.w600))]),
        ]),
      )),
    ]);
  }
}
Widget _chip(KPalette p, String t, Color c) => Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: c.withAlpha(36), borderRadius: BorderRadius.circular(10)), child: Text(t, style: TextStyle(color: c, fontSize: 10.5, fontWeight: FontWeight.w700)));

final _userDetailP = FutureProvider.autoDispose.family<M, String>((ref, id) async => Map<String, dynamic>.from(await rpc('admin_user_detail', {'p_user': id}) as Map));

class AdminUserDetail extends ConsumerWidget {
  final String userId;
  const AdminUserDetail({super.key, required this.userId});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final async = ref.watch(_userDetailP(userId));
    Future<void> act(Future<void> Function() f, String ok) async { await guard(context, () async { await f(); ref.invalidate(_userDetailP(userId)); }, ok: ok); }
    return KPage(title: 'Dossier utilisateur', body: asyncBody(async, (d) {
      final pr = Map<String, dynamic>.from(d['profile'] as Map);
      final roles = (d['roles'] as List).map((e) => '$e').toList();
      final wallets = (d['wallets'] as List).cast<Map>();
      final tx = (d['recent_tx'] as List).cast<Map>();
      final ref_ = d['referral'] as Map;
      final suspended = pr['status'] != 'active';
      Widget kv(String a, String b) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(a, style: TextStyle(color: p.muted, fontSize: 12.5)), Flexible(child: Text(b, textAlign: TextAlign.end, style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)))]));
      return ListView(padding: const EdgeInsets.all(16), children: [
        KCard(child: Row(children: [
          KAvatar(url: pr['avatar_url'] as String?, name: s(pr['full_name']), radius: 34), const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(pr['full_name']), style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)), Text(s(pr['email']), style: TextStyle(color: p.muted, fontSize: 12)), Text(s(pr['phone']), style: TextStyle(color: p.muted, fontSize: 12)),
            Wrap(spacing: 4, children: [_chip(p, s(pr['status']), suspended ? p.negative : p.positive), _chip(p, 'KYC ${pr['kyc_status']} · niv. ${pr['kyc_level']}', p.primary), for (final r in roles) _chip(p, r, p.accent)]),
          ])),
        ])),
        const Section('Argent'),
        KCard(child: Column(children: [for (final w in wallets) kv('Portefeuille ${w['currency']}', '${money(w['balance'], s(w['currency']))}  (réservé ${money(w['reserved'], s(w['currency']))})'), kv('Opérations lancées', '${(d['totals'] as Map)['tx_count']}'), kv('Frais payés', ((d['totals'] as Map)['fees_paid'] as Map).entries.map((e) => money(e.value, '${e.key}')).join(' · ').isEmpty ? '—' : ((d['totals'] as Map)['fees_paid'] as Map).entries.map((e) => money(e.value, '${e.key}')).join(' · '))])),
        const Section('Informations'),
        KCard(child: Column(children: [
          kv('Inscrit le', shortDate(pr['created_at'])), kv('Dernière présence', pr['last_seen_at'] == null ? '—' : shortDate(pr['last_seen_at'])), kv('Code de parrainage', s(pr['referral_code'])),
          kv('Parrain', ref_['sponsor'] == null ? '—' : '${(ref_['sponsor'] as Map)['name']}'), kv('Filleuls directs', '${ref_['direct']}'), kv('Gains de parrainage', (ref_['earned'] as Map).entries.map((e) => money(e.value, '${e.key}')).join(' · ').isEmpty ? '—' : (ref_['earned'] as Map).entries.map((e) => money(e.value, '${e.key}')).join(' · ')),
          kv('Cartes', '${(d['cards'] as List).length}'), kv('Entreprises', '${(d['businesses'] as List).length}'), kv('Tickets ouverts', '${d['tickets_open']}'),
        ])),
        const Section('Rôles (touchez pour attribuer / retirer)'),
        Wrap(spacing: 8, children: [for (final r in const ['merchant', 'business', 'ambassador', 'support', 'admin']) FilterChip(label: Text(r), selected: roles.contains(r), onSelected: (v) => act(() => rpc('admin_set_role', {'p_user': userId, 'p_role': r, 'p_grant': v}).then((_) {}), v ? 'Rôle $r attribué' : 'Rôle $r retiré'))]),
        const Section('Actions'),
        KButton(suspended ? 'Réactiver le compte' : 'Suspendre le compte', secondary: true, icon: suspended ? Icons.lock_open : Icons.block, onPressed: () async {
          final reason = await promptDialog(context, 'Justification'); if (reason == null || reason.isEmpty || !context.mounted) return;
          await act(() => rpc('admin_set_ban', {'p_user': userId, 'p_banned': !suspended, 'p_reason': reason}).then((_) {}), suspended ? 'Compte réactivé' : 'Compte suspendu et déconnecté');
        }),
        const SizedBox(height: 8),
        KButton('Forcer la déconnexion', secondary: true, icon: Icons.logout, onPressed: () async { final r = await promptDialog(context, 'Justification'); if (r == null || r.isEmpty || !context.mounted) return; await act(() => rpc('admin_force_logout', {'p_user': userId, 'p_reason': r}).then((_) {}), 'Sessions fermées'); }),
        const SizedBox(height: 8),
        KButton('Envoyer un lien de réinitialisation du mot de passe', secondary: true, icon: Icons.mail_lock_outlined, onPressed: () => act(() => sb.auth.resetPasswordForEmail(s(pr['email'])), 'Lien envoyé')),
        const SizedBox(height: 8),
        AdminUserKyc(userId),
        const SizedBox(height: 8),
        KButton('Prendre le contrôle du compte', icon: Icons.switch_account_outlined, onPressed: () => startImpersonation(context, ref, userId, s(pr['full_name']))),
        const SizedBox(height: 8),
        KButton('Dossier complet (imprimer / PDF)', icon: Icons.picture_as_pdf_outlined, onPressed: () => guard(context, () async {
          final tok = '${await rpc('admin_dossier_token', {'p_user': userId})}';
          final here = Uri.base;
          final seg = here.pathSegments.isNotEmpty ? '${here.pathSegments.first}/' : '';
          final url = kIsWeb
              ? Uri(scheme: here.scheme, host: here.host, port: here.hasPort ? here.port : null, path: '/${seg}dossier.html', queryParameters: {'t': tok, 'u': Env.url})
              : Uri.https('davenji-official.github.io', '/KATKOB/dossier.html', {'t': tok, 'u': Env.url});
          await launchUrl(url, mode: LaunchMode.externalApplication);
        })),
        const SizedBox(height: 8),
        KButton('Définir un nouveau mot de passe', secondary: true, icon: Icons.password, onPressed: () async {
          final pw = await promptDialog(context, 'Nouveau mot de passe (10 caractères minimum)'); if (pw == null || !context.mounted) return;
          if (pw.length < 10) { context.toast('Mot de passe trop court (10 caractères minimum)'); return; }
          final why = await promptDialog(context, 'Justification'); if (why == null || why.isEmpty || !context.mounted) return;
          await act(() async { final r = await callFn('admin-user-control', {'action': 'set_password', 'user_id': userId, 'password': pw, 'reason': why}); if (r['ok'] != true) throw Exception(s(r['message'])); }, 'Mot de passe modifié, utilisateur déconnecté');
        }),
        const SizedBox(height: 8),
        KButton('Restreindre le compte (lecture seule)', secondary: true, icon: Icons.visibility_outlined, onPressed: () async {
          final why = await promptDialog(context, 'Justification'); if (why == null || why.isEmpty || !context.mounted) return;
          await act(() => rpc('admin_set_user_status', {'p_user': userId, 'p_status': 'restricted', 'p_reason': why}).then((_) {}), 'Compte restreint');
        }),
        const SizedBox(height: 8),
        KButton('Clôturer définitivement le compte', secondary: true, icon: Icons.person_off_outlined, onPressed: () async {
          if (!await confirmDialog(context, 'Clôturer le compte ?', 'Le compte sera fermé et l\'utilisateur déconnecté. Impossible si le solde n\'est pas à zéro. Les données financières sont conservées.') || !context.mounted) return;
          final why = await promptDialog(context, 'Justification'); if (why == null || why.isEmpty || !context.mounted) return;
          await act(() => rpc('admin_close_account', {'p_user': userId, 'p_reason': why}).then((_) {}), 'Compte clôturé');
        }),
        const SizedBox(height: 8),
        KButton('Envoyer une notification', secondary: true, icon: Icons.notifications_active_outlined, onPressed: () async { final t = await promptDialog(context, 'Titre'); if (t == null || t.isEmpty || !context.mounted) return; final b = await promptDialog(context, 'Message'); if (b == null || !context.mounted) return; await act(() => rpc('admin_broadcast', {'p_title': t, 'p_body': b, 'p_user': userId}).then((_) {}), 'Notification envoyée'); }),
        const SizedBox(height: 8),
        KButton('Modifier nom / téléphone / niveau KYC', secondary: true, icon: Icons.edit_outlined, onPressed: () async {
          final name = TextEditingController(text: s(pr['full_name'])), phone = TextEditingController(text: s(pr['phone'])), lvl = TextEditingController(text: s(pr['kyc_level'])), why = TextEditingController();
          final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Modifier le profil'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom complet')), TextField(controller: phone, decoration: const InputDecoration(labelText: 'Téléphone')),
            TextField(controller: lvl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Niveau KYC (0-3)')), TextField(controller: why, decoration: const InputDecoration(labelText: 'Justification (obligatoire)'))])),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))]));
          if (ok != true || !context.mounted) return;
          await act(() => rpc('admin_edit_profile', {'p_user': userId, 'p_name': name.text, 'p_phone': phone.text, 'p_kyc_level': int.tryParse(lvl.text), 'p_reason': why.text}).then((_) {}), 'Profil mis à jour');
        }),
        const Section('Dernières opérations'),
        KCard(child: Column(children: [
          if (tx.isEmpty) Text('Aucune opération.', style: TextStyle(color: p.muted)),
          for (final t in tx) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(txIcon(s(t['type'])), color: p.primary, size: 20), title: Text('${txLabel(s(t['type']))} · ${money(t['amount'], s(t['currency']))}', style: TextStyle(color: p.text, fontSize: 13)),
            subtitle: Text('${shortDate(t['at'])} · ${t['status']} · ${t['ref']}', style: TextStyle(color: p.muted, fontSize: 11)),
            trailing: TextButton(onPressed: () async { final r = await promptDialog(context, 'Rembourser cette opération: justification'); if (r == null || r.isEmpty || !context.mounted) return; await act(() => rpc('admin_refund', {'p_tx': t['id'], 'p_reason': r}).then((_) {}), 'Remboursement effectué'); }, child: const Text('Rembourser', style: TextStyle(fontSize: 11)))),
        ])),
        const Section('Cartes'),
        KCard(child: Column(children: [if ((d['cards'] as List).isEmpty) Text('Aucune carte.', style: TextStyle(color: p.muted)), for (final c in (d['cards'] as List).cast<Map>()) kv('${s(c['brand']).toUpperCase()} •••• ${c['last4']}', '${c['status']} · ${money(c['balance'], 'USD')}')])),
        const Section('Appareils et sécurité'),
        KCard(child: Column(children: [
          for (final dv in (d['devices'] as List).cast<Map>()) kv('${dv['label']} (${dv['platform']})', shortDate(dv['last_seen'])),
          for (final e in (d['events'] as List).cast<Map>()) kv(s(e['event']), shortDate(e['at'])),
          if ((d['devices'] as List).isEmpty && (d['events'] as List).isEmpty) Text('Aucun événement.', style: TextStyle(color: p.muted)),
        ])),
        const SizedBox(height: 10),
        Text('Mode support: vous voyez et gérez le compte sans vous faire passer pour l\'utilisateur. Chaque action est inscrite au journal d\'audit. Les soldes ne se modifient jamais directement: seuls les remboursements (écritures compensatoires) sont possibles.', style: TextStyle(color: p.muted, fontSize: 11.5)),
      ]);
    }));
  }
}

// ============================ PARRAINAGE ============================
class AdminReferral extends ConsumerWidget {
  const AdminReferral({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return asyncBody(ref.watch(refOverviewP), (d) {
      final rules = Map<String, dynamic>.from(d['rules'] as Map);
      final launch = Map<String, dynamic>.from(rules['launch'] as Map), normal = Map<String, dynamic>.from(rules['normal'] as Map);
      final coms = (d['commissions'] as List).cast<Map>();
      final top = (d['top'] as List).cast<Map>();
      String pc(dynamic v) => '${(n(v) * 100).toStringAsFixed(n(v) * 100 == (n(v) * 100).roundToDouble() ? 0 : 1)} %';
      Future<void> edit() async {
        final c = {for (final k in ['launch', 'l1', 'l1_elite', 'l2', 'l3', 'amb', 'elite', 'months']) k: TextEditingController()};
        c['launch']!.text = (n(launch['l1']) * 100).toString(); c['l1']!.text = (n(normal['l1']) * 100).toString(); c['l1_elite']!.text = (n(normal['l1_elite']) * 100).toString();
        c['l2']!.text = (n(normal['l2']) * 100).toString(); c['l3']!.text = (n(normal['l3']) * 100).toString(); c['amb']!.text = '${rules['ambassador_threshold']}'; c['elite']!.text = '${rules['elite_threshold']}'; c['months']!.text = '${d['launch_months']}';
        final why = TextEditingController();
        Widget f(String k, String l) => TextField(controller: c[k], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: l));
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Règles de parrainage'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          f('launch', 'Phase de lancement: niveau 1 (% des frais)'), f('l1', 'Normal: niveau 1 (%)'), f('l1_elite', 'Normal: niveau 1 Elite (%)'), f('l2', 'Normal: niveau 2 (%)'), f('l3', 'Normal: niveau 3 (%)'),
          f('amb', 'Seuil ambassadeur (filleuls actifs)'), f('elite', 'Seuil Elite (filleuls actifs)'), f('months', 'Durée de la phase de lancement (mois)'), TextField(controller: why, decoration: const InputDecoration(labelText: 'Justification (obligatoire)'))])),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))]));
        if (ok != true || !context.mounted) return;
        double pcv(String k) => (double.tryParse(c[k]!.text.replaceAll(',', '.')) ?? 0) / 100;
        await guard(context, () async {
          await rpc('admin_set_setting', {'p_key': 'referral_rules', 'p_value': {'launch': {'l1': pcv('launch')}, 'normal': {'l1': pcv('l1'), 'l1_elite': pcv('l1_elite'), 'l2': pcv('l2'), 'l3': pcv('l3')}, 'ambassador_threshold': int.tryParse(c['amb']!.text) ?? 20, 'elite_threshold': int.tryParse(c['elite']!.text) ?? 100}, 'p_reason': why.text});
          await rpc('admin_set_setting', {'p_key': 'referral_launch_months', 'p_value': int.tryParse(c['months']!.text) ?? 6, 'p_reason': why.text});
          ref.invalidate(refOverviewP); ref.invalidate(feePhaseP);
        }, ok: 'Règles enregistrées (non rétroactives)');
      }
      return ListView(padding: const EdgeInsets.all(16), children: [
        kpiGrid([kpi(ref, 'Parrainages', d['relationships'], Icons.account_tree_outlined), kpi(ref, 'Parrains actifs', d['referrers'], Icons.groups_outlined), kpi(ref, 'Ambassadeurs', d['ambassadors'], Icons.workspace_premium_outlined), kpi(ref, 'Elite', d['elites'], Icons.diamond_outlined)]),
        const Section('Règles en vigueur'),
        KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(d['in_launch'] == true ? 'Phase de lancement jusqu\'au ${longDate(d['launch_end'])}' : 'Phase normale (lancement terminé le ${longDate(d['launch_end'])})', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('Lancement: niveau 1 = ${pc(launch['l1'])}', style: TextStyle(color: p.text)),
          Text('Normal: niveau 1 = ${pc(normal['l1'])} (Elite ${pc(normal['l1_elite'])}) · niveau 2 = ${pc(normal['l2'])} · niveau 3 = ${pc(normal['l3'])}', style: TextStyle(color: p.text)),
          Text('Seuils: ambassadeur ${rules['ambassador_threshold']} · Elite ${rules['elite_threshold']} filleuls actifs', style: TextStyle(color: p.muted, fontSize: 12)),
          const SizedBox(height: 10), KButton('Modifier les règles', secondary: true, icon: Icons.tune, onPressed: edit),
          const SizedBox(height: 6), Text('Les nouvelles règles s\'appliquent aux opérations futures uniquement. Après un changement, validez le modèle avec vos conseillers juridiques.', style: TextStyle(color: p.muted, fontSize: 11)),
        ])),
        const Section('Commissions par statut'),
        KCard(child: Column(children: [if (coms.isEmpty) Text('Aucune commission.', style: TextStyle(color: p.muted)), for (final c in coms) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [Expanded(child: Text('${c['status']} · ${c['n']} ligne(s)', style: TextStyle(color: p.text, fontSize: 13))), Text(money(c['total'], s(c['currency'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w700))]))])),
        const Section('Meilleurs parrains'),
        KCard(child: Column(children: [if (top.isEmpty) Text(' Aucun parrain.', style: TextStyle(color: p.muted)), for (final t in top) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(s(t['name']), style: TextStyle(color: p.text)), subtitle: Text('${t['direct']} filleul(s) direct(s)${t['elite'] == true ? ' · Elite' : t['ambassador'] == true ? ' · Ambassadeur' : ''}', style: TextStyle(color: p.muted, fontSize: 11)), trailing: Text(n(t['earned']).toStringAsFixed(2), style: TextStyle(color: p.primary, fontWeight: FontWeight.w700)))])),
      ]);
    });
  }
}

// ============================ CONTENU: IDENTITÉ, BANNIÈRES, MAINTENANCE ============================
class AdminContent extends ConsumerStatefulWidget {
  const AdminContent({super.key});
  @override
  ConsumerState<AdminContent> createState() => _ContentState();
}
class _ContentState extends ConsumerState<AdminContent> {
  final appName = TextEditingController(), tagline = TextEditingController(), maintMsg = TextEditingController();
  String defStyle = 'azur';
  bool maint = false, loaded = false, busy = false;
  String logoUrl = '';
  void load(M b) {
    if (loaded) return;
    final br = (b['branding'] as Map?) ?? {}, mt = (b['maintenance'] as Map?) ?? {};
    appName.text = s(br['app_name']); tagline.text = s(br['tagline']); defStyle = s(br['default_style']).isEmpty ? 'azur' : s(br['default_style']); logoUrl = s(br['logo_url']);
    maint = mt['enabled'] == true; maintMsg.text = s(mt['message']); loaded = true;
  }
  Future<void> saveBranding() async {
    setState(() => busy = true);
    await guard(context, () async {
      await rpc('admin_set_setting', {'p_key': 'branding', 'p_value': {'app_name': appName.text.trim(), 'tagline': tagline.text.trim(), 'logo_url': logoUrl, 'default_style': defStyle}, 'p_reason': 'Mise à jour de l\'identité'});
      ref.invalidate(brandingP);
    }, ok: 'Identité enregistrée');
    if (mounted) setState(() => busy = false);
  }
  Future<void> uploadLogo() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1400);
    if (x == null || !mounted) return;
    await guard(context, () async {
      final path = 'logo_${DateTime.now().millisecondsSinceEpoch}.png';
      await sb.storage.from('branding').uploadBinary(path, await x.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/png'));
      setState(() => logoUrl = sb.storage.from('branding').getPublicUrl(path));
    }, ok: 'Logo téléversé: touchez « Enregistrer l\'identité »');
  }
  Future<void> editBanner(Map<String, dynamic>? b) async {
    final title = TextEditingController(text: s(b?['title'])), body = TextEditingController(text: s(b?['body'])), cta = TextEditingController(text: s(b?['cta_label'])), url = TextEditingController(text: s(b?['cta_url']));
    final starts = TextEditingController(text: s(b?['starts_at']).length >= 10 ? s(b?['starts_at']).substring(0, 10) : ''), ends = TextEditingController(text: s(b?['ends_at']).length >= 10 ? s(b?['ends_at']).substring(0, 10) : '');
    String style = s(b?['style']).isEmpty ? 'info' : s(b?['style']), place = s(b?['placement']).isEmpty ? 'home' : s(b?['placement']), plat = s(b?['platform']).isEmpty ? 'all' : s(b?['platform']);
    bool active = b == null ? true : b['active'] == true;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(b == null ? 'Nouvelle bannière' : 'Modifier la bannière'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Titre')), TextField(controller: body, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Message')),
        TextField(controller: cta, decoration: const InputDecoration(labelText: 'Texte du bouton (facultatif)')), TextField(controller: url, decoration: const InputDecoration(labelText: 'Lien du bouton (https://…)')),
        const SizedBox(height: 8), const Text('Style'), Wrap(spacing: 6, children: [for (final v in ['info', 'promo', 'success', 'warning']) ChoiceChip(label: Text(v), selected: style == v, onSelected: (_) => set(() => style = v))]),
        const Text('Où'), Wrap(spacing: 6, children: [for (final v in ['home', 'login', 'all']) ChoiceChip(label: Text(v), selected: place == v, onSelected: (_) => set(() => place = v))]),
        const Text('Plateforme'), Wrap(spacing: 6, children: [for (final v in ['all', 'web', 'mobile']) ChoiceChip(label: Text(v), selected: plat == v, onSelected: (_) => set(() => plat = v))]),
        TextField(controller: starts, decoration: const InputDecoration(labelText: 'Début (AAAA-MM-JJ, facultatif)')), TextField(controller: ends, decoration: const InputDecoration(labelText: 'Fin (AAAA-MM-JJ, facultatif)')),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), value: active, onChanged: (v) => set(() => active = v)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))])));
    if (ok != true || !mounted) return;
    await guard(context, () async {
      await rpc('admin_upsert_banner', {'p_id': b?['id'], 'p_title': title.text.trim(), 'p_body': body.text.trim(), 'p_cta_label': cta.text.trim(), 'p_cta_url': url.text.trim(), 'p_style': style, 'p_placement': place, 'p_platform': plat, 'p_active': active,
        'p_starts': starts.text.trim().isEmpty ? null : '${starts.text.trim()}T00:00:00Z', 'p_ends': ends.text.trim().isEmpty ? null : '${ends.text.trim()}T23:59:59Z'});
      ref.invalidate(bannersAdminP); ref.invalidate(brandingP);
    }, ok: 'Bannière enregistrée');
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final br = ref.watch(brandingP).valueOrNull;
    if (br != null) load(br);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('Identité de la plateforme'),
      KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Container(width: 90, height: 60, alignment: Alignment.center, decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(14)), child: logoUrl.isEmpty ? const KLogo(height: 44) : Image.network(logoUrl, height: 44, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image))), const SizedBox(width: 12),
          Expanded(child: KButton('Changer le logo', secondary: true, icon: Icons.image_outlined, onPressed: uploadLogo))]),
        if (logoUrl.isNotEmpty) TextButton(onPressed: () => setState(() => logoUrl = ''), child: const Text('Revenir au logo d\'origine')),
        const SizedBox(height: 10), KField(appName, 'Nom de la plateforme', icon: Icons.badge_outlined), KField(tagline, 'Slogan', icon: Icons.short_text),
        Text('Apparence par défaut (pour les utilisateurs qui n\'ont pas encore choisi)', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 6),
        Chips([for (final k in palettes.keys) k.name], defStyle, (v) => setState(() => defStyle = v), labelOf: (v) => palettes[KStyle.values.firstWhere((x) => x.name == v)]!.label),
        const SizedBox(height: 12), KButton('Enregistrer l\'identité', loading: busy, onPressed: saveBranding),
      ])),
      const Section('Mode maintenance'),
      KCard(child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Activer la maintenance', style: TextStyle(color: p.text)), subtitle: Text('Bloque les opérations d\'argent et affiche un message aux clients (les administrateurs restent actifs).', style: TextStyle(color: p.muted, fontSize: 11.5)), value: maint, onChanged: (v) => setState(() => maint = v)),
        KField(maintMsg, 'Message affiché', lines: 2),
        KButton('Appliquer', secondary: true, onPressed: () => guard(context, () async { await rpc('admin_set_setting', {'p_key': 'maintenance', 'p_value': {'enabled': maint, 'message': maintMsg.text.trim()}, 'p_reason': maint ? 'Activation de la maintenance' : 'Fin de la maintenance'}); ref.invalidate(brandingP); }, ok: maint ? 'Maintenance activée' : 'Maintenance désactivée')),
      ])),
      const BannerMediaManager(),
      Section('Bannières', trailing: TextButton.icon(onPressed: () => editBanner(null), icon: const Icon(Icons.add), label: const Text('Nouvelle'))),
      asyncBody(ref.watch(bannersAdminP), (rows) => Column(children: [
        if (rows.isEmpty) Text('Aucune bannière. Elles s\'affichent sur l\'accueil et/ou la page de connexion, sur le web et/ou le mobile.', style: TextStyle(color: p.muted, fontSize: 12)),
        for (final b in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(onTap: () => editBanner(b), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(b['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${b['style']} · ${b['placement']} · ${b['platform']} · ${b['active'] == true ? 'active' : 'désactivée'}', style: TextStyle(color: p.muted, fontSize: 11))])),
          IconButton(icon: Icon(Icons.delete_outline, color: p.negative), onPressed: () => guard(context, () async { await rpc('admin_delete_banner', {'p_id': b['id']}); ref.invalidate(bannersAdminP); ref.invalidate(brandingP); }, ok: 'Supprimée')),
        ]))),
      ])),
      const Section('Annonce à tous les utilisateurs'),
      KButton('Envoyer une notification à tous', secondary: true, icon: Icons.campaign_outlined, onPressed: () async {
        final t = await promptDialog(context, 'Titre'); if (t == null || t.isEmpty || !context.mounted) return;
        final b = await promptDialog(context, 'Message'); if (b == null || !context.mounted) return;
        if (!await confirmDialog(context, 'Confirmer', 'Envoyer à tous les utilisateurs actifs ?') || !context.mounted) return;
        await guard(context, () async { final c = await rpc('admin_broadcast', {'p_title': t, 'p_body': b, 'p_user': null}); if (context.mounted) context.toast('Envoyé à $c utilisateurs'); });
      }),
      const Section('Canaux officiels'),
      KButton('Modifier les liens (WhatsApp, Facebook, etc.)', secondary: true, icon: Icons.link, onPressed: () async {
        final cur = Map<String, dynamic>.from(((ref.read(settingsP).valueOrNull?['official_channels']) as Map?) ?? {});
        final keys = ['whatsapp', 'telegram', 'instagram', 'facebook', 'x', 'youtube', 'website'];
        final c = {for (final k in keys) k: TextEditingController(text: s(cur[k]))};
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Canaux officiels'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final k in keys) TextField(controller: c[k], decoration: InputDecoration(labelText: k))])),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))]));
        if (ok != true || !context.mounted) return;
        await guard(context, () async { await rpc('admin_set_setting', {'p_key': 'official_channels', 'p_value': {for (final k in keys) k: c[k]!.text.trim()}, 'p_reason': 'Canaux officiels'}); ref.invalidate(settingsP); }, ok: 'Enregistré');
      }),
    ]);
  }
}

// ============================ ÉQUIPE ET SÉCURITÉ ============================
class AdminTeam extends ConsumerWidget {
  final VoidCallback onLock;
  const AdminTeam({super.key, required this.onLock});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Section('Administrateurs', trailing: TextButton.icon(onPressed: () async {
        final e = await promptDialog(context, 'E-mail du nouvel administrateur', type: TextInputType.emailAddress); if (e == null || e.isEmpty || !context.mounted) return;
        await guard(context, () async { await rpc('admin_add_admin', {'p_email': e}); ref.invalidate(adminsP); }, ok: 'Administrateur ajouté (actif dès son inscription)');
      }, icon: const Icon(Icons.add), label: const Text('Ajouter'))),
      asyncBody(ref.watch(adminsP), (rows) => Column(children: [
        for (final a in rows.cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(pad: const EdgeInsets.all(12), child: Row(children: [
          KAvatar(url: a['avatar_url'] as String?, name: s(a['name']), radius: 22), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(a['name']).isEmpty ? s(a['email']) : s(a['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text(s(a['email']), style: TextStyle(color: p.muted, fontSize: 11.5)), Text(a['registered'] == true ? (a['has_role'] == true ? 'Rôle admin actif' : 'Inscrit, rôle en attente') : 'Pas encore inscrit', style: TextStyle(color: p.muted, fontSize: 11))])),
          IconButton(icon: Icon(Icons.person_remove_outlined, color: p.negative), onPressed: () async { if (!await confirmDialog(context, 'Retirer cet administrateur ?', s(a['email'])) || !context.mounted) return; await guard(context, () async { await rpc('admin_remove_admin', {'p_email': a['email']}); ref.invalidate(adminsP); }, ok: 'Retiré'); }),
        ]))),
      ])),
      const Section('Sécurité de l\'accès'),
      KCard(child: Column(children: [
        KButton('Changer le code du panneau', secondary: true, icon: Icons.key_outlined, onPressed: () async {
          final o = TextEditingController(), nw = TextEditingController();
          final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Changer le code'), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: o, obscureText: true, decoration: const InputDecoration(labelText: 'Code actuel')), TextField(controller: nw, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau code (8 caractères minimum)'))]),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Changer'))]));
          if (ok != true || !context.mounted) return;
          await guard(context, () async { await rpc('admin_change_code', {'p_old': o.text, 'p_new': nw.text}); }, ok: 'Code modifié');
        }),
        const SizedBox(height: 8), KButton('Verrouiller maintenant', secondary: true, icon: Icons.lock_outline, onPressed: onLock),
        const SizedBox(height: 8), Text('L\'accès exige: un compte avec le rôle administrateur, le code, et une session limitée à 60 minutes. 5 erreurs de code bloquent l\'accès 15 minutes. Chaque action est journalisée.', style: TextStyle(color: p.muted, fontSize: 11.5)),
      ])),
    ]);
  }
}

// ============================ PRODUITS NUMÉRIQUES (stock, vendeurs, livraison instantanée) ============================
final stockOverviewP = FutureProvider.autoDispose<List>((ref) async => (await rpc('admin_stock_overview')) as List);

class AdminProducts extends ConsumerWidget {
  const AdminProducts({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    Future<void> editProduct(Map? pr) async {
      final vendor = TextEditingController(text: s(pr?['vendor']).isEmpty ? 'KATKOB' : s(pr?['vendor'])), name = TextEditingController(text: s(pr?['name'])), desc = TextEditingController(text: s(pr?['description'])),
          price = TextEditingController(text: pr == null ? '' : '${pr['price']}'), vendorEmail = TextEditingController(), comm = TextEditingController(text: pr == null ? '10' : '${pr['commission']}');
      String cur = s(pr?['currency']).isEmpty ? 'USD' : s(pr?['currency']), kind = s(pr?['kind']).isEmpty ? 'code' : s(pr?['kind']), owner = s(pr?['owner']).isEmpty ? 'katkob' : s(pr?['owner']);
      bool avail = pr == null ? true : pr['available'] == true;
      final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        title: Text(pr == null ? 'Nouveau produit' : 'Modifier le produit'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom')), TextField(controller: vendor, decoration: const InputDecoration(labelText: 'Marque / vendeur affiché')),
          TextField(controller: desc, decoration: const InputDecoration(labelText: 'Description')), TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Prix')),
          Wrap(spacing: 6, children: [for (final c in ['USD', 'HTG']) ChoiceChip(label: Text(c), selected: cur == c, onSelected: (_) => set(() => cur = c))]),
          const Text('Livraison'), Wrap(spacing: 6, children: [for (final c in ['code', 'file']) ChoiceChip(label: Text(c == 'code' ? 'Code / licence' : 'Fichier'), selected: kind == c, onSelected: (_) => set(() => kind = c))]),
          const Text('Propriétaire'), Wrap(spacing: 6, children: [for (final c in ['katkob', 'vendor']) ChoiceChip(label: Text(c == 'katkob' ? 'KATKOB' : 'Vendeur externe'), selected: owner == c, onSelected: (_) => set(() => owner = c))]),
          if (owner == 'vendor') ...[TextField(controller: vendorEmail, decoration: const InputDecoration(labelText: 'E-mail du vendeur (compte KATKOB)')), TextField(controller: comm, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Commission KATKOB (%)'))],
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Disponible à la vente'), value: avail, onChanged: (v) => set(() => avail = v)),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))])));
      if (ok != true || !context.mounted) return;
      await guard(context, () async {
        final id = await rpc('admin_upsert_product', {'p_id': pr?['id'], 'p_vendor': vendor.text.trim(), 'p_name': name.text.trim(), 'p_desc': desc.text.trim(), 'p_price': num.parse(price.text), 'p_currency': cur, 'p_available': avail});
        String? vid;
        if (owner == 'vendor' && vendorEmail.text.trim().isNotEmpty) {
          final f = await rpc('admin_users_v2', {'p_search': vendorEmail.text.trim(), 'p_filter': 'all', 'p_limit': 1, 'p_offset': 0}) as List;
          if (f.isEmpty) throw 'Vendeur introuvable: il doit avoir un compte KATKOB.';
          vid = s((f.first as Map)['id']);
        }
        await rpc('admin_set_product_delivery', {'p_id': id, 'p_kind': kind, 'p_owner': owner, 'p_vendor': vid, 'p_commission': num.tryParse(comm.text) ?? 0});
        ref.invalidate(stockOverviewP);
      }, ok: 'Produit enregistré');
    }
    Future<void> addStock(Map pr) async {
      if (pr['kind'] == 'file') {
        final x = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (x == null || !context.mounted) return;
        await guard(context, () async {
          final path = '${pr['id']}/${DateTime.now().millisecondsSinceEpoch}.jpg';
          await sb.storage.from('digital').uploadBinary(path, await x.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/jpeg'));
          await rpc('admin_add_stock', {'p_product': pr['id'], 'p_secrets': null, 'p_files': [path]}); ref.invalidate(stockOverviewP);
        }, ok: 'Fichier ajouté au stock (image)');
        return;
      }
      final c = TextEditingController();
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text('Ajouter du stock — ${pr['name']}'), content: TextField(controller: c, minLines: 6, maxLines: 12, decoration: const InputDecoration(hintText: 'Un code / une licence par ligne')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ajouter'))]));
      if (ok != true || !context.mounted) return;
      await guard(context, () async { final n_ = await rpc('admin_add_stock', {'p_product': pr['id'], 'p_secrets': c.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(), 'p_files': null}); ref.invalidate(stockOverviewP); if (context.mounted) context.toast('$n_ unité(s) ajoutée(s)'); });
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Chaque unité de stock n\'est livrée qu\'une seule fois, instantanément, après débit du portefeuille. Les produits de vendeurs reversent le prix moins votre commission à leur portefeuille.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 10), KButton('Nouveau produit', icon: Icons.add, onPressed: () => editProduct(null)),
      asyncBody(ref.watch(stockOverviewP), (rows) => Column(children: [
        for (final r in rows.cast<Map>()) Padding(padding: const EdgeInsets.only(top: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(s(r['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800))), Text(money(r['price'], s(r['currency'])), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800))]),
          Text('${r['owner']} · ${r['kind'] == 'file' ? 'fichier' : 'code'} · stock ${r['stock']} · vendus ${r['sold']} · ${r['available'] == true ? 'en vente' : 'masqué'}', style: TextStyle(color: p.muted, fontSize: 11.5)),
          Row(children: [TextButton(onPressed: () => addStock(r), child: const Text('Ajouter du stock')), TextButton(onPressed: () => editProduct(r), child: const Text('Modifier'))]),
        ]))),
      ])),
    ]);
  }
}
