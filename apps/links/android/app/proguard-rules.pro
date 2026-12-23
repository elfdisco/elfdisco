# kotlinx.serialization: keep generated serializers for our models
-keepattributes *Annotation*, InnerClasses
-keepclassmembers @kotlinx.serialization.Serializable class com.elfdisco.links.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.elfdisco.links.**$$serializer { *; }
-dontwarn org.slf4j.**
