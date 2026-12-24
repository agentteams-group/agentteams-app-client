plugins {
    id("com.android.application")
    kotlin("android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "org.agentteams.mobile"
    compileSdk = 35
    defaultConfig {
        applicationId = "org.agentteams.mobile"
        minSdk = 26
        targetSdk = 35
        versionCode = 36
        versionName = "0.0.2"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildTypes { release { isMinifyEnabled = false } }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
    packaging { resources.excludes += "/META-INF/{AL2.0,LGPL2.1}" }
}
dependencies {
    implementation(project(":core"))
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    implementation(platform("androidx.compose:compose-bom:2025.04.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.1")
    implementation("io.noties.markwon:core:4.6.2")
    implementation("io.noties.markwon:ext-tables:4.6.2")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.22.0")
    testImplementation(kotlin("test-junit"))
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
    androidTestImplementation(platform("androidx.compose:compose-bom:2025.04.01"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

// The same offline slide renderer used by Dashboard. npm writes only under build/.
val slideWork = layout.buildDirectory.dir("slides")
val slideAssets = layout.buildDirectory.dir("generated/slideAssets")
val installSlides by tasks.registering(Exec::class) {
    val manifests = fileTree("slides") { include("package*.json") }
    inputs.files(manifests)
    outputs.dir(slideWork.map { it.dir("node_modules") })
    workingDir(slideWork)
    doFirst { copy { from(manifests); into(slideWork) } }
    commandLine("npm", "ci", "--no-audit", "--no-fund", "--ignore-scripts", "--prefer-offline")
}
val buildSlides by tasks.registering(Exec::class) {
    dependsOn(installSlides)
    inputs.files("slides/viewer.jsx", "slides/package-lock.json")
    outputs.dir(slideAssets)
    workingDir(slideWork)
    doFirst { copy { from("slides/viewer.jsx"); into(slideWork) } }
    commandLine("node", "node_modules/esbuild/bin/esbuild", "viewer.jsx", "--bundle", "--minify",
        "--format=esm", "--outdir=" + slideAssets.get().asFile)
    doLast {
        copy {
            from(slideWork.map { it.dir("node_modules/@extend-ai/react-pptx") }) {
                include("THIRD_PARTY_NOTICES.md", "THIRD_PARTY_LICENSES/**")
            }
            from(slideWork.map { it.file("node_modules/@extend-ai/react-pptx/dist/pptx_wasm_bg.wasm") })
            into(slideAssets)
        }
    }
}
// Package the same offline portraits as iOS. Android resource names cannot contain hyphens.
val portraitResources = layout.buildDirectory.dir("generated/portraitRes")
val syncPortraits by tasks.registering(Sync::class) {
    from(rootProject.file("../ios/Sources/ATUI/Avatars")) {
        include("agentteams.png", "animal-*.png", "open-peeps-*.png")
        rename { "portrait_" + it.replace('-', '_') }
    }
    into(portraitResources.map { it.dir("drawable-nodpi") })
}
android.sourceSets["main"].res.srcDir(portraitResources)
tasks.named("preBuild") { dependsOn(syncPortraits) }

android.sourceSets["main"].assets.srcDir(slideAssets)
tasks.named("preBuild") { dependsOn(buildSlides) }
