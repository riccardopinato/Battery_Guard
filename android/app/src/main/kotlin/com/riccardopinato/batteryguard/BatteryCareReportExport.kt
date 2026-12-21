package com.riccardopinato.batteryguard

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import java.util.concurrent.Executors
import io.flutter.plugin.common.MethodChannel

/** Single explicit document creation with no filesystem permission or temp file. */
internal class BatteryCareReportExport(private val activity: Activity) {
    private data class Pending(
        val bytes: ByteArray,
        val result: MethodChannel.Result,
        val ticket: ReportWriteTicket = ReportWriteTicket(),
    )

    private val resolver by lazy { activity.applicationContext.contentResolver }
    private val main = Handler(Looper.getMainLooper())
    private var pending: Pending? = null
    private var writing: Pending? = null
    private var closed = false

    @Suppress("DEPRECATION")
    fun chooseDestination(contents: String?, result: MethodChannel.Result) {
        if (closed || pending != null || writing != null) {
            result.error("export_busy", null, null)
            return
        }
        val bytes = contents?.toByteArray(Charsets.UTF_8)
        if (bytes == null || bytes.isEmpty() || bytes.size > 16384) {
            result.error("export_invalid", null, null)
            return
        }
        pending = Pending(bytes, result)
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                    .setType("text/plain")
                    .putExtra(Intent.EXTRA_TITLE, "battery-care-report.txt"),
                REQUEST,
            )
        } catch (_: RuntimeException) {
            pending = null
            result.error("export_picker_unavailable", null, null)
        }
    }

    fun acceptResult(request: Int, resultCode: Int, data: Intent?) {
        if (request != REQUEST) return
        val operation = pending ?: return
        pending = null
        if (resultCode == Activity.RESULT_CANCELED) {
            operation.result.success(false)
            return
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            operation.result.error("export_invalid_destination", null, null)
            return
        }
        writing = operation
        save(uri, operation)
    }

    private fun save(uri: Uri, operation: Pending) {
        // With a single process worker a recreated Activity cannot race a
        // previous worker. Provider access uses the application resolver.
        val contentResolver = resolver
        val handler = main
        worker.execute {
            if (!operation.ticket.begin()) return@execute
            val result = try {
                // A write-only open can truncate an existing document before
                // returning. Inspect the same read/write descriptor instead.
                val descriptor = contentResolver.openFileDescriptor(uri, "rw")
                if (descriptor == null) {
                    WriteResult.FAILED
                } else {
                    ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { output ->
                        if (descriptor.statSize != 0L) {
                            WriteResult.DESTINATION_NOT_EMPTY_OR_UNKNOWN
                        } else {
                            output.write(operation.bytes)
                            WriteResult.SAVED
                        }
                    }
                }
            } catch (_: Exception) {
                // SAF does not promise atomic writes. Never delete or rewrite
                // a URI as cleanup: the provider owns it.
                WriteResult.FAILED
            }
            handler.post {
                if (writing !== operation) return@post
                writing = null
                when (result) {
                    WriteResult.SAVED -> operation.result.success(true)
                    WriteResult.DESTINATION_NOT_EMPTY_OR_UNKNOWN ->
                        operation.result.error("export_destination_unverified", null, null)
                    WriteResult.FAILED ->
                        operation.result.error("export_write_failed", null, null)
                }
            }
        }
    }

    fun close() {
        closed = true
        pending?.result?.success(false)
        pending = null
        val operation = writing ?: return
        if (operation.ticket.cancelBeforeOpen()) {
            writing = null
            operation.result.success(false)
        }
        // A provider write already in progress cannot be cancelled reliably.
        // Leave the actual result to the writer rather than reporting false.
    }

    private enum class WriteResult { SAVED, DESTINATION_NOT_EMPTY_OR_UNKNOWN, FAILED }

    companion object {
        private const val REQUEST = 4402
        private val worker = Executors.newSingleThreadExecutor()
    }
}
