/// The Firebase "Web client ID" OAuth credential Google Sign-In needs so the ID token it
/// requests has an audience Firebase will accept for [GoogleAuthProvider.credential] — see
/// Firebase Console → Authentication → Sign-in method → Google → Web SDK configuration.
/// Read from env.local.json via --dart-define-from-file, same convention as the Perplexity
/// key: empty means "Google sign-in unavailable" rather than erroring, so a build without this
/// define still works with email/password sign-in alone.
const String googleWebClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
