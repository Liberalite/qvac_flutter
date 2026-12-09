# Changelog

## 0.1.0

First release, split out of `qvac_sdk` 0.1.0; the Swift plugin is unchanged apart from the file picker.

- Runs the QVAC 0.26.0 worker in the app on Bare Kit with JavaScriptCore, from the Swift package `dart run qvac:install_ios_runtime` builds, and pipes its bytes to Dart.
- Refuses iOS 15 and 16, and the Simulator unless the app opts in; suspends the worker while the app is hidden.
- The Files picker for `QvacFilePicker`, with bookmarks that open a picked file again on a later launch.
- A picked file comes as a link in the app's own folder (`path`) with `originalPath`: QVAC checks a model by listing its folder, which the sandbox does not grant.
