import Flutter
import Foundation
import UIKit

#if canImport(QvacWorker)
  import QvacWorker
#endif

/// Runs the QVAC worker inside the app on Bare Kit and moves its IPC bytes to
/// and from Dart. Nothing more: the bare-rpc session, the worker contract and
/// every call live in Dart (`package:qvac`'s `RpcClient`), as on desktop and
/// Android.
///
/// The worker, its add-ons and Bare Kit (on JavaScriptCore) come from the
/// QvacWorker Swift package that `dart run qvac:install_ios_runtime` builds
/// with QVAC's own bundler. They start through the harness bare-stow wrote
/// for that worker (`QvacWorker.start`); it also handles bare-stow's `ready`,
/// `terminate` and exit messages, so the bytes on the channel are the
/// bare-rpc stream.
///
/// Channels, the same as on Android: `qvac_sdk/worker` (start, stop,
/// suspend, resume; `exited` back to Dart) and `qvac_sdk/ipc` (binary,
/// both ways).
public final class QvacSdkPlugin: NSObject, FlutterPlugin {
  private let control: FlutterMethodChannel
  private let bytes: FlutterBasicMessageChannel
  private let lock = NSLock()
  // Set and cleared on the main thread; read by the byte handler's queue.
  private var current: AnyObject?
  private var starting = false
  private var nextId = 0

  // Process-wide, as in QVAC's own transports: a new worker could crash on
  // the add-on state a killed one left behind.
  private static let stateLock = NSLock()
  private static var _uncleanStop = false
  fileprivate static var uncleanStop: Bool {
    get { stateLock.lock(); defer { stateLock.unlock() }; return _uncleanStop }
    set { stateLock.lock(); _uncleanStop = newValue; stateLock.unlock() }
  }

  private init(control: FlutterMethodChannel, bytes: FlutterBasicMessageChannel) {
    self.control = control
    self.bytes = bytes
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let messenger = registrar.messenger()
    let control = FlutterMethodChannel(name: "qvac_sdk/worker", binaryMessenger: messenger)
    let bytes = FlutterBasicMessageChannel(
      name: "qvac_sdk/ipc", binaryMessenger: messenger,
      codec: FlutterBinaryCodec.sharedInstance(), taskQueue: messenger.makeBackgroundTaskQueue?())
    let plugin = QvacSdkPlugin(control: control, bytes: bytes)
    registrar.addMethodCallDelegate(plugin, channel: control)
    QvacFiles.register(with: registrar)
    bytes.setMessageHandler { message, reply in
      if let data = message as? Data { plugin.write(data) }
      reply(nil)
    }
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    bytes.setMessageHandler(nil)
    stopInBackground()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start": start(args, result)
    case "stop": stop(result)
    case "suspend":
      suspend(linger: (args["lingerMs"] as? NSNumber)?.int32Value ?? 30_000)
      result(nil)
    case "resume":
      resume()
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ args: [String: Any], _ result: @escaping FlutterResult) {
    if let (code, message) = refusal(allowSimulator: args["allowSimulator"] as? Bool ?? false) {
      return result(FlutterError(code: code, message: message, details: Self.deviceFacts()))
    }
    if starting || session() != nil {
      return result(
        FlutterError(
          code: "ALREADY_RUNNING",
          message: "On-device AI is already running in this app. Use the connection you have, or close it first.",
          details: nil))
    }
    #if canImport(QvacWorker)
      let timeout = ((args["startTimeoutMs"] as? NSNumber)?.doubleValue ?? 60_000) / 1000
      let grace = ((args["graceMs"] as? NSNumber)?.doubleValue ?? 10_000) / 1000
      let memoryLimit = (args["memoryLimitBytes"] as? NSNumber)?.intValue ?? 0
      let home: URL
      do {
        home = try Self.homeDirectory()
      } catch {
        return result(FlutterError(code: "WORKER_SPAWN_FAILED", message: nil, details: "\(error)"))
      }
      starting = true
      nextId += 1
      let id = nextId
      Task {
        do {
          let started = try await QvacWorker.start(
            options: Worklet.Options(memoryLimit: memoryLimit), timeout: timeout, grace: grace)
          DispatchQueue.main.async {
            self.starting = false
            let s = Session(id: id, worklet: started.worklet, ipc: started.ipc, grace: grace)
            self.setSession(s)
            self.pipe(s)
            result([
              "id": id,
              "platform": "ios",
              "homeDir": home.path,
              "deviceBrand": "Apple",
              "deviceModel": Self.machine(),
              "osVersion": UIDevice.current.systemVersion,
              "profile": qvacProfileJson,
            ])
          }
        } catch {
          // A start that fails hands back no IPC to watch; its code says whether
          // the worker reported its exit (as in QVAC's own transports).
          let code = (error as? WorkerError)?.code
          if let code, Self.unreportedExitCodes.contains(code) { Self.uncleanStop = true }
          DispatchQueue.main.async {
            self.starting = false
            // No message: Dart words it from the code; the technical reason rides along.
            result(FlutterError(code: code ?? "WORKER_SPAWN_FAILED", message: nil, details: "\(error)"))
          }
        }
      }
    #else
      result(
        FlutterError(
          code: "RUNTIME_NOT_FOUND", message: nil,
          details:
            "this app was built without QVAC's iOS runtime: run `dart run qvac:install_ios_runtime`, then flutter clean and build again"
        ))
    #endif
  }

  // Why this device or process cannot start a worker, in plain words, checked
  // before Bare Kit starts. Dart words it again from [deviceFacts] with
  // QvacSupport, so the sentence people read has one source; these are its
  // fallback.
  private func refusal(allowSimulator: Bool) -> (String, String)? {
    if #unavailable(iOS 17) {
      return (
        "UNSUPPORTED_DEVICE",
        "On-device AI needs iOS 17 or newer. This \(UIDevice.current.model) runs iOS \(UIDevice.current.systemVersion)."
      )
    }
    if Self.isSimulator && !allowSimulator {
      return (
        "UNSUPPORTED_DEVICE",
        "On-device AI is untested on the iOS Simulator. Try it on an iPhone with iOS 17 or newer."
      )
    }
    if Self.uncleanStop {
      return (
        "WORKER_UNCLEAN",
        "On-device AI stopped unexpectedly earlier. Close the app fully and open it again to restart it."
      )
    }
    return nil
  }

  // The facts behind a refusal, for Dart's QvacSupport and for app code.
  private static func deviceFacts() -> [String: Any] {
    [
      "osVersion": UIDevice.current.systemVersion,
      "model": UIDevice.current.model,
      "machine": machine(),
      "simulator": isSimulator,
      "physicalMemory": NSNumber(value: ProcessInfo.processInfo.physicalMemory),
      "iosAppOnMac": ProcessInfo.processInfo.isiOSAppOnMac,
    ]
  }

  private static var isSimulator: Bool {
    #if targetEnvironment(simulator)
      return true
    #else
      return false
    #endif
  }

  // Such as iPhone12,1; a simulator names the device it plays.
  private static func machine() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
  }

  // Models are large and can be downloaded again: they live in Application
  // Support (kept across launches, unlike Caches) and stay out of iCloud and
  // computer backups.
  private static func homeDirectory() throws -> URL {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var home = support.appendingPathComponent("qvac", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try home.setResourceValues(values)
    return home
  }

  private static let unreportedExitCodes: Set<String> = [
    "WORKER_TIMEOUT", "WORKER_CLOSED", "WORKER_KILLED", "TRANSPORT_ERROR",
  ]

  private func session() -> AnyObject? {
    lock.lock()
    defer { lock.unlock() }
    return current
  }

  private func setSession(_ s: AnyObject?) {
    lock.lock()
    current = s
    lock.unlock()
  }

  #if canImport(QvacWorker)
    private final class Session: @unchecked Sendable {
      let id: Int
      let worklet: Worklet
      let ipc: BareStowHost.IPC
      let grace: TimeInterval
      // One writer keeps Dart's frames in the order they were sent.
      let frames: AsyncStream<Data>
      let input: AsyncStream<Data>.Continuation

      init(id: Int, worklet: Worklet, ipc: BareStowHost.IPC, grace: TimeInterval) {
        self.id = id
        self.worklet = worklet
        self.ipc = ipc
        self.grace = grace
        (frames, input) = AsyncStream.makeStream()
      }
    }

    private func write(_ data: Data) {
      (session() as? Session)?.input.yield(data)
    }

    // Worker to Dart, Dart to worker, and the exit report when the worker ends.
    private func pipe(_ s: Session) {
      Task.detached {
        for await frame in s.frames {
          do { try await s.ipc.write(frame) } catch { break }
        }
      }
      Task.detached { [weak self] in
        var failure: String?
        do {
          for try await chunk in s.ipc {
            DispatchQueue.main.async { self?.bytes.sendMessage(chunk) }
          }
        } catch {
          failure = "\(error)"
        }
        let code = await s.ipc.wait()
        // A worker that ended without reporting its exit leaves add-on state behind.
        if code == nil { QvacSdkPlugin.uncleanStop = true }
        s.input.finish()
        DispatchQueue.main.async {
          guard let self else { return }
          if self.session() === s { self.setSession(nil) }
          self.control.invokeMethod(
            "exited",
            arguments: [
              "id": s.id,
              "code": code.map { NSNumber(value: $0) as Any } ?? NSNull(),
              "message": failure.map { $0 as Any } ?? NSNull(),
            ])
        }
      }
    }

    private func stop(_ result: @escaping FlutterResult) {
      guard let s = session() as? Session else { return result(nil) }
      setSession(nil)
      Task.detached {
        let code = await Self.stop(s)
        DispatchQueue.main.async { result(code.map { NSNumber(value: $0) }) }
      }
    }

    private func stopInBackground() {
      guard let s = session() as? Session else { return }
      setSession(nil)
      Task.detached { _ = await Self.stop(s) }
    }

    // bare-stow kills a worker that ignores terminate for the grace; this waits
    // two seconds more, so a killed worker still reports its exit.
    private static func stop(_ s: Session) async -> Int32? {
      let first = FirstResult<Int32?>()
      let code = await withCheckedContinuation { continuation in
        first.set(continuation)
        Task { first.resume(await s.ipc.terminate()) }
        Task {
          try? await Task.sleep(nanoseconds: UInt64((s.grace + 2) * 1_000_000_000))
          first.resume(nil)
        }
      }
      if code == nil { uncleanStop = true }
      s.input.finish()
      return code
    }

    private func suspend(linger: Int32) {
      (session() as? Session)?.worklet.suspend(linger: linger)
    }

    private func resume() {
      (session() as? Session)?.worklet.resume()
    }
  #else
    private func write(_ data: Data) {}
    private func stop(_ result: @escaping FlutterResult) { result(nil) }
    private func stopInBackground() {}
    private func suspend(linger: Int32) {}
    private func resume() {}
  #endif
}

/// Resumes a continuation with the first value it is given.
private final class FirstResult<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, Never>?

  func set(_ continuation: CheckedContinuation<Value, Never>) {
    lock.lock()
    self.continuation = continuation
    lock.unlock()
  }

  func resume(_ value: Value) {
    lock.lock()
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume(returning: value)
  }
}
