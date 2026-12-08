# Lector de texto (patentes): la app usa solo el alfabeto latino; los demás
# alfabetos de ML Kit no se incluyen y R8 no debe exigirlos.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# Detector de personas y animales (TensorFlow Lite / LiteRT).
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**
-keep class com.google.ai.edge.litert.** { *; }
-dontwarn com.google.ai.edge.litert.**
