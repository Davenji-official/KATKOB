class Env {
  static const url = String.fromEnvironment('SUPABASE_URL');
  static const anon = String.fromEnvironment('SUPABASE_ANON_KEY');
  static bool get ok => url.isNotEmpty && anon.isNotEmpty;
}
