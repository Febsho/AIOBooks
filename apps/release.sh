#!/bin/bash
# Builds the iOS, Android and Apple TV apps, publishes them as release apps-v<version> and updates the SideStore source.
# Needs Xcode, xcodegen, gh, JDK 21, the Android SDK and ~/.aiobooks/keystore.properties.
set -euo pipefail
version=${1:?usage: release.sh 1.2.3 "notes"}
notes=${2:?release notes}
[[ $version =~ ^[0-9]+\.[0-9]{1,2}\.[0-9]{1,2}$ ]] || { echo "version must look like 1.2.3"; exit 1; }
[[ -f $HOME/.aiobooks/keystore.properties ]] || { echo "release key missing: updates would not install"; exit 1; }
apps=$(cd "$(dirname "$0")" && pwd)
export JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@21} ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
work=$(mktemp -d)
build=$(IFS=.; read -r a b c <<<"$version"; echo $((a * 10000 + b * 100 + c)))

(cd "$apps/android" && ./gradlew :kit:test :app:assembleRelease -PappVersion="$version" -q)
cp "$apps/android/app/build/outputs/apk/release/app-release.apk" "$work/AIOBooks-Android.apk"

(cd "$apps/ios" && xcodegen generate -q && xcodebuild -scheme AIOBooks -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/dd" CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" build -quiet)
mkdir "$work/Payload"
cp -R "$work/dd/Build/Products/Release-iphoneos/AIOBooks.app" "$work/Payload/"
app=$work/Payload/AIOBooks.app
# Ad-hoc signature that carries the entitlements SideStore reads when it signs again. SideStore puts its team in
# place of everything before the first dot, so the keychain groups need a placeholder there.
for pair in "$app/PlugIns/ContinueWidget.appex:Widget" "$app:App"; do
  sed 's/$(AppIdentifierPrefix)/TEAM./' "$apps/ios/Shared/${pair#*:}.entitlements" >"$work/entitlements.plist"
  plutil -extract keychain-access-groups.0 raw "$work/entitlements.plist" >/dev/null  # an empty file must stop the release
  codesign -f -s - --generate-entitlement-der --entitlements "$work/entitlements.plist" "${pair%%:*}"
done
(cd "$work" && zip -qry AIOBooks-iOS.ipa Payload)

# Apple TV. There is nothing to carry over, so it only needs an ad-hoc signature.
(cd "$apps/ios" && xcodebuild -scheme AIOBooksTV -configuration Release \
  -destination 'generic/platform=tvOS' -derivedDataPath "$work/ddtv" CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" build -quiet)
mkdir -p "$work/tv/Payload"
cp -R "$work/ddtv/Build/Products/Release-appletvos/AIOBooksTV.app" "$work/tv/Payload/"
codesign -f -s - "$work/tv/Payload/AIOBooksTV.app"
(cd "$work/tv" && zip -qry ../AIOBooks-tvOS.ipa Payload)

gh release create "apps-v$version" "$work/AIOBooks-iOS.ipa" "$work/AIOBooks-Android.apk" "$work/AIOBooks-tvOS.ipa" \
  --repo Febsho/AIOBooks --target main --title "AIOBooks Apps $version" --notes "$notes"
python3 -I "$apps/altstore.py" "$version" "$notes" "$(stat -f %z "$work/AIOBooks-iOS.ipa")"
git -C "$apps" add altstore.json
git -C "$apps" commit -qm "Apps $version: update SideStore source"
git -C "$apps" push -q
rm -rf "$work"
