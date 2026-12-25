// swift-tools-version:5.9
import PackageDescription

// libsmb2 7.0.0 (https://github.com/sahlberg/libsmb2, LGPL 2.1) under `libsmb2`: its `lib`
// and `include` folders and its licence, unchanged but for `include/module.modulemap`,
// which says why. Imported as `SMB2`.
let package = Package(
    name: "CSMB2",
    platforms: [.iOS(.v17), .visionOS(.v1)],
    products: [
        .library(name: "CSMB2", targets: ["libsmb2"]),
    ],
    targets: [
        .target(
            name: "libsmb2",
            path: "libsmb2",
            exclude: [
                "README", "COPYING", "LICENCE-LGPL-2.1.txt",
                "lib/CMakeLists.txt", "lib/libsmb2.syms", "lib/Makefile.am",
                "lib/Makefile.AMIGA", "lib/Makefile.AMIGA_AROS", "lib/Makefile.AMIGA_OS3", "lib/Makefile.PS3_PPU",
                "lib/ps2", "lib/dreamcast",
            ],
            sources: ["lib"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .headerSearchPath("include/apple"),
                .headerSearchPath("include/smb2"),
                .headerSearchPath("lib"),
                .define("_U_", to: "__attribute__((unused))"),
                .define("HAVE_CONFIG_H", to: "1"),
            ]
        ),
    ]
)
