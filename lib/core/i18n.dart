class L {
  static String lang = 'fr';
  static String t(String k) => _m[lang]?[k] ?? _m['fr']![k] ?? k;
  static const _m = <String, Map<String, String>>{
    'fr': {
      'hello': 'Bonjour', 'balance': 'Solde', 'available': 'Disponible', 'pending': 'En attente', 'reserved': 'Réservé',
      'send': 'Envoyer', 'receive': 'Recevoir', 'deposit': 'Dépôt', 'withdraw': 'Retrait', 'request': 'Demander', 'pay': 'Payer',
      'home': 'Accueil', 'stats': 'Analyses', 'cards': 'Cartes', 'settings': 'Profil', 'history': 'Historique',
      'recent': 'Dernières opérations', 'see_all': 'Tout voir', 'quick_send': 'Envoi rapide', 'goals': 'Objectifs', 'budget': 'Budget',
      'login': 'Se connecter', 'register': 'Créer un compte', 'logout': 'Se déconnecter', 'email': 'E-mail', 'password': 'Mot de passe',
      'name': 'Nom complet', 'phone': 'Téléphone', 'amount': 'Montant', 'note': 'Motif (facultatif)', 'confirm': 'Confirmer', 'cancel': 'Annuler',
      'fees': 'Frais', 'total': 'Total', 'recipient': 'Bénéficiaire', 'success': 'Opération confirmée', 'config_required': 'Configuration requise',
      'unavailable': 'Indisponible', 'operational': 'Opérationnel', 'tagline': 'Plus qu\'un wallet.', 'empty': 'Rien à afficher pour le moment.',
      'services': 'Services', 'rewards': 'Récompenses', 'savings': 'Épargne', 'referral': 'Parrainage', 'business': 'Entreprise',
      'notifications': 'Notifications', 'support': 'Assistance', 'security': 'Sécurité', 'kyc': 'Vérification d\'identité', 'language': 'Langue', 'theme': 'Apparence',
      'split': 'Partager', 'subscriptions': 'Abonnements', 'airtime': 'Recharge', 'bills': 'Factures', 'admin': 'Administration', 'more': 'Plus',
    },
    'ht': {
      'hello': 'Bonjou', 'balance': 'Balans', 'available': 'Disponib', 'pending': 'An tann', 'reserved': 'Rezève',
      'send': 'Voye', 'receive': 'Resevwa', 'deposit': 'Depo', 'withdraw': 'Retrè', 'request': 'Mande', 'pay': 'Peye',
      'home': 'Akèy', 'stats': 'Analiz', 'cards': 'Kat', 'settings': 'Pwofil', 'history': 'Istorik',
      'recent': 'Dènye operasyon', 'see_all': 'Wè tout', 'quick_send': 'Voye rapid', 'goals': 'Objektif', 'budget': 'Bidjè',
      'login': 'Konekte', 'register': 'Kreye yon kont', 'logout': 'Dekonekte', 'email': 'Imèl', 'password': 'Modpas',
      'name': 'Non konplè', 'phone': 'Telefòn', 'amount': 'Montan', 'note': 'Rezon (opsyonèl)', 'confirm': 'Konfime', 'cancel': 'Anile',
      'fees': 'Frè', 'total': 'Total', 'recipient': 'Benefisyè', 'success': 'Operasyon konfime', 'config_required': 'Konfigirasyon nesesè',
      'unavailable': 'Pa disponib', 'operational': 'Opere', 'tagline': 'Plis pase yon wallet.', 'empty': 'Pa gen anyen pou montre kounye a.',
      'services': 'Sèvis', 'rewards': 'Rekonpans', 'savings': 'Epay', 'referral': 'Parenaj', 'business': 'Antrepriz',
      'notifications': 'Notifikasyon', 'support': 'Asistans', 'security': 'Sekirite', 'kyc': 'Verifikasyon idantite', 'language': 'Lang', 'theme': 'Aparans',
      'split': 'Pataje', 'subscriptions': 'Abònman', 'airtime': 'Rechaj', 'bills': 'Faktè', 'admin': 'Administrasyon', 'more': 'Plis',
    },
    'en': {
      'hello': 'Hello', 'balance': 'Balance', 'available': 'Available', 'pending': 'Pending', 'reserved': 'Reserved',
      'send': 'Send', 'receive': 'Receive', 'deposit': 'Deposit', 'withdraw': 'Withdraw', 'request': 'Request', 'pay': 'Pay',
      'home': 'Home', 'stats': 'Analytics', 'cards': 'Cards', 'settings': 'Profile', 'history': 'History',
      'recent': 'Recent activity', 'see_all': 'See all', 'quick_send': 'Quick send', 'goals': 'Goals', 'budget': 'Budget',
      'login': 'Sign in', 'register': 'Create account', 'logout': 'Sign out', 'email': 'Email', 'password': 'Password',
      'name': 'Full name', 'phone': 'Phone', 'amount': 'Amount', 'note': 'Note (optional)', 'confirm': 'Confirm', 'cancel': 'Cancel',
      'fees': 'Fees', 'total': 'Total', 'recipient': 'Recipient', 'success': 'Operation confirmed', 'config_required': 'Configuration required',
      'unavailable': 'Unavailable', 'operational': 'Operational', 'tagline': 'More than a wallet.', 'empty': 'Nothing to show yet.',
      'services': 'Services', 'rewards': 'Rewards', 'savings': 'Savings', 'referral': 'Referral', 'business': 'Business',
      'notifications': 'Notifications', 'support': 'Support', 'security': 'Security', 'kyc': 'Identity verification', 'language': 'Language', 'theme': 'Appearance',
      'split': 'Split', 'subscriptions': 'Subscriptions', 'airtime': 'Top-up', 'bills': 'Bills', 'admin': 'Administration', 'more': 'More',
    },
  };
}
