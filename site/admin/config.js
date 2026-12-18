// phodo admin — which Supabase project to sign in to.
// Both values are the PUBLIC ones the app already ships (Supabase → Project
// Settings → API → Project URL + anon/publishable key). They only let you sign
// in; all data comes from the `admin` edge function, which checks you're an admin.
// Never put the service_role key here.
window.PHODO_ADMIN = {
  supabaseUrl: "https://dcfzedomaxpacydhnwip.supabase.co",
  anonKey: "sb_publishable_N2jk3OawgNmzIsYnLfAhtA_WoaNSVxi",
};
