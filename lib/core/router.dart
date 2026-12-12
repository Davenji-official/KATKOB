import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'api.dart';
import '../features/auth/auth_screens.dart';
import '../features/shell/shell.dart';
import '../features/wallet/wallet_screens.dart';
import '../features/wallet/convert_screen.dart';
import '../features/wallet/coupon_screen.dart';
import '../features/cards/issuance_screen.dart';
import '../features/payments/payments_screens.dart';
import '../features/services/services_screens.dart';
import '../features/rewards/rewards_screens.dart';
import '../features/referral/referral_screen.dart';
import '../features/business/business_screens.dart';
import '../features/account/account_screens.dart';
import '../features/admin/admin_screen.dart';

class _Refresh extends ChangeNotifier {
  late final StreamSubscription _sub;
  _Refresh(Stream<dynamic> s) {
    _sub = s.listen((_) => notifyListeners());
  }
  @override
  void dispose() { _sub.cancel(); super.dispose(); }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _Refresh(sb.auth.onAuthStateChange);
  ref.onDispose(refresh.dispose);
  const pub = ['/splash', '/onboarding', '/login', '/register', '/forgot'];
  GoRoute r(String path, Widget Function() b) => GoRoute(path: path, builder: (c, s) => b());
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (ctx, state) {
      final logged = sb.auth.currentSession != null;
      final loc = state.matchedLocation;
      if (!logged && !pub.contains(loc)) return '/login';
      if (logged && loc != '/splash' && pub.contains(loc)) return '/home';
      return null;
    },
    routes: [
      r('/splash', () => const SplashScreen()),
      r('/onboarding', () => const OnboardingScreen()),
      r('/login', () => const LoginScreen()),
      r('/register', () => const RegisterScreen()),
      r('/forgot', () => const ForgotScreen()),
      r('/home', () => const ShellScreen()),
      r('/operations', () => const OperationsScreen()),
      r('/deposit', () => const MoneyMoveScreen(deposit: true)),
      r('/withdraw', () => const MoneyMoveScreen(deposit: false)),
      r('/convert', () => const ConvertScreen()),
      r('/coupon', () => const CouponScreen()),
      GoRoute(path: '/send', builder: (c, s) => SendScreen(prefill: s.extra as String?)),
      GoRoute(path: '/receipt', builder: (c, s) => ReceiptScreen(tx: s.extra as Map<String, dynamic>)),
      r('/receive', () => const ReceiveScreen()),
      r('/pay', () => const PayCodeScreen()),
      r('/request', () => const PaymentRequestScreen()),
      r('/split', () => const SplitScreen()),
      r('/services', () => const ServicesScreen()),
      GoRoute(path: '/service/:kind', builder: (c, s) => ServiceOrderScreen(kind: s.pathParameters['kind']!)),
      r('/digital', () => const DigitalScreen()),
      r('/subscriptions', () => const SubscriptionsScreen()),
      r('/rewards', () => const RewardsScreen()),
      r('/referral', () => const ReferralScreen()),
      r('/business', () => const BusinessListScreen()),
      GoRoute(path: '/business/:id', builder: (c, s) => BusinessDetailScreen(id: s.pathParameters['id']!)),
      r('/notifications', () => const NotificationsScreen()),
      r('/support', () => const SupportScreen()),
      GoRoute(path: '/ticket/:id', builder: (c, s) => TicketScreen(id: s.pathParameters['id']!)),
      r('/kyc', () => const KycScreen()),
      r('/security', () => const SecurityScreen()),
      r('/appearance', () => const AppearanceScreen()),
      r('/profile', () => const ProfileEditScreen()),
      r('/card/new', () => const CardIssuanceScreen()),
      r('/admin', () => const AdminScreen()),
    ],
  );
});
