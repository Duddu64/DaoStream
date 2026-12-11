package org.daostream.app

import android.app.Activity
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
    companion object {
        private const val NIP55_CHANNEL = "app.daostream/nip55"
        private const val UPDATER_CHANNEL = "app.daostream/updater"
        private const val NIP55_REQUEST_CODE = 5501
    }

    private var pendingNip55Result: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        configureNip55Channel(flutterEngine)
        configureUpdaterChannel(flutterEngine)
    }

    private fun configureUpdaterChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppVersion" -> {
                    try {
                        @Suppress("DEPRECATION")
                        val pInfo = packageManager.getPackageInfo(packageName, 0)
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pInfo.versionCode.toLong()
                        }
                        result.success(
                            hashMapOf<String, Any?>(
                                "versionName" to (pInfo.versionName ?: "0.1.0"),
                                "versionCode" to versionCode,
                            ),
                        )
                    } catch (e: Exception) {
                        result.error("VERSION_ERROR", e.message, null)
                    }
                }

                "getUpdateCacheDir" -> {
                    val dir = File(cacheDir, "daostream_updates")
                    if (!dir.exists()) {
                        dir.mkdirs()
                    }
                    result.success(dir.absolutePath)
                }

                "getOfflineStorageDir" -> {
                    val dir = File(filesDir, "daostream_offline")
                    if (!dir.exists()) {
                        dir.mkdirs()
                    }
                    result.success(dir.absolutePath)
                }

                "canRequestPackageInstalls" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        result.success(packageManager.canRequestPackageInstalls())
                    } else {
                        result.success(true)
                    }
                }

                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName"),
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } else {
                        result.success(true)
                    }
                }

                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Caminho do APK não informado.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val allowedDir = File(cacheDir, "daostream_updates").canonicalFile
                        val apkFile = File(path).canonicalFile
                        if (!apkFile.exists() || !apkFile.path.startsWith(allowedDir.path + File.separator)) {
                            result.error("FORBIDDEN_PATH", "APK fora do diretório seguro de atualização.", null)
                            return@setMethodCallHandler
                        }
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apkFile,
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun configureNip55Channel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NIP55_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isSignerInstalled" -> {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse("nostrsigner:"))
                    val apps = packageManager.queryIntentActivities(intent, 0)
                    result.success(apps.isNotEmpty())
                }

                "requestSigner" -> {
                    if (pendingNip55Result != null) {
                        result.error(
                            "BUSY",
                            "Já existe uma solicitação NIP-55 em andamento.",
                            null,
                        )
                        return@setMethodCallHandler
                    }

                    val type = call.argument<String>("type") ?: ""
                    val payload = call.argument<String>("payload") ?: ""
                    val currentUser = call.argument<String>("current_user")
                    val pubKey = call.argument<String>("pubKey")
                    val signerPackage = call.argument<String>("package")
                    val permissions = call.argument<String>("permissions")

                    val intent = Intent(
                        Intent.ACTION_VIEW,
                        Uri.parse("nostrsigner:$payload"),
                    ).apply {
                        putExtra("type", type)
                        if (!currentUser.isNullOrBlank()) {
                            putExtra("current_user", currentUser)
                        }
                        if (!pubKey.isNullOrBlank()) {
                            putExtra("pubKey", pubKey)
                        }
                        if (!permissions.isNullOrBlank()) {
                            putExtra("permissions", permissions)
                        }
                        if (!signerPackage.isNullOrBlank()) {
                            setPackage(signerPackage)
                        }
                    }

                    if (intent.resolveActivity(packageManager) == null) {
                        result.error(
                            "NO_SIGNER",
                            "Nenhum aplicativo assinador NIP-55 (ex.: Amber) instalado.",
                            null,
                        )
                        return@setMethodCallHandler
                    }

                    pendingNip55Result = result
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, NIP55_REQUEST_CODE)
                }

                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == NIP55_REQUEST_CODE) {
            val callback = pendingNip55Result
            pendingNip55Result = null

            if (callback != null) {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val response = hashMapOf<String, String?>(
                        "result" to (data.getStringExtra("result") ?: data.getStringExtra("signature")),
                        "event" to data.getStringExtra("event"),
                        "package" to data.getStringExtra("package"),
                        "id" to data.getStringExtra("id"),
                    )
                    callback.success(response)
                } else {
                    callback.error(
                        "CANCELLED",
                        "Solicitação recusada ou cancelada no assinador NIP-55.",
                        null,
                    )
                }
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
