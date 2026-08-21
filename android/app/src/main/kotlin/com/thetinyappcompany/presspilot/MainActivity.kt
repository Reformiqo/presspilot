package com.thetinyappcompany.presspilot

import io.flutter.embedding.android.FlutterFragmentActivity

// FragmentActivity (not FlutterActivity) — required by local_auth's
// BiometricPrompt integration for the app-lock feature.
class MainActivity : FlutterFragmentActivity()
