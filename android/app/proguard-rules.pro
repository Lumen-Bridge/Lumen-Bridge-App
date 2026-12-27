# LiteRT-LM looks up Kotlin getters and streaming callbacks by name from JNI.
# R8 cannot see these calls (e.g. SamplerConfig.getTopK in nativeCreateConversation).
-keep class com.google.ai.edge.litertlm.** { *; }
