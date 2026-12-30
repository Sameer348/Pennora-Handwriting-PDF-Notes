package com.pennora.pennora

import android.app.SearchManager
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import android.media.AudioFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.OpenableColumns
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognition
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognitionModel
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognitionModelIdentifier
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognizerOptions
import com.google.mlkit.vision.digitalink.recognition.Ink
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newSingleThreadExecutor()
    private var speech: Speech? = null
    private var sink: EventChannel.EventSink? = null

    private val opened = mutableListOf<String>()
    private var channel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    /** Copies a file that another app opened or shared with us. */
    private fun receive(intent: Intent) {
        val uris = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE ->
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            else -> return
        }.filter { it.scheme == "content" && it.authority?.startsWith(packageName) != true }
        work.execute {
            for (uri in uris.take(50)) runCatching {
                val shown = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null }
                val ext = when (contentResolver.getType(uri)) {
                    "application/pdf" -> ".pdf"; "image/png" -> ".png"; "image/jpeg" -> ".jpg"; else -> ""
                }
                var name = (shown ?: "file$ext").replace(Regex("[/\\\\\\x00]"), "_").takeLast(120).trimStart('.').ifEmpty { "file" }
                if (!name.contains('.')) name += ext
                val dir = File(cacheDir, "incoming-${System.nanoTime()}").apply { mkdirs() }
                val to = File(dir, name)
                contentResolver.openInputStream(uri)!!.use { from -> to.outputStream().use { from.copyTo(it) } }
                main.post { opened.add(to.path); channel?.invokeMethod("opened", null) }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "pennora/speech").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(args: Any?, events: EventChannel.EventSink?) { sink = events }
            override fun onCancel(args: Any?) { sink = null }
        })
        channel = MethodChannel(messenger, "pennora/native").also { it.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeOpened" -> { result.success(opened.toList()); opened.clear() }
                "readImage" -> readImage(call.arguments as String, result)
                "readInk" -> readInk(call.argument("strokes")!!, call.argument("lang")!!, result)
                "inkModel" -> inkModel(call.arguments as String, result)
                "translate" -> translate(call.argument("text")!!, call.argument("to")!!, result)
                "define" -> result.success(define(call.arguments as String))
                "videoFrame" -> videoFrame(call.argument("path")!!, call.argument<Number>("ms")!!.toLong(), result)
                "snapshot" -> snapshot(call.argument("x")!!, call.argument("y")!!, call.argument("w")!!, call.argument("h")!!, result)
                "keepAwake" -> {
                    if (call.arguments as Boolean) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                "recording" -> {
                    val service = Intent(this, RecordingService::class.java)
                    // Recording itself goes on when Android refuses the service.
                    runCatching {
                        if (call.arguments as Boolean) ContextCompat.startForegroundService(this, service) else stopService(service)
                    }
                    result.success(null)
                }
                "startSpeech" -> {
                    speech?.stop()
                    speech = null
                    // Recognising our own samples needs Android 13; older phones only record.
                    val ok = Build.VERSION.SDK_INT >= 33 && SpeechRecognizer.isRecognitionAvailable(this)
                    if (ok) speech = Speech(call.arguments as String).also { it.start() }
                    result.success(ok)
                }
                "feedSpeech" -> { speech?.feed(call.arguments as ByteArray); result.success(null) }
                "stopSpeech" -> { speech?.stop(); speech = null; result.success(null) }
                else -> result.notImplemented()
            }
        } }
    }

    override fun onDestroy() {
        speech?.stop()
        speech = null
        super.onDestroy()
    }

    private fun readImage(path: String, result: MethodChannel.Result) {
        val image = try {
            InputImage.fromFilePath(this, Uri.fromFile(File(path)))
        } catch (e: IOException) {
            return result.error("read", e.message, null)
        }
        val reader = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        reader.process(image)
            .addOnSuccessListener { result.success(it.text) }
            .addOnFailureListener { result.error("read", it.message, null) }
            .addOnCompleteListener { reader.close() }
    }

    private fun model(lang: String): DigitalInkRecognitionModel? {
        val id = runCatching { DigitalInkRecognitionModelIdentifier.fromLanguageTag(lang) }.getOrNull()
            ?: runCatching { DigitalInkRecognitionModelIdentifier.fromLanguageTag(lang.substringBefore('-')) }.getOrNull()
            ?: return null
        return DigitalInkRecognitionModel.builder(id).build()
    }

    private fun inkModel(lang: String, result: MethodChannel.Result) {
        val m = model(lang) ?: return result.success(false)
        RemoteModelManager.getInstance().download(m, DownloadConditions.Builder().build())
            .addOnSuccessListener { result.success(true) }
            .addOnFailureListener { result.success(false) }
    }

    private fun readInk(strokes: List<List<Double>>, lang: String, result: MethodChannel.Result) {
        val m = model(lang) ?: return result.success("")
        RemoteModelManager.getInstance().isModelDownloaded(m).addOnFailureListener { result.success("") }.addOnSuccessListener { ready ->
            if (!ready) return@addOnSuccessListener result.success("")
            val ink = Ink.builder()
            for (s in strokes) {
                val b = Ink.Stroke.builder()
                for (i in 0 until s.size - 1 step 2) b.addPoint(Ink.Point.create(s[i].toFloat(), s[i + 1].toFloat()))
                ink.addStroke(b.build())
            }
            val reader = DigitalInkRecognition.getClient(DigitalInkRecognizerOptions.builder(m).build())
            reader.recognize(ink.build())
                .addOnSuccessListener { result.success(it.candidates.firstOrNull()?.text ?: "") }
                .addOnFailureListener { result.success("") }
                .addOnCompleteListener { reader.close() }
        }
    }

    private fun translate(text: String, to: String, result: MethodChannel.Result) {
        val target = TranslateLanguage.fromLanguageTag(to.substringBefore('-'))
            ?: return result.error("language", "Language not supported", null)
        val finder = LanguageIdentification.getClient()
        finder.identifyLanguage(text).addOnCompleteListener { found ->
            finder.close()
            val from = (if (found.isSuccessful) TranslateLanguage.fromLanguageTag(found.result) else null) ?: TranslateLanguage.ENGLISH
            if (from == target) return@addOnCompleteListener result.success(text)
            val t = Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(target).build())
            t.downloadModelIfNeeded().onSuccessTask { t.translate(text) }
                .addOnSuccessListener { result.success(it) }
                .addOnFailureListener { result.error("translate", it.message, null) }
                .addOnCompleteListener { t.close() }
        }
    }

    private fun define(word: String): Boolean {
        val intents = listOf(
            Intent(Intent.ACTION_DEFINE).putExtra(Intent.EXTRA_TEXT, word),
            Intent(Intent.ACTION_WEB_SEARCH).putExtra(SearchManager.QUERY, "define $word"),
        )
        return intents.any { runCatching { startActivity(it) }.isSuccess }
    }

    private fun png(b: Bitmap): ByteArray = ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()

    private fun videoFrame(path: String, ms: Long, result: MethodChannel.Result) = work.execute {
        val r = MediaMetadataRetriever()
        val bytes = runCatching {
            r.setDataSource(path)
            r.getFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST)?.let(::png)
        }.getOrNull()
        runCatching { r.release() }
        main.post { result.success(bytes) }
    }

    private fun surface(v: View): SurfaceView? {
        if (v is SurfaceView && v.isShown && v.width > 0) return v
        if (v is ViewGroup) for (i in 0 until v.childCount) surface(v.getChildAt(i))?.let { return it }
        return null
    }

    private fun snapshot(x: Double, y: Double, w: Double, h: Double, result: MethodChannel.Result) {
        val d = resources.displayMetrics.density
        val area = Rect((x * d).toInt(), (y * d).toInt(), ((x + w) * d).toInt(), ((y + h) * d).toInt())
        val view = surface(window.decorView)
        if (view == null || !area.intersect(0, 0, view.width, view.height)) return result.success(null)
        val shot = Bitmap.createBitmap(area.width(), area.height(), Bitmap.Config.ARGB_8888)
        PixelCopy.request(view, area, shot, { ok ->
            if (ok == PixelCopy.SUCCESS) work.execute { val b = png(shot); main.post { result.success(b) } } else result.success(null)
        }, main)
    }

    /** Sends recorded samples to the phone's speech recognizer and starts it again after every pause. */
    @androidx.annotation.RequiresApi(33)
    private inner class Speech(private val lang: String) : RecognitionListener {
        private var recognizer: SpeechRecognizer? = null
        private var pipe: ParcelFileDescriptor.AutoCloseOutputStream? = null
        private val writer = Executors.newSingleThreadExecutor()
        private var running = true
        private var failures = 0
        private var began = 0L

        fun start() {
            if (!running) return
            began = SystemClock.elapsedRealtime()
            val ends = ParcelFileDescriptor.createPipe()
            pipe = ParcelFileDescriptor.AutoCloseOutputStream(ends[1])
            recognizer = (if (SpeechRecognizer.isOnDeviceRecognitionAvailable(this@MainActivity))
                SpeechRecognizer.createOnDeviceSpeechRecognizer(this@MainActivity)
            else SpeechRecognizer.createSpeechRecognizer(this@MainActivity)).also {
                it.setRecognitionListener(this)
                it.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, ends[0])
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, 16000)
                    putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                })
            }
            ends[0].close()
        }

        fun feed(b: ByteArray) {
            val p = pipe ?: return
            // The pipe blocks when the recognizer is slow, so never write on the main thread.
            writer.execute { try { p.write(b) } catch (_: IOException) {} }
        }

        fun stop() {
            running = false
            close()
            writer.shutdownNow()
        }

        private fun close() {
            val p = pipe
            pipe = null
            Thread { try { p?.close() } catch (_: IOException) {} }.start()
            recognizer?.destroy()
            recognizer = null
        }

        private fun send(b: Bundle?, final: Boolean) {
            val t = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
            if (!t.isNullOrBlank()) {
                failures = 0
                sink?.success(mapOf("text" to t, "final" to final))
            }
        }

        private fun again() {
            close()
            if (running) main.postDelayed({ start() }, 150)
        }

        override fun onPartialResults(b: Bundle?) = send(b, false)
        override fun onResults(b: Bundle?) { send(b, true); again() }
        override fun onError(error: Int) {
            // Silence also ends in an error; only quick failures in a row mean that it does not work.
            if (SystemClock.elapsedRealtime() - began > 2000) failures = 0
            if (++failures < 20) again() else running = false
        }
        override fun onReadyForSpeech(b: Bundle?) {}
        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(v: Float) {}
        override fun onBufferReceived(b: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onEvent(t: Int, b: Bundle?) {}
    }
}
