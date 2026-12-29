import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api.dart';

/// « Mes gains »: ce qui est à KATKOB, ce qu'il dépense, et l'argent des clients. Actualisé toutes les 30 s.
class AdminGains extends StatefulWidget {
  const AdminGains({super.key});
  @override
  State<AdminGains> createState() => _AdminGainsState();
}

class _AdminGainsState extends State<AdminGains> {
  int period = 1;
  double rate = 130, ppOut = 2.5, ppIn = 0;
  Map? d;
  String? error;
  Timer? timer;

  static const labels = {
    'card_creation_fee': 'Création de cartes', 'card_load': 'Recharge de cartes', 'card_unload': 'Retrait depuis carte',
    'withdrawal': 'Retraits', 'deposit': 'Dépôts', 'fx_leg': 'Dépôts avec change', 'transfer': 'Transferts',
    'merchant_payment': 'Paiements marchands', 'bulk_payment': 'Paiements groupés', 'digital': 'Produits numériques',
  };

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    final now = DateTime.now();
    final since = [DateTime(now.year, now.month, now.day), DateTime(now.year, now.month), DateTime(2000)][period];
    try {
      final r = await rpc('admin_gains', {'p_since': since.toUtc().toIso8601String()});
      if (mounted) setState(() { d = r as Map; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  double n(dynamic v) => double.tryParse('$v') ?? 0;
  double usd(dynamic v, dynamic cur) => cur == 'HTG' ? n(v) / rate : n(v);
  String f(double v) => '${v.toStringAsFixed(2)} \$';

  Widget line(String a, String b, {bool bold = false}) {
    final st = TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w400, fontSize: bold ? 17 : 14);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [Expanded(child: Text(a, style: st)), Text(b, style: st)]));
  }

  Widget box(String title, String help, List<Widget> rows) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(help, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            ...rows,
          ]),
        ),
      );

  Widget input(String label, double value, void Function(double) set) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: TextFormField(
            initialValue: '$value',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label),
            onChanged: (t) {
              final v = double.tryParse(t.replaceAll(',', '.'));
              if (v != null && v >= 0) setState(() => set(v));
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (d == null) return Center(child: error == null ? const CircularProgressIndicator() : Text(error!));
    final m = d!;
    List list(String k) => (m[k] as List?) ?? [];
    double volume(List<String> types) => list('volumes').where((x) => types.contains(x['type'])).fold(0.0, (s, x) => s + usd(x['total'], x['currency']));
    final revenue = list('revenus').fold(0.0, (s, x) => s + usd(x['total'], x['currency']));
    final cardCost = n(m['cartes']['cout']);
    final loadCost = n(m['recharges']['n']) * 1.5 + n(m['recharges']['total']) * 0.02;
    final sponsors = list('parrains').fold(0.0, (s, x) => s + usd(x['total'], x['currency']));
    final gifts = volume(['cashback', 'reward']);
    final gateway = volume(['withdrawal']) * ppOut / 100 + volume(['deposit', 'fx_leg']) * ppIn / 100;
    final costs = cardCost + loadCost + sponsors + gifts + gateway;
    final wallets = list('clients').fold(0.0, (s, x) => s + usd(x['total'], x['currency']));
    return ListView(padding: const EdgeInsets.all(12), children: [
      const GatewaySwitch(),
      SegmentedButton<int>(
        segments: const [ButtonSegment(value: 0, label: Text('Aujourd’hui')), ButtonSegment(value: 1, label: Text('Ce mois')), ButtonSegment(value: 2, label: Text('Tout'))],
        selected: {period},
        onSelectionChanged: (s) { setState(() => period = s.first); load(); },
      ),
      if (error != null) Text('Actualisation impossible: $error'),
      box('Ce qui reste à KATKOB (estimation)', 'Frais encaissés moins les dépenses ci-dessous.', [line('Gain', f(revenue - costs), bold: true)]),
      box('1. Ce que je gagne', 'Les frais payés par les clients.', [
        for (final x in list('revenus')) line('${labels[x['type']] ?? x['type']} (${x['n']}) ${x['currency']}', f(usd(x['total'], x['currency']))),
        line('Total', f(revenue), bold: true),
      ]),
      box('2. Ce que je dépense', 'ZiiroPay et PlopPlop sont estimés avec les tarifs saisis.', [
        line('ZiiroPay: ${m['cartes']['n']} carte(s)', f(cardCost)),
        line('ZiiroPay: ${m['recharges']['n']} recharge(s)', f(loadCost)),
        line('PlopPlop', f(gateway)),
        line('Parrains, ambassadeurs, Élite', f(sponsors)),
        line('Cashback et récompenses', f(gifts)),
        line('Total', f(costs), bold: true),
      ]),
      box('3. L’argent des clients: PAS à moi', 'Je dois pouvoir le rendre à tout moment.', [
        line('Dans les portefeuilles', f(wallets), bold: true),
        line('Sur les cartes (chez ZiiroPay)', f(n(m['dans_cartes']))),
      ]),
      box('Mes tarifs pour le calcul', 'Ces valeurs ne changent aucun prix.', [
        Row(children: [input('Gourdes pour 1 \$', rate, (v) { if (v > 0) rate = v; }), input('PlopPlop retrait %', ppOut, (v) => ppOut = v), input('PlopPlop dépôt %', ppIn, (v) => ppIn = v)]),
      ]),
      const Text('Non compris: écart de change, hébergement, publicité, impôts, frais de carte à l’étranger.', style: TextStyle(fontSize: 12)),
    ]);
  }
}

/// Un seul choix de passerelle pour les dépôts et les retraits.
class GatewaySwitch extends StatefulWidget {
  const GatewaySwitch({super.key});
  @override
  State<GatewaySwitch> createState() => _GatewaySwitchState();
}

class _GatewaySwitchState extends State<GatewaySwitch> {
  Map? choice;
  String message = '';

  @override
  void initState() {
    super.initState();
    save({});
  }

  Future<void> save(Map<String, dynamic> change) async {
    try {
      final r = await rpc('admin_gateway_choice', change) as Map;
      if (mounted) setState(() { choice = r; message = change.isEmpty ? '' : 'Enregistré'; });
    } catch (e) {
      if (mounted) setState(() => message = 'Échec: $e');
    }
  }

  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Passerelle de paiement', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const Text('Dépôts et retraits ensemble'),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'plopplop', label: Text('PlopPlop')), ButtonSegment(value: 'freda', label: Text('Freda Pay'))],
          selected: {'${choice?['withdrawal'] ?? 'plopplop'}'},
          onSelectionChanged: choice == null ? null : (v) => save({'p_deposit': v.first, 'p_withdrawal': v.first}),
        ),
        if (message.isNotEmpty) Text(message),
      ])));
}
