package com.skilltimer.skill_timer

import android.app.Activity
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Программа внутри процесса Android. Dart запускается один раз и работает и с
 * экраном, и без него: нажатие в уведомлении может поднять уже выгруженный
 * процесс. Два запуска сразу писали бы в одну базу, не зная друг о друге.
 *
 * Вторая половина лежит в `lib/phone/phone.dart`.
 */
class Phone private constructor(private val context: Context) {
    val engine = FlutterEngine(context)
    val notification = TimerNotification(context)
    var activity: Activity? = null

    private val secret = Secret(context)
    private val channel =
        MethodChannel(engine.dartExecutor.binaryMessenger, "skill_timer/phone")

    init {
        channel.setMethodCallHandler { call, result -> answer(call, result) }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
    }

    /**
     * Просит Dart выполнить нажатия и отправить неотправленное. В [done]
     * приходит, всё ли ушло.
     */
    fun wake(done: (Boolean) -> Unit) {
        channel.invokeMethod(
            "wake",
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) = done(result == true)

                override fun error(code: String, message: String?, details: Any?) = done(false)

                override fun notImplemented() = done(false)
            },
        )
    }

    /** Отправит правки, когда будет сеть, даже если программу выгрузят. */
    fun syncLater() {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(SYNC_JOB) != null) return
        scheduler.schedule(
            JobInfo.Builder(SYNC_JOB, ComponentName(context, SyncJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build(),
        )
    }

    private fun answer(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeTaps" -> result.success(Taps.take(context))
            "showTimer" -> {
                notification.show(call, activity)
                result.success(null)
            }
            "hideTimer" -> {
                notification.hide()
                result.success(null)
            }
            "syncLater" -> {
                syncLater()
                result.success(null)
            }
            "readSecret" -> result.success(secret.read())
            "writeSecret" -> {
                secret.write(call.arguments as String)
                result.success(null)
            }
            "openPage" -> {
                val page = Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as String))
                context.startActivity(page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                result.success(null)
            }
            "scan" -> scan(result)
            else -> result.notImplemented()
        }
    }

    /**
     * Сканер показывает сам Google, поэтому доступ к камере не нужен. На новом
     * телефоне сканера может ещё не быть, тогда этот вызов его скачивает.
     */
    private fun scan(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .enableAutoZoom()
            .build()
        val scanner = GmsBarcodeScanning.getClient(activity ?: context, options)
        val fail = { error: Exception -> result.error("scan", error.message, null) }
        ModuleInstall.getClient(context)
            .installModules(ModuleInstallRequest.newBuilder().addApi(scanner).build())
            .addOnSuccessListener { response ->
                if (response.areModulesAlreadyInstalled()) {
                    scanner.startScan()
                        .addOnSuccessListener { result.success(it.rawValue) }
                        .addOnCanceledListener { result.success(null) }
                        .addOnFailureListener(fail)
                } else {
                    result.error("downloading", null, null)
                }
            }
            .addOnFailureListener(fail)
    }

    companion object {
        private const val SYNC_JOB = 1
        private var instance: Phone? = null

        /** Вызывать только из главного потока. */
        fun of(context: Context): Phone =
            instance ?: Phone(context.applicationContext).also { instance = it }
    }
}
