import Flutter
import CryptoKit
import Foundation
import UIKit
import UniformTypeIdentifiers

/// The Files picker, on the `qvac_sdk/files` channel, as on macOS: `pick`
/// shows it, `reopen` opens a file chosen on an earlier launch from its
/// bookmark, `release` gives up the access. The QVAC worker runs inside the
/// app on Bare Kit, so a file the app may read, the worker may read too.
final class QvacFiles: NSObject, UIDocumentPickerDelegate {
  private var accessing: [String: URL] = [:]
  private var pending: FlutterResult?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "qvac_sdk/files", binaryMessenger: registrar.messenger())
    let files = QvacFiles()
    channel.setMethodCallHandler { call, result in files.handle(call, result) }
    // The channel holds the handler, and with it this object, for the
    // engine's life.
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pick": pick(args, result)
    case "reopen": reopen(args, result)
    case "release":
      if let path = args["path"] as? String, let url = accessing.removeValue(forKey: path) {
        url.stopAccessingSecurityScopedResource()
        if path != url.path { try? FileManager.default.removeItem(atPath: path) }
      }
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func pick(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard pending == nil else {
      return result(FlutterError(code: "PICKER_BUSY", message: "A file picker is already open.", details: nil))
    }
    let extensions = args["extensions"] as? [String] ?? []
    let types = extensions.compactMap { UTType(filenameExtension: $0) }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types.isEmpty ? [.item] : types, asCopy: false)
    picker.allowsMultipleSelection = false
    picker.delegate = self
    guard let top = Self.topViewController() else {
      return result(FlutterError(code: "PICKER_UNAVAILABLE", message: "No screen to show the picker on.", details: nil))
    }
    pending = result
    top.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let result = pending
    pending = nil
    guard let url = urls.first else { result?(nil); return }
    result?(open(url, bookmark: nil))
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = pending
    pending = nil
    result?(nil)
  }

  private func reopen(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let text = args["bookmark"] as? String, let data = Data(base64Encoded: text) else {
      return result(FlutterError(code: "FILE_ACCESS_LOST", message: nil, details: "not a bookmark"))
    }
    do {
      var stale = false
      let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
      result(open(url, bookmark: stale ? nil : text))
    } catch {
      result(FlutterError(code: "FILE_ACCESS_LOST", message: nil, details: "\(error)"))
    }
  }

  private func open(_ url: URL, bookmark: String?) -> [String: Any?] {
    let path = link(to: url)?.path ?? url.path
    if accessing[path] == nil, url.startAccessingSecurityScopedResource() { accessing[path] = url }
    // On iOS a bookmark made while the picked file is open keeps access to it.
    let mark =
      bookmark
      ?? (try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil))?
      .base64EncodedString()
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    return ["path": path, "originalPath": url.path, "name": url.lastPathComponent, "size": size, "bookmark": mark]
  }

  /// QVAC checks a local model by listing its folder, and the sandbox grants
  /// the picked file, not its folder. So the worker gets a link to the file
  /// in a folder of the app's own (Application Support), which it may list;
  /// opening the link opens the picked file, which the app's access covers.
  /// Measured 2026-12-09 in the sandboxed macOS example: without the link
  /// QVAC 0.26.0 failed with MODEL_FILE_LOCATE_FAILED.
  private func link(to url: URL) -> URL? {
    let fm = FileManager.default
    guard
      let support = try? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else { return nil }
    let key = SHA256.hash(data: Data(url.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    let dir = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "qvac_sdk", isDirectory: true)
      .appendingPathComponent("qvac_sdk/picked/\(key)", isDirectory: true)
    let link = dir.appendingPathComponent(url.lastPathComponent)
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil { try fm.removeItem(at: link) }
      try fm.createSymbolicLink(at: link, withDestinationURL: url)
      return link
    } catch {
      return nil
    }
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
