# Turning on sign-in (Apple and Google)

Sign-in is built but off: no button shows and nothing is sent until `reference.json` has an `account` section.

| What syncs | What never does |
|---|---|
| Saved papers, read marks, starred tools, notes on papers | My Patient, case log, archive, timers |

## Steps

| # | Where | Do this |
|---|---|---|
| 1 | [Firebase console](https://console.firebase.google.com) | Open the project (or make one). Add a **Web app** and an **iOS app** (the app's bundle ID). |
| 2 | Firebase → Firestore Database | Create the database (Standard edition, ID `(default)`, production mode). Paste `docs/firestore.rules` under **Rules** and publish. |
| 3 | [Apple Developer](https://developer.apple.com/account/resources/identifiers) → Identifiers | Open the app's ID and tick **Sign in with Apple**. |
| 4 | Same page → **+** → Services IDs | Make one for the website. Under Sign in with Apple choose the app's ID as primary, domain `<project>.firebaseapp.com`, return URL `https://<project>.firebaseapp.com/__/auth/handler`. |
| 5 | Apple Developer → Keys | Make a key with **Sign in with Apple**. Keep the .p8 file private; it goes only into Firebase. |
| 6 | Firebase → Authentication → Sign-in method | Turn on **Apple** (Services ID, team ID, key ID, the .p8 text) and **Google**. |
| 7 | Firebase → Authentication → Settings → Authorized domains | Add `periopsignal.github.io`. |
| 8 | [Google Cloud](https://console.cloud.google.com/apis/credentials) → Credentials | Copy the **iOS client ID**. Limit the web API key to *Identity Toolkit API* and *Token Service API*. |
| 9 | `reference.json` | Add the section below, then rebuild the site and release the app. |
| 10 | App Store Connect → App Privacy | Add email address, user ID and other user content (linked to the user, app functionality, not tracking). |

```json
"account": {
  "apiKey": "<web API key>",
  "projectId": "<project>",
  "authDomain": "<project>.firebaseapp.com",
  "appleSignIn": true,
  "googleClientID": "<number>-<id>.apps.googleusercontent.com"
}
```

The key is `appleSignIn`, not `apple`: version 1.14.0 looks for `apple`, downloads this file, and is not signed for it.

These values are public by design (they are in every page that uses Firebase); the rules in step 2 protect the data. The .p8
key is secret and must never be in this repository.

The app adds the Sign in with Apple entitlement only when `"appleSignIn": true` is set (`ios/tools/add_apple_signin.py`), so a release
before step 3 still signs. Google is shown in the app only beside Apple, which App Review requires.

## Check before announcing

Sign in on the website, save a paper, sign in on the phone with the **same button**, and look for it. Remove it on the phone and
press *Sync now* on the website. Then delete the test account.

Tests: `node tools/test_account_sync.js` and `ios/Tests/AccountSyncTests.swift` read the same cases.
