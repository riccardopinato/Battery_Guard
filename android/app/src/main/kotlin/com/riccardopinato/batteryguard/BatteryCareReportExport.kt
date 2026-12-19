package com.riccardopinato.batteryguard

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodChannel

/** Single explicit document creation with no filesystem permission or temp file. */
internal class BatteryCareReportExport(private val activity: Activity) {
    private data class Pending(val bytes: ByteArray, val result: MethodChannel.Result)
    private var pending: Pending? = null
    private var writing: Pending? = null

    @Suppress("DEPRECATION")
    fun chooseDestination(contents: String?, result: MethodChannel.Result) {
        if (pending != null || writing != null) {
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
        Thread {
            val written = try {
                val stream = activity.contentResolver.openOutputStream(uri)
                stream != null && run {
                    stream.use { it.write(operation.bytes) }
                    true
                }
            } catch (_: Exception) {
                false
            }
            activity.runOnUiThread {
                if (writing !== operation) return@runOnUiThread
                writing = null
                if (written) operation.result.success(true)
                else operation.result.error("export_write_failed", null, null)
            }
        }.start()
    }

    fun close() {
        pending?.result?.success(false)
        pending = null
        writing?.result?.error("export_interrupted", null, null)
        writing = null
    }

    companion object {
        private const val REQUEST = 4402
    }
}
