plugins {
  alias(libs.plugins.app) apply false
  alias(libs.plugins.library) apply false
  alias(libs.plugins.compose) apply false
  alias(libs.plugins.serialization) apply false
  alias(libs.plugins.google) apply false
}

// One version for the phone and the watch: `-Pversion=1.2.3`, as the release tags have it. Google Play wants every
// upload numbered apart, so the watch's code is one more than the phone's.
val name = (findProperty("version") as? String)?.takeIf { Regex("""\d+\.\d+\.\d+""").matches(it) } ?: "0.1.0"
val (major, minor, patch) = name.split(".").map(String::toInt)
extra["timersName"] = name
extra["timersCode"] = (major * 1_000_000 + minor * 1_000 + patch) * 10
