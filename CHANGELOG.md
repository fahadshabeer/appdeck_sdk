## 1.2.0

- While the app is open it says so every 2 minutes, and at once when someone comes back, so the panel's Realtime page stays right for people who only watch.

## 1.1.1

- A phone that has to register again sends its user properties again.

## 1.1.0

- Maintenance mode has its own ready screen, `AppDeckMaintenanceScreen`, and `AppDeckGate` shows it without any setup.
- A request refused because of maintenance, a paused app, a revoked key or a blocked phone updates `AppDeck.status` at once.
- The app asks for new settings while it stays open, and every minute during maintenance.
- `AppDeckGate`: `update` and `maintenance` are now optional.

## 1.0.0

First version: tokens, remote config, analytics, feedback, and the update and maintenance gate.
