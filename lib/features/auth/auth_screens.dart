import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

class Logo extends ConsumerWidget {
  final double size;
  const Logo({super.key, this.size = 56});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: size, height: size, decoration: BoxDecoration(color: p.primary, borderRadius: BorderRadius.circular(size * .32)), child: Center(child: Text('K', style: TextStyle(color: p.onPrimary, fontSize: size * .6, fontWeight: FontWeight.w900)))),
      const SizedBox(width: 12),
      Text('KATKOB', style: TextStyle(color: p.text, fontSize: size * .5, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
    ]);
  }
}

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});
  @override
  ConsumerState<SplashScreen> createState() => _SplashState();
}
class _SplashState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      final seen = ref.read(prefsProvider).getBool('onboarded') ?? false;
      context.go(seen ? '/login' : '/onboarding');
    });
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Scaffold(backgroundColor: p.bg, body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Logo(size: 72), const SizedBox(height: 14), Text(L.t('tagline'), style: TextStyle(color: p.muted, fontSize: 16))])));
  }
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnbState();
}
class _OnbState extends ConsumerState<OnboardingScreen> {
  final pc = PageController();
  int i = 0;
  static const pages = [
    (Icons.account_balance_wallet_outlined, 'Un wallet pour tout', 'Gardez, envoyez et recevez de l\'argent en HTG et en USD.'),
    (Icons.credit_card, 'Cartes et paiements', 'Payez en ligne et chez les marchands avec une carte prépayée émise par un partenaire.'),
    (Icons.groups_outlined, 'Parrainez, gagnez', 'Invitez vos proches et recevez une part des frais sur leurs opérations confirmées.'),
  ];
  Future<void> done() async {
    await ref.read(prefsProvider).setBool('onboarded', true);
    if (mounted) context.go('/login');
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(children: [
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: done, child: Text('Passer', style: TextStyle(color: p.muted)))),
          Expanded(
            child: PageView(controller: pc, onPageChanged: (v) => setState(() => i = v), children: [
              for (final pg in pages)
                Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(width: 140, height: 140, decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(44)), child: Icon(pg.$1, size: 64, color: p.primary)),
                  const SizedBox(height: 32),
                  Text(pg.$2, textAlign: TextAlign.center, style: TextStyle(color: p.text, fontSize: 26, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  Text(pg.$3, textAlign: TextAlign.center, style: TextStyle(color: p.muted, fontSize: 16, height: 1.4)),
                ])),
            ]),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var k = 0; k < pages.length; k++) Container(margin: const EdgeInsets.all(4), width: k == i ? 24 : 8, height: 8, decoration: BoxDecoration(color: k == i ? p.primary : p.surface2, borderRadius: BorderRadius.circular(8)))]),
          Padding(padding: const EdgeInsets.all(24), child: KButton(i == pages.length - 1 ? 'Commencer' : 'Suivant', onPressed: () => i == pages.length - 1 ? done() : pc.nextPage(duration: const Duration(milliseconds: 250), curve: Curves.easeOut))),
        ]),
      ),
    );
  }
}

class _AuthShell extends ConsumerWidget {
  final String title;
  final List<Widget> children;
  const _AuthShell(this.title, this.children);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 12), const Center(child: Logo()), const SizedBox(height: 28),
        Text(title, style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800)), const SizedBox(height: 18), ...children,
      ])))),
    );
  }
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginState();
}
class _LoginState extends ConsumerState<LoginScreen> {
  final email = TextEditingController(), pass = TextEditingController(), otp = TextEditingController();
  bool busy = false, otpMode = false, otpSent = false;
  Future<void> go() async {
    setState(() => busy = true);
    await guard(context, () async {
      if (!otpMode) {
        await sb.auth.signInWithPassword(email: email.text.trim(), password: pass.text);
      } else if (!otpSent) {
        await sb.auth.signInWithOtp(email: email.text.trim());
        setState(() => otpSent = true);
      } else {
        await sb.auth.verifyOTP(email: email.text.trim(), token: otp.text.trim(), type: OtpType.email);
      }
      if (sb.auth.currentSession != null) {
        try { await rpc('log_security_event', {'p_event': 'login', 'p_detail': {'web': kIsWeb}}); } catch (_) {}
      }
    });
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return _AuthShell(L.t('login'), [
      KField(email, L.t('email'), type: TextInputType.emailAddress, icon: Icons.mail_outline),
      if (!otpMode) KField(pass, L.t('password'), obscure: true, icon: Icons.lock_outline),
      if (otpMode && otpSent) KField(otp, 'Code reçu par e-mail', type: TextInputType.number, icon: Icons.pin_outlined),
      KButton(otpMode ? (otpSent ? 'Valider le code' : 'Recevoir un code') : L.t('login'), loading: busy, onPressed: go),
      const SizedBox(height: 8),
      TextButton(onPressed: () => setState(() { otpMode = !otpMode; otpSent = false; }), child: Text(otpMode ? 'Utiliser mon mot de passe' : 'Connexion par code OTP (e-mail)', style: TextStyle(color: p.primary))),
      TextButton(onPressed: () => context.go('/forgot'), child: Text('Mot de passe oublié ?', style: TextStyle(color: p.muted))),
      const SizedBox(height: 12),
      KButton(L.t('register'), secondary: true, onPressed: () => context.go('/register')),
      const SizedBox(height: 18),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final l in ['fr', 'ht', 'en']) TextButton(onPressed: () => ref.read(langProvider.notifier).set(l), child: Text(l.toUpperCase(), style: TextStyle(color: ref.read(langProvider) == l ? p.primary : p.muted)))]),
    ]);
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});
  @override
  ConsumerState<RegisterScreen> createState() => _RegState();
}
class _RegState extends ConsumerState<RegisterScreen> {
  final name = TextEditingController(), email = TextEditingController(), phone = TextEditingController(), pass = TextEditingController(), refc = TextEditingController();
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final q = Uri.base.queryParameters['ref'];
    if (q != null) refc.text = q.toUpperCase();
  }
  Future<void> go() async {
    if (name.text.trim().isEmpty || pass.text.length < 8) { context.toast('Nom requis et mot de passe de 8 caractères minimum.'); return; }
    setState(() => busy = true);
    await guard(context, () async {
      final r = await sb.auth.signUp(email: email.text.trim(), password: pass.text, data: {'full_name': name.text.trim(), 'phone': phone.text.trim(), 'referral_code': refc.text.trim(), 'locale': ref.read(langProvider)});
      if (r.session == null && mounted) { context.toast('Compte créé. Confirmez votre e-mail puis connectez-vous.'); context.go('/login'); }
    });
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return _AuthShell(L.t('register'), [
      KField(name, L.t('name'), icon: Icons.person_outline),
      KField(email, L.t('email'), type: TextInputType.emailAddress, icon: Icons.mail_outline),
      KField(phone, '${L.t('phone')} (+509…)', type: TextInputType.phone, icon: Icons.phone_outlined),
      KField(pass, '${L.t('password')} (8+)', obscure: true, icon: Icons.lock_outline),
      KField(refc, 'Code de parrainage (facultatif)', icon: Icons.card_giftcard),
      KButton(L.t('register'), loading: busy, onPressed: go),
      TextButton(onPressed: () => context.go('/login'), child: Text(L.t('login'), style: TextStyle(color: p.primary))),
    ]);
  }
}

class ForgotScreen extends ConsumerStatefulWidget {
  const ForgotScreen({super.key});
  @override
  ConsumerState<ForgotScreen> createState() => _ForgotState();
}
class _ForgotState extends ConsumerState<ForgotScreen> {
  final email = TextEditingController();
  bool busy = false;
  @override
  Widget build(BuildContext context) => _AuthShell('Mot de passe oublié', [
        KField(email, L.t('email'), type: TextInputType.emailAddress, icon: Icons.mail_outline),
        KButton('Envoyer le lien', loading: busy, onPressed: () async {
          setState(() => busy = true);
          await guard(context, () => sb.auth.resetPasswordForEmail(email.text.trim()), ok: 'Si le compte existe, un e-mail a été envoyé.');
          if (mounted) setState(() => busy = false);
        }),
        TextButton(onPressed: () => context.go('/login'), child: Text(L.t('login'))),
      ]);
}
