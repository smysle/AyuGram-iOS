load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "AyuSettings",
    module_name = "AyuSettings",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "AyuSettingsTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    data = [
        "//:docs/core-spec/golden-vectors.v1.json",
        "//:docs/core-spec/settings-backup.v1.schema.json",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":AyuSettings",
    ],
)
