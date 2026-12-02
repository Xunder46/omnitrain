package dev.sasha.omnitrain

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * Opens the privacy policy in the browser and closes itself.
 *
 * Health Connect links here from its permission screens: the permissions
 * rationale on Android 13 and earlier, and the permission-usage link on
 * Android 14 and later (the `ViewPermissionUsageActivity` alias). Google's
 * Health Connect review requires that link to show the app's privacy policy.
 */
class PrivacyPolicyActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        openPrivacyPolicy(this)
        finish()
    }

    companion object {
        /** Opens the policy page; false when no browser can show it. */
        fun openPrivacyPolicy(context: Context): Boolean {
            val url = context.getString(R.string.privacy_policy_url)
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return try {
                context.startActivity(intent)
                true
            } catch (_: ActivityNotFoundException) {
                false
            }
        }
    }
}
