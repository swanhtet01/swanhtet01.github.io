package com.elriztechnology.unified_esc_pos_printer

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel

class PermissionHandler(private val context: Context) {

    companion object {
        private const val REQUEST_CODE = 29501
    }

    private var activity: Activity? = null
    private var pendingResult: MethodChannel.Result? = null

    fun setActivity(activity: Activity?) {
        this.activity = activity
        if (activity == null) {
            val pending = pendingResult
            pendingResult = null
            pending?.success(false)
        }
    }

    fun requestPermissions(includeDiscovery: Boolean, result: MethodChannel.Result) {
        // Check what's still missing using the application context. This works
        // even without an Activity (e.g. from a background isolate such as a
        // Firebase Messaging background handler or WorkManager), so callers can
        // proceed when the permissions were already granted in a prior
        // foreground session (issue #12).
        val needed = getRequiredPermissions(includeDiscovery).filter {
            ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED
        }

        if (needed.isEmpty()) {
            result.success(true)
            return
        }

        // Something still needs to be requested, which requires an Activity to
        // show the system prompt. Without one (background isolate) we cannot
        // prompt, so report not-granted and let the Dart layer surface a clear
        // error instead of silently hanging.
        val act = activity
        if (act == null) {
            result.success(false)
            return
        }

        // Android allows one outstanding request for this request code. Never
        // overwrite the first MethodChannel result while its system prompt is
        // open; the second caller can retry once the first request completes.
        if (pendingResult != null) {
            result.error(
                "PERMISSION_REQUEST_IN_PROGRESS",
                "Bluetooth permission request is already in progress",
                null,
            )
            return
        }
        pendingResult = result
        try {
            ActivityCompat.requestPermissions(act, needed.toTypedArray(), REQUEST_CODE)
        } catch (_: Exception) {
            pendingResult = null
            result.success(false)
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false

        val allGranted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        val pending = pendingResult
        pendingResult = null
        pending?.success(allGranted)
        return true
    }

    private fun getRequiredPermissions(includeDiscovery: Boolean): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (includeDiscovery) {
                listOf(
                    Manifest.permission.BLUETOOTH_SCAN,
                    Manifest.permission.BLUETOOTH_CONNECT,
                )
            } else {
                listOf(Manifest.permission.BLUETOOTH_CONNECT)
            }
        } else {
            if (includeDiscovery) {
                listOf(
                    Manifest.permission.BLUETOOTH,
                    Manifest.permission.BLUETOOTH_ADMIN,
                    Manifest.permission.ACCESS_FINE_LOCATION,
                )
            } else {
                listOf(Manifest.permission.BLUETOOTH)
            }
        }
    }
}
