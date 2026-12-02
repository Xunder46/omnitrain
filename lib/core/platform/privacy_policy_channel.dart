import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Method channel implemented in MainActivity.kt: opens the privacy policy
/// (the URL lives in the Android string resource `privacy_policy_url`, the
/// same page Health Connect links to).
const String privacyPolicyChannelName = 'omnitrain/privacy_policy';

/// Whether this build can open the privacy policy from Settings. Android only:
/// the iOS policy is linked from the App Store listing.
bool get privacyPolicyRowAvailable =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Opens the privacy policy in the browser; false when it could not.
Future<bool> openPrivacyPolicy({MethodChannel? channel}) async {
  try {
    final opened = await (channel ??
            const MethodChannel(privacyPolicyChannelName))
        .invokeMethod<bool>('open');
    return opened ?? false;
  } catch (error) {
    debugPrint('Privacy policy channel unavailable: $error');
    return false;
  }
}
