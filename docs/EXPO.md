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
| Test app | `npx eas-cli@latest build --platform ios --profile preview` | An install link. Shows the stand-in bar. Installs next to the one put on the phone from the Mac; visits are not shared between them |
| TestFlight | `npx eas-cli@latest build --platform ios --profile production --auto-submit` | **Stops on purpose** while any stand-in in `contracts/standins.json` is active, and until the server has an https address |

The first build asks for the company's Apple team. Let Expo manage the certificates.
