// phodo admin — which Supabase project to sign in to.
// Both values are the PUBLIC ones the app already ships (Supabase → Project
// Settings → API → Project URL + anon/publishable key). They only let you sign
// in; all data comes from the `admin` edge function, which checks you're an admin.
// Never put the service_role key here.
window.PHODO_ADMIN = {
  supabaseUrl: "https://YOUR-PROJECT.supabase.co",
  anonKey: "YOUR-ANON-OR-PUBLISHABLE-KEY",
};
