// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LumiDuo", platforms: [.macOS(.v13)], targets: [.target(name:"LumiDuo",path:"Core"),.testTarget(name:"Tests",dependencies:["LumiDuo"],path:"Tests")])
