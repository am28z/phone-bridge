import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("jvm") version "2.2.21"
}

group = "io.github.am28z.phonebridge"
version = "0.1.0"

dependencies {
    implementation("org.bouncycastle:bcprov-jdk18on:1.87")
    testImplementation(kotlin("test"))
    testImplementation(platform("org.junit:junit-bom:5.12.2"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks.test {
    useJUnitPlatform()
    // The shared vectors live outside this project; declare them so edits re-run the tests.
    val vectors = layout.projectDirectory.file("../vectors/vectors.json")
    inputs.file(vectors).withPropertyName("vectors")
    systemProperty("phonebridge.vectors", vectors.asFile.absolutePath)
    testLogging {
        events("passed", "skipped", "failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

// Regenerates the shared vectors from this implementation. Not part of `test` on purpose:
// the tests check the committed file, so a behaviour change shows up as a failing test first.
tasks.register<JavaExec>("generateVectors") {
    group = "verification"
    description = "Writes ../vectors/vectors.json from the Kotlin implementation."
    dependsOn("testClasses")
    classpath = sourceSets["test"].runtimeClasspath
    mainClass.set("io.github.am28z.phonebridge.protocol.VectorGeneratorKt")
    args(layout.projectDirectory.file("../vectors/vectors.json").asFile.absolutePath)
}
