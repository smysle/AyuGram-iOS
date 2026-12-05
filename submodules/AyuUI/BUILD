load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "AyuUI",
    module_name = "AyuUI",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AyuSettings:AyuSettings",
        "//submodules/AyuCore:AyuCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "AyuUITests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":AyuUI",
        "//submodules/AyuSettings:AyuSettings",
        "//submodules/AyuCore:AyuCore",
    ],
)
