# Building with Expo (EAS)

Site Capture stays a native Swift app. Expo's build service only builds it in the cloud, signs it with the company's Apple
account and sends it to TestFlight, in the same Expo account as Voice Hub (`prostruct-engineering-inc`). There is no React
Native in the app, and Expo's over-the-air updates do not work for it: **every change needs a new build**.

| File | What it is |
|---|---|
| `app.json` | Name and bundle ID (`com.prostructengineering.sitecapture`) |
| `eas.json` | Two builds: `preview` (test app, install link) and `production` (TestFlight and App Store) |
| `.eas/build/site-capture.yml` | The steps: make the Xcode project with XcodeGen, sign, build, upload |
| `.easignore` | What is not uploaded. It replaces `.gitignore` there, so keep both lists in step |

Checked without an Expo login: settings against Expo's own schema, and the steps in a clean copy of what is uploaded.
**Not done yet: a real build on Expo.**

## First time (Talha, about 10 minutes)

Run these in the repo folder. Passwords are typed by you, never put in a file.

1. `npx eas-cli@latest login`: the account that is a member of `prostruct-engineering-inc`.
2. `npx eas-cli@latest init`: creates "site-capture" in that account and writes its project ID into `app.json`. Commit that.
3. `npx eas-cli@latest device:create`: open the link on the iPhone, so test builds may be installed on it.
4. Test server address for test builds (optional; without it, type the address on the sign-in screen under Test options):
   `npx eas-cli@latest env:create --environment preview --name SC_DEV_SERVER_URL --value http://<mac name>.local:8080/v1 --visibility plaintext`

## Builds

| Build | Command | Result |
|---|---|---|
| Test app | `make expo-preview` | An install link. Shows the stand-in bar. Installs next to the one put on the phone from the Mac; visits are not shared between them |
| TestFlight | `make expo-production` | **Stops on purpose** while any stand-in in `contracts/standins.json` is active, and until the server has an https address |

The first build asks for the company's Apple team. Let Expo manage the certificates.

Always build with `make`: it makes the Xcode project first (`ios/SiteCapture.xcodeproj`, not in git). Expo's command
line looks for that project to know this is a native app; without it, it fails with "Cannot find
'expo-modules-autolinking'". The cloud makes the project again from `ios/project.yml`, so the uploaded copy is not used.

Apple sign-in for Expo is an App Store Connect **Team API key** (Admin), not an Apple ID password. Set these in the
Terminal before `make expo-preview` (the `.p8` file stays on your Mac, never in the repository or a chat):
`EXPO_ASC_API_KEY_PATH`, `EXPO_ASC_KEY_ID`, `EXPO_ASC_ISSUER_ID`, `EXPO_APPLE_TEAM_ID=G2BZQ33T4C`,
`EXPO_APPLE_TEAM_TYPE=COMPANY_OR_ORGANIZATION`.
