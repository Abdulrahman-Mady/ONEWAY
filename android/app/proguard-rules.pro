# ---------------------------------------------------------------------------
# CRITICAL: Firebase component discovery
# ---------------------------------------------------------------------------
# Firebase creates every ComponentRegistrar listed in the merged manifest by
# reflection, through its public no-arg constructor. R8 full mode (default since
# AGP 8, stricter in AGP 9) does NOT keep default constructors implicitly, and
# the library rule `-keep class * implements ComponentRegistrar` has no member
# spec. R8 therefore stripped CrashlyticsRegistrar.<init>() and
# FirebaseCommonRegistrar.<init>(), so Firebase.initializeApp() threw
# "FirebaseCrashlytics component is not present" in every release / Google Play
# build and the app never left the splash screen.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# Conservative keeps for SDKs that rely on reflection / Parcelables and were
# verified working in release builds (FCM payloads, App Check providers,
# Google Sign-In credential parcelables).
-keep class com.google.firebase.messaging.** { *; }
-keep class com.google.firebase.appcheck.** { *; }
-keep class com.google.android.gms.auth.** { *; }

# ---------------------------------------------------------------------------
# flutter_local_notifications: scheduled/persisted notifications are stored as
# Gson-serialized objects, which need their generic signatures and fields.
# ---------------------------------------------------------------------------
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod,Exceptions
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken

# ---------------------------------------------------------------------------
# Suppress warnings for optional/compile-only classes referenced by libraries.
# ---------------------------------------------------------------------------
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.bouncycastle.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
-dontwarn com.fasterxml.jackson.**
-dontwarn com.google.auto.value.**
-dontwarn com.google.android.play.core.**
-dontwarn org.slf4j.**
-keep class org.xmlpull.v1.** { *; }
