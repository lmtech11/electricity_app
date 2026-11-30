package com.example.collector_app

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Sending an invoice or statement through WhatsApp, with the message and the PDF in one message,
 * already addressed to the customer.
 *
 * The share sheet cannot do this: Printing.sharePdf hands the file to whatever app the collector
 * picks and the text is lost. Going straight at WhatsApp with ACTION_SEND and both EXTRA_TEXT and
 * EXTRA_STREAM puts the caption and the file in one message.
 *
 * Addressing: WhatsApp opens the customer's chat for an attachment when the intent carries the
 * "jid" extra (<digits>@s.whatsapp.net). The recipient must NOT be set as the intent's data: an
 * earlier version set data to a wa.me link, and Intent.setData() silently clears the MIME type, so
 * WhatsApp no longer matched the intent and Android showed "No apps can perform this action".
 *
 * Both WhatsApp and WhatsApp Business are supported; plain WhatsApp is preferred when both exist.
 */
class MainActivity : FlutterActivity() {

    private val channelName = "collector_app/whatsapp"
    private val whatsAppPackages = listOf("com.whatsapp", "com.whatsapp.w4b")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "sharePdf" -> {
                    val path = call.argument<String>("path")
                    val text = call.argument<String>("text") ?: ""
                    val phone = call.argument<String>("phone") ?: ""
                    val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                    if (path.isNullOrEmpty()) {
                        result.error("no_file", "لم يتم إنشاء ملف الفاتورة", null)
                        return@setMethodCallHandler
                    }
                    try {
                        sharePdfWithWhatsApp(path, text, phone, mimeType, result)
                    } catch (e: Exception) {
                        result.error("share_failed", e.message ?: "تعذر فتح واتساب", null)
                    }
                }
                // Lets Dart say up front whether WhatsApp can take the message at all.
                "isWhatsAppInstalled" -> result.success(installedWhatsApp() != null)
                else -> result.notImplemented()
            }
        }
    }

    /** The WhatsApp package to send through, or null when neither app is installed. */
    private fun installedWhatsApp(): String? {
        for (pkg in whatsAppPackages) {
            try {
                packageManager.getPackageInfo(pkg, 0)
                return pkg
            } catch (e: Exception) {
                // not installed, try the next one
            }
        }
        return null
    }

    private fun buildSendIntent(pkg: String, uri: Uri, mimeType: String, text: String, phone: String): Intent {
        return Intent(Intent.ACTION_SEND).apply {
            // Type is set and never followed by setData(), which would clear it.
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            if (text.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, text)
            if (phone.isNotEmpty()) putExtra("jid", "$phone@s.whatsapp.net")
            // ClipData carries the read grant reliably to the receiving app on every Android version.
            clipData = ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            setPackage(pkg)
        }
    }

    private fun sharePdfWithWhatsApp(
        path: String,
        text: String,
        phone: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        val pkg = installedWhatsApp()
        if (pkg == null) {
            result.error("whatsapp_missing", "تطبيق واتساب غير مثبت على هذا الجهاز", null)
            return
        }

        val file = File(path)
        if (!file.exists()) {
            result.error("no_file", "لم يتم العثور على ملف الفاتورة", null)
            return
        }

        val uri: Uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)

        // Addressed to the customer first. If this WhatsApp build will not take the addressed form,
        // fall back to the same message unaddressed, so the collector picks the chat rather than
        // getting nothing at all.
        val attempts = listOf(
            buildSendIntent(pkg, uri, mimeType, text, phone),
            buildSendIntent(pkg, uri, mimeType, text, "")
        )
        for (intent in attempts) {
            if (intent.resolveActivity(packageManager) == null) continue
            try {
                startActivity(intent)
                result.success(true)
                return
            } catch (e: ActivityNotFoundException) {
                // try the next form
            }
        }
        result.error("whatsapp_missing", "تعذر فتح واتساب على هذا الجهاز", null)
    }
}
