# RouteLocation

iOS 17.4+ · AGPL-3.0 · [GitHub Releases](https://github.com/peijungwu0302-Wu/StikDebug/releases/latest)

[繁體中文](README.md) | English

RouteLocation is a local location-simulation and route-playback tool for iPhone. Choose a coordinate or place, build routes on the device, and play them at a custom speed. RouteLocation is a location-only derivative of StikDebug; it does not require an account, custom backend, or cloud sync.

## Install

Add the official source in SideStore's source manager:

<https://raw.githubusercontent.com/peijungwu0302-Wu/StikDebug/main/source.json>

Install and update RouteLocation from the source page. You can also download the latest unsigned IPA and sign it with SideStore, AltStore, TrollStore, or another compatible tool:

<https://github.com/peijungwu0302-Wu/StikDebug/releases/latest/download/RouteLocation-unsigned.ipa>

GitHub Releases are the canonical changelog for each version.

## Features

- Select a single location from the map, search, favorites, or exact coordinates.
- Use the native Paste control to enter one coordinate or turn multiple coordinates into a route; pasting never starts simulation or playback automatically.
- Create, preview, save, and play multi-waypoint routes with straight or Apple Maps navigation geometry.
- Adjust playback speed, pause and resume, choose finite or infinite laps, and preserve route progress through location-connection recovery.
- Switch directly between a single point and route playback without first restoring the real location.
- Manage favorite places, recent locations, and saved routes.
- Optionally display an S2 grid on the map. It defaults to Lv.17 when unset, preserves saved preferences, and is a visual layer only; it does not participate in location or route playback.
- Choose Traditional Chinese or English, System / Light / Dark appearance, and a text-size preference that applies only to read-only coordinate values.

## Planning and playback

Choose Full or Compact in Settings. Pin a saved route for quick play. Hold the speed value for presets or enter a custom speed. Remaining time is per lap. Reverse a draft and recalculate navigation before playback. Long-press a saved route to duplicate it or share GPX (track) or JSON (full RouteLocation geometry and playback options).

Smart routes use Apple Maps. Point counts are preferences and actual distance may vary. Mountain roads may be unavailable. Failure keeps the previous candidate without inventing straight segments. Review the result and explicitly apply it. Generation never starts playback.

## Shortcut templates

Add both cellular shortcuts and check their names in Connection & System Diagnostics. Test while idle. For refresh, start with **Sidestore Only Refresh**. Select your own LocalDevVPN and SideStore Refresh All action after import. A successful launch cannot verify renewal. Check the embedded profile expiry in Settings. The reminder template sets a date five days ahead. Configure daily automation yourself in Shortcuts.

- [RouteLocationDataOn](https://www.icloud.com/shortcuts/fb4edf9362fd4d858564f185ca0cb5ee)
- [RouteLocationDataOff](https://www.icloud.com/shortcuts/1b57fd26b6914ba3b205be271641b7c7)
- [Sidestore Only Refresh](https://www.icloud.com/shortcuts/b0b387c56a5b4fa7846b6a4b1895dea3)
- [Sidestore刷新](https://www.icloud.com/shortcuts/b3c2464ab2e64ca99da73194efeb826a)
- [每天早上五點執行Sidestore刷新](https://www.icloud.com/shortcuts/63c5148cef1d491dbb107e53115bedc5)

Never share pairing files, raw logs or private route exports. The official feed is source.json. source-test.json is for testing only.

## Requirements

- iPhone running iOS 17.4 or later.
- Developer Mode enabled in iPhone Settings.
- A valid pairing file for this device. Pairing files are sensitive trust credentials; do not share, commit, or upload them.
- [LocalDevVPN](https://apps.apple.com/us/app/localdevvpn/id6755608044) installed and enabled to provide the local network path from RouteLocation to device services.
- Wi-Fi or cellular data; Wi-Fi is not a product requirement.
- The IPA installed and signed with SideStore, AltStore, TrollStore, or another compatible tool.

### DDI is optional

The Developer Disk Image (DDI) is an Apple developer-service component. RouteLocation checks and prepares it on a best-effort basis; an already-mounted image needs no duplicate work, and preparation failures are recorded for diagnostics while available location flows continue. An unmounted DDI does not block normal single-point or route location simulation. View its status or manually check/mount it under **Settings → Developer Tools**. DDI does not store or retrieve the device's real GPS position.

## First-time setup

1. Enable Developer Mode in iPhone Settings.
2. Install RouteLocation from the SideStore source, or install and sign the unsigned IPA.
3. Import a valid pairing file belonging to this iPhone.
4. Enable LocalDevVPN and grant the location access RouteLocation requests.
5. Return to the map; select a location and start simulation while Wi-Fi or cellular data is available.

Normal location use does not require DDI to be mounted first. If the device channel is not ready, follow the setup or connection guidance shown in the app. Pairing, LocalDevVPN, and device-service failures are separate from DDI status.

## On-demand User Guide

For a refresher, open **Settings → User Guide** at any time. Choose setup, single-point location, coordinate input, routes, smart routes and sharing, favorites, connection recovery, or Health Sync. Reading the guide does not start simulation or change your settings.

Open the **Interactive Tutorial Center** inside the guide for quick-start tasks, everyday features, and connection troubleshooting. Coaching highlights real controls and advances from actual app state. You still perform simulation, route start, and restore actions yourself. End any tutorial at any step; actions and saved data already completed are not rolled back.

<p>
  <em>v1.2.21 · Simulator</em><br>
  <img src="docs/images/guide/en-topics.png" width="280" alt="User Guide: choose a topic for the task you want to perform">
  <img src="docs/images/guide/en-setup.png" width="280" alt="Getting Started: pairing file, LocalDevVPN, and setup-check steps">
</p>

These are actual iPhone simulator screenshots captured after launching the app in GitHub Actions, not mockups or evidence of physical-device connectivity. [Screenshot provenance and reproduction](docs/images/guide/README.md).

### Validation Status

Actions UI tests can verify navigation, tutorial entry, and ending a tutorial. Single-point and Route Player demonstrations use public Taipei coordinates and injected state available only in DEBUG simulator builds. They send no device location commands and do not validate real GPS behavior. LocalDevVPN, actual simulation/restore, cellular-assisted recovery, and background playback still require physical-iPhone validation.

## Wi-Fi and cellular data

Either Wi-Fi or cellular data can carry the device-service connection. LocalDevVPN supplies only the local path from RouteLocation to the same iPhone; it does not proxy ordinary Internet traffic for other apps. If a cold cellular start needs the assisted flow, configure RouteLocation's Data Off / Data On Shortcuts first and follow the in-app instructions. That flow may temporarily turn cellular data off; DDI is not a prerequisite for it.

Apple Maps search, uncached map tiles, reverse geocoding, and new navigation-route calculations may require Internet access. Straight geometry and complete saved navigation geometry can be used locally.

## Single-point and route simulation

Select or enter a coordinate on the map, then tap **Simulate Here**. If a single point is already active, you can retarget directly without first restoring the real location. To create a route, add waypoints, choose straight or navigation geometry, set speed and lap behavior, preview, and then start playback. While playing, adjust speed, pause, or resume; if the location connection is interrupted, the app preserves progress through its existing recovery flow.

**Restore Real Location** stops the current simulation and clears the developer location override so the device returns to real GPS. Direct switching between a single point and a route preserves the simulated state instead of switching to real GPS first.

After previewing, tap Simulate Here on the place card, or choose Simulate Now directly in the input window. Touch and hold the speed for presets. Actual smart route distance depends on roads. Save a copy after changing speed or laps to keep both versions.

Imports are limited to 16 MiB per file. Check endpoints before sharing. JSON keeps settings and geometry, GPX shares a track, and the waypoint editor takes only coordinates. After running the refresh shortcut, return to the app to verify that the signing expiry was extended.

## Favorites and My

The **My** tab manages favorite places, recent locations, and saved routes. Favorite sorting—including manual order—is shared with the map's quick favorite picker. Data stays on the device; removing or reordering favorites does not upload it.

## Appearance, language, and coordinate text

Under **Settings → Interface**, choose Traditional Chinese or English, System / Light / Dark appearance, and Smaller, Standard, Larger, or Follow System coordinate text. The coordinate-text preference applies only to read-only exact-coordinate displays; it does not change place names, routes, buttons, ordinary text, or coordinate-entry fields.

Open Settings → Storage to see cached place counts and database size. There is no default limit or expiration. Set a size limit or refresh interval, or request updates on next use. Clearing this cache preserves favorites, recent places and routes.

## Optional Health Sync

Health Sync can calculate steps from elapsed time or distance during route playback and attempt to write them to Apple Health. It is optional; step writing requires usable HealthKit capability in the current signing configuration and user authorization. Some free sideloading signatures do not include the required HealthKit entitlement, so step sync may be unavailable. This does not affect single-point location, route playback, or any location feature. Single-point teleports do not record steps.

## Background playback limitations

Background playback is best-effort and managed by iOS. Force-quitting the app, iOS process termination, a device restart, a LocalDevVPN interruption, or other system conditions may stop playback. RouteLocation does not stop playback merely because a view changes or the app enters the background, and it cannot control another app's VPN.

## Privacy

RouteLocation stores favorites and routes locally and has no accounts, analytics, telemetry, custom backend, CloudKit, or route uploads. Apple services are contacted only when you use map display, search, navigation calculations, or place/address lookup. Pairing-file contents are not uploaded.

## Build from source

An actual iOS build requires macOS and Xcode:

```sh
xcodebuild -project StikDebug.xcodeproj -scheme StikDebug \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

GitHub Actions runs tests, archives the app, and packages an IPA on feature branches; production releases promote the same verified IPA artifact without rebuilding from the production tag. The unsigned IPA contains no personal Apple ID, signing certificate, or pairing file.

## Testing boundary

Automated tests cover coordinate parsing, route geometry and playback, persistence, connection recovery, and other application logic. Unit tests cannot prove behavior on a particular iPhone, carrier, LocalDevVPN setup, pairing file, RSD/DVT session, or iOS background state; those still require physical-device validation. Do not treat CI or simulator results as a guarantee for every device.

## Credits and license

RouteLocation is derived from **StikDebug**, developed by Stephen Bove (Stik) and contributors, and retains its upstream device-communication core and license. The `idevice` work is credited to jkcoxson and its contributors; see the source and license files for other upstream and package credits.

This project is distributed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**. See [LICENSE](LICENSE).
