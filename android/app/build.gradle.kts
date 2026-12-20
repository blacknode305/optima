plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val signingDirectory = providers.environmentVariable("OPTIMA_SIGNING_DIR").orNull?.let(::file)

android {
    namespace = "com.blacknode.optima"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.blacknode.optima"
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signingDirectory != null) {
            create("optimaRelease") {
                val password = signingDirectory.resolve("password.txt").readText().trim()
                storeFile = signingDirectory.resolve("optima-release.p12")
                storeType = "PKCS12"
                storePassword = password
                keyAlias = "optima"
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("optimaRelease")
        }
    }

}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

