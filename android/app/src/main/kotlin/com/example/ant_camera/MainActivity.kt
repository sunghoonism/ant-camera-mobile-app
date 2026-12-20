package com.example.ant_camera

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 다른 앱(Ant Gallery) 실행. 설치돼 있지 않으면 플레이스토어의 해당 앱 페이지를 연다.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ant_camera/apps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAppOrStore" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName.isNullOrEmpty()) {
                            result.error("ARG", "packageName is required", null)
                        } else {
                            result.success(openAppOrStore(packageName))
                        }
                    }
                    "openStore" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName.isNullOrEmpty()) {
                            result.error("ARG", "packageName is required", null)
                        } else {
                            result.success(openStore(packageName))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 앱을 열었으면 "app", 스토어로 보냈으면 "store", 둘 다 실패하면 "failed" */
    private fun openAppOrStore(packageName: String): String {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        if (launchIntent != null) {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(launchIntent)
            return "app"
        }
        return openStore(packageName)
    }

    /** 플레이스토어의 앱 페이지를 연다. 열었으면 "store", 실패하면 "failed" */
    private fun openStore(packageName: String): String {
        // 1) 구글 플레이스토어 앱으로 직접 (갤럭시 스토어 등 선택 창이 뜨지 않도록 패키지 지정)
        // 2) 플레이스토어 앱이 없으면 market:// 을 처리하는 다른 스토어
        // 3) 그것도 없으면 웹 브라우저로 플레이스토어 페이지
        val marketUri = Uri.parse("market://details?id=$packageName")
        val attempts = listOf(
            Intent(Intent.ACTION_VIEW, marketUri).setPackage("com.android.vending"),
            Intent(Intent.ACTION_VIEW, marketUri),
            Intent(
                Intent.ACTION_VIEW,
                Uri.parse("https://play.google.com/store/apps/details?id=$packageName"),
            ),
        )
        for (intent in attempts) {
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return "store"
            } catch (_: ActivityNotFoundException) {
                // 다음 방법으로 다시 시도
            }
        }
        return "failed"
    }
}
