# Razorpay SDK Proguard Rules
-keepattributes *Annotation*
-dontwarn com.razorpay.**
-keep class com.razorpay.** { *; }
-keepclasseswithmembers class * {
    public void onPaymentSuccess(java.lang.String);
    public void onPaymentError(int, java.lang.String);
}
-keep class com.google.android.gms.wallet.** { *; }
-dontwarn com.google.android.gms.wallet.**
-keep class com.google.android.gms.auth.api.phone.** { *; }
-dontwarn com.google.android.gms.auth.api.phone.**
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-optimizations !method/inlining/
-keep class org.sqlite.** { *; }

# Flutter's PlayStoreSplitApplication references the Play Core (deferred
# components) classes, which this app does not ship and never exercises;
# R8 fails the release build on the missing-class error without this.
-dontwarn com.google.android.play.core.**
