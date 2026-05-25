// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "CySwiftAst",
    products: [
        .library(
            name: "CySwiftAst",
            targets: ["CySwiftAst"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/Py-Swift/PySwiftAST.git", branch: "master"),
    ],
    targets: [
        .target(
            name: "CySwiftAst",
            dependencies: [
                .product(name: "PySwiftAST", package: "PySwiftAST"),
                .product(name: "PySwiftCodeGen", package: "PySwiftAST"),
            ]
        ),
        .testTarget(
            name: "CySwiftAstTests",
            dependencies: ["CySwiftAst"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
