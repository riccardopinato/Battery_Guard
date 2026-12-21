package com.riccardopinato.batteryguard

import android.Manifest
import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val controlChannel = "com.riccardopinato.batteryguard/control"
    private val eventChannel = "com.riccardopinato.batteryguard/events"
    private val reportExport = BatteryCareReportExport(this)
    private val notificationRequestCode = 4401
    private val careProfileIds = setOf("daily", "longevity", "night")
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        NotificationHelper.createChannels(this)
        if (MonitoringPreferences.get(this).enabled) {
            MonitoringService.sync(this)
        }
        BatteryGuardWidgetProvider.updateAll(this, force = true)
        QuickSettingsTileService.requestRefresh(this)
    }

    @Deprecated("Compatibility with the system document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        reportExport.acceptResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        reportExport.close()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, controlChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSnapshot" ->
                        result.success(BatteryInfoReader.read(this))
                    "getDeviceIdentity" ->
                        result.success(DeviceIntelligence.identity())
                    "getChargeProtectionCapability" ->
                        result.success(ChargeProtectionManager.capability(this))
                    "getChargeProtectionState" ->
                        result.success(
                            ChargeProtectionManager.state(
                                this,
                                MonitoringPreferences.get(this).targetLevel,
                            ),
                        )
                    "verifyChargeProtection" ->
                        result.success(
                            ChargeProtectionManager.verifyNow(this),
                        )
                    "openChargeProtectionSettings" ->
                        result.success(
                            ChargeProtectionManager.openSystemBatterySettings(
                                this,
                            ),
                        )
                    "getConfig" ->
                        result.success(MonitoringPreferences.asMap(this))
                    "setConfig" -> {
                        val values =
                            call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        MonitoringPreferences.save(this, values)
                        MonitoringService.sync(this)
                        BatteryGuardWidgetProvider.updateAll(this, force = true)
                        QuickSettingsTileService.requestRefresh(this)
                        result.success(null)
                    }
                    "getHistory" ->
                        result.success(HistoryStore.getAll(this))
                    "getChargingSessions" ->
                        result.success(ChargingSessionStore.getAll(this))
                    "getCurrentChargingSession" ->
                        result.success(ChargingSessionStore.getCurrent(this))
                    "clearHistory" -> {
                        HistoryStore.clear(this)
                        ChargingSessionStore.clearCompleted(this)
                        result.success(null)
                    }
                    "getChargeTests" ->
                        result.success(ChargeTestStore.getAll(this))
                    "saveChargeTest" -> {
                        val values =
                            call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        writeChargeTestData(result) { ChargeTestStore.add(it, values) }
                    }
                    "clearChargeTests" ->
                        writeChargeTestData(result, ChargeTestStore::clear)
                    "getChargingSetups" ->
                        result.success(ChargingSetupStore.getAll(this))
                    "saveChargingSetup" -> {
                        val values =
                            call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        ChargingSetupStore.save(this, values)
                        result.success(null)
                    }
                    "deleteChargingSetup" -> {
                        val id = call.arguments?.toString().orEmpty()
                        ChargingSetupStore.delete(this, id)
                        result.success(null)
                    }
                    "getBatteryHealthReport" -> {
                        val snapshot = BatteryInfoReader.read(this)
                        BatteryHealthStore.record(this, snapshot)
                        IdleDrainStore.record(this, snapshot)
                        result.success(BatteryHealthStore.report(this))
                    }
                    "getIdleDrainReport" -> {
                        val snapshot = BatteryInfoReader.read(this)
                        IdleDrainStore.record(this, snapshot)
                        result.success(IdleDrainStore.report(this))
                    }
                    "setNominalCapacityMah" -> {
                        val value = (call.arguments as? Number)?.toInt() ?: 0
                        BatteryHealthStore.setNominalCapacity(this, value)
                        val snapshot = BatteryInfoReader.read(this)
                        BatteryHealthStore.record(this, snapshot)
                        result.success(BatteryHealthStore.report(this))
                    }
                    "hasNotificationPermission" ->
                        result.success(hasNotificationPermission())
                    "requestNotificationPermission" ->
                        requestNotificationPermission(result)
                    "getReliabilityStatus" ->
                        result.success(reliabilityStatus())
                    "isOnboardingComplete" ->
                        result.success(
                            appStatePrefs().getBoolean(
                                "onboardingComplete",
                                false,
                            ),
                        )
                    "saveBatteryCareReport" ->
                        reportExport.chooseDestination(call.arguments as? String, result)
                    "getBatteryCareProfile" -> {
                        val value = careProfilePrefs().all["advisoryProfile"] as? String
                        result.success(value?.takeIf { it in careProfileIds })
                    }
                    "setBatteryCareProfile" -> {
                        val profileId = call.arguments as? String
                        if (profileId == null || profileId !in careProfileIds) {
                            result.error("invalid_care_profile", null, null)
                        } else {
                            val preferences = careProfilePrefs()
                            Thread {
                                val saved = synchronized(preferences) {
                                    val previous = preferences.all["advisoryProfile"] as? String
                                    try {
                                        val committed = preferences.edit()
                                            .putString("advisoryProfile", profileId)
                                            .commit()
                                        if (!committed) {
                                            preferences.edit()
                                                .putString("advisoryProfile", previous)
                                                .apply()
                                        }
                                        committed
                                    } catch (_: RuntimeException) {
                                        false
                                    }
                                }
                                runOnUiThread {
                                    if (saved) {
                                        result.success(null)
                                    } else {
                                        result.error("care_profile_write_failed", null, null)
                                    }
                                }
                            }.start()
                        }
                    }
                    "getLocaleOverride" ->
                        result.success(
                            appStatePrefs().getString(
                                "localeOverride",
                                null,
                            ),
                        )
                    "setLocaleOverride" -> {
                        val code = call.arguments as? String
                        val editor = appStatePrefs().edit()
                        if (code.isNullOrBlank()) {
                            editor.remove("localeOverride")
                        } else {
                            editor.putString("localeOverride", code)
                        }
                        editor.apply()
                        NotificationHelper.createChannels(this)
                        result.success(null)
                    }
                    "getProEntitlement" ->
                        result.success(
                            appStatePrefs().getBoolean(
                                "proLifetime",
                                false,
                            ),
                        )
                    "setProEntitlement" -> {
                        val value = call.arguments as? Boolean ?: false
                        appStatePrefs().edit()
                            .putBoolean("proLifetime", value)
                            .apply()
                        result.success(null)
                    }
                    "setOnboardingComplete" -> {
                        val value = call.arguments as? Boolean ?: true
                        appStatePrefs().edit()
                            .putBoolean("onboardingComplete", value)
                            .apply()
                        result.success(null)
                    }
                    "repairMonitoring" -> {
                        MonitoringService.sync(this)
                        result.success(null)
                    }
                    "openBatterySettings" -> {
                        openBatterySettings()
                        result.success(null)
                    }
                    "openNotificationSettings" -> {
                        openNotificationSettings()
                        result.success(null)
                    }
                    "testAlert" -> {
                        val snapshot = BatteryInfoReader.read(this)
                        val sent = NotificationHelper.showAlert(
                            context = this,
                            title = NativeStrings.testGeneralTitle(this),
                            message = NativeStrings.testGeneralMessage(this),
                            snapshot = snapshot,
                            notificationId = 2199,
                            saveToHistory = false,
                        )
                        result.success(sent)
                    }
                    "testHighAlert" -> {
                        val snapshot = BatteryInfoReader.read(this)
                        val sent = NotificationHelper.showAlert(
                            context = this,
                            title = NativeStrings.testHighTitle(this),
                            message = NativeStrings.testHighMessage(this),
                            snapshot = snapshot,
                            notificationId = 2200,
                            saveToHistory = false,
                            kind = NotificationHelper.AlertKind.HIGH_CHARGE,
                        )
                        result.success(sent)
                    }
                    "testLowAlert" -> {
                        val snapshot = BatteryInfoReader.read(this)
                        val sent = NotificationHelper.showAlert(
                            context = this,
                            title = NativeStrings.testLowTitle(this),
                            message = NativeStrings.testLowMessage(this),
                            snapshot = snapshot,
                            notificationId = 2201,
                            saveToHistory = false,
                            kind = NotificationHelper.AlertKind.LOW_BATTERY,
                        )
                        result.success(sent)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannel)
            .setStreamHandler(BatteryStreamHandler(this))
    }

    // A standalone preference: never read by monitoring or charging logic.
    private fun careProfilePrefs() =
        getSharedPreferences("battery_guard_smart_care", Context.MODE_PRIVATE)

    private fun appStatePrefs() =
        getSharedPreferences(
            "battery_guard_app_state",
            Context.MODE_PRIVATE,
        )

    private fun writeChargeTestData(
        result: MethodChannel.Result,
        operation: (Context) -> Boolean,
    ) {
        val appContext = applicationContext
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        ChargeTestStore.writer.execute {
            val saved = try {
                operation(appContext)
            } catch (_: Exception) {
                false
            }
            main.post {
                if (saved) result.success(null)
                else result.error("charge_test_write_failed", null, null)
            }
        }
    }

    private fun reliabilityStatus(): Map<String, Any> {
        val config = MonitoringPreferences.get(this)
        val runtime = getSharedPreferences(
            "battery_guard_runtime",
            Context.MODE_PRIVATE,
        )
        val delivery = NotificationHelper.deliveryState(this)

        val powerManager =
            getSystemService(Context.POWER_SERVICE) as PowerManager
        val optimizationIgnored =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                powerManager.isIgnoringBatteryOptimizations(packageName)
            } else {
                true
            }

        return mapOf(
            "notificationsGranted" to delivery.permissionGranted,
            "notificationsGloballyEnabled" to delivery.globallyEnabled,
            "monitorChannelEnabled" to delivery.monitorChannelEnabled,
            "alertChannelEnabled" to delivery.alertChannelEnabled,
            "highChargeChannelEnabled" to delivery.highChargeChannelEnabled,
            "lowBatteryChannelEnabled" to delivery.lowBatteryChannelEnabled,
            "quietChannelEnabled" to delivery.quietChannelEnabled,
            "lowAlertEnabled" to config.notifyLow,
            "nightModeEnabled" to config.nightMode,
            "batteryOptimizationIgnored" to optimizationIgnored,
            "monitoringRequested" to config.enabled,
            "serviceHealthy" to (!config.enabled || isMonitoringServiceRunning()),
            "lastServiceStartAt" to
                runtime.getLong("lastServiceStartAt", 0L),
            "lastServiceStopAt" to
                runtime.getLong("lastServiceStopAt", 0L),
            // Never reuse the old mixed polling/broadcast timestamp as an event.
            "lastBatteryEventAt" to
                runtime.getLong("lastLiveBatteryEventAt", 0L),
            "lastBatterySampleAt" to
                runtime.getLong("lastBatterySampleAt", 0L),
            "lastStartFailureAt" to
                runtime.getLong("lastStartFailureAt", 0L),
            "manufacturer" to
                Build.MANUFACTURER.replaceFirstChar {
                    if (it.isLowerCase()) it.titlecase() else it.toString()
                },
        )
    }

    @Suppress("DEPRECATION")
    private fun isMonitoringServiceRunning(): Boolean {
        val manager =
            getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return manager.getRunningServices(Int.MAX_VALUE).any {
            it.service.className == MonitoringService::class.java.name
        }
    }

    private fun hasNotificationPermission(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            hasNotificationPermission()
        ) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.success(false)
            return
        }
        pendingPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            notificationRequestCode,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(
            requestCode,
            permissions,
            grantResults,
        )
        if (requestCode == notificationRequestCode) {
            val granted =
                grantResults.firstOrNull() ==
                    PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun openBatterySettings() {
        val candidates = listOf(
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            },
        )
        for (intent in candidates) {
            try {
                startActivity(intent)
                return
            } catch (_: Throwable) {
            }
        }
    }

    private fun openNotificationSettings() {
        val intent =
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
        try {
            startActivity(intent)
        } catch (_: Throwable) {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                },
            )
        }
    }

    private class BatteryStreamHandler(
        private val context: Context,
    ) : EventChannel.StreamHandler {
        private var sink: EventChannel.EventSink? = null
        private var registered = false

        private val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                sink?.success(
                    BatteryInfoReader.read(
                        context,
                        if (intent.action == Intent.ACTION_BATTERY_CHANGED) {
                            intent
                        } else {
                            null
                        },
                    ),
                )
            }
        }

        override fun onListen(
            arguments: Any?,
            events: EventChannel.EventSink?,
        ) {
            sink = events
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_BATTERY_CHANGED)
                addAction(Intent.ACTION_POWER_CONNECTED)
                addAction(Intent.ACTION_POWER_DISCONNECTED)
            }
            if (!registered) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    context.registerReceiver(
                        receiver,
                        filter,
                        Context.RECEIVER_NOT_EXPORTED,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    context.registerReceiver(receiver, filter)
                }
                registered = true
            }
            sink?.success(BatteryInfoReader.read(context))
        }

        override fun onCancel(arguments: Any?) {
            if (registered) {
                try {
                    context.unregisterReceiver(receiver)
                } catch (_: Throwable) {
                }
                registered = false
            }
            sink = null
        }
    }
}
