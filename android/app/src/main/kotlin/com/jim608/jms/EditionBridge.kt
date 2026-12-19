package com.jim608.jms

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal object EditionBridge {
    fun attach(context: Context, messenger: BinaryMessenger) {
        val manager = context.packageManager
        val switcher = EditionSwitcher(
            signingCertificates = { certificates(manager, it) },
            launch = { launch(context, it) },
        )
        MethodChannel(messenger, "com.jim608.jms/editions").setMethodCallHandler { call, result ->
            if (call.method == "openOtherEdition") {
                result.success(switcher.openOtherEdition(context.packageName, call.arguments))
            } else {
                result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun certificates(manager: PackageManager, id: String): Set<String>? {
        val signatures = try {
            if (Build.VERSION.SDK_INT >= 28) {
                manager.getPackageInfo(id, PackageManager.GET_SIGNING_CERTIFICATES)
                    .signingInfo?.apkContentsSigners
            } else {
                manager.getPackageInfo(id, PackageManager.GET_SIGNATURES).signatures
            }
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        // Compare all current certificate bytes, never just a historical signer.
        return signatures?.mapTo(mutableSetOf()) { it.toCharsString() }.orEmpty()
    }

    @Suppress("DEPRECATION")
    private fun launch(context: Context, target: String): Boolean {
        val manager = context.packageManager
        val categories = if (manager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) {
            listOf(Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_LAUNCHER)
        } else {
            listOf(Intent.CATEGORY_LAUNCHER, Intent.CATEGORY_LEANBACK_LAUNCHER)
        }
        for (category in categories) {
            val intent = Intent(Intent.ACTION_MAIN).addCategory(category).setPackage(target)
            val activity = manager.resolveActivity(intent, 0)?.activityInfo ?: continue
            if (activity.packageName != target || !activity.exported || !activity.enabled) continue
            intent.setClassName(target, activity.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            return true
        }
        return false
    }
}
