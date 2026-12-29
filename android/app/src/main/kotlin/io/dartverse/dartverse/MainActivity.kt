package io.dartverse.dartverse

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val updates = File(cacheDir, "updates")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dartverse/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "info" -> {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        @Suppress("DEPRECATION")
                        val build = if (Build.VERSION.SDK_INT >= 28) {
                            info.longVersionCode.toInt()
                        } else {
                            info.versionCode
                        }
                        result.success(mapOf("build" to build, "dir" to updates.path))
                    }
                    "install" -> {
                        val apk = File(call.arguments as String)
                        if (apk.canonicalFile.parentFile != updates.canonicalFile || !apk.isFile) {
                            result.error("path", "Keine Update-Datei", null)
                        } else if (Build.VERSION.SDK_INT >= 26 &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ),
                            )
                            result.success(false)
                        } else {
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                            startActivity(
                                Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(uri, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                            )
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
