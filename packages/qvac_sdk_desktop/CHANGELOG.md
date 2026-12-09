# Changelog

## 0.1.0

First release, split out of `qvac_sdk` 0.1.0.

- macOS, Windows and Linux: starts the QVAC 0.26.0 worker in a Bare process from Dart, from the runtime folder the app carries or the installed runtime.
- macOS: the Open panel with security-scoped bookmarks for `QvacFilePicker`, so a sandboxed app opens a model from anywhere the user picks, and again on the next launch.
- A picked file comes as a link in the app's own folder (`path`) with `originalPath`: QVAC checks a model by listing its folder, which the sandbox does not grant.
