# Android app

The app lives in `android/` (Kotlin, Jetpack Compose). One build works with
any Fantastodo server: the server URL is entered on the sign-in screen.

## Building

You need the Android SDK (Android Studio, or the command line tools) and
JDK 17 or newer.

```sh
cd android
./gradlew assembleDebug      # app/build/outputs/apk/debug/app-debug.apk
./gradlew installDebug       # onto a connected phone or emulator
```

- The debug build is `com.fantastodo.app.dev` ("Fantastodo Dev") and can sit
  next to the release build. It allows plain http, for a laptop dev server.
- The release build (`./gradlew assembleRelease`) is `com.fantastodo.app`
  and only talks https. It is unsigned: sign it with your own keystore
  (`apksigner`, or a `signingConfigs` block in a local Gradle file) before
  installing it.

### Default server

`android/gradle.properties` holds the URL pre-filled on the sign-in screen.
Override it per machine in `~/.gradle/gradle.properties` or
`android/local.properties`:

```properties
fantastodo.devServer=http://192.168.1.50:4000
fantastodo.prodServer=https://todo.example.com
```

### Against a laptop dev server

The dev server binds 127.0.0.1. The simplest way to reach it from an
emulator or a USB phone is to forward the port and sign in to
`http://localhost:4000`:

```sh
adb reverse tcp:4000 tcp:4000
```

## Push notifications

Reminders and "assigned to you" notifications reach the phone in one of two
ways. The app picks FCM when the build has Firebase settings, otherwise
UnifiedPush. Settings > Notifications shows which one is on and has a
"Send a test" button.

### UnifiedPush (no Google account needed)

Install a UnifiedPush distributor on the phone, such as
[ntfy](https://ntfy.sh) (pointed at ntfy.sh or your own ntfy server). The
app registers with it and gives the server the endpoint URL; the server
POSTs each notification to it. Nothing to configure on the server, except:

- `UNIFIED_PUSH_ALLOW_HTTP=true` if your ntfy server is plain http (e.g. on
  your LAN). By default only https endpoints are accepted.
- `UNIFIED_PUSH_AUTH_TOKENS=ntfy.example.com=tk_xxx` if your ntfy server
  requires an access token to publish.

With ntfy, turn off battery optimization for the ntfy app, or messages
arrive late while the phone sleeps.

### Firebase Cloud Messaging

1. Create a Firebase project and add two Android apps: `com.fantastodo.app`
   and `com.fantastodo.app.dev`.
2. Fill in the `fantastodo.fcm.*` values in `~/.gradle/gradle.properties`
   or `android/local.properties` (Project settings > General > Your apps).
   No `google-services.json` is needed.
3. On the server, create a service account key (Project settings > Service
   accounts > Generate new private key) and set `FCM_SERVICE_ACCOUNT_JSON`
   to its contents, or `FCM_SERVICE_ACCOUNT_FILE` to its path.

A build with FCM values only works with servers that hold the matching
service account, so FCM suits a single instance; UnifiedPush works with any.

## Features

- Today, Upcoming, Assigned to me and Search; the list tree in the drawer.
- Tap the bubble to finish an item; long press for status, quantity
  (shopping lists) and more.
- In a list, drag an item by the grip at its left to reorder it or move it
  into another section; delete it from the long-press sheet. A section's
  ⋮ menu deletes the section (its items stay, with no section).
- AI sorting, once an API key is saved on the website: the wand in quick
  add (and on the widget, which starts voice input into the Inbox) sends
  the capture to be split and filed in the background; long press any item
  and choose AI sort to do the same later. Waiting items show a pulsing
  wand, failed ones a red wand.
- Shopping lists show past items ranked by how often they're bought; tap one
  to add it back, long press to pick a quantity.
- Quick add understands the same syntax as the website ("Milk x3",
  "dentist fri at 10am p1 #home"), and has voice input. Without a
  connection, quick adds are queued and sent when the server is reachable.
- Themes: the same light and dark themes as the website, picked in Settings
  and shared with the account. System/Light/Dark and "Match wallpaper"
  (Material You colors, Android 12+) are set per phone. The widget keeps
  Android's own colors.
- A home screen widget shows open items from the lists you pick, with quick
  add and voice buttons.
