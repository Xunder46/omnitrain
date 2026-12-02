package dev.sasha.omnitrain

import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FlutterFragmentActivity, not a FlutterActivity: the `health` plugin registers
// its Health Connect permission launcher on a ComponentActivity, and on a plain
// FlutterActivity it fails to register at all (ClassCastException), which left
// every Health Connect toggle on Android unable to ask for access.
class MainActivity : FlutterFragmentActivity() {
    /** The flavor's sensors (plan 298): the wrist's heart rate; none on the phone. */
    private var sensors: SensorBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        sensors = registerSensors(this, flutterEngine)
        // Plan 120: keep the screen awake while a work timer runs on the session screen.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omnitrain/screen_awake")
            .setMethodCallHandler { call, result ->
                if (call.method == "setKeepAwake") {
                    val on = call.arguments as? Boolean ?: false
                    if (on) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // The Settings row "Privacy policy" (Android only): the same page Health Connect opens.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omnitrain/privacy_policy")
            .setMethodCallHandler { call, result ->
                if (call.method == "open") {
                    result.success(PrivacyPolicyActivity.openPrivacyPolicy(this))
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (sensors?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
