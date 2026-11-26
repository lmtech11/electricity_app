package com.example.collector_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Sending a statement through WhatsApp, with the message and the PDF in the same message.
 *
 * The share sheet cannot do this. Printing.sharePdf hands the file to whatever app the collector
 * picks and the text is not part of it, so the customer receives a bare PDF: no heading, no idea of
 * what is owed or for which month, and no way to reply with "which bill?". Going straight at
 * WhatsApp with ACTION_SEND and both EXTRA_TEXT and EXTRA_STREAM puts the caption and the file in
 * one message, which is what a statement is.
 *
 * The file is written into the app's own cache and handed over as a FileProvider uri. A raw file
 * path would throw FileUriExposedException on any modern Android, and passing the bytes through an
 * extra would blow the 1MB binder limit that every PDF here is well past.
 */
class MainActivity : FlutterActivity() {

    private val channelName = "collector_app/whatsapp"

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
                // Lets Dart say up front whether WhatsApp can take the message at all, instead of
                // opening an intent that lands on an error screen.
                "isWhatsAppInstalled" -> {
                    result.success(isWhatsAppInstalled())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isWhatsAppInstalled(): Boolean {
        return try {
            packageManager.getPackageInfo("com.whatsapp", 0)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun sharePdfWithWhatsApp(
        path: String,
        text: String,
        phone: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        if (!isWhatsAppInstalled()) {
            result.error("whatsapp_missing", "تطبيق واتساب غير مثبت على هذا الجهاز", null)
            return
        }

        val file = File(path)
        if (!file.exists()) {
            result.error("no_file", "لم يتم العثور على ملف الفاتورة", null)
            return
        }

        val authority = "$packageName.fileprovider"
        val uri: Uri = FileProvider.getUriForFile(this, authority, file)

        // Both extras: the file is the message, the text is its caption. WhatsApp shows the caption
        // above the attachment, so the customer reads "فاتورة اشتراك المهرباء" and then sees the
        // statement it belongs to.
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            if (text.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, text)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (phone.isNotEmpty()) {
                // Pinning the recipient is the whole point: the collector taps one row and the
                // message is already addressed to the number the office has on file.
                data = Uri.parse("https://wa.me/$phone")
            }
            setPackage("com.whatsapp")
        }

        // A chooser is still needed even with the package pinned, because the send has to be granted
        // a permission through a resolver activity on newer Android versions.
        val chooser = Intent.createChooser(intent, "إرسال عبر واتساب").apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }

        startActivity(chooser)
        result.success(true)
    }
}
