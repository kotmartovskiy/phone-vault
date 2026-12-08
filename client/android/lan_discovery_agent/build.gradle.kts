plugins {
    id("com.android.library")
}

android {
    namespace = "com.kotmartovskiy.lan_discovery_agent"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 23
    }
}

dependencies {
    implementation("androidx.work:work-runtime-ktx:2.10.5")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}
