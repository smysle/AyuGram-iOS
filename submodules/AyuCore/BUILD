load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "AyuCore",
    module_name = "AyuCore",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AyuSettings:AyuSettings",
        "//submodules/sqlcipher:sqlcipher",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "AyuCoreTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    data = [
        "//:docs/core-spec/golden-vectors.v1.json",
        "//:docs/core-spec/url-hygiene.v1.json",
        "//:docs/core-spec/filters-backup.v2.schema.json",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":AyuCore",
        "//submodules/AyuSettings:AyuSettings",
        "//submodules/sqlcipher:sqlcipher",
    ],
)
