# AIOBooks for iOS, Android and Apple TV

Native apps for the AIOBooks server. Downloads are on the [Releases](https://github.com/Febsho/AIOBooks/releases) page under tags that start with `apps-v`. The server and the web app are in the root of this repository; this folder is not part of the Docker image.

On first start, enter the address of your own server.

## Android (11 or newer, arm64)

Install `AIOBooks-Android.apk`. The app reports new versions and installs them (**Settings → About**). Android asks once for permission to install apps.

```bash
cd android && ./gradlew :kit:test :app:assembleDebug
```

## iOS (26 or newer)

The IPA is unsigned and meant for [SideStore](https://sidestore.io) or AltStore. Add this source:

```
https://raw.githubusercontent.com/Febsho/AIOBooks/main/apps/altstore.json
```

The app shows new versions and opens SideStore. With a free Apple ID, SideStore has to sign the app again every 7 days.

```bash
cd ios && xcodegen generate && open AIOBooks.xcodeproj
```

## Apple TV (tvOS 26 or newer)

Its own interface for the remote, in `ios/TV`. The IPA is unsigned: sign it with [Sideloadly](https://sideloadly.io) or build it from Xcode.

```bash
cd ios && xcodegen generate && xcodebuild -scheme AIOBooksTV -destination 'generic/platform=tvOS' build CODE_SIGNING_ALLOWED=NO
```

A debug build in the simulator signs in by itself when `AIO_SERVER`, `AIO_USER` and `AIO_PASSWORD` are set.

## Publish a new version

```bash
apps/release.sh 1.2.3 "What is new"
```

This builds all three apps, creates the release and updates the SideStore source. It needs Xcode, xcodegen, `gh`, JDK 21, the Android SDK and the release key.
