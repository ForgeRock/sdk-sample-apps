# Applied to every app that includes this plugin, when it builds with R8 (Flutter release builds do).
#
# The native Ping `external-idp` SDK calls into each provider's own SDK from its Google and Facebook
# handlers, but declares those SDKs `compileOnly`, so an app that does not bundle one of them has
# classes R8 cannot find. Without these rules R8 stops the whole build with "Missing classes
# detected". With them, the build goes through and a provider whose SDK is absent fails when its
# sign-in starts, as the plugin's `EXTERNAL_IDP_UNSUPPORTED_PROVIDER` error.
-dontwarn com.facebook.**
-dontwarn com.google.android.libraries.identity.googleid.**
-dontwarn androidx.credentials.**
