# Add project specific ProGuard rules here.
-keep class com.aegislink.tunnel.crypto.** { *; }
-keep class com.aegislink.tunnel.tunnel.** { *; }

# Keep native methods
-keepclasseswithmembernames class * {
    native <methods>;
}

# Keep JNI classes
-keep class * implements android.os.Parcelable {
  public static final android.os.Parcelable$Creator *;
}

# Conscrypt
-dontwarn org.conscrypt.**
-keep class org.conscrypt.** { *; }

# ZXing
-dontwarn com.google.zxing.**
-keep class com.google.zxing.** { *; }

# UPnP
-dontwarn org.bitlet.**
-keep class org.bitlet.** { *; }
