import java.util.Properties

plugins {
  alias(libs.plugins.app)
  alias(libs.plugins.compose)
  alias(libs.plugins.serialization)
}
// Firebase's config file. Without it the app builds and works, but gets no pushes.
if (file("google-services.json").exists()) apply(plugin = "com.google.gms.google-services")

val signing = rootProject.file("signing.properties").takeIf { it.exists() }?.let { f -> Properties().apply { f.inputStream().use(::load) } }

android {
  namespace = "com.beezyworks.timers.watch"
  compileSdk { version = release(37) { minorApiLevel = 2 } }
  defaultConfig {
    applicationId = "com.beezyworks.timers"
    minSdk = 30
    targetSdk = 36
    versionName = rootProject.extra["timersName"] as String
    versionCode = rootProject.extra["timersCode"] as Int + 1
  }
  buildFeatures { compose = true; buildConfig = true }
  compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
  signingConfigs {
    if (signing != null) create("release") {
      storeFile = rootProject.file(signing.getProperty("storeFile"))
      storePassword = signing.getProperty("storePassword")
      keyAlias = signing.getProperty("keyAlias")
      keyPassword = signing.getProperty("keyPassword")
    }
  }
  buildTypes {
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
      signingConfig = signingConfigs.findByName("release")
    }
  }
}

dependencies {
  implementation(project(":shared"))
  implementation(platform(libs.compose.bom))
  implementation(libs.compose.ui)
  implementation(libs.wear.material3)
  implementation(libs.wear.foundation)
  implementation(libs.wear.navigation)
  implementation(libs.wear.complications)
  implementation(libs.wear.ongoing)
  implementation(libs.activity)
  // Not used here. Google's libraries bring one too old to ask for permissions with.
  implementation(libs.fragment)
  implementation(libs.lifecycle)
  implementation(libs.splash)
  implementation(libs.coroutines.play)
  implementation(libs.firebase.messaging)
  implementation(libs.wearable)
}
