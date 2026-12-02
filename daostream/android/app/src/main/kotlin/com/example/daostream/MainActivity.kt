package com.example.daostream

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val NIP55_CHANNEL = "app.daostream/nip55"
        private const val NIP55_REQUEST_CODE = 5501
    }

    private var pendingNip55Result: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
