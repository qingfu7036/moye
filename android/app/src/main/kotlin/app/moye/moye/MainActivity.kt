package app.moye.moye

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque
import java.util.concurrent.Executors
import java.util.zip.ZipFile

class MainActivity : FlutterActivity() {
    private val pending = ArrayDeque<Uri>()
    private val worker = Executors.newSingleThreadExecutor()
    private lateinit var books: MethodChannel
    private var ready = false
    private var busy = false
    private var immersive = false

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "app.moye/reader").setMethodCallHandler { call, result ->
            if (call.method == "setImmersive") {
                immersive = call.arguments == true
                applyBars()
                result.success(null)
            } else result.notImplemented()
        }
        books = MethodChannel(messenger, "app.moye/open_book")
        books.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                ready = true
                result.success(null)
                drain()
            } else result.notImplemented()
        }
    }

    private fun applyBars() {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        val bars = WindowInsetsCompat.Type.systemBars()
        if (immersive) {
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(bars)
        } else {
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
            controller.show(bars)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && immersive) applyBars()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null &&
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0
        ) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        if (intent.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        if (uri.scheme != "content" || uri.authority.isNullOrEmpty()) return
        pending.addLast(uri)
        drain()
    }

    // Acknowledge only after Dart has finished copying into the library.
    // Serial delivery also bounds temporary disk use to one open request.
    private fun drain() {
        if (!ready || busy || isDestroyed || pending.isEmpty()) return
        busy = true
        val uri = pending.removeFirst()
        worker.execute {
            var temp: File? = null
            val data = try {
                val file = File.createTempFile("open-book-", ".tmp", cacheDir)
                temp = file
                contentResolver.openInputStream(uri)!!.use { source ->
                    file.outputStream().use { target -> source.copyTo(target, 65536) }
                }
                val extension = detectFormat(file)
                val label = displayName(uri).substringBeforeLast('.').trim().take(180)
                mapOf("path" to file.path, "name" to (label.ifBlank { "未命名" } + extension))
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                if (isDestroyed || !ready) {
                    temp?.delete()
                    return@runOnUiThread
                }
                books.invokeMethod("open", data, object : MethodChannel.Result {
                    private fun finish() {
                        temp?.delete()
                        busy = false
                        drain()
                    }
                    override fun success(result: Any?) = finish()
                    override fun error(code: String, message: String?, details: Any?) = finish()
                    override fun notImplemented() = finish()
                })
            }
        }
    }

    private fun displayName(uri: Uri): String {
        val column = OpenableColumns.DISPLAY_NAME
        val name = runCatching {
            contentResolver.query(uri, arrayOf(column), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull()
        return name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .filterNot { it.isISOControl() }
    }

    // A provider's extension or MIME type alone cannot identify the book.
    private fun detectFormat(file: File): String {
        val header = file.inputStream().use { stream ->
            val bytes = ByteArray(1024)
            String(bytes, 0, stream.read(bytes).coerceAtLeast(0), Charsets.ISO_8859_1)
        }
        if (header.contains("%PDF-")) return ".pdf"
        require(header.startsWith("PK"))
        ZipFile(file).use { require(it.getEntry("META-INF/container.xml") != null) }
        return ".epub"
    }

    override fun onDestroy() {
        ready = false
        worker.shutdownNow()
        super.onDestroy()
    }
}
