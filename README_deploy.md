# Deploying QmlAppTemplate

Deploy scripts and the GitHub CI workflows:
what they produce, how to run them, and which keys and secrets each platform needs, where to get them, and where to put them.

- [Overview](#overview)
- [Running the deploy scripts locally](#running-the-deploy-scripts-locally)
- [Running the deployments on GitHub](#running-the-deployments-on-github)
- [Secrets: how to add them to GitHub](#secrets-how-to-add-them-to-github)
- [Apple (macOS and iOS)](#apple-macos-and-ios)
- [Android](#android)
- [Windows](#windows)
- [Linux](#linux)
- [Reference: every secret and variable](#reference-every-secret-and-variable)
- [Troubleshooting](#troubleshooting)

## Overview

One deploy script per platform, run from the project root after a CMake build:

```bash
./deploy_<os>.sh [--deploy auto|unsigned|signed|store] [--upload custom|store]
```

| Mode       | What it does                                                     |
|------------|------------------------------------------------------------------|
| `auto`     | `signed` when the platform's signing variables are set, `unsigned` otherwise. The default. Never picks `store`. |
| `unsigned` | Packages that anyone can build, the signing variables are ignored. |
| `signed`   | Signed packages for direct download. Fails if a credential is missing. |
| `store`    | The store package only. Fails if a credential is missing.         |

`--upload store` sends the store package to its store, it implies `--deploy store`.
`--upload custom` sends the package to a custom service, and prints the URL to download it.

What each mode produces (`<app>-<version>-<os>[-<arch>].<ext>`, in the project root):

| Platform  | `unsigned`                     | `signed`                         | `store`                         |
|-----------|--------------------------------|----------------------------------|----------------------------------|
| Linux     | AppImage + tar.gz              | not applicable                   | not applicable                  |
| macOS     | `.app` zip (ad-hoc signature)  | `.app` zip, Developer ID signed, notarized and stapled | Mac App Store `.pkg` (not implemented yet) |
| Windows   | zip + NSIS installer           | not implemented yet              | `.msix` (unsigned, the Microsoft Store signs it) |
| Android   | APK (throwaway debug key)      | APK signed with your release key | AAB signed with your upload key |
| iOS       | nothing                        | App Store signed `.ipa`          | same `.ipa`                     |

Notes:
- "Unsigned" macOS and Android packages still carry the signature their platform needs to run:
  an ad-hoc signature on macOS, a debug key generated on each machine on Android.
  Two Android CI builds can't update each other (each runner has its own debug key), uninstall first.
- The application name and version come from `project(<name> VERSION <x.y.z>)` in `CMakeLists.txt`.
- The build number (iOS / macOS `CFBundleVersion`, Android `versionCode`) is a Unix timestamp set when CMake configures.
  Store uploads need a build number higher than the previous one: reconfigure before uploading again from the same build directory, or pass `-DAPP_BUILD=<number>`.
  Windows packages use `major.minor.patch.0`: bump the version in `CMakeLists.txt` for each Microsoft Store submission.

## Running the deploy scripts locally

Every script documents its options and environment variables in its header. Build first, then deploy.

### Linux

Needs: `wget`, FUSE (`libfuse2`) to run the AppImage tools.
`linuxdeploy` and its plugins are downloaded into `contribs/deploy/` on the first run.

```bash
cmake -B build/ -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/
./deploy_linux.sh
```

### macOS

Needs: Xcode command line tools, Qt's `macdeployqt` in the `PATH`.

```bash
cmake -B build/ -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="x86_64;arm64"
cmake --build build/
./deploy_macos.sh
```

Signed and notarized builds: your Developer ID certificate must be in your login keychain (see [macOS Developer ID](#macos-developer-id-direct-downloads)).
For notarization, save your credentials once in the keychain, instead of exporting them in each shell:

```bash
xcrun notarytool store-credentials "notary-profile" --key /path/to/AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

```bash
MACOS_CERTIFICATE_NAME="Developer ID Application: Your Name (TEAMID)" NOTARY_KEYCHAIN_PROFILE="notary-profile" ./deploy_macos.sh --deploy signed
```

### Windows

Run from Git Bash, in a shell where the MSVC environment is set (a "Developer Command Prompt", then `bash`).
Needs: Qt's `windeployqt`, `7z` and `makensis` (NSIS) in the `PATH`. `store` needs the Windows SDK (`makeappx`).

```bash
cmake -B build/ -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/
sh deploy_windows.sh
```

MSIX package (values from [Partner Center](#microsoft-store-msix)):

```bash
MSIX_IDENTITY_NAME="12345Publisher.QmlAppTemplate" MSIX_PUBLISHER="CN=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX" MSIX_PUBLISHER_DISPLAY_NAME="Your Name" sh deploy_windows.sh --deploy store
```

`PKG_ARCH=arm64` names the packages for an arm64 build (the host architecture by default).

### Android

Needs: JDK 17, the Android SDK and NDK, a host (desktop) Qt and an Android Qt of the same version.
Use `qt-cmake` from the Android Qt (or a Qt Creator Android kit):

```bash
/path/to/Qt/6.x.y/android_arm64_v8a/bin/qt-cmake -B build/ -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DANDROID_SDK_ROOT=$ANDROID_SDK_ROOT -DANDROID_NDK_ROOT=$ANDROID_NDK_ROOT \
  -DQT_HOST_PATH=/path/to/Qt/6.x.y/gcc_64
cmake --build build/
./deploy_android.sh
```

Signed packages: point the `QT_ANDROID_KEYSTORE_*` variables at your keystore (see [Android](#android)).

```bash
export QT_ANDROID_KEYSTORE_PATH=/path/to/upload.keystore
export QT_ANDROID_KEYSTORE_ALIAS=upload
export QT_ANDROID_KEYSTORE_STORE_PASS=...
export QT_ANDROID_KEYSTORE_KEY_PASS=...
./deploy_android.sh                  # release signed APK
./deploy_android.sh --deploy store   # signed AAB
```

When `ANDROID_SDK_ROOT` is set, the script also prints the APK's package name and version, and verifies its signature.

### iOS

Needs: Xcode, a host (macOS) Qt and an iOS Qt of the same version.
The project must be generated for Xcode:

```bash
/path/to/Qt/6.x.y/ios/bin/qt-cmake -B build/ -G Xcode -DCMAKE_BUILD_TYPE=Release -DQT_HOST_PATH=/path/to/Qt/6.x.y/macos
cmake --build build/ --config Release -- CODE_SIGNING_ALLOWED=NO
```

Signed `.ipa`: your Apple Distribution certificate in the login keychain, your App Store provisioning profile installed
(double-click the `.mobileprovision`), see [iOS App Store](#ios-app-store-and-testflight).

```bash
APPLE_TEAM_ID=XXXXXXXXXX IOS_PROVISIONING_PROFILE="QmlAppTemplate App Store" ./deploy_ios.sh
```

## Running the deployments on GitHub

| Workflow                                                                 | Builds                                                 |
|--------------------------------------------------------------------------|--------------------------------------------------------|
| [`desktop_builds.yml`](.github/workflows/desktop_builds.yml)             | Linux, macOS and Windows compile checks, no secrets    |
| [`mobile_builds.yml`](.github/workflows/mobile_builds.yml)               | Android and iOS compile checks, no secrets             |
| [`desktop_deployments.yml`](.github/workflows/desktop_deployments.yml)   | Linux, macOS and Windows packages                      |
| [`mobile_deployments.yml`](.github/workflows/mobile_deployments.yml)     | Android and iOS packages, store uploads                |
| [`flatpak.yml`](.github/workflows/flatpak.yml)                           | Flatpak, on demand                                     |

The deployment workflows run on every push and pull request, with `--deploy auto`:
each platform signs when its secrets are set, and builds unsigned packages otherwise.
Pull requests from forks never get the secrets, so they always build unsigned packages.
The packages are uploaded as workflow artifacts, on the run's summary page.

Store uploads (Google Play, TestFlight) happen:
- on `v*` tags (`git tag v1.2.0 && git push origin v1.2.0`),
- on manual runs with the `upload` box checked,

and only when the store secrets are set.

Manual runs: on GitHub, "Actions" tab, pick the workflow, "Run workflow", then:
- the branch or tag to build,
- `deploy`: the deploy mode (`auto` by default, `store` to build the store packages: AAB, `.ipa`, `.msix`), Linux is skipped with `signed` and `store`, macOS `store` isn't implemented yet,
- `upload` (mobile only): send the store packages to the stores.

Commercial applications: delete the "Upload application AAB", "Upload application IPA" and "Upload MSIX package" steps,
so store packages never end up as downloadable artifacts of a public repository.

## Secrets: how to add them to GitHub

On GitHub: your repository, "Settings", "Secrets and variables", "Actions".
- "Secrets" tab, "New repository secret": for anything private (keys, certificates, passwords). Values are hidden, and masked in the logs.
- "Variables" tab, "New repository variable": for values that aren't private (store identities, track names).

Files (certificates, keys, profiles) are stored base64 encoded, on a single line:

```bash
base64 -w 0 file > file.base64   # Linux
base64 -i file -o file.base64    # macOS
```

Then paste the content of `file.base64` as the secret value, and delete `file.base64`.

Keep the original files (keystore, `.p12`, `.p8`) in a password manager or another safe place:
some can't be downloaded again, and losing the Android keystore of an app without Play App Signing means you can't update it anymore.

## Apple (macOS and iOS)

You need a paid [Apple Developer Program](https://developer.apple.com/programs/) membership.
Certificates are created from a Mac.

### Team ID

[developer.apple.com/account](https://developer.apple.com/account), "Membership details": the 10-character Team ID.

| Secret             | Value                                                    |
|--------------------|----------------------------------------------------------|
| `APPLE_TEAM_ID`    | your Team ID, e.g. `A1B2C3D4E5`                          |

### App Store Connect API key

One key covers macOS notarization, TestFlight uploads and Mac App Store uploads.

1. Go to [App Store Connect, Users and Access, Integrations](https://appstoreconnect.apple.com/access/integrations/api),
   "App Store Connect API", "Team Keys" (the first time, request access).
2. "Generate API Key" (+), give it a name, role "Developer".
3. Note the "Issuer ID" (above the list) and the key's "Key ID".
4. "Download" the `AuthKey_<KEYID>.p8` file. It can only be downloaded once.

| Secret             | Value                                                    |
|--------------------|----------------------------------------------------------|
| `ASC_KEY_BASE64`   | the `.p8` file, base64 encoded                           |
| `ASC_KEY_ID`       | the Key ID, e.g. `XXXXXXXXXX`                            |
| `ASC_ISSUER_ID`    | the Issuer ID, e.g. `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx` |

The same three secrets are used by both workflows, add them to each repository that deploys an application.

### Certificates: request, create, export

Every Apple certificate is made the same way:

1. On your Mac, open "Keychain Access", menu "Keychain Access", "Certificate Assistant", "Request a Certificate From a Certificate Authority".
   Enter your email and name, choose "Saved to disk". This creates a `.certSigningRequest` file, and its private key in your login keychain.
2. Go to [Certificates](https://developer.apple.com/account/resources/certificates/list), "+",
   pick the certificate type (see below), upload the `.certSigningRequest`, download the `.cer`.
3. Double-click the `.cer`: it joins its private key in your login keychain.
4. In Keychain Access, "My Certificates", select the certificate (it must show a private key under it),
   right-click, "Export", format "Personal Information Exchange (.p12)", and set a strong password.

The `.p12` holds the certificate and its private key: it's what the CI needs.
A certificate exported without its private key can't sign anything.

Certificates are valid one year (five years for Developer ID).
When one expires, create a new one and update its secrets (and, for iOS, the provisioning profile, which is tied to the certificate).

### macOS Developer ID (direct downloads)

For signed and notarized `.app` zips, distributed outside the Mac App Store.

1. Create a "Developer ID Application" certificate (see [above](#certificates-request-create-export)).
   Usually only the Account Holder of the team can create Developer ID certificates.
2. Export it as a `.p12` with a password.
3. Find its full name (the "identity"):
   ```bash
   security find-identity -v -p codesigning
   ```
   e.g. `Developer ID Application: Your Name (A1B2C3D4E5)`.
4. Set up [the App Store Connect API key](#app-store-connect-api-key), for notarization.

| Secret                         | Value                                        |
|--------------------------------|----------------------------------------------|
| `MACOS_CERTIFICATE`            | the `.p12` file, base64 encoded              |
| `MACOS_CERTIFICATE_PASSWORD`   | the `.p12` password                          |
| `MACOS_CERTIFICATE_NAME`       | the identity, e.g. `Developer ID Application: Your Name (A1B2C3D4E5)` |
| `ASC_KEY_BASE64`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | the [API key](#app-store-connect-api-key) |

Notarization without an API key (fallback): your Apple ID and an app-specific password.
Create the password on [account.apple.com](https://account.apple.com/account/manage), "Sign-In and Security", "App-Specific Passwords".

| Secret                         | Value                                        |
|--------------------------------|----------------------------------------------|
| `APPLE_ID`                     | your Apple developer account email           |
| `APPLE_TEAM_ID`                | your [Team ID](#team-id)                     |
| `APPLE_APP_SPECIFIC_PASSWORD`  | the app-specific password                    |

With the certificate but without notarization credentials, `auto` builds a signed but not notarized zip
(Gatekeeper blocks it on other Macs), and `signed` fails.

### iOS (App Store and TestFlight)

1. Register the application's identifier: [Identifiers](https://developer.apple.com/account/resources/identifiers/list), "+",
   "App IDs", "App", with the bundle ID from `CMakeLists.txt` (`XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER` in the iOS section).
2. Create an "Apple Distribution" certificate (see [above](#certificates-request-create-export)), export it as a `.p12` with a password.
   Not an "Apple Development" certificate: those can't sign App Store builds.
3. Create the provisioning profile: [Profiles](https://developer.apple.com/account/resources/profiles/list), "+",
   "Distribution", "App Store Connect", pick the App ID, then the Apple Distribution certificate, name it, download the `.mobileprovision`.
   The CI reads the profile's name and team from the file itself.
4. For TestFlight uploads: create the app in [App Store Connect](https://appstoreconnect.apple.com/apps), "+", "New App",
   with the same bundle ID, and set up [the API key](#app-store-connect-api-key).
5. The app needs an icon: App Store Connect rejects builds without one.

| Secret                               | Value                                  |
|--------------------------------------|----------------------------------------|
| `APPLE_TEAM_ID`                      | your [Team ID](#team-id)               |
| `APPLE_BUILD_CERTIFICATE_BASE64`     | the Apple Distribution `.p12`, base64 encoded |
| `APPLE_BUILD_CERTIFICATE_PASSWORD`   | the `.p12` password                    |
| `APPLE_PROVISIONING_PROFILE_BASE64`  | the `.mobileprovision`, base64 encoded |
| `ASC_KEY_BASE64`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | the [API key](#app-store-connect-api-key), for TestFlight uploads |

Without the certificate and the profile, the CI only compiles the app (no `.ipa`).
With the profile but without the certificate, the deploy step fails (no signing identity).
With the certificate but without the API key, the `.ipa` is kept as an artifact: upload it by hand with Apple's Transporter app.
Uploaded builds show up in App Store Connect, "TestFlight", after Apple's processing (a few minutes to an hour).

The profile expires with its certificate: renew both, and update the three certificate and profile secrets.

### Mac App Store

Not implemented yet (`--deploy store` fails on macOS).

## Android

### Signing key

1. Create a keystore (`keytool` comes with the JDK):
   ```bash
   keytool -genkeypair -v -keystore upload.keystore -alias upload -keyalg RSA -keysize 2048 -validity 10000
   ```
   Use the same password for the keystore and the key: the CI passes one password for both.
2. Keep `upload.keystore` and its password somewhere safe, outside the repository.

| Secret                               | Value                                  |
|--------------------------------------|----------------------------------------|
| `ANDROID_SIGNINGKEY_BASE64`          | the keystore file, base64 encoded      |
| `ANDROID_SIGNINGKEY_ALIAS`           | the key alias (`upload` above)         |
| `ANDROID_SIGNINGKEY_PASSWORD`        | the keystore and key password          |

With the keystore, the CI builds a release signed APK and a signed AAB, both kept as artifacts.

Google Play uses [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756) (on by default for new apps):
your keystore is the "upload key", Google signs the APKs it delivers with its own app signing key.
A lost upload key can be reset from Play Console. APKs you distribute yourself are signed with your key, not Google's,
so a user can't switch between the Play Store version and yours without uninstalling.

### Google Play

1. In [Play Console](https://play.google.com/console), "Create app", fill in the details.
   The package name is fixed by the first upload: it's `QT_ANDROID_PACKAGE_NAME` in `CMakeLists.txt`.
2. Upload the first AAB by hand: "Test and release", "Testing", "Internal testing", "Create new release", and upload the AAB artifact of a CI run.
   Google Play only accepts uploads through the API once the app has a first build.

Automated uploads, with a service account:

3. In the [Google Cloud console](https://console.cloud.google.com/), create a project (or pick one),
   then "APIs & Services", "Library", enable "Google Play Android Developer API".
4. "IAM & Admin", "Service Accounts", "Create service account", give it a name (no role needed).
   Then open it, "Keys", "Add key", "Create new key", "JSON": a `.json` file is downloaded.
5. In Play Console, "Users and permissions", "Invite new users", enter the service account's email (`...@....iam.gserviceaccount.com`),
   "App permissions", add your app, and allow "Release apps to testing tracks"
   (plus "Release to production" if you upload to production). "Invite user".
   It can take a while (up to a day) before the account can upload.

| Secret                               | Value                                  |
|--------------------------------------|----------------------------------------|
| `GPLAY_SERVICEACCOUNTKEY_BASE64`     | the service account `.json` file, base64 encoded |
| `GPLAY_TRACK`                        | `internal` (default), `alpha`, `beta` or `production` |

Uploads are created as draft releases: open Play Console, review the release, and roll it out yourself.

`fastlane` does the upload, it's preinstalled on GitHub's hosted runners
(on a runner without it, add a `gem install fastlane` step). Locally, install it (`gem install fastlane`), then:

```bash
GPLAY_SERVICEACCOUNTKEY_PATH=/path/to/key.json ./deploy_android.sh --upload store
```

### Native crash symbols

Release builds keep their debug symbols in the AAB (`BUNDLE-METADATA`), nothing to set up:
Play Console uses them to symbolicate native crash reports (function names, files and line numbers).
They aren't part of the APKs Google Play delivers, the installed app doesn't grow.

## Windows

### Zip and NSIS installer

Nothing to set up. Code signing (Authenticode) isn't implemented yet.

### Microsoft Store (MSIX)

1. Register as a developer in [Partner Center](https://partner.microsoft.com/dashboard) (apps and games).
2. "Apps and games", "New product", "MSIX or PWA app", reserve the application's name.
3. Open the app, "Product management", "Product identity", and copy three values:

| Variable (not secret)          | Value from "Product identity"                |
|--------------------------------|----------------------------------------------|
| `MSIX_IDENTITY_NAME`           | "Package/Identity/Name", e.g. `12345Publisher.QmlAppTemplate` |
| `MSIX_PUBLISHER`               | "Package/Identity/Publisher", e.g. `CN=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX` |
| `MSIX_PUBLISHER_DISPLAY_NAME`  | "Package/Properties/PublisherDisplayName"    |

Add them as repository **variables**, then run `desktop_deployments.yml` by hand with `deploy` set to `store`:
the x64 and arm64 `.msix` packages are uploaded as artifacts.

The upload to the Store isn't automated yet: in Partner Center, start a submission, "Packages",
and drop both `.msix` files. The Store signs them, they don't need a certificate.
Each submission needs a new version: bump `project(VERSION)` in `CMakeLists.txt`.

Sideloading (installing an `.msix` outside the Store) needs a signed package:
locally, `WINDOWS_CERTIFICATE_FILE` (a `.pfx` whose subject matches `MSIX_PUBLISHER`) and `WINDOWS_CERTIFICATE_PASSWORD`
add a signed `-sideload.msix` copy. The CI doesn't do it.

## Linux

Nothing to set up: AppImage and tar.gz packages are never signed.
Flathub builds come from a separate manifest repository.

## Reference: every secret and variable

| Name                                 | Kind      | Workflow        | Used for                       | Required for                   |
|--------------------------------------|-----------|-----------------|--------------------------------|--------------------------------|
| `MACOS_CERTIFICATE`                  | secret    | desktop         | Developer ID `.p12`            | signed macOS zip               |
| `MACOS_CERTIFICATE_PASSWORD`         | secret    | desktop         | `.p12` password                | signed macOS zip               |
| `MACOS_CERTIFICATE_NAME`             | secret    | desktop         | Developer ID identity          | signed macOS zip               |
| `ASC_KEY_BASE64`                     | secret    | desktop, mobile | App Store Connect API key `.p8` | notarization, TestFlight upload |
| `ASC_KEY_ID`                         | secret    | desktop, mobile | API key ID                     | notarization, TestFlight upload |
| `ASC_ISSUER_ID`                      | secret    | desktop, mobile | API key issuer                 | notarization, TestFlight upload |
| `APPLE_ID`                           | secret    | desktop         | Apple ID                       | notarization without API key   |
| `APPLE_APP_SPECIFIC_PASSWORD`        | secret    | desktop         | app-specific password          | notarization without API key   |
| `APPLE_TEAM_ID`                      | secret    | desktop, mobile | Team ID                        | iOS `.ipa`, notarization without API key |
| `APPLE_BUILD_CERTIFICATE_BASE64`     | secret    | mobile          | Apple Distribution `.p12`      | iOS `.ipa`                     |
| `APPLE_BUILD_CERTIFICATE_PASSWORD`   | secret    | mobile          | `.p12` password                | iOS `.ipa`                     |
| `APPLE_PROVISIONING_PROFILE_BASE64`  | secret    | mobile          | App Store `.mobileprovision`   | iOS `.ipa`                     |
| `ANDROID_SIGNINGKEY_BASE64`          | secret    | mobile          | keystore                       | signed APK, AAB                |
| `ANDROID_SIGNINGKEY_ALIAS`           | secret    | mobile          | key alias                      | signed APK, AAB                |
| `ANDROID_SIGNINGKEY_PASSWORD`        | secret    | mobile          | keystore and key password      | signed APK, AAB                |
| `GPLAY_SERVICEACCOUNTKEY_BASE64`     | secret    | mobile          | service account `.json`        | Google Play upload             |
| `GPLAY_TRACK`                        | variable  | mobile          | Google Play track (default `internal`) | optional               |
| `MSIX_IDENTITY_NAME`                 | variable  | desktop         | MSIX identity name             | `.msix`                        |
| `MSIX_PUBLISHER`                     | variable  | desktop         | MSIX publisher                 | `.msix`                        |
| `MSIX_PUBLISHER_DISPLAY_NAME`        | variable  | desktop         | MSIX publisher display name    | `.msix`                        |

The CI turns the file secrets into files with two composite actions, which also document their inputs:
[`apple-signing`](.github/actions/apple-signing/action.yml) (temporary keychain, profile, API key)
and [`android-signing`](.github/actions/android-signing/action.yml) (keystore, service account key).
The files go to the runner's temporary directory, which is emptied after each job.

## Troubleshooting

**iOS: "Signing identity 'Apple Distribution' not found in the keychain"**
The "Setup signing keys" step log lists the identities found in the `.p12`:
- none: the `.p12` was exported without its private key, or `APPLE_BUILD_CERTIFICATE_BASE64` is empty.
- "Apple Development: ...": a development certificate, create an Apple Distribution one (and an App Store profile for it).
- "iPhone Distribution: ...": an older distribution certificate, still valid: set `IOS_SIGNING_IDENTITY: "iPhone Distribution"` in the deploy step.

**macOS: notarization fails**
The script prints Apple's notarization log: it names each file that is unsigned, or signed without the hardened runtime or a timestamp.

**Google Play: "Package not found" on upload**
The app has no build in Play Console yet: upload the first AAB by hand.
Or the service account wasn't invited to the app, or its permissions aren't active yet.

**Google Play / TestFlight: "version code / build number already used"**
Each upload needs a higher build number: it comes from the configure time, so configure again (CI runs always do).

**Android: an APK doesn't install over another one**
APKs signed with different keys can't update each other (unsigned CI builds each have their own debug key): uninstall first.
Installing an older build over a newer one fails too (`INSTALL_FAILED_VERSION_DOWNGRADE`).

**Windows: "makeappx.exe not found"**
The Windows SDK isn't installed, or the shell lacks the MSVC environment.

**A secret is set, but the CI ignores it**
Secret names are case-sensitive and must match the table above exactly.
Pull requests from forks never receive secrets.
