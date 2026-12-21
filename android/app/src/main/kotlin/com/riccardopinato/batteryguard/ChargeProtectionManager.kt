package com.riccardopinato.batteryguard

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.provider.Settings

object ChargeProtectionManager {
    private val tracker = ChargeProtectionVerificationPolicy.Tracker()
    private var commandSentAtWall = 0L
    private var commandSentAtElapsed: Long? = null
    private var commandTarget = -1

    fun capability(context: Context): Map<String, Any> {
        val manufacturer = Build.MANUFACTURER.orEmpty().trim()
        val brand = Build.BRAND.orEmpty().trim()
        val model = Build.MODEL.orEmpty().trim()
        val oem = "$manufacturer $brand".lowercase()
        val modelLower = model.lowercase()

        val pixelLimit =
            (oem.contains("google") || brand.equals("google", true)) &&
                supportsPixel80(modelLower) &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM

        return when {
            pixelLimit -> capabilityMap(
                adapterId = "google_pixel_charging_optimization",
                mode = "system_setting",
                systemLimitAvailable = true,
                supportedTargets = listOf(80),
                confidence = "high",
                guideCode = "pixel_80",
                manufacturer = manufacturer,
                model = model,
            )
            oem.contains("samsung") -> capabilityMap(
                adapterId = "samsung_battery_protection",
                mode = "system_setting",
                systemLimitAvailable = true,
                supportedTargets = listOf(80, 85, 90, 95),
                confidence = "medium",
                guideCode = "samsung_battery_protection",
                manufacturer = manufacturer,
                model = model,
            )
            oem.contains("xiaomi") ||
                oem.contains("redmi") ||
                oem.contains("poco") -> capabilityMap(
                adapterId = "xiaomi_battery_protection",
                mode = "system_setting",
                systemLimitAvailable = true,
                supportedTargets = listOf(80),
                confidence = "medium",
                guideCode = "xiaomi_battery_protection",
                manufacturer = manufacturer,
                model = model,
            )
            else -> capabilityMap(
                adapterId = "generic_android",
                mode = "alert_only",
                systemLimitAvailable = false,
                supportedTargets = emptyList(),
                confidence = "high",
                guideCode = "generic_alert_only",
                manufacturer = manufacturer,
                model = model,
            )
        }
    }

    @Synchronized
    fun applyLimit(context: Context, targetLevel: Int): Map<String, Any> {
        val target = targetLevel.coerceIn(70, 100)
        val capability = capability(context)
        val direct = capability["supportsDirectControl"] as? Boolean ?: false

        if (!direct) {
            return linkedMapOf(
                "commandSent" to false,
                "requiresUserAction" to
                    ((capability["mode"] as? String) == "system_setting"),
                "verification" to "unsupported",
                "targetLevel" to target,
            )
        }

        // No public Android API currently gives Battery Guard a universal
        // direct charging cut-off. A future device-specific adapter must
        // return true only after a real command was dispatched.
        val commandSent = sendDirectLimitIfSupported(
            context = context,
            targetLevel = target,
            adapterId = capability["adapterId"]?.toString().orEmpty(),
        )
        if (commandSent) {
            val now = SystemClock.elapsedRealtime()
            tracker.recordCommand(target, capability["adapterId"]?.toString().orEmpty(), now)
            commandSentAtWall = System.currentTimeMillis()
            commandSentAtElapsed = now
            commandTarget = target
        }

        return linkedMapOf(
            "commandSent" to commandSent,
            "requiresUserAction" to false,
            "verification" to if (commandSent) "pending" else "failed",
            "targetLevel" to target,
        )
    }

    @Synchronized
    fun invalidateEvidence() {
        tracker.reset()
        commandSentAtWall = 0L
        commandSentAtElapsed = null
        commandTarget = -1
    }

    @Synchronized
    fun observe(
        context: Context,
        snapshot: Map<String, Any>,
        enabled: Boolean,
        targetLevel: Int,
        liveBatteryEvent: Boolean = false,
    ): Map<String, Any> {
        val target = targetLevel.coerceIn(70, 100)
        val sample = BatteryInfoReader.protectionSample(snapshot)
        val now = SystemClock.elapsedRealtime()
        val capability = capability(context)
        val verificationMode = verificationModeForTarget(capability, target)
        val decision = tracker.observe(
            enabled = enabled,
            targetLevel = target,
            mode = verificationMode,
            adapterId = capability["adapterId"]?.toString().orEmpty(),
            nowElapsedMs = now,
            sample = sample,
            liveEvent = liveBatteryEvent,
        )
        val freshCommand = enabled && verificationMode == "direct_control" &&
            target == commandTarget && commandSentAtElapsed?.let {
                now >= it && now - it <= 15_000L
            } == true && decision.verification in setOf("still_charging", "verified_stopped")
        if (!freshCommand) {
            commandSentAtElapsed = null
            commandSentAtWall = 0L
            commandTarget = -1
        }
        return linkedMapOf<String, Any>(
            "enabled" to enabled,
            "targetLevel" to target,
            "verification" to decision.verification,
            "verificationMode" to verificationMode,
            "observedLevel" to (sample.level ?: -1),
            "observedIsCharging" to (snapshot["isCharging"] == true),
            "observedIsPlugged" to (sample.plugCode != null && sample.plugCode != 0),
            "observedAt" to sample.receivedWallMs,
            "verifiedAt" to decision.verifiedAtWallMs,
            "verificationValidForMs" to decision.verificationValidForMs,
            "commandSent" to freshCommand,
            "commandSentAt" to commandSentAtWall,
            "requiresUserAction" to (enabled && capability["mode"] == "system_setting"),
        ).apply {
            // The tracker binds a verified decision to this same sample's
            // plug code. Withhold the optional field for unmapped sources.
            val plugType = BatteryInfoReader.knownPlugTypeLabel(sample.plugCode)
            if (decision.verification == "verified_stopped" &&
                plugType != null && snapshot["plugType"] == plugType
            ) {
                put("observedPlugType", plugType)
            }
        }
    }

    fun state(context: Context, targetLevel: Int): Map<String, Any> {
        val config = MonitoringPreferences.get(context)
        return observe(
            context, BatteryInfoReader.read(context),
            config.chargeProtectionEnabled, targetLevel,
        )
    }

    fun verifyNow(context: Context): Map<String, Any> =
        state(context, MonitoringPreferences.get(context).targetLevel)

    fun openSystemBatterySettings(context: Context): Boolean {
        val intents = listOf(
            Intent(Settings.ACTION_SETTINGS),
            Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS),
        )
        for (intent in intents) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                if (intent.resolveActivity(context.packageManager) != null) {
                    context.startActivity(intent)
                    return true
                }
            } catch (_: Throwable) {
            }
        }
        return false
    }

    private fun verificationModeForTarget(
        capability: Map<String, Any>,
        targetLevel: Int,
    ): String {
        val mode = capability["mode"]?.toString().orEmpty()
        if (mode == "direct_control") return mode
        if (mode != "system_setting") return "alert_only"

        @Suppress("UNCHECKED_CAST")
        val supportedTargets =
            capability["supportedTargets"] as? List<Int> ?: emptyList()
        return if (supportedTargets.contains(targetLevel)) {
            "system_setting"
        } else {
            "alert_only"
        }
    }

    private fun sendDirectLimitIfSupported(
        context: Context,
        targetLevel: Int,
        adapterId: String,
    ): Boolean {
        // Reserved for physically validated device-specific adapters.
        // Returning false is intentional until a real supported command exists.
        context.applicationContext
        targetLevel.coerceIn(70, 100)
        adapterId.length
        return false
    }

    private fun capabilityMap(
        adapterId: String,
        mode: String,
        systemLimitAvailable: Boolean,
        supportedTargets: List<Int>,
        confidence: String,
        guideCode: String,
        manufacturer: String,
        model: String,
    ): Map<String, Any> = linkedMapOf(
        "adapterId" to adapterId,
        "mode" to mode,
        "supportsDirectControl" to false,
        "systemLimitAvailable" to systemLimitAvailable,
        "supportedTargets" to supportedTargets,
        "confidence" to confidence,
        "guideCode" to guideCode,
        "manufacturer" to manufacturer,
        "model" to model,
    )

    private fun supportsPixel80(model: String): Boolean {
        if (model.contains("pixel 6a")) return true
        if (model.contains("pixel fold")) return true
        val match = Regex("""pixel\s+(\d+)""").find(model)
        val generation = match?.groupValues?.getOrNull(1)?.toIntOrNull()
        return generation != null && generation >= 7
    }
}
