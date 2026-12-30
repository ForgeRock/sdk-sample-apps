import java.util.Properties

group = "com.pingidentity.flutter.externalidp"
version = "1.0-SNAPSHOT"

plugins {
    id("com.android.library")
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Flutter injects `flutter.jar` onto the compile classpath automatically when it drives the
// build; standalone builds (Android Studio opened directly on this `android/` directory, or a
// bare `./gradlew` invocation) need it added explicitly for `PingExternalIdpPlugin.kt`'s
// `io.flutter.embedding.engine.plugins.FlutterPlugin` import to resolve. Requires a
// `local.properties` with `flutter.sdk=<path>` (gitignored, per-developer).
val flutterSdkPath: String? by lazy {
    val localPropertiesFile = file("local.properties")
    if (localPropertiesFile.exists()) {
        val properties = Properties()
        localPropertiesFile.inputStream().use { stream -> properties.load(stream) }
        properties.getProperty("flutter.sdk")?.let { return@lazy it }
    }
    System.getenv("FLUTTER_ROOT")
}

android {
    namespace = "com.pingidentity.flutter.externalidp"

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
        minSdk = 29
        // Only for building this module on its own (`./gradlew test`): a library's placeholder does not
        // reach an app's manifest merge, so each host app sets its own `appRedirectUriScheme`.
        manifestPlaceholders["appRedirectUriScheme"] = "com.pingidentity.flutter.externalidp"
        // Reaches every app that includes this plugin: keeps R8 from failing a release build over a
        // provider SDK the app does not bundle (see the file).
        consumerProguardFiles("consumer-rules.pro")
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.useJUnitPlatform()

                it.outputs.upToDateWhen { false }

                // Ping SDK 2.x artifacts are compiled for Java 21; running tests on an older
                // test JVM fails with UnsupportedClassVersionError at class-load time.
                it.javaLauncher.set(
                    javaToolchains.launcherFor {
                        languageVersion.set(JavaLanguageVersion.of(21))
                    }
                )

                it.testLogging {
                    events("passed", "skipped", "failed", "standardOut", "standardError")
                    showStandardStreams = true
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    if (flutterSdkPath != null) {
        compileOnly(fileTree(mapOf("dir" to "$flutterSdkPath/bin/cache/artifacts/engine/android-arm", "include" to listOf("flutter.jar"))))
    }

    implementation(project(":ping_core"))
    implementation("com.pingidentity.sdks:external-idp:2.2.0")
    // `external-idp` declares these as `implementation`, so they are not on the compile classpath.
    implementation("com.pingidentity.sdks:journey-plugin:2.2.0")
    implementation("com.pingidentity.sdks:android:2.2.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")

    testImplementation("org.jetbrains.kotlin:kotlin-test-junit5")
    testImplementation("org.junit.jupiter:junit-jupiter:5.11.4")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    testImplementation("org.mockito:mockito-core:5.14.2")
    // Suspend-function stubbing (`IdpCallback.authorize`): mockito-core alone can't
    // align matchers across the compiled (lambda, Continuation) signature.
    testImplementation("org.mockito.kotlin:mockito-kotlin:5.4.0")
}
