import XCTest
@testable import LocalDeployCore

final class XcodeProjectParserTests: XCTestCase {
    func testParsesSimpleAppTarget() throws {
        let root = try makeTemporaryProject()
        let project = try XcodeProjectParser().parseProject(
            at: root.appendingPathComponent("TinyApp.xcodeproj"),
            configuration: "Debug"
        )

        XCTAssertEqual(project.name, "TinyApp")
        XCTAssertEqual(project.targets.count, 1)

        let target = try XCTUnwrap(project.targets.first)
        XCTAssertEqual(target.name, "TinyApp")
        XCTAssertEqual(target.productName, "TinyApp")
        XCTAssertEqual(target.moduleName, "TinyApp")
        XCTAssertEqual(target.bundleIdentifier, "com.example.tiny")
        XCTAssertEqual(target.displayName, "Tiny App")
        XCTAssertEqual(target.infoPlistPath, "TinyApp/Info.plist")
        XCTAssertEqual(target.deploymentTarget, "2.0")
        XCTAssertEqual(target.supportedPlatforms, ["xros", "xrsimulator"])
        XCTAssertEqual(target.targetedDeviceFamily, [7])
        XCTAssertEqual(target.swiftSourceFiles, [
            "TinyApp/App.swift",
            "TinyApp/Views/ContentView.swift"
        ])
    }

    func testParsesFilesystemSynchronizedSources() throws {
        let root = try makeTemporarySynchronizedProject()
        let project = try XcodeProjectParser().parseProject(
            at: root.appendingPathComponent("SyncedApp.xcodeproj"),
            configuration: "Debug"
        )

        let target = try XCTUnwrap(project.targets.first)
        XCTAssertEqual(target.name, "SyncedApp")
        XCTAssertEqual(target.swiftSourceFiles, [
            "Sources/App.swift",
            "Sources/Views/ContentView.swift"
        ])
    }

    private func makeTemporaryProject() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectDirectory = root.appendingPathComponent("TinyApp.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)

        let pbxproj = """
        {
            archiveVersion = 1;
            classes = {};
            objectVersion = 77;
            objects = {
                ROOT = {
                    isa = PBXProject;
                    mainGroup = GROUP_ROOT;
                    buildConfigurationList = PROJECT_CONFIG_LIST;
                    targets = (TARGET_APP);
                };
                GROUP_ROOT = {
                    isa = PBXGroup;
                    children = (GROUP_APP, PRODUCT_GROUP);
                    sourceTree = "<group>";
                };
                GROUP_APP = {
                    isa = PBXGroup;
                    path = TinyApp;
                    children = (FILE_APP, GROUP_VIEWS, FILE_PLIST);
                    sourceTree = "<group>";
                };
                GROUP_VIEWS = {
                    isa = PBXGroup;
                    path = Views;
                    children = (FILE_CONTENT);
                    sourceTree = "<group>";
                };
                PRODUCT_GROUP = {
                    isa = PBXGroup;
                    name = Products;
                    children = (PRODUCT_APP);
                    sourceTree = "<group>";
                };
                FILE_APP = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App.swift; sourceTree = "<group>"; };
                FILE_CONTENT = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ContentView.swift; sourceTree = "<group>"; };
                FILE_PLIST = { isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; };
                PRODUCT_APP = { isa = PBXFileReference; explicitFileType = wrapper.application; path = TinyApp.app; sourceTree = BUILT_PRODUCTS_DIR; };
                BUILD_FILE_APP = { isa = PBXBuildFile; fileRef = FILE_APP; };
                BUILD_FILE_CONTENT = { isa = PBXBuildFile; fileRef = FILE_CONTENT; };
                SOURCES = {
                    isa = PBXSourcesBuildPhase;
                    files = (BUILD_FILE_CONTENT, BUILD_FILE_APP);
                };
                TARGET_APP = {
                    isa = PBXNativeTarget;
                    name = TinyApp;
                    productName = TinyApp;
                    productReference = PRODUCT_APP;
                    productType = "com.apple.product-type.application";
                    buildPhases = (SOURCES);
                    buildConfigurationList = TARGET_CONFIG_LIST;
                };
                PROJECT_CONFIG_LIST = {
                    isa = XCConfigurationList;
                    buildConfigurations = (PROJECT_DEBUG);
                };
                PROJECT_DEBUG = {
                    isa = XCBuildConfiguration;
                    name = Debug;
                    buildSettings = {
                        XROS_DEPLOYMENT_TARGET = 2.0;
                    };
                };
                TARGET_CONFIG_LIST = {
                    isa = XCConfigurationList;
                    buildConfigurations = (TARGET_DEBUG);
                };
                TARGET_DEBUG = {
                    isa = XCBuildConfiguration;
                    name = Debug;
                    buildSettings = {
                        CURRENT_PROJECT_VERSION = 7;
                        INFOPLIST_FILE = TinyApp/Info.plist;
                        INFOPLIST_KEY_CFBundleDisplayName = "Tiny App";
                        MARKETING_VERSION = 1.2.3;
                        PRODUCT_BUNDLE_IDENTIFIER = com.example.tiny;
                        PRODUCT_NAME = "$(TARGET_NAME)";
                        SUPPORTED_PLATFORMS = "xros xrsimulator";
                        SWIFT_VERSION = 5.0;
                        TARGETED_DEVICE_FAMILY = 7;
                    };
                };
            };
            rootObject = ROOT;
        }
        """

        try pbxproj.write(
            to: projectDirectory.appendingPathComponent("project.pbxproj"),
            atomically: true,
            encoding: .utf8
        )

        return root
    }

    private func makeTemporarySynchronizedProject() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectDirectory = root.appendingPathComponent("SyncedApp.xcodeproj", isDirectory: true)
        let sourcesDirectory = root.appendingPathComponent("Sources", isDirectory: true)
        let viewsDirectory = sourcesDirectory.appendingPathComponent("Views", isDirectory: true)

        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: viewsDirectory, withIntermediateDirectories: true)
        try "import SwiftUI\n@main struct SyncedApp: App { var body: some Scene { WindowGroup {} } }\n"
            .write(to: sourcesDirectory.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        try "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hello\") } }\n"
            .write(to: viewsDirectory.appendingPathComponent("ContentView.swift"), atomically: true, encoding: .utf8)

        let pbxproj = """
        {
            archiveVersion = 1;
            classes = {};
            objectVersion = 77;
            objects = {
                ROOT = {
                    isa = PBXProject;
                    mainGroup = GROUP_ROOT;
                    buildConfigurationList = PROJECT_CONFIG_LIST;
                    targets = (TARGET_APP);
                };
                GROUP_ROOT = {
                    isa = PBXGroup;
                    children = (SYNCED_SOURCES, PRODUCT_GROUP);
                    sourceTree = "<group>";
                };
                SYNCED_SOURCES = {
                    isa = PBXFileSystemSynchronizedRootGroup;
                    path = Sources;
                    sourceTree = "<group>";
                };
                PRODUCT_GROUP = {
                    isa = PBXGroup;
                    name = Products;
                    children = (PRODUCT_APP);
                    sourceTree = "<group>";
                };
                PRODUCT_APP = { isa = PBXFileReference; explicitFileType = wrapper.application; path = SyncedApp.app; sourceTree = BUILT_PRODUCTS_DIR; };
                SOURCES = {
                    isa = PBXSourcesBuildPhase;
                    files = ();
                };
                TARGET_APP = {
                    isa = PBXNativeTarget;
                    name = SyncedApp;
                    productName = SyncedApp;
                    productReference = PRODUCT_APP;
                    productType = "com.apple.product-type.application";
                    buildPhases = (SOURCES);
                    fileSystemSynchronizedGroups = (SYNCED_SOURCES);
                    buildConfigurationList = TARGET_CONFIG_LIST;
                };
                PROJECT_CONFIG_LIST = {
                    isa = XCConfigurationList;
                    buildConfigurations = (PROJECT_DEBUG);
                };
                PROJECT_DEBUG = {
                    isa = XCBuildConfiguration;
                    name = Debug;
                    buildSettings = {
                        XROS_DEPLOYMENT_TARGET = 2.0;
                    };
                };
                TARGET_CONFIG_LIST = {
                    isa = XCConfigurationList;
                    buildConfigurations = (TARGET_DEBUG);
                };
                TARGET_DEBUG = {
                    isa = XCBuildConfiguration;
                    name = Debug;
                    buildSettings = {
                        PRODUCT_BUNDLE_IDENTIFIER = com.example.synced;
                        PRODUCT_NAME = "$(TARGET_NAME)";
                        SUPPORTED_PLATFORMS = "xrsimulator xros";
                        SWIFT_VERSION = 5.0;
                        TARGETED_DEVICE_FAMILY = 7;
                    };
                };
            };
            rootObject = ROOT;
        }
        """

        try pbxproj.write(
            to: projectDirectory.appendingPathComponent("project.pbxproj"),
            atomically: true,
            encoding: .utf8
        )

        return root
    }
}
