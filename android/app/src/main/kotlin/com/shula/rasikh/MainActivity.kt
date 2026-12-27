package com.shula.rasikh

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import android.widget.RemoteViews
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Bridge for shared text, the home-screen widget, keeping the screen on and installing updates. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var shared: String? = null
    private var screenWanted = false
    private val readingDone = Runnable { setReading(false) }
    private val bookDone = Runnable { AwakeService.stop(this, BookService::class.java) }
    private val main = Handler(Looper.getMainLooper())
    private var reading = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // After a restart by the system the same intent is delivered again; it was already handled.
        if (savedInstanceState == null) shared = textOf(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        textOf(intent)?.let {
            shared = it
            channel?.invokeMethod("sharedText", null)
        }
    }

    private fun textOf(i: Intent?): String? = when (i?.action) {
        Intent.ACTION_SEND -> i.getStringExtra(Intent.EXTRA_TEXT)
        Intent.ACTION_PROCESS_TEXT -> i.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
        else -> null
    }?.take(200_000)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rasikh/native").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "takeSharedText" -> { result.success(shared); shared = null }
                        "keepScreenOn" -> {
                            screenWanted = call.arguments == true
                            keepScreen()
                            result.success(null)
                        }
                        "reading" -> {
                            main.removeCallbacks(readingDone)
                            if (call.argument<Boolean>("on") == true) {
                                if (!reading) {
                                    AwakeService.onStop[ReadingService::class.java] = {
                                        setReading(false)
                                        channel?.invokeMethod("stopReading", null)
                                    }
                                    AwakeService.start(this@MainActivity, ReadingService::class.java, call.argument<String>("title") ?: "", call.argument<String>("stop") ?: "")
                                }
                                setReading(true)
                            } else {
                                // A short pause between two cards or pages is not the end; a service cannot be started from the lock screen.
                                main.postDelayed(readingDone, 8000)
                            }
                            result.success(null)
                        }
                        "book" -> {
                            main.removeCallbacks(bookDone)
                            if (call.argument<Boolean>("on") == true) {
                                AwakeService.onStop[BookService::class.java] = { channel?.invokeMethod("stopBook", null) }
                                AwakeService.start(this@MainActivity, BookService::class.java, call.argument<String>("title") ?: "", call.argument<String>("stop") ?: "")
                            } else {
                                // A service must have shown its notification before it may be stopped.
                                main.postDelayed(bookDone, 3000)
                            }
                            result.success(null)
                        }
                        "bookProgress" -> {
                            AwakeService.progress(BookService::class.java, call.argument<Int>("percent") ?: 0, call.argument<String>("text") ?: "")
                            result.success(null)
                        }
                        "updateWidget" -> {
                            TodayWidget.store(this@MainActivity, call.argument<String>("count") ?: "", call.argument<String>("label") ?: "")
                            result.success(null)
                        }
                        "canInstall" -> result.success(
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls())
                        "openInstallPermission" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            }
                            result.success(null)
                        }
                        "installApk" -> { installApk(call.arguments as String); result.success(null) }
                        "openUrl" -> {
                            val uri = Uri.parse(call.arguments as String)
                            require(uri.scheme == "https")
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("ERR_NATIVE", e.message, null)
                }
            }
        }
    }

    private fun keepScreen() {
        if (screenWanted || reading) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun setReading(on: Boolean) {
        reading = on
        keepScreen()
        if (!on) AwakeService.stop(this, ReadingService::class.java)
    }

    override fun onDestroy() {
        main.removeCallbacks(readingDone)
        main.removeCallbacks(bookDone)
        AwakeService.onStop.clear()
        AwakeService.stop(this, ReadingService::class.java)
        AwakeService.stop(this, BookService::class.java)
        super.onDestroy()
    }

    private fun installApk(path: String) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
        startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        })
    }
}

/** Shows how many cards are due today. The app writes the numbers whenever they change. */
class TodayWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = draw(context, manager, ids)

    companion object {
        private fun prefs(c: Context) = c.getSharedPreferences("widget", Context.MODE_PRIVATE)

        fun store(c: Context, count: String, label: String) {
            prefs(c).edit().putString("count", count).putString("label", label).apply()
            val m = AppWidgetManager.getInstance(c)
            draw(c, m, m.getAppWidgetIds(ComponentName(c, TodayWidget::class.java)))
        }

        private fun draw(c: Context, m: AppWidgetManager, ids: IntArray) {
            val open = PendingIntent.getActivity(
                c, 0, Intent(c, MainActivity::class.java).setAction(Intent.ACTION_MAIN), PendingIntent.FLAG_IMMUTABLE)
            for (id in ids) {
                m.updateAppWidget(id, RemoteViews(c.packageName, R.layout.widget_today).apply {
                    setTextViewText(R.id.count, prefs(c).getString("count", "–"))
                    setTextViewText(R.id.label, prefs(c).getString("label", c.getString(R.string.app_name)))
                    setOnClickPendingIntent(R.id.root, open)
                })
            }
        }
    }
}
