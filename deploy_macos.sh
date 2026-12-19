#!/usr/bin/env bash

export APP_NAME=$(sed -n 's/^project( *\([A-Za-z0-9_-]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export APP_VERSION=$(sed -n 's/^project(.*VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export GIT_VERSION=$(git rev-parse --short HEAD)

# CMake build directory
BUILD_DIR="${BUILD_DIR:-build}"

# Target architecture(s), from the CMake build configuration (host architecture if not set)
OSX_ARCHS=$(sed -n 's/^CMAKE_OSX_ARCHITECTURES:[A-Z]*=//p' "$BUILD_DIR/CMakeCache.txt" 2>/dev/null)
if [[ "$OSX_ARCHS" == *x86_64* && "$OSX_ARCHS" == *arm64* ]]; then
  PKG_ARCH="universal"
else
  PKG_ARCH="${OSX_ARCHS:-$(uname -m)}"
fi

echo "> $APP_NAME packager (macOS $PKG_ARCH) [v$APP_VERSION]"

## HELP ########################################################################

# Usage: ./deploy_macos.sh [--deploy <mode>] [--upload <target>] [-c]
# -c, --contribs                  use the libraries built in contribs/
# --deploy auto                   'signed' when MACOS_CERTIFICATE_NAME is set, 'unsigned' otherwise (default), notarized only when credentials are set
# --deploy unsigned               unsigned zip (ad-hoc signature), the signing variables are ignored
# --deploy signed                 Developer ID signed, notarized and stapled zip, fails without credentials
# --deploy store                  Mac App Store .pkg (Apple Distribution signed app, sandboxed, with symbols, in an installer signed package)
# --upload custom                 upload the packages to a custom URL (not implemented yet)
# --upload store                  upload the .pkg to App Store Connect (implies '--deploy store')

# Environment variables:
# - BUILD_DIR                     CMake build directory (default 'build')
# - QT_ROOT_DIR                   Qt installation path (set on GitHub action runners by install-qt-action)
# - MACOS_CERTIFICATE_NAME        Developer ID identity
# - ASC_KEY_ID                    App Store Connect API key, for notarization and '--upload store'
# - ASC_ISSUER_ID
# - ASC_KEY_PATH
# - APPLE_ID                      Apple ID notarization, when no API key is set
# - APPLE_TEAM_ID
# - APPLE_APP_SPECIFIC_PASSWORD
# - NOTARY_KEYCHAIN_PROFILE       'xcrun notarytool store-credentials' profile, for local notarization
# - MACOS_STORE_PROFILE           Mac App Store provisioning profile (.provisionprofile path), for '--deploy store'
# - MACOS_STORE_APP_IDENTITY      Mac App Store signing identity (default: the first 'Apple Distribution' identity in the keychain)
# - MACOS_STORE_INSTALLER_IDENTITY installer signing identity (default: the first 'Mac Installer Distribution' identity in the keychain)
# - ASC_APP_ID                    numeric Apple ID of the application in App Store Connect, for '--upload store'

## SETTINGS ####################################################################

# Staging directory, populated by 'cmake --install'
APP_DIR="appdir"

# Entitlements of the Developer ID build (hardened runtime) and of the Mac App Store build (sandbox)
ENTITLEMENTS="platforms/macos/$APP_NAME.entitlements"
ENTITLEMENTS_STORE="platforms/macos/$APP_NAME.appstore.entitlements"

# Distributable packages
PACKAGE_ZIP="$APP_NAME-$APP_VERSION-macOS.zip"
PACKAGE_PKG="$APP_NAME-$APP_VERSION-macOS.pkg"

## ARGUMENTS ###################################################################

use_contribs=false
deploy_mode="auto"
upload_target="none"

while [[ $# -gt 0 ]]
do
case $1 in
  -c|--contribs)
  use_contribs=true
  ;;
  --deploy)
  deploy_mode="$2"
  shift # skip value
  ;;
  --upload)
  upload_target="$2"
  shift # skip value
  ;;
esac
shift # skip argument or value
done

[[ "$deploy_mode" =~ ^(auto|unsigned|signed|store)$ ]] || { echo "--deploy <auto|unsigned|signed|store>" 1>&2; exit 1; }
[[ "$upload_target" =~ ^(none|custom|store)$ ]] || { echo "--upload <custom|store>" 1>&2; exit 1; }

## CHECKS ######################################################################

if [ "$(id -u)" == "0" ]; then
  echo "This script MUST NOT be run as root" 1>&2
  exit 1
fi

if [ ! -f CMakeLists.txt ] || [ ! -f "${0##*/}" ] || [ -z "$APP_NAME" ]; then
  echo "This script MUST be run from the project root directory (where CMakeLists.txt is)" 1>&2
  exit 1
fi

if [ ! -f "$BUILD_DIR/cmake_install.cmake" ]; then
  echo "No CMake build found in '$BUILD_DIR/' (configure and build first, or set \$BUILD_DIR)" 1>&2
  exit 1
fi

if [[ $upload_target = store ]] ; then
  if [[ $deploy_mode = auto ]] ; then
    deploy_mode="store"
  elif [[ $deploy_mode != store ]] ; then
    echo "'--upload store' uploads the store package, it can't be used with '--deploy $deploy_mode'" 1>&2
    exit 1
  fi
fi

## DEPLOY MODE #################################################################

# First valid identity of the keychain search list whose name starts with one of the given prefixes
find_identity()
{
  local prefixes
  prefixes=$(IFS='|'; echo "$*")
  security find-identity -v 2>/dev/null | grep -E -o "\"($prefixes): [^\"]*\"" | head -n 1 | tr -d '"'
}

# Developer ID identity, ad-hoc signature if not set
sign_identity="${MACOS_CERTIFICATE_NAME:-}"

# Notary credentials: App Store Connect API key, then Apple ID, then keychain profile
notary_args=()
notary_login=""
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${ASC_KEY_PATH:-}" ]]; then
  notary_args=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
  notary_login="App Store Connect API key"
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
  notary_args=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
  notary_login="Apple ID"
elif [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  notary_args=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
  notary_login="keychain profile"
fi

notarize_bundle=false
case "$deploy_mode" in
  auto)
  if [[ -n "$sign_identity" ]]; then
    deploy_mode="signed"
    if [[ ${#notary_args[@]} -gt 0 ]]; then
      notarize_bundle=true
    fi
  else
    deploy_mode="unsigned"
    if [[ ${#notary_args[@]} -gt 0 ]]; then
      echo "> Notary credentials set without a Developer ID identity (MACOS_CERTIFICATE_NAME), skipping notarization"
    fi
  fi
  ;;
  unsigned)
  sign_identity=""
  ;;
  signed)
  if [[ -z "$sign_identity" ]]; then
    echo "'--deploy signed' needs a Developer ID identity (MACOS_CERTIFICATE_NAME)" 1>&2
    exit 1
  fi
  if [[ ${#notary_args[@]} -eq 0 ]]; then
    echo "'--deploy signed' needs notary credentials (ASC_KEY_*, APPLE_* or NOTARY_KEYCHAIN_PROFILE)" 1>&2
    exit 1
  fi
  notarize_bundle=true
  ;;
  store)
  sign_identity=""
  store_identity="${MACOS_STORE_APP_IDENTITY:-$(find_identity "Apple Distribution" "3rd Party Mac Developer Application")}"
  installer_identity="${MACOS_STORE_INSTALLER_IDENTITY:-$(find_identity "3rd Party Mac Developer Installer" "Mac Installer Distribution")}"
  if [[ -z "$store_identity" ]]; then
    echo "'--deploy store' needs an Apple Distribution identity in the keychain (or MACOS_STORE_APP_IDENTITY)" 1>&2
    exit 1
  fi
  if [[ -z "$installer_identity" ]]; then
    echo "'--deploy store' needs a Mac Installer Distribution identity in the keychain (or MACOS_STORE_INSTALLER_IDENTITY)" 1>&2
    exit 1
  fi
  if [[ -z "${MACOS_STORE_PROFILE:-}" || ! -f "${MACOS_STORE_PROFILE:-}" ]]; then
    echo "'--deploy store' needs a Mac App Store provisioning profile (MACOS_STORE_PROFILE, path to a .provisionprofile)" 1>&2
    exit 1
  fi
  if [[ ! -f "$ENTITLEMENTS_STORE" ]]; then
    echo "Entitlements file '$ENTITLEMENTS_STORE' not found" 1>&2
    exit 1
  fi
  if [[ $upload_target = store ]]; then
    if [[ -z "${ASC_KEY_ID:-}" || -z "${ASC_ISSUER_ID:-}" || -z "${ASC_KEY_PATH:-}" || -z "${ASC_APP_ID:-}" ]]; then
      echo "'--upload store' needs the App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH) and ASC_APP_ID" 1>&2
      exit 1
    fi
  fi
  ;;
esac

if [[ $deploy_mode = store ]]; then
  echo "> Deploy mode: store (Mac App Store .pkg, app '$store_identity', installer '$installer_identity')"
elif [[ -z "$sign_identity" ]]; then
  echo "> Deploy mode: unsigned (ad-hoc signature)"
elif [[ $notarize_bundle = true ]]; then
  echo "> Deploy mode: signed (Developer ID, notarized, login: $notary_login)"
else
  echo "> Deploy mode: signed (Developer ID, not notarized: no notary credentials)"
fi

if [[ -n "$sign_identity" && ! -f "$ENTITLEMENTS" ]]; then
  echo "Entitlements file '$ENTITLEMENTS' not found" 1>&2
  exit 1
fi

## PREP WORK ###################################################################

if [[ $use_contribs = true ]] ; then
  export LD_LIBRARY_PATH=$(pwd)/contribs/src/env/macOS_x86_64/usr/lib/:$(pwd)/contribs/src/env/macOS_arm64/usr/lib/:$LD_LIBRARY_PATH
fi

if [[ -n "${QT_ROOT_DIR:-}" ]]; then
  # cleanup undeployable Qt plugins (present, but missing their own dependencies)
  # only if we are on a GitHub Action server, because this remove the plugins from the Qt directory
  echo '---- Remove undeployable Qt plugins'
  sudo rm $QT_ROOT_DIR/plugins/position/libqtposition_nmea.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlmimer.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlodbc.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlpsql.dylib
fi

## APP INSTALL #################################################################

echo '---- Running cmake install'
rm -rf $APP_DIR/
cmake --install $BUILD_DIR --prefix $APP_DIR || exit 1

#echo '---- Installation directory content recap (after cmake install):'
#find $APP_DIR/

## DEBUG SYMBOLS ###############################################################

# Debug symbols of the application binary, for the Mac App Store, extracted before macdeployqt strips it
# (the DWARF data stays in the object files of the build directory, the binary only references them),
# then converted to .symbols files, embedded in the installer package for App Store Connect symbolication
if [[ $deploy_mode = store ]] ; then
  echo '---- Extracting debug symbols'
  dsymutil "$APP_DIR/$APP_NAME.app/Contents/MacOS/$APP_NAME" -o "$APP_DIR/$APP_NAME.app.dSYM" || exit 1
  dwarfdump --uuid "$APP_DIR/$APP_NAME.app.dSYM" || exit 1
  xcrun symbols -noTextInSOD -noDaemon -arch all -symbolsPackageDir "$APP_DIR/symbols" "$APP_DIR/$APP_NAME.app.dSYM" || exit 1
fi

## APP DEPLOY ##################################################################

echo '---- Running macdeployqt'
# make sure macdeployqt resolves the Qt frameworks (the installed bundle has no build RPATH)
macdeployqt_libpath=""
if [[ -n "${QT_ROOT_DIR:-}" ]] ; then
  macdeployqt_libpath="-libpath=$QT_ROOT_DIR/lib"
fi
# signs the nested code inside out (ad-hoc by default, hardened runtime + timestamp with an identity)
# (Mac App Store: without the components using private APIs, signed with the Apple Distribution identity)
if [[ $deploy_mode = store ]] ; then
  macdeployqt $APP_DIR/$APP_NAME.app -qmldir=qml/ $macdeployqt_libpath -appstore-compliant -codesign="$store_identity" || exit 1
elif [[ -n "$sign_identity" ]] ; then
  macdeployqt $APP_DIR/$APP_NAME.app -qmldir=qml/ $macdeployqt_libpath -sign-for-notarization="$sign_identity" || exit 1
else
  macdeployqt $APP_DIR/$APP_NAME.app -qmldir=qml/ $macdeployqt_libpath || exit 1
fi

#echo '---- Installation directory content recap (after macdeployqt):'
#find $APP_DIR/

## APP SIGNING ################################################################

# macdeployqt has no entitlements option: sign the outer bundle again, without --deep
if [[ -n "$sign_identity" ]] ; then
  echo '---- Signing application bundle (Developer ID)'
  codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$sign_identity" "$APP_DIR/$APP_NAME.app" || exit 1
fi

# Mac App Store: the profile is embedded in the bundle, its application and team identifiers go to the entitlements
if [[ $deploy_mode = store ]] ; then
  echo '---- Signing application bundle (Mac App Store)'
  app_plist="$APP_DIR/$APP_NAME.app/Contents/Info.plist"
  bundle_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app_plist")
  bundle_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app_plist")
  bundle_short_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app_plist")

  security cms -D -i "$MACOS_STORE_PROFILE" > "$APP_DIR/profile.plist" || exit 1
  app_identifier=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "$APP_DIR/profile.plist" 2>/dev/null)
  team_identifier=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.team-identifier" "$APP_DIR/profile.plist" 2>/dev/null)
  profile_name=$(/usr/libexec/PlistBuddy -c "Print :Name" "$APP_DIR/profile.plist" 2>/dev/null)
  rm -f "$APP_DIR/profile.plist"
  if [[ -z "$team_identifier" || "$app_identifier" != "$team_identifier.$bundle_id" ]]; then
    echo "Provisioning profile '$profile_name' is for '$app_identifier', not for '$bundle_id' (a macOS App Store profile for this bundle ID is needed)" 1>&2
    exit 1
  fi
  echo "Provisioning profile: '$profile_name' ($app_identifier)"

  cp "$MACOS_STORE_PROFILE" "$APP_DIR/$APP_NAME.app/Contents/embedded.provisionprofile" || exit 1
  cp "$ENTITLEMENTS_STORE" "$APP_DIR/store.entitlements" || exit 1
  /usr/libexec/PlistBuddy \
    -c "Add :com.apple.application-identifier string $app_identifier" \
    -c "Add :com.apple.developer.team-identifier string $team_identifier" \
    "$APP_DIR/store.entitlements" || exit 1
  codesign --force \
    --entitlements "$APP_DIR/store.entitlements" \
    --sign "$store_identity" \
    "$APP_DIR/$APP_NAME.app" || exit 1
  rm -f "$APP_DIR/store.entitlements"
fi

echo '---- Verifying code signature'
codesign --verify --strict --deep --verbose=2 "$APP_DIR/$APP_NAME.app" || exit 1

## NOTARIZATION ################################################################

if [[ $notarize_bundle = true ]] ; then
  echo '---- Notarizing application bundle'
  ditto -c -k --keepParent "$APP_DIR/$APP_NAME.app" "$APP_DIR/notarization.zip" || exit 1
  notary_output=$(xcrun notarytool submit "$APP_DIR/notarization.zip" "${notary_args[@]}" --wait --output-format json)
  rm -f "$APP_DIR/notarization.zip"

  notary_id=$(plutil -extract id raw -o - - <<< "$notary_output" 2>/dev/null)
  notary_status=$(plutil -extract status raw -o - - <<< "$notary_output" 2>/dev/null)
  echo "Notarization submission '$notary_id': $notary_status"

  if [[ "$notary_status" != "Accepted" ]] ; then
    echo "$notary_output" 1>&2
    if [[ -n "$notary_id" ]] ; then
      xcrun notarytool log "$notary_id" "${notary_args[@]}" 1>&2
    fi
    exit 1
  fi

  echo '---- Stapling notarization ticket'
  xcrun stapler staple "$APP_DIR/$APP_NAME.app" || exit 1
  xcrun stapler validate "$APP_DIR/$APP_NAME.app" || exit 1
  spctl --assess --type execute --verbose=2 "$APP_DIR/$APP_NAME.app" || exit 1
fi

## PACKAGE (zip or pkg) ########################################################

if [[ $deploy_mode = store ]] ; then
  echo '---- Creating installer package (Mac App Store)'
  rm -f "$PACKAGE_PKG"
  productbuild --component "$APP_DIR/$APP_NAME.app" /Applications --sign "$installer_identity" --symbolication "$APP_DIR/symbols" "$PACKAGE_PKG" || exit 1
  pkgutil --check-signature "$PACKAGE_PKG" || exit 1
else
  echo '---- Compressing package'
  rm -f "$PACKAGE_ZIP"
  ditto -c -k --keepParent "$APP_DIR/$APP_NAME.app" "$PACKAGE_ZIP" || exit 1
fi

## UPLOAD ######################################################################

case "$upload_target" in
  custom)
  : # TODO
  ;;
  store)
  echo '---- Uploading to App Store Connect'
  # altool reads the key from API_PRIVATE_KEYS_DIR, named after its key ID
  keys_dir=$(mktemp -d)
  cp "$ASC_KEY_PATH" "$keys_dir/AuthKey_$ASC_KEY_ID.p8" || exit 1
  API_PRIVATE_KEYS_DIR="$keys_dir" xcrun altool --upload-package "$PACKAGE_PKG" --type macos \
    --apple-id "$ASC_APP_ID" \
    --bundle-id "$bundle_id" \
    --bundle-version "$bundle_version" \
    --bundle-short-version-string "$bundle_short_version" \
    --apiKey "$ASC_KEY_ID" \
    --apiIssuer "$ASC_ISSUER_ID"
  upload_status=$?
  rm -rf "$keys_dir"
  [[ $upload_status -eq 0 ]] || exit 1
  ;;
esac
