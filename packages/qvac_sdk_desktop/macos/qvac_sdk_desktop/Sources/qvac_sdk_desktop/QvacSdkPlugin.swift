import Cocoa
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
    if accessing[url.path] == nil, url.startAccessingSecurityScopedResource() {
      accessing[url.path] = url
    }
    let mark =
      bookmark
      ?? (try? url.bookmarkData(
        options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil,
        relativeTo: nil))?.base64EncodedString()
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    return ["path": url.path, "name": url.lastPathComponent, "size": size, "bookmark": mark]
  }
}
