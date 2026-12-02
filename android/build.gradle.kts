allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// Release "lint vital" crashes inside plugin sources on this toolchain
// (lint calls List.removeLast(), a JDK 21 API, while the build runs on JDK 17).
// Lint is not needed to produce the APK, so skip those tasks everywhere.
allprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}
