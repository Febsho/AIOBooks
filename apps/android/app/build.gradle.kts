import java.util.Properties

plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.plugin.compose")
  id("org.jetbrains.kotlin.plugin.serialization")
}
// The release key lives outside the repository. Without it builds fall back to this machine's debug key.
val keyFile = File(System.getProperty("user.home"), ".aiobooks/keystore.properties")
val key = Properties().apply { if (keyFile.isFile) keyFile.inputStream().use { load(it) } }
android {
  namespace = "me.febsho.aiobooks"
  compileSdk { version = release(37) { minorApiLevel = 2 } }
  defaultConfig {
    applicationId = "me.febsho.aiobooks"
    minSdk = 33
    targetSdk = 36
    versionName = (findProperty("appVersion") as String?) ?: "1.0.0"
    versionCode = versionName!!.split(".").fold(0) { total, part -> total * 100 + part.toInt() }
    ndk { abiFilters += "arm64-v8a" }
  }
  signingConfigs {
    if (keyFile.isFile) create("release") {
      storeFile = File(key.getProperty("storeFile"))
      storePassword = key.getProperty("password")
      keyAlias = key.getProperty("alias")
      keyPassword = key.getProperty("password")
    }
  }
  val signing = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
  buildTypes {
    debug { signingConfig = signing }
    release { isMinifyEnabled = false; signingConfig = signing }
  }
  compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
  buildFeatures { compose = true; buildConfig = true }
}
dependencies {
  implementation(project(":kit"))
  val bom = platform("androidx.compose:compose-bom:2026.12.00")
  implementation(bom)
  implementation("androidx.compose.ui:ui")
  implementation("androidx.compose.foundation:foundation")
  implementation("androidx.compose.animation:animation")
  implementation("androidx.compose.material3:material3")
  implementation("androidx.compose.material:material-icons-extended:1.7.8")
  implementation("androidx.activity:activity-compose:1.13.1")
  implementation("androidx.navigation:navigation-compose:2.10.2")
  implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
  implementation("androidx.core:core-ktx:1.20.0")
  implementation("androidx.work:work-runtime:2.12.0")
  implementation("androidx.glance:glance-appwidget:1.2.0")
  implementation("androidx.media3:media3-exoplayer:1.11.2")
  implementation("androidx.media3:media3-session:1.11.2")
  implementation("androidx.media3:media3-datasource-okhttp:1.11.2")
  implementation("io.coil-kt.coil3:coil-compose:3.7.0")
  implementation("io.coil-kt.coil3:coil-network-okhttp:3.7.0")
  implementation("io.github.kyant0:backdrop:2.0.2")
  implementation("io.github.kyant0:capsule:2.1.4")
  implementation("com.google.mlkit:text-recognition:16.0.1")
  implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
  implementation("com.google.mlkit:translate:17.0.3")
  implementation("com.google.mlkit:language-id:17.0.6")
  implementation("com.google.mlkit:genai-prompt:1.0.0")
}
