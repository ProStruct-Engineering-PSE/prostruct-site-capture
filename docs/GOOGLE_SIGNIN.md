# Sign in with Google

The app signs in the same way as Delivery Hub:

1. The engineer types their email and taps **Continue**.
2. The server asks the Hub which kind of email it is (`POST /v1/email/detect`, the check Delivery Hub uses).
   - Gmail and Google Workspace emails get **Sign in with Google**, with **Email me a code instead** below it.
   - Every other email gets a code by email, as before.
3. **Sign in with Google** opens Google's own page in Apple's secure sign-in sheet. The app never sees the Google
   password, only a one-time code from Google.
4. Our server finishes the sign-in, in this order:
   1. It swaps the code at Google for the person's verified Google email. That email must be the one typed in the app.
   2. It checks the person is on our list or a Hub CP (`POST /v1/cp/verify`), the same check as for the email code.
      Nobody else gets further: Firebase and the Hub's next step could create records for them.
   3. Firebase (the Hub's project, `pse-affiliate-dashboard`) turns the Google sign-in into a Firebase token, the
      same token Delivery Hub's Google button produces.
   4. The Hub checks that token (`POST /v1/cp/auth/verify`) and gives Hub tokens. From here on it is the same as the
      email code: same engineer, same projects.

No Hub code changes. No Google or Firebase code library in the app. No secrets in the repository.

## Switch it on

Until both settings are set on the server, everyone gets the email code (nothing breaks).

| Setting | What | Where it comes from |
|---|---|---|
| `GOOGLE_IOS_CLIENT_ID` | Google's iOS client for this app, `1234-abc.apps.googleusercontent.com` | Firebase console, after adding the iOS app (below) |
| `FIREBASE_WEB_API_KEY` | The Hub's Firebase web API key | Firebase console → Project settings → General → Web API key (the same key the Hub's websites use) |

**Adding the iOS app in Firebase (an admin of `pse-affiliate-dashboard`, about 5 minutes):**

1. Firebase console → project `pse-affiliate-dashboard` → Project settings → **Add app** → **iOS**.
2. Apple bundle ID: `com.prostructengineering.sitecapture`. App nickname: `Site Capture`. Register.
3. Skip the download and SDK steps (the app does not use the Firebase SDK).
4. Copy the **iOS client ID** (Project settings → the iOS app → or Google Cloud console → APIs & Services →
   Credentials → "iOS client (auto created by Google Service)").
5. Check that **Authentication → Sign-in method → Google** is on (it is, for Delivery Hub).

Then set both settings on the server (Render: the service → Environment; Mac: `server/.env`) and restart it. The app
needs no new build: the server tells it the client ID.

## Messages the engineer can see

| When | Message |
|---|---|
| They picked another Google account | Choose the Google account for <email>. It must be the same email as in Delivery Hub. |
| Not a Hub CP | This email isn't set up for site visits. Ask your office to add you. |
| Google's page closed | Nothing (they can tap again) |
| Google or Hub could not finish | Google sign-in didn't finish. Try again, or get a code by email instead. |

## Code

- Server: `server/src/auth/google.ts`, `server/src/routes/auth.ts` (`/auth/method`, `/auth/google`),
  `server/src/hub/http.ts` (`emailProvider`, `verifyFirebase`). Tests: `server/test/google.test.ts`.
- App: `VisitFlow/GoogleSignIn.swift` (PKCE, page address, reading Google's answer), `SignInModel` in
  `VisitFlow/Auth.swift`, `App/Platform/GoogleWebAuthorizer.swift`, `App/Screens/SignInScreen.swift`.
  Tests: `VisitFlowTests/GoogleSignInTests.swift`, `CaptureCoreTests/GoogleSignInHTTPTests.swift`.
- API: `contracts/api/openapi.yaml`.
