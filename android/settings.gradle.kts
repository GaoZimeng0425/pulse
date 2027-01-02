pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

// 连接公共库:仓库根下的 submodule
includeBuild("../remote-link/android")

rootProject.name = "PulsePanel"
include(":app")
