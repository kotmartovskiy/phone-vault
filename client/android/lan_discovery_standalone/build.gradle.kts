plugins {
    id("com.android.application")
}

android {
    namespace = "com.kotmartovskiy.lan_discovery_standalone"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kotmartovskiy.lan_discovery_standalone"
        minSdk = 23
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.3"
    }
}

dependencies {
    implementation(project(":lan_discovery_agent"))
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}
