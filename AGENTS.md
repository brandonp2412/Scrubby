# Android Device Installation

- For physical Android device installs, do not use `flutter run` or `flutter install`.
- Build the APK first, then install or update it with `adb install -r <path-to.apk>` so the existing app data is preserved.
- If `adb install -r` fails because of a signing-key mismatch, version downgrade, or another install error, report the failure and do not uninstall the existing app unless explicitly asked.

# Required Flutter Completion Checks

- Before considering any work complete, run all of the following and ensure they pass:
  1. `dart format .`
  2. `flutter analyze`
  3. `flutter test`
- Do not report work as completed while any of these checks are failing. Fix failures caused by the work; if a required check cannot be run, explicitly report why.

# Release notes
- Before publishing, inspect changes since the last published release, including the diff, not just commit titles. Write concise plain-English notes about actual user-visible changes.
- Commit the notes as release-notes/<version>.txt (without a v prefix), using at most 500 characters. Never use raw commit subjects, unverified claims, or generic placeholder text. Prepare notes before triggering the release workflow.
- The release workflow uses the same notes for supported release destinations. Do not publish an extra release solely because release automation changed. Do not rewrite historical releases.
- Scheduled releases wait for handwritten notes for the next version; the existing release cadence still applies.
- Update the next version’s notes whenever you commit user-visible changes so scheduled releases have an accurate summary.
