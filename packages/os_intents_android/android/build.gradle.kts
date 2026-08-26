group = "dev.osintents.os_intents_android"
version = "1.0-SNAPSHOT"

buildscript {
    val kotlinVersion = "2.3.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.0.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// The shape Flutter's built-in-Kotlin migration guide prescribes for plugins
// that must build on both sides of the change. AGP 9 (Flutter 3.44+) compiles
// Kotlin itself and warns if a plugin applies KGP on top; AGP 8 (down to
// Flutter 3.35, the oldest the pipeline supports) compiles no Kotlin unless
// the plugin applies it — the module then builds emptily and the app fails at
// GeneratedPluginRegistrant, which is how the floors job caught this.
val agpMajor = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt()
if (agpMajor < 9) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    namespace = "dev.osintents.os_intents_android"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.useJUnitPlatform()

                it.outputs.upToDateWhen { false }

                it.testLogging {
                    events("passed", "skipped", "failed", "standardOut", "standardError")
                    showStandardStreams = true
                }
            }
        }
    }
}

// By class rather than the `kotlin { }` accessor: the accessor only exists
// when KGP is in the `plugins { }` block, and above it is applied the legacy
// way on AGP 8. This is the migration guide's own snippet.
project.extensions.configure(
    org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension::class.java
) {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("org.jetbrains.kotlin:kotlin-test")
    testImplementation("org.mockito:mockito-core:5.0.0")
}

dependencies {
    // The bridge suspends while the headless isolate starts and answers.
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
}
