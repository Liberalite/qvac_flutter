package io.github.liberalite.qvac_flutter

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.tether.qvac.sdk.barekit.worker.start
import java.nio.ByteBuffer
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import to.holepunch.bare.kit.Worklet
import to.holepunch.bare.stow.host.Ipc
import to.holepunch.bare.stow.host.WorkerError

/**
 * Runs the QVAC worker inside the app on Bare Kit and moves its IPC bytes to
 * and from Dart. Nothing more: the bare-rpc session, the worker contract and
 * every call live in Dart (`package:qvac`'s `RpcClient`), as on desktop.
 *
 * The worker, its add-ons and Bare Kit are the ones Tether ships in its
 * `io.tether:qvac-sdk-android*` archives. They start through the harness
 * bare-stow generated for that worker (`worker.start`), the same one QVAC's
 * own Kotlin transport uses; it also handles bare-stow's `ready`, `terminate`
 * and exit messages, so the bytes on the channel are the bare-rpc stream.
 *
 * Channels: `qvac_flutter/worker` (start, stop, suspend, resume; `exited`
 * back to Dart) and `qvac_flutter/ipc` (binary, both ways).
 */
class QvacFlutterPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var control: MethodChannel
    private lateinit var bytes: BasicMessageChannel<ByteBuffer>
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    // Set and cleared on the main thread; read by the byte handler's queue.
    @Volatile private var session: Session? = null
    private var starting = false
    private var nextId = 0

    private class Session(val id: Int, val worklet: Worklet, val ipc: Ipc, val graceMs: Long) {
        // One writer keeps Dart's frames in the order they were sent.
        val input = Channel<ByteArray>(Channel.UNLIMITED)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        control = MethodChannel(binding.binaryMessenger, "qvac_flutter/worker")
        control.setMethodCallHandler(this)
        val queue = binding.binaryMessenger.makeBackgroundTaskQueue()
        bytes = BasicMessageChannel(binding.binaryMessenger, "qvac_flutter/ipc", BinaryCodec.INSTANCE, queue)
        bytes.setMessageHandler { message, reply ->
            if (message != null) {
                val copy = ByteArray(message.remaining())
                message.get(copy)
                session?.input?.trySend(copy)
            }
            reply.reply(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        control.setMethodCallHandler(null)
        bytes.setMessageHandler(null)
        val s = session ?: return
        session = null
        scope.launch { stopSession(s) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(call, result)
            "stop" -> {
                val s = session ?: return result.success(null)
                session = null
                scope.launch {
                    val code = stopSession(s)
                    main.post { result.success(code) }
                }
            }
            "suspend" -> {
                val linger = call.argument<Int>("lingerMs") ?: DEFAULT_LINGER_MS
                session?.let { s -> whileRunning { s.worklet.suspend(linger) } }
                result.success(null)
            }
            "resume" -> {
                session?.let { s -> whileRunning { s.worklet.resume() } }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        refusal()?.let { (code, message) -> return result.error(code, message, deviceFacts()) }
        if (session != null || starting) {
            return result.error(
                "ALREADY_RUNNING",
                "On-device AI is already running in this app. Use the connection you have, or close it first.",
                null,
            )
        }
        val timeoutMs = call.argument<Number>("startTimeoutMs")?.toLong() ?: 60_000L
        val graceMs = call.argument<Number>("graceMs")?.toLong() ?: 10_000L
        val memoryLimit = call.argument<Number>("memoryLimitBytes")?.toLong() ?: 0L
        starting = true
        val id = ++nextId
        scope.launch {
            val started = try {
                start(
                    context,
                    Worklet.Options(memoryLimit = memoryLimit),
                    timeout = timeoutMs.milliseconds,
                    grace = graceMs.milliseconds,
                )
            } catch (error: Throwable) {
                if (error is CancellationException) throw error
                // A start that fails hands back no Ipc to watch; its code says whether
                // the worker reported its exit (as in QVAC's AndroidBareKitTransport).
                val code = (error as? WorkerError)?.code
                if (code in UNREPORTED_EXIT_CODES) uncleanStop = true
                main.post {
                    starting = false
                    // No message: Dart words it from the code; the technical reason rides along.
                    result.error(code ?: "WORKER_SPAWN_FAILED", null, error.message ?: error.toString())
                }
                return@launch
            }
            val s = Session(id, started.worklet, started.ipc, graceMs)
            val profile = runCatching {
                context.assets.open("qvac/profile.json").bufferedReader().use { it.readText() }
            }.getOrNull()
            main.post {
                starting = false
                session = s
                pipe(s)
                result.success(
                    mapOf(
                        "id" to id,
                        "homeDir" to context.filesDir.absolutePath,
                        "deviceBrand" to Build.MANUFACTURER,
                        "deviceModel" to Build.MODEL,
                        "sdkInt" to Build.VERSION.SDK_INT,
                        "profile" to profile,
                    ),
                )
            }
        }
    }

    // Worker to Dart, Dart to worker, and the exit report when the worker ends.
    private fun pipe(s: Session) {
        scope.launch {
            for (frame in s.input) {
                try {
                    s.ipc.write(frame)
                } catch (_: Exception) {
                    break
                }
            }
        }
        scope.launch {
            var failure: String? = null
            try {
                s.ipc.data.collect { chunk ->
                    // Flutter sends from a direct buffer whose position is the length.
                    val buffer = ByteBuffer.allocateDirect(chunk.size).put(chunk)
                    main.post { bytes.send(buffer) }
                }
            } catch (error: Exception) {
                failure = error.message ?: error.toString()
            }
            val code = s.ipc.wait()
            // A worker that ended without reporting its exit leaves add-on state behind.
            if (code == null) uncleanStop = true
            s.input.close()
            main.post {
                if (session === s) session = null
                control.invokeMethod("exited", mapOf("id" to s.id, "code" to code, "message" to failure))
            }
        }
    }

    private suspend fun stopSession(s: Session): Int? {
        // Longer than the grace, so a worker killed when it runs out still reports its exit.
        val code = withTimeoutOrNull((s.graceMs + 2_000L).milliseconds) {
            runCatching { s.ipc.terminate() }.getOrNull()
        }
        if (code == null) uncleanStop = true
        s.input.close()
        return code
    }

    // Why this device or process cannot start a worker, in plain words, checked
    // before any QVAC or Bare Kit class is touched (they are built for API 29 and
    // arm64 only). Dart words it again from [deviceFacts] with QvacSupport, so the
    // sentence people read has one source; these are its fallback.
    private fun refusal(): Pair<String, String>? {
        val needs = "On-device AI needs Android 10 or newer on a 64-bit phone."
        if (isEmulator()) {
            return "UNSUPPORTED_DEVICE" to
                "On-device AI runs on real phones only, not on an emulator. Try it on a phone with Android 10 or newer."
        }
        if (Build.VERSION.SDK_INT < 29) {
            return "UNSUPPORTED_DEVICE" to "$needs This phone runs Android ${Build.VERSION.RELEASE}."
        }
        if (!android.os.Process.is64Bit() || Build.SUPPORTED_64_BIT_ABIS.isEmpty()) {
            return "UNSUPPORTED_DEVICE" to "$needs This phone is 32-bit."
        }
        if ("arm64-v8a" !in Build.SUPPORTED_64_BIT_ABIS) {
            return "UNSUPPORTED_DEVICE" to "$needs This device has a different kind of processor."
        }
        if (uncleanStop) {
            return "WORKER_UNCLEAN" to
                "On-device AI stopped unexpectedly earlier. Close the app fully and open it again to restart it."
        }
        return null
    }

    // The facts behind a refusal, for Dart's QvacSupport and for app code.
    private fun deviceFacts(): Map<String, Any> = mapOf(
        "sdkInt" to Build.VERSION.SDK_INT,
        "release" to Build.VERSION.RELEASE,
        "is64Bit" to (android.os.Process.is64Bit() && Build.SUPPORTED_64_BIT_ABIS.isNotEmpty()),
        "arm64" to ("arm64-v8a" in Build.SUPPORTED_64_BIT_ABIS),
        "emulator" to isEmulator(),
        "abis" to Build.SUPPORTED_ABIS.toList(),
    )

    private fun isEmulator(): Boolean {
        val hardware = Build.HARDWARE.lowercase()
        return hardware.contains("goldfish") || hardware.contains("ranchu") || hardware.contains("vbox86") ||
            Build.FINGERPRINT.startsWith("generic")
    }

    // A worklet that has exited is closed by the harness, after which its methods throw.
    private inline fun whileRunning(block: () -> Unit) {
        try {
            block()
        } catch (_: IllegalStateException) {
        }
    }

    companion object {
        // Process-wide, as in QVAC's own transport: a new worker could crash on the
        // add-on state a killed one left behind.
        @Volatile private var uncleanStop = false

        private val UNREPORTED_EXIT_CODES = setOf("WORKER_TIMEOUT", "WORKER_CLOSED", "WORKER_KILLED", "TRANSPORT_ERROR")
        private const val DEFAULT_LINGER_MS = 30_000
    }
}
