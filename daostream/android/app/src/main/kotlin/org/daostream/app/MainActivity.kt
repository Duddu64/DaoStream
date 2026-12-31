package org.daostream.app

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val NIP55_CHANNEL = "app.daostream/nip55"
        private const val UPDATER_CHANNEL = "app.daostream/updater"
        private const val NOTIFICATIONS_CHANNEL = "app.daostream/notifications"
        private const val DEVICE_CHANNEL = "app.daostream/device"
        private const val DEEPLINK_CHANNEL = "app.daostream/deeplink"
        private const val CHAPTER_NOTIF_CHANNEL_ID = "daostream_chapters"
        private const val NIP55_REQUEST_CODE = 5501
        private const val NOTIF_PERMISSION_REQUEST_CODE = 5502
    }

    private var pendingNip55Result: MethodChannel.Result? = null
    private var pendingNotifPermissionResult: MethodChannel.Result? = null
    private var deviceChannel: MethodChannel? = null
    private var deepLinkChannel: MethodChannel? = null
    private var initialDeepLink: String? = null
    private var interceptVolumeKeys: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialDeepLink = extractDeepLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uri = extractDeepLink(intent) ?: return
        if (deepLinkChannel != null) {
            deepLinkChannel?.invokeMethod("onDeepLink", uri)
        } else {
            initialDeepLink = uri
        }
    }

    private fun extractDeepLink(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        val scheme = data.scheme?.lowercase() ?: return null
        if (scheme != "daostream" && scheme != "nostr") return null
        return data.toString()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        configureNip55Channel(flutterEngine)
        configureUpdaterChannel(flutterEngine)
        configureNotificationsChannel(flutterEngine)
        configureDeviceChannel(flutterEngine)
        configureDeepLinkChannel(flutterEngine)
    }

    private fun configureDeepLinkChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEEPLINK_CHANNEL,
        )
        deepLinkChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    val link = initialDeepLink
                    initialDeepLink = null
                    result.success(link)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun configureDeviceChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_CHANNEL,
        )
        deviceChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }

                "setVolumeKeysNavigation" -> {
                    interceptVolumeKeys = call.argument<Boolean>("enabled") ?: false
                    result.success(true)
                }

                "getScreenBrightness" -> {
                    try {
                        val current = window.attributes.screenBrightness
                        if (current >= 0f) {
                            result.success(current.toDouble().coerceIn(0.02, 1.0))
                        } else {
                            val sys = Settings.System.getInt(
                                contentResolver,
                                Settings.System.SCREEN_BRIGHTNESS,
                                128,
                            )
                            result.success((sys / 255.0).coerceIn(0.05, 1.0))
                        }
                    } catch (_: Exception) {
                        result.success(0.5)
                    }
                }

                "setScreenBrightness" -> {
                    val value = call.argument<Double>("value")
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = if (value == null || value < 0.0) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            value.coerceIn(0.02, 1.0).toFloat()
                        }
                        window.attributes = lp
                    }
                    result.success(true)
                }

                "saveImageToGallery" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val rawName = call.argument<String>("fileName") ?: "daostream_page.jpg"
                    val mimeType = call.argument<String>("mimeType") ?: "image/jpeg"
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val safeName = rawName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val values = ContentValues().apply {
                                put(MediaStore.Images.Media.DISPLAY_NAME, safeName)
                                put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                                put(
                                    MediaStore.Images.Media.RELATIVE_PATH,
                                    "${Environment.DIRECTORY_PICTURES}/DaoStream",
                                )
                                put(MediaStore.Images.Media.IS_PENDING, 1)
                            }
                            val uri = contentResolver.insert(
                                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                                values,
                            )
                            if (uri == null) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            contentResolver.openOutputStream(uri)?.use { out ->
                                out.write(bytes)
                                out.flush()
                            }
                            values.clear()
                            values.put(MediaStore.Images.Media.IS_PENDING, 0)
                            contentResolver.update(uri, values, null, null)
                            result.success(true)
                        } else {
                            val dir = File(
                                getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: filesDir,
                                "DaoStream",
                            )
                            if (!dir.exists()) dir.mkdirs()
                            File(dir, safeName).writeBytes(bytes)
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("SAVE_IMAGE_ERROR", e.message, null)
                    }
                }

                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject")
                    if (text.isBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                            if (!subject.isNullOrBlank()) {
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                            }
                        }
                        val chooser = Intent.createChooser(
                            sendIntent,
                            subject?.takeIf { it.isNotBlank() } ?: "Compartilhar",
                        )
                        startActivity(chooser)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE_ERROR", e.message, null)
                    }
                }

                "isOnline" -> {
                    try {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        val online = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val network = cm.activeNetwork
                            val caps = if (network != null) cm.getNetworkCapabilities(network) else null
                            caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
                        } else {
                            @Suppress("DEPRECATION")
                            cm.activeNetworkInfo?.isConnected == true
                        }
                        result.success(online)
                    } catch (_: Exception) {
                        result.success(true)
                    }
                }

                "isOnWifi" -> {
                    try {
                        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        val onWifi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val network = cm.activeNetwork
                            val caps = if (network != null) cm.getNetworkCapabilities(network) else null
                            caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
                        } else {
                            @Suppress("DEPRECATION")
                            cm.activeNetworkInfo?.type == ConnectivityManager.TYPE_WIFI
                        }
                        result.success(onWifi)
                    } catch (_: Exception) {
                        result.success(true)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolumeKeys) {
            if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) {
                deviceChannel?.invokeMethod("onVolumeKey", "down")
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
                deviceChannel?.invokeMethod("onVolumeKey", "up")
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun configureNotificationsChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATIONS_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.POST_NOTIFICATIONS,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    pendingNotifPermissionResult = result
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        NOTIF_PERMISSION_REQUEST_CODE,
                    )
                }

                "showChapterNotification" -> {
                    val id = call.argument<Int>("id") ?: 1001
                    val title = call.argument<String>("title") ?: "DaoStream"
                    val body = call.argument<String>("body") ?: ""
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.POST_NOTIFICATIONS,
                        ) == PackageManager.PERMISSION_GRANTED
                        if (!granted) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                    }
                    try {
                        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val channel = NotificationChannel(
                                CHAPTER_NOTIF_CHANNEL_ID,
                                "Novos Capítulos",
                                NotificationManager.IMPORTANCE_DEFAULT,
                            ).apply {
                                description = "Alertas de novos capítulos para obras na sua biblioteca DaoStream."
                            }
                            manager.createNotificationChannel(channel)
                        }

                        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                        }
                        val pendingIntent = if (launchIntent != null) {
                            PendingIntent.getActivity(
                                this,
                                id,
                                launchIntent,
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                            )
                        } else {
                            null
                        }

                        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Notification.Builder(this, CHAPTER_NOTIF_CHANNEL_ID)
                        } else {
                            @Suppress("DEPRECATION")
                            Notification.Builder(this)
                        }
                        builder
                            .setSmallIcon(R.mipmap.ic_launcher)
                            .setContentTitle(title)
                            .setContentText(body)
                            .setAutoCancel(true)
                        if (pendingIntent != null) {
                            builder.setContentIntent(pendingIntent)
                        }
                        manager.notify(id, builder.build())
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("NOTIF_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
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

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == NOTIF_PERMISSION_REQUEST_CODE) {
            val callback = pendingNotifPermissionResult
            pendingNotifPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            callback?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
