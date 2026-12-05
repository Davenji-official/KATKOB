import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/banners.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';

class Logo extends ConsumerWidget {
  final double size;
  const Logo({super.key, this.size = 56});
  @override
  Widget build(BuildContext context, WidgetRef ref) => KLogo(height: size);
}

// ---------- Lancement premium animé (affiché à CHAQUE ouverture) ----------
class _SplashPainter extends CustomPainter {
  final double t;
  final Color a, b;
  _SplashPainter(this.t, this.a, this.b);
  @override
  void paint(Canvas c, Size s) {
    final ctr = Offset(s.width / 2, s.height * .42);
    final base = math.min(s.width, s.height) * .22;
    // halo
    c.drawCircle(ctr, base * (1.6 + .25 * math.sin(t * math.pi * 2)), Paint()..shader = RadialGradient(colors: [a.withAlpha(70), a.withAlpha(0)]).createShader(Rect.fromCircle(center: ctr, radius: base * 2.2)));
    // anneaux qui se propagent
    for (var i = 0; i < 3; i++) {
      final ph = ((t * 1.4) + i / 3) % 1.0;
      c.drawCircle(ctr, base * (.9 + ph * 1.9), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6..color = a.withAlpha((120 * (1 - ph)).round()));
    }
    // points en orbite
    final fade = t < .15 ? t / .15 : (t > .85 ? (1 - t) / .15 : 1.0);
    for (var i = 0; i < 14; i++) {
      final ang = t * math.pi * 2 * 1.2 + i * math.pi * 2 / 14;
      final rad = base * (1.35 + .12 * math.sin(i + t * 6));
      final pt = ctr + Offset(math.cos(ang), math.sin(ang) * .55) * rad;
      c.drawCircle(pt, 2.2 + (i % 3), Paint()..color = (i.isEven ? a : b).withAlpha((200 * fade).round()));
    }
  }
  @override
  bool shouldRepaint(covariant _SplashPainter o) => o.t != t;
}

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});
  @override
  ConsumerState<SplashScreen> createState() => _SplashState();
}
class _SplashState extends ConsumerState<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 3400));
  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    final last = prefs.getInt('last_open');
    final days = last == null ? 0 : DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last)).inDays;
    Future.microtask(() => ref.read(absenceDaysProvider.notifier).state = days);
    prefs.setInt('last_open', DateTime.now().millisecondsSinceEpoch);
    ctl.forward().whenComplete(() {
      if (!mounted) return;
      final logged = sb.auth.currentSession != null;
      final seen = prefs.getBool('onboarded') ?? false;
      context.go(logged ? '/home' : (seen ? '/login' : '/onboarding'));
    });
  }
  @override
  void dispose() { ctl.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Scaffold(
      backgroundColor: p.bg,
      body: AnimatedBuilder(animation: ctl, builder: (c, _) {
        final t = ctl.value;
        final logoIn = Curves.easeOutBack.transform(Interval(.08, .5).transform(t));
        final logoOp = Curves.easeOut.transform(Interval(.05, .32).transform(t));
        final sweep = Interval(.45, .85, curve: Curves.easeInOut).transform(t);
        final tag = Curves.easeOut.transform(Interval(.55, .85).transform(t));
        final bar = Interval(.1, .95, curve: Curves.easeInOut).transform(t);
        return Stack(children: [
          Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(0, -.25), radius: 1.1, colors: [Color.lerp(p.bg, p.primary, p.dark ? .14 : .10)!, p.bg])))),
          Positioned.fill(child: CustomPaint(painter: _SplashPainter(t, p.primary, p.accent))),
          Align(alignment: const Alignment(0, -.16), child: Opacity(opacity: logoOp, child: Transform.scale(scale: .55 + .45 * logoIn, child: ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (r) => LinearGradient(begin: Alignment(-1.6 + 3.2 * sweep, -.4), end: Alignment(-.6 + 3.2 * sweep, .4), colors: [Colors.transparent, Colors.white.withAlpha(170), Colors.transparent]).createShader(r),
            child: FractionallySizedBox(widthFactor: .62, child: Image.asset('assets/images/logo.png', fit: BoxFit.contain, filterQuality: FilterQuality.high)),
          )))),
          Align(alignment: const Alignment(0, .42), child: Opacity(opacity: tag, child: Transform.translate(offset: Offset(0, 12 * (1 - tag)), child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(L.t('tagline').toUpperCase(), style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 3 + 4 * (1 - tag))),
            const SizedBox(height: 10), Container(width: 120, height: 2, decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, p.primary, Colors.transparent]))),
          ])))),
          Positioned(left: 48, right: 48, bottom: 64, child: Column(children: [
            ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: bar, minHeight: 3, backgroundColor: p.surface2, color: p.primary)),
            const SizedBox(height: 14), Text('Powered by FIBRAXA', style: TextStyle(color: p.muted, fontSize: 11, letterSpacing: 2)),
          ])),
        ]);
      }),
    );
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
                  Container(width: 150, height: 150, decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(44)), child: pg.$2.startsWith('Un wallet') ? const Padding(padding: EdgeInsets.all(14), child: KLogo(height: 100)) : Icon(pg.$1, size: 64, color: p.primary)),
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
        const BannerStrip(placement: 'login'),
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
