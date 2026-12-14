// Connection settings for Borehole DPR.
// Leave supabaseUrl and supabaseAnonKey empty to run in demo mode (data stays in this browser only).
// To use the database, paste both values from the Supabase dashboard: Project Settings → API.
// Use the "anon" / "publishable" key only — never the service_role / secret key.
window.BOREHOLE_CONFIG = {
  supabaseUrl: '',
  supabaseAnonKey: '',

  // Users log in with a plain ID (for example "sup01"). Supabase needs an email address,
  // so the ID is turned into  <id>@<loginDomain>  behind the scenes. No email is ever sent to it.
  // If you own a domain, put it here.
  loginDomain: 'borehole-dpr.app'
};
