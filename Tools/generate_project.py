"""Generates WallpaperMobile.xcodeproj from the source tree.

No XcodeGen dependency: the pbxproj is written directly (objectVersion 56) so
the project can be regenerated after adding/removing files:

    python Tools/generate_project.py

The script is deterministic: file order is sorted and object ids are derived
from a counter, so repeated runs produce identical projects.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
APP_DIR = "WallpaperMobile"
TEST_DIR = "WallpaperMobileTests"
PROJECT = "WallpaperMobile"

SOURCE_EXTENSIONS = {".swift", ".c"}
RESOURCE_EXTENSIONS = {".xcassets"}

APP_BUNDLE_ID = "dev.workshopvideo.WallpaperMobile"
TEST_BUNDLE_ID = "dev.workshopvideo.WallpaperMobileTests"


class Ids:
    def __init__(self):
        self.value = 0

    def next(self):
        self.value += 1
        return "A1B2C3D4E5F6%012X" % self.value


IDS = Ids()


def uid():
    return IDS.next()


def quote(text):
    if text == "":
        return '""'
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$./")
    if all(c in safe for c in text):
        return text
    return '"' + text.replace('"', '\\"') + '"'


class Node:
    def __init__(self, name, path, is_dir):
        self.name = name
        self.path = path
        self.is_dir = is_dir
        self.children = []
        self.id = uid()
        self.build_id = None


def scan(relative, name):
    node = Node(name, relative, True)
    absolute = os.path.join(ROOT, relative)
    entries = sorted(os.listdir(absolute))
    for entry in entries:
        if entry.startswith("."):
            continue
        rel = os.path.join(relative, entry)
        if os.path.isdir(os.path.join(absolute, entry)):
            if entry.endswith(".xcassets"):
                leaf = Node(entry, rel, False)
                node.children.append(leaf)
            else:
                node.children.append(scan(rel, entry))
        else:
            ext = os.path.splitext(entry)[1]
            if ext in SOURCE_EXTENSIONS or ext in {".h", ".plist", ".md", ".bin", ".zst", ".lzma", ".props", ".json", ".xcprivacy"}:
                leaf = Node(entry, rel, False)
                node.children.append(leaf)
    return node


def flatten(node, predicate, out):
    for child in node.children:
        if child.is_dir:
            flatten(child, predicate, out)
        elif predicate(child.path):
            out.append(child)
    return out


SOURCES = []
RESOURCES = []
APP_GROUP = scan(APP_DIR, APP_DIR)
TEST_GROUP = scan(TEST_DIR, TEST_DIR)
flatten(APP_GROUP, lambda p: os.path.splitext(p)[1] in SOURCE_EXTENSIONS, SOURCES)
flatten(TEST_GROUP, lambda p: os.path.splitext(p)[1] in SOURCE_EXTENSIONS, SOURCES)
RESOURCE_ROOT = os.path.join(APP_DIR, "Resources") + os.sep
flatten(APP_GROUP, lambda p: p.endswith(".xcassets") or p.startswith(RESOURCE_ROOT), RESOURCES)


def file_type(path):
    ext = os.path.splitext(path)[1]
    return {
        ".swift": "sourcecode.swift",
        ".c": "sourcecode.c.c",
        ".h": "sourcecode.c.h",
        ".plist": "text.plist.xml",
        ".md": "net.daringfireball.markdown",
        ".xcassets": "folder.assetcatalog",
    }.get(ext, "text")


def group_lines(node, indent="\t\t"):
    children = ",\n".join(f"{indent}\t{child.id} /* {child.name} */" for child in node.children)
    path = f"\t\t\tpath = {quote(node.name)};\n"
    return (
        f"{indent}{node.id} /* {node.name} */ = {{\n"
        f"{indent}\tisa = PBXGroup;\n"
        f"{indent}\tchildren = (\n{children},\n{indent}\t);\n"
        f"{path}"
        f"{indent}\tsourceTree = \"<group>\";\n"
        f"{indent}}};\n"
    )


def walk_groups(node):
    lines = [group_lines(node)]
    for child in node.children:
        if child.is_dir:
            lines.append(walk_groups(child))
    return "".join(lines)


def flatten_files(node):
    for child in node.children:
        if child.is_dir:
            yield from flatten_files(child)
        else:
            yield child


APP_FILES = list(flatten_files(APP_GROUP))
TEST_FILES = list(flatten_files(TEST_GROUP))

# ------------------------------------------------------------------ objects

product_id = uid()
test_product_id = uid()
main_group = uid()
products_group = uid()
project_id = uid()
app_target = uid()
test_target = uid()
app_sources_phase = uid()
app_resources_phase = uid()
app_frameworks_phase = uid()
test_sources_phase = uid()
test_frameworks_phase = uid()
test_resources_phase = uid()
project_config_list = uid()
app_config_list = uid()
test_config_list = uid()
proxy = uid()
dependency = uid()

APP_PREFIX = APP_DIR + os.sep
TEST_PREFIX = TEST_DIR + os.sep

build_entries = []
file_entries = []
for node in APP_FILES + TEST_FILES:
    if os.path.splitext(node.path)[1] in SOURCE_EXTENSIONS:
        node.build_id = uid()
        # NOTE: compare with the trailing separator. "WallpaperMobileTests/..."
        # also starts with "WallpaperMobile", which used to put the test files
        # into the app target and made the app fail on `import XCTest`.
        phase = app_sources_phase if node.path.startswith(APP_PREFIX) else test_sources_phase
        build_entries.append((phase, node))

for node in RESOURCES:
    node.build_id = uid()

for node in APP_FILES + TEST_FILES + RESOURCES:
    file_entries.append(node)


def settings_block(settings, indent="\t\t\t\t"):
    lines = []
    for key in sorted(settings):
        value = settings[key]
        if isinstance(value, list):
            inner = "\n".join(f"{indent}\t{quote(v)}," for v in value)
            lines.append(f"{indent}{key} = (\n{inner}\n{indent});")
        else:
            lines.append(f"{indent}{key} = {quote(str(value))};")
    return "\n".join(lines) + "\n"


COMMON = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_WARN_BOOL_CONVERSION": "YES",
    "CLANG_WARN_CONSTANT_CONVERSION": "YES",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "CLANG_WARN_EMPTY_BODY": "YES",
    "CLANG_WARN_ENUM_CONVERSION": "YES",
    "CLANG_WARN_INFINITE_RECURSION": "YES",
    "CLANG_WARN_INT_CONVERSION": "YES",
    "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
    "CLANG_WARN_UNREACHABLE_CODE": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_TESTABILITY": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
    "GCC_WARN_ABOUT_RETURN_TYPE": "YES",
    "GCC_WARN_UNDECLARED_SELECTOR": "YES",
    "GCC_WARN_UNINITIALIZED_AUTOS": "YES",
    "GCC_WARN_UNUSED_FUNCTION": "YES",
    "GCC_WARN_UNUSED_VARIABLE": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SDKROOT": "iphoneos",
    "SWIFT_VERSION": "5.0",
}

DEBUG = {
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}

RELEASE = {
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "GCC_OPTIMIZATION_LEVEL": "s",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": "-O",
}

APP_SETTINGS = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_ASSET_PATHS": "",
    "ENABLE_PREVIEWS": "YES",
    "GENERATE_INFOPLIST_FILE": "NO",
    "HEADER_SEARCH_PATHS": ["$(inherited)", "$(SRCROOT)/WallpaperMobile/ThirdParty"],
    "INFOPLIST_FILE": "WallpaperMobile/Info.plist",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "MARKETING_VERSION": "0.5.22",
    "OTHER_LDFLAGS": ["$(inherited)", "-lz"],
    "PRODUCT_BUNDLE_IDENTIFIER": APP_BUNDLE_ID,
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SUPPORTS_MACCATALYST": "NO",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "SWIFT_OBJC_BRIDGING_HEADER": "WallpaperMobile/WallpaperMobile-Bridging-Header.h",
    "SWIFT_STRICT_CONCURRENCY": "minimal",
    "TARGETED_DEVICE_FAMILY": "1,2",
}

TEST_SETTINGS = {
    "BUNDLE_LOADER": "$(TEST_HOST)",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "GENERATE_INFOPLIST_FILE": "YES",
    "MARKETING_VERSION": "0.5.22",
    "PRODUCT_BUNDLE_IDENTIFIER": TEST_BUNDLE_ID,
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "SWIFT_STRICT_CONCURRENCY": "minimal",
    "TARGETED_DEVICE_FAMILY": "1,2",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/WallpaperMobile.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/WallpaperMobile",
}

project_debug = dict(COMMON, **DEBUG)
project_release = dict(COMMON, **RELEASE)
app_debug = dict(APP_SETTINGS)
app_release = dict(APP_SETTINGS)
test_debug = dict(TEST_SETTINGS)
test_release = dict(TEST_SETTINGS)

# ------------------------------------------------------------------ emit


def emit():
    out = []
    out.append("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n")

    out.append("\n/* Begin PBXBuildFile section */\n")
    for phase, node in build_entries:
        out.append(f"\t\t{node.build_id} /* {node.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {node.id} /* {node.name} */; }};\n")
    for node in RESOURCES:
        out.append(f"\t\t{node.build_id} /* {node.name} in Resources */ = {{isa = PBXBuildFile; fileRef = {node.id} /* {node.name} */; }};\n")
    out.append("/* End PBXBuildFile section */\n")

    out.append("\n/* Begin PBXContainerItemProxy section */\n")
    out.append(
        f"\t\t{proxy} /* PBXContainerItemProxy */ = {{\n"
        f"\t\t\tisa = PBXContainerItemProxy;\n"
        f"\t\t\tcontainerPortal = {project_id} /* Project object */;\n"
        f"\t\t\tproxyType = 1;\n"
        f"\t\t\tremoteGlobalIDString = {app_target};\n"
        f"\t\t\tremoteInfo = {PROJECT};\n"
        f"\t\t}};\n"
    )
    out.append("/* End PBXContainerItemProxy section */\n")

    out.append("\n/* Begin PBXFileReference section */\n")
    for node in file_entries:
        out.append(
            f"\t\t{node.id} /* {node.name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type(node.path)}; path = {quote(node.name)}; sourceTree = \"<group>\"; }};\n"
        )
    out.append(
        f"\t\t{product_id} /* {PROJECT}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PROJECT}.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n"
    )
    out.append(
        f"\t\t{test_product_id} /* {PROJECT}Tests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = {PROJECT}Tests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};\n"
    )
    out.append("/* End PBXFileReference section */\n")

    out.append("\n/* Begin PBXFrameworksBuildPhase section */\n")
    out.append(f"\t\t{app_frameworks_phase} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n")
    out.append(f"\t\t{test_frameworks_phase} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n")
    out.append("/* End PBXFrameworksBuildPhase section */\n")

    out.append("\n/* Begin PBXGroup section */\n")
    out.append(
        f"\t\t{main_group} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
        f"\t\t\t\t{APP_GROUP.id} /* {APP_DIR} */,\n"
        f"\t\t\t\t{TEST_GROUP.id} /* {TEST_DIR} */,\n"
        f"\t\t\t\t{products_group} /* Products */,\n"
        f"\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"
    )
    out.append(walk_groups(APP_GROUP))
    out.append(walk_groups(TEST_GROUP))
    out.append(
        f"\t\t{products_group} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
        f"\t\t\t\t{product_id} /* {PROJECT}.app */,\n"
        f"\t\t\t\t{test_product_id} /* {PROJECT}Tests.xctest */,\n"
        f"\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"
    )
    out.append("/* End PBXGroup section */\n")

    out.append("\n/* Begin PBXNativeTarget section */\n")
    out.append(
        f"\t\t{app_target} /* {PROJECT} */ = {{\n"
        f"\t\t\tisa = PBXNativeTarget;\n"
        f"\t\t\tbuildConfigurationList = {app_config_list} /* Build configuration list for PBXNativeTarget \"{PROJECT}\" */;\n"
        f"\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{app_sources_phase} /* Sources */,\n"
        f"\t\t\t\t{app_frameworks_phase} /* Frameworks */,\n"
        f"\t\t\t\t{app_resources_phase} /* Resources */,\n"
        f"\t\t\t);\n"
        f"\t\t\tbuildRules = (\n\t\t\t);\n"
        f"\t\t\tdependencies = (\n\t\t\t);\n"
        f"\t\t\tname = {PROJECT};\n"
        f"\t\t\tproductName = {PROJECT};\n"
        f"\t\t\tproductReference = {product_id} /* {PROJECT}.app */;\n"
        f"\t\t\tproductType = \"com.apple.product-type.application\";\n"
        f"\t\t}};\n"
    )
    out.append(
        f"\t\t{test_target} /* {PROJECT}Tests */ = {{\n"
        f"\t\t\tisa = PBXNativeTarget;\n"
        f"\t\t\tbuildConfigurationList = {test_config_list} /* Build configuration list for PBXNativeTarget \"{PROJECT}Tests\" */;\n"
        f"\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{test_sources_phase} /* Sources */,\n"
        f"\t\t\t\t{test_frameworks_phase} /* Frameworks */,\n"
        f"\t\t\t\t{test_resources_phase} /* Resources */,\n"
        f"\t\t\t);\n"
        f"\t\t\tbuildRules = (\n\t\t\t);\n"
        f"\t\t\tdependencies = (\n\t\t\t\t{dependency} /* PBXTargetDependency */,\n\t\t\t);\n"
        f"\t\t\tname = {PROJECT}Tests;\n"
        f"\t\t\tproductName = {PROJECT}Tests;\n"
        f"\t\t\tproductReference = {test_product_id} /* {PROJECT}Tests.xctest */;\n"
        f"\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";\n"
        f"\t\t}};\n"
    )
    out.append("/* End PBXNativeTarget section */\n")

    out.append("\n/* Begin PBXProject section */\n")
    out.append(
        f"\t\t{project_id} /* Project object */ = {{\n"
        f"\t\t\tisa = PBXProject;\n"
        f"\t\t\tattributes = {{\n"
        f"\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
        f"\t\t\t\tLastSwiftUpdateCheck = 1600;\n"
        f"\t\t\t\tLastUpgradeCheck = 1600;\n"
        f"\t\t\t\tTargetAttributes = {{\n"
        f"\t\t\t\t\t{app_target} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t}};\n"
        f"\t\t\t\t\t{test_target} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t\tTestTargetID = {app_target};\n\t\t\t\t\t}};\n"
        f"\t\t\t\t}};\n\t\t\t}};\n"
        f"\t\t\tbuildConfigurationList = {project_config_list} /* Build configuration list for PBXProject \"{PROJECT}\" */;\n"
        f"\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n"
        f"\t\t\tdevelopmentRegion = \"zh-Hans\";\n"
        f"\t\t\thasScannedForEncodings = 0;\n"
        f"\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t\t\"zh-Hans\",\n\t\t\t);\n"
        f"\t\t\tmainGroup = {main_group};\n"
        f"\t\t\tproductRefGroup = {products_group} /* Products */;\n"
        f"\t\t\tprojectDirPath = \"\";\n"
        f"\t\t\tprojectRoot = \"\";\n"
        f"\t\t\ttargets = (\n\t\t\t\t{app_target} /* {PROJECT} */,\n\t\t\t\t{test_target} /* {PROJECT}Tests */,\n\t\t\t);\n"
        f"\t\t}};\n"
    )
    out.append("/* End PBXProject section */\n")

    out.append("\n/* Begin PBXResourcesBuildPhase section */\n")
    resource_lines = "".join(
        f"\t\t\t\t{node.build_id} /* {node.name} in Resources */,\n" for node in RESOURCES
    )
    out.append(
        f"\t\t{app_resources_phase} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{resource_lines}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{test_resources_phase} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"
    )
    out.append("/* End PBXResourcesBuildPhase section */\n")

    out.append("\n/* Begin PBXSourcesBuildPhase section */\n")
    app_lines = "".join(
        f"\t\t\t\t{node.build_id} /* {node.name} in Sources */,\n"
        for phase, node in build_entries
        if phase == app_sources_phase
    )
    test_lines = "".join(
        f"\t\t\t\t{node.build_id} /* {node.name} in Sources */,\n"
        for phase, node in build_entries
        if phase == test_sources_phase
    )
    out.append(
        f"\t\t{app_sources_phase} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{app_lines}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{test_sources_phase} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{test_lines}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"
    )
    out.append("/* End PBXSourcesBuildPhase section */\n")

    out.append("\n/* Begin PBXTargetDependency section */\n")
    out.append(
        f"\t\t{dependency} /* PBXTargetDependency */ = {{\n"
        f"\t\t\tisa = PBXTargetDependency;\n"
        f"\t\t\ttarget = {app_target} /* {PROJECT} */;\n"
        f"\t\t\ttargetProxy = {proxy} /* PBXContainerItemProxy */;\n"
        f"\t\t}};\n"
    )
    out.append("/* End PBXTargetDependency section */\n")

    out.append("\n/* Begin XCBuildConfiguration section */\n")
    debug_id = uid()
    release_id = uid()
    app_debug_id = uid()
    app_release_id = uid()
    test_debug_id = uid()
    test_release_id = uid()
    out.append(
        f"\t\t{debug_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(project_debug)}\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{release_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(project_release)}\t\t\t}};\n\t\t\tname = Release;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{app_debug_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(app_debug)}\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{app_release_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(app_release)}\t\t\t}};\n\t\t\tname = Release;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{test_debug_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(test_debug)}\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};\n"
    )
    out.append(
        f"\t\t{test_release_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings_block(test_release)}\t\t\t}};\n\t\t\tname = Release;\n\t\t}};\n"
    )
    out.append("/* End XCBuildConfiguration section */\n")

    out.append("\n/* Begin XCConfigurationList section */\n")
    for cid, label, d, r in (
        (project_config_list, f"PBXProject \"{PROJECT}\"", debug_id, release_id),
        (app_config_list, f"PBXNativeTarget \"{PROJECT}\"", app_debug_id, app_release_id),
        (test_config_list, f"PBXNativeTarget \"{PROJECT}Tests\"", test_debug_id, test_release_id),
    ):
        out.append(
            f"\t\t{cid} /* Build configuration list for {label} */ = {{\n"
            f"\t\t\tisa = XCConfigurationList;\n"
            f"\t\t\tbuildConfigurations = (\n\t\t\t\t{d} /* Debug */,\n\t\t\t\t{r} /* Release */,\n\t\t\t);\n"
            f"\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};\n"
        )
    out.append("/* End XCConfigurationList section */\n")

    out.append("\t};\n\trootObject = %s /* Project object */;\n}\n" % project_id)
    return "".join(out)


SCHEME = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target}" BuildableName = "{project}.app" BlueprintName = "{project}" ReferencedContainer = "container:{project}.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{test_target}" BuildableName = "{project}Tests.xctest" BlueprintName = "{project}Tests" ReferencedContainer = "container:{project}.xcodeproj"/>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target}" BuildableName = "{project}.app" BlueprintName = "{project}" ReferencedContainer = "container:{project}.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target}" BuildableName = "{project}.app" BlueprintName = "{project}" ReferencedContainer = "container:{project}.xcodeproj"/>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"/>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"/>
</Scheme>
"""


def main():
    content = emit()
    if content.count("{") != content.count("}"):
        raise SystemExit("brace mismatch: %d vs %d" % (content.count("{"), content.count("}")))
    if content.count("(") != content.count(")"):
        raise SystemExit("paren mismatch")

    project_dir = os.path.join(ROOT, PROJECT + ".xcodeproj")
    os.makedirs(project_dir, exist_ok=True)
    with open(os.path.join(project_dir, "project.pbxproj"), "w", encoding="utf-8", newline="\n") as f:
        f.write(content)

    scheme_dir = os.path.join(project_dir, "xcshareddata", "xcschemes")
    os.makedirs(scheme_dir, exist_ok=True)
    with open(os.path.join(scheme_dir, PROJECT + ".xcscheme"), "w", encoding="utf-8", newline="\n") as f:
        f.write(SCHEME.format(target=app_target, test_target=test_target, project=PROJECT))

    print("wrote", os.path.join(project_dir, "project.pbxproj"))
    print("sources:", len(build_entries), "resources:", len(RESOURCES))


if __name__ == "__main__":
    main()
