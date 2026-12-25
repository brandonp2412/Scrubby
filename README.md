<div align="center">
  <img src="docs/readme-icon.png" alt="Scrubby app icon" width="112" />

# Scrubby

An app for controlling your robot vacuum through Home Assistant.

Scrubby connects directly to your Home Assistant server. There are no ads, analytics or cloud services.

<p>
  <a href="https://f-droid.org/packages/app.scrubby.scrubby"><img src="docs/get-it-on-fdroid.png" alt="Get it on F-Droid" style="height: 80px !important" /></a>
</p>

<p>
  <a href="https://github.com/brandonp2412/Scrubby/releases/latest"><img src="https://img.shields.io/github/v/release/brandonp2412/Scrubby?style=for-the-badge&logo=github&label=GitHub%20Release" alt="Latest GitHub release" /></a>
  <a href="https://github.com/brandonp2412/Scrubby/blob/main/LICENSE"><img src="https://img.shields.io/github/license/brandonp2412/Scrubby?style=for-the-badge" alt="MIT license" /></a>
</p>
</div>

## Features

- Start, pause, dock and locate your vacuum.
- View live cleaning progress, maps, battery level and fan speed.
- Name rooms and clean them individually.
- Create and manage cleaning schedules.
- Change vacuum-specific settings available through Home Assistant.
- Receive Dreame notifications on Android, including cleaning updates, water tank alerts, maintenance reminders and errors.
- Receive every message from the Dreame app's inbox with the optional [Home Assistant component](home_assistant/README.md).
- Receive notifications when scheduled cleans fail (requires an administrator token).

## Screenshots

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1_en-US.png" alt="Robot vacuum dashboard" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2_en-US.png" alt="Cleaning schedules" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3_en-US.png" alt="Room selection" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/4_en-US.png" alt="Robot settings" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/5_en-US.png" alt="Editable floor map" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/6_en-US.png" alt="Cleaning history" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/7_en-US.png" alt="Schedule editor" style="height: 667px !important;" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/8_en-US.png" alt="Notification history" style="height: 667px !important;" />
</p>

[Browse all screenshots (phone, tablets and desktop)](https://brandonp2412.github.io/Scrubby/screenshots/)


## Installation

Available for Android, Linux, Windows and the web. Apple platforms are not currently supported.

[Download the latest release](https://github.com/brandonp2412/Scrubby/releases/latest) or build from source:

```sh
flutter pub get
flutter run
```

Enter your Home Assistant URL and a long-lived access token, which you can create under Profile → Security.

Select **Explore with demo home** to try the app without connecting a server.

## Contributing

Report bugs or request features on [GitHub](https://github.com/brandonp2412/Scrubby/issues). Remove access tokens, server URLs, maps and other private household data from reports.

See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md) for privacy and vulnerability reporting.

Licensed under the [MIT License](LICENSE).

Scrubby is independent of Home Assistant and Dreame. Both names are trademarks of their respective owners.
