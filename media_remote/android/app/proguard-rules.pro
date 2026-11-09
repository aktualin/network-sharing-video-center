# Aturan R8 untuk build release media_remote.
# flutter_webrtc memanggil kelas Java/JNI lewat refleksi dan native code;
# tanpa keep ini R8 bisa menghapus/rename kelasnya dan WebRTC crash di release.
-keep class org.webrtc.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }
-dontwarn org.webrtc.**
