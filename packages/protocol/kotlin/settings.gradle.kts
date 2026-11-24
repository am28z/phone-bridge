// Standalone JVM build for the protocol library and its tests.
// The Android app adds src/main/kotlin as a source dir of its own library module.
pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositories {
        mavenCentral()
    }
}

rootProject.name = "bridge-protocol"
