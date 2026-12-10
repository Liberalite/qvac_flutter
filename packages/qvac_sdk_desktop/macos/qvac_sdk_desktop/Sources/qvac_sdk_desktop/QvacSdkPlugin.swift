import Cocoa
import CryptoKit
import FlutterMacOS
import UniformTypeIdentifiers

/// The file picker of a sandboxed macOS app, on the `qvac_sdk/files`
/// channel: `pick` shows the Open panel, `reopen` opens a file chosen on an
/// earlier launch from its security-scoped bookmark, `release` gives up the
/// access. A file the user picks stays readable by this app, and by the
/// QVAC worker's Bare process, which inherits the app's sandbox, until it
/// is released or the app quits.
///
/// The app needs `com.apple.security.files.user-selected.read-only` (the
/// Open panel) and `com.apple.security.files.bookmarks.app-scope` (opening it
/// again on a later launch).
public final class QvacSdkPlugin: NSObject, FlutterPlugin {
  /// Files being accessed, by path, so `release` can stop the right one.
  private var accessing: [String: URL] = [:]

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "qvac_sdk/files", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(QvacSdkPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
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
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    if let title = args["title"] as? String { panel.message = title }
    let extensions = args["extensions"] as? [String] ?? []
    if !extensions.isEmpty {
      // An extension macOS does not know, such as gguf, still gets a type.
      panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
    }
    let finish: (NSApplication.ModalResponse) -> Void = { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      result(self.open(url, bookmark: nil))
    }
    if let window = NSApp.keyWindow ?? NSApp.mainWindow {
      panel.beginSheetModal(for: window, completionHandler: finish)
    } else {
      finish(panel.runModal())
    }
  }

  private func reopen(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let text = args["bookmark"] as? String, let data = Data(base64Encoded: text) else {
      return result(FlutterError(code: "FILE_ACCESS_LOST", message: nil, details: "not a bookmark"))
    }
    do {
      var stale = false
      let url = try URL(
        resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
        bookmarkDataIsStale: &stale)
      // A stale bookmark still opens; the app is handed a fresh one to keep.
      result(open(url, bookmark: stale ? nil : text))
    } catch {
      result(FlutterError(code: "FILE_ACCESS_LOST", message: nil, details: "\(error)"))
    }
  }

  /// Starts access to [url] and describes it; makes a bookmark when [bookmark]
  /// is nil. Without the bookmarks entitlement the bookmark is nil.
  private func open(_ url: URL, bookmark: String?) -> [String: Any?] {
    let path = link(to: url)?.path ?? url.path
    if accessing[path] == nil, url.startAccessingSecurityScopedResource() { accessing[path] = url }
    let mark =
      bookmark
      ?? (try? url.bookmarkData(
        options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil,
        relativeTo: nil))?.base64EncodedString()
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
}
