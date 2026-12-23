plugins {
  alias(libs.plugins.library)
  alias(libs.plugins.serialization)
}

android {
  namespace = "com.beezyworks.timers.shared"
  compileSdk { version = release(37) { minorApiLevel = 2 } }
  defaultConfig { minSdk = 28 }
  compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
}

dependencies {
  api(libs.serialization)
  api(libs.coroutines)
  api(libs.okhttp)
  api(libs.core)
  testImplementation(libs.junit)
}
