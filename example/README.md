# Example app

One screen with every part of the SDK. Give it the public key of a test app:

```bash
flutter run --dart-define=APPDECK_KEY=pk_live_...
```

To use an AppDeck server on this computer, add `--dart-define=APPDECK_SERVER=http://127.0.0.1:3201` and run `adb reverse tcp:3201 tcp:3201` first.
