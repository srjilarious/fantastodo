import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// fantastodo.* settings come from gradle.properties, overridable per machine
// in ~/.gradle/gradle.properties or android/local.properties (not committed).
val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

fun setting(name: String): String =
    localProperties.getProperty(name) ?: providers.gradleProperty(name).getOrElse("")

fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    namespace = "com.fantastodo.app"
    compileSdk = 37

    defaultConfig {
        applicationId = "com.fantastodo.app"
        minSdk = 29
        targetSdk = 37
        versionCode = 1
        versionName = "0.1.0"

        buildConfigField("String", "FCM_PROJECT_ID", quoted(setting("fantastodo.fcm.projectId")))
        buildConfigField("String", "FCM_API_KEY", quoted(setting("fantastodo.fcm.apiKey")))
        buildConfigField("String", "FCM_SENDER_ID", quoted(setting("fantastodo.fcm.senderId")))
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".dev"
            buildConfigField("String", "FCM_APPLICATION_ID", quoted(setting("fantastodo.fcm.applicationId.dev")))
            buildConfigField("String", "DEFAULT_SERVER", quoted(setting("fantastodo.devServer")))
            // Lets the debug build talk plain http to a laptop dev server.
            manifestPlaceholders["networkSecurityConfig"] = "@xml/network_security_config_debug"
            resValue("string", "app_name", "Fantastodo Dev")
        }
        release {
            isMinifyEnabled = false
            buildConfigField("String", "FCM_APPLICATION_ID", quoted(setting("fantastodo.fcm.applicationId")))
            buildConfigField("String", "DEFAULT_SERVER", quoted(setting("fantastodo.prodServer")))
            manifestPlaceholders["networkSecurityConfig"] = "@xml/network_security_config"
            resValue("string", "app_name", "Fantastodo")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
        resValues = true
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.browser)
    implementation(libs.androidx.datastore.preferences)
    implementation(libs.androidx.work.runtime)
    implementation(libs.glance.appwidget)
    implementation(libs.glance.material3)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)

    implementation(libs.okhttp)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.unifiedpush.connector)
    implementation(libs.firebase.messaging)

    testImplementation(libs.junit)
}
