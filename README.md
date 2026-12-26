# AppDeck SDK for Flutter

Connects a Flutter app to our own AppDeck server and admin panel. One package replaces Firebase Analytics and Firebase Remote Config, and protects the app's API.

| Part | What it does | Where you see it in the panel |
|---|---|---|
| **Tokens** | Every API request carries a one-time token made on the phone | Requests, API keys |
| **Remote config** | Change settings without an app update, with rules per version, country, system or share of phones | App → Remote config |
| **Analytics** | Screens, sessions, time in the app, your own events and user properties | App → Analytics |
| **Users** | Active users, installs, versions, devices, countries | App → Users, Versions, Devices |
| **Feedback** | Problems, ideas, questions and ratings, with your answers | Feedback |
| **Update and maintenance** | Ask for an update or pause the app | App → Remote config |

The SDK does **not** call your API for you. Your app keeps its own API code; the SDK only adds the token.

Works on Android 7 and newer. The iPhone part (iOS 13 and newer) is written but has not been built or run yet. On the web, on desktop and in unit tests the app runs on its default values and nothing is sent.

## Quick start

**1. Make a public key.** In the panel open the app, then **API keys → New key**. Copy the key that starts with `pk_live_`. It is safe to ship inside the app. The secret key is never needed in an app.

**2. Add the package** to the app's `pubspec.yaml`:

```yaml
dependencies:
  appdeck_sdk:
    git:
      url: https://github.com/fahadshabeer/appdeck_sdk.git
      ref: v1.2.0
```

`ref` keeps every build on the same version. To update, change it to a newer tag and run `flutter pub get`.

**3. Start it** before `runApp`:

```dart
import 'package:appdeck_sdk/appdeck_sdk.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDeck.init(
    publicKey: 'pk_live_...',
    defaults: {'ads_enabled': true, 'ads_reward_minutes': 15},
  );
  runApp(const MyApp());
}
```

`init` only reads small files on the phone, so it doesn't hold up the start. The server is asked in the background. Without internet the app starts normally. Only a mistyped public key throws, so you notice it while developing.

Registration, active users, sessions and devices now work by themselves. The rest is below.

## Tokens

Add one line after creating your `Dio`:

```dart
final dio = Dio(BaseOptions(baseUrl: 'https://kwaisaverapi.invosplit.com'));
AppDeck.protect(dio);

final answer = await dio.post('/v1/extract', data: {'url': link}); // carries a token
```

- Call `protect` **after** adding your other interceptors, so the token is made for the final request.
- Only requests to AppDeck's own server get a token. Downloads from other sites through the same `Dio` never do.
- For another server of yours: `AppDeck.protect(dio, hosts: {'api.myshop.com'})`.
- Remove the old `X-Api-Key` header from the new app version. Installed older versions keep working with it.

A wrong phone clock and a phone the server no longer knows are repaired, and the request is sent once more. Your code doesn't notice.

**Without Dio**, make the header right before each request:

```dart
final url = Uri.parse('https://api.myshop.com/orders');
final body = jsonEncode({'item': 5});
final headers = await AppDeck.headersFor('POST', url, body: body);
```

One header works once, for two minutes, and only for that exact method, address and body.

**What an app may see when a request is refused** (`key` in the answer):

| `key` | Meaning |
|---|---|
| `maintenance` | Maintenance mode is on. The gate shows it by itself |
| `app_paused` | The app or its project is paused in the panel |
| `key_revoked` | This version's public key was revoked, so the user must update |
| `phone_blocked` | This phone was blocked |
| `rate_limited` | A limit you set in the panel was reached |

### Your own server

A project with its own server checks the token like this:

1. Create a **backend key** in the panel under **Projects and keys**. Keep it on the server only.
2. Pass each request's token to `POST https://kwaisaverapi.invosplit.com/v1/verify`. "How to connect" on the project page has the code.
3. When refusing, answer with the `status` from AppDeck's answer and pass on `key`, `message` and `server_time`. The SDK needs them to repair a wrong clock and to notice maintenance.

Check the path exactly as the phone sent it. If a proxy removes a part such as `/api`, add it back before asking.

## Remote config

```dart
final config = AppDeck.config;

config.getBool('ads_enabled');
config.getInt('ads_reward_minutes');
config.getDouble('price');
config.getString('welcome', or: 'Hello');
config.getJson<Map<String, dynamic>>('links');
```

Reading never waits and never throws. A value comes from the server, else from the last answer saved on the phone, else from your `defaults`. A value of the wrong type falls back to the default.

**Wait on the splash screen** for fresh values, but never longer than you allow:

```dart
await AppDeck.config.ready(timeout: const Duration(seconds: 3));
```

**React to changes** while the app is open:

```dart
ListenableBuilder(
  listenable: AppDeck.config,
  builder: (context, _) => Text(AppDeck.config.getString('welcome')),
);
```

New values are fetched at every start, and every 15 minutes while the app is used (`refreshEvery` in `init`). `AppDeck.refresh()` asks at once. In the panel, nothing reaches phones until you press **Publish**.

## Analytics

```dart
AppDeck.analytics.log('video_saved', {'platform': 'kwai', 'seconds': 7});
AppDeck.analytics.screen('home');
AppDeck.analytics.setUserProperty('plan', 'premium');
```

**Screens by themselves:** add the observer to `MaterialApp`, `Navigator` or `GoRouter`.

```dart
navigatorObservers: [AppDeckObserver()],
```

It uses route names: `/player/123` counts as `player`. For other names pass `nameOf`. Dialogs and bottom sheets aren't counted.

- Text values are counted, so the panel shows the most common ones. Numbers are averaged. To count a number like a quality, send it as text: `'1080'`.
- Names become small letters with underscores: `Video Saved` and `videoSaved` are both `video_saved`. At most 40 letters, and 25 details per event.
- Events wait on the phone and leave in packages: every 30 seconds, after 25 events, and when the app closes. Offline events are kept, up to 1,000, and count for the day they happened if they arrive within 7 days.
- You may log before `init`; nothing is lost.
- **Never put links, names, emails or file paths in events.**

Sent by itself: `session_start` (a new one after 30 minutes away), `app_use` with the seconds the app was open, and `screen_view` when you use the observer.

**Realtime:** while the app is open, a small empty package every 2 minutes tells the panel that someone is still there, and one more at once when they come back. Nothing is sent in the background, or when statistics are off.

If a user says no to statistics: `AppDeck.init(..., analyticsEnabled: false)`, or later `AppDeck.analytics.setEnabled(false)`. The SDK doesn't remember this choice, so save it in your settings and pass it at every start.

## Update and maintenance

Put the gate in `MaterialApp.builder`:

```dart
MaterialApp(
  builder: (context, child) => AppDeckGate(
    update: (context, status) => UpdateScreen(minVersion: status.minVersion),
    child: child!,
  ),
);
```

It covers the app as soon as the panel says so and goes away by itself. What the user was doing stays alive underneath.

**Maintenance** has a ready screen in your app's colors. In the panel open **Remote config**, switch on **Maintenance mode**, save and **publish**. Then:

- The server refuses the app's token requests with status 503 and the key `maintenance`. `/v1/verify` tells your own server the same.
- An open app notices at its next request, on returning to it, or at the next config check. A newly started app notices within seconds.
- While the screen is shown the app asks every minute, so it opens again soon after you switch maintenance off. "Try again" asks at once.
- Config, analytics and feedback keep working. Older app versions that still use the old API key are not affected.

Use your own texts or your own screen:

```dart
AppDeckGate(
  maintenance: (context, status) => AppDeckMaintenanceScreen(
    message: status.maintenance!, // empty when the panel has no message
    title: l10n.maintenanceTitle,
    fallback: l10n.maintenanceBody,
    button: l10n.retry,
  ),
  child: child!,
);
```

Leave the panel's message empty to show `fallback`, for example in the user's language. Skip full-screen ads while `AppDeck.status.value.inMaintenance` is true.

**Update:** without `update` the app goes on, and you handle `AppDeck.status` yourself. `refused` is shown when the app is paused, its key is revoked or the phone is blocked.

## Feedback

```dart
try {
  await AppDeck.feedback.send(type: FeedbackType.problem, message: text, email: email);
} on AppDeckException catch (e) {
  showMessage(e.message); // written for users, in English
}

await AppDeck.feedback.rate(5, message: 'Great app');
final mine = await AppDeck.feedback.list(); // what this user sent, with your answers
await AppDeck.feedback.reply(mine.first.id, 'Still happening');
```

The server adds the phone, version and last failed requests. A user can send 20 messages a day. For other languages, choose your own text by `e.key` (`offline`, `invalid_email`, `rate_limited`, ...).

## Moving from Firebase

| Firebase | AppDeck |
|---|---|
| `Firebase.initializeApp()` | `AppDeck.init(...)` |
| `remoteConfig.setDefaults(map)` | `defaults:` in `init` |
| `remoteConfig.fetchAndActivate()` | `AppDeck.config.ready(timeout: ...)` |
| `remoteConfig.getBool('x')` | `AppDeck.config.getBool('x')` |
| `analytics.logEvent(name:, parameters:)` | `AppDeck.analytics.log(name, {...})` |
| `analytics.logScreenView(screenName:)` | `AppDeck.analytics.screen(name)` |
| `analytics.setUserProperty(name:, value:)` | `AppDeck.analytics.setUserProperty(name, value)` |
| `FirebaseAnalyticsObserver` | `AppDeckObserver` |

**Before removing Firebase from an app:**

- Copy its Remote Config settings into the panel and **publish** them, or phones use the app's defaults.
- Old numbers don't move over. Keep both for one release if you want to compare.
- Firebase Messaging, Crashlytics and Google Ads conversion tracking have no replacement here.
- Users are counted again from zero, each when they first open the new version.

## How a request is protected

1. On first start the phone makes its own key pair. The private half stays in the Android Keystore or the iPhone's Secure Enclave and can't be read out, not even by the app.
2. The phone registers with the public half and gets an ID.
3. For each request the SDK writes a small note: method, path, a fingerprint of the body, the time and a random number. The phone signs it.
4. The note is locked with the app's public key. Only the server can open it.
5. The server checks the signature, the time and the request, and accepts each token once.

So a copied token is useless, a changed request is refused, and the public key alone doesn't let anyone act as an existing phone. **What it can't do:** someone who takes the app apart can register a phone of their own with the public key. You can see and block that phone, limit requests per phone, or revoke the key.

A few phones have a broken Keystore. Those keep their key in the app's private folder instead.

One token takes about 16 ms in a release build (measured on an Infinix X6811). Debug builds are much slower; judge speed only in release.

## Store forms

For Google Play's "Data safety" and Apple's "App privacy", the SDK sends: app interactions, a random ID per installation, phone model, system version, app version, language, and country (from the network, SIM or phone settings, not from location). A feedback message and email only when the user writes them. No advertising ID, contacts or location. An iOS privacy file is included.

## When something doesn't work

| What you see | What to do |
|---|---|
| `invalid_token` | The public key doesn't belong to an app in this panel. Copy it again |
| `request_changed` | Something changed the request after the token was made. Call `protect` last |
| A setting keeps its old value | Publish it in the panel, then open the app again |
| Events don't show up | Wait a minute, or call `AppDeck.analytics.send()`, then look at **Just arrived** under Analytics |
| `MissingPluginException` | Stop the app and run it again; a hot restart isn't enough after adding the package |

In support messages, `AppDeck.installId` tells you which phone it is.

## Working on the SDK

```bash
flutter test
```

On a phone, against the AppDeck server on this computer (`npm --prefix server run dev` in `appdeck-admin`):

```bash
adb reverse tcp:3201 tcp:3201
```

```bash
cd example && flutter test integration_test --dart-define=APPDECK_KEY=pk_live_...
```

The phone test expects the app's published config to be `ads_enabled` = false, `ads_reward_minutes` = 20 and `links` = `{"help":["a","b"]}`.
