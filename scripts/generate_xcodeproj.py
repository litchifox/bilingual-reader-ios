#!/usr/bin/env python3
"""Generate a clean, deterministic BilingualReader.xcodeproj without external tools."""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = ROOT / "BilingualReader.xcodeproj"
SCHEMES_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"


def make_id(seed: str) -> str:
    return hashlib.md5(seed.encode("utf-8")).hexdigest()[:24].upper()


def collect_swift_files(base: Path) -> list[str]:
    files = []
    for p in sorted(base.rglob("*.swift")):
        files.append(p.relative_to(ROOT).as_posix())
    return files


def build_group_tree(root: str, entries: list[tuple[str, str, str]]) -> tuple[str, list[str]]:
    """Mirror the on-disk folder layout as nested PBXGroups.

    `entries` are (root-relative path, file ref id, display name). Returns the
    children lines of the root group and the definitions of all nested groups.
    """
    children: dict[str, list[tuple[int, str, str]]] = {"": []}

    def ensure_dir(d: str) -> None:
        if d in children:
            return
        children[d] = []
        parent = d.rsplit("/", 1)[0] if "/" in d else ""
        ensure_dir(parent)
        children[parent].append((0, make_id(f"GROUP:{root}/{d}"), d.rsplit("/", 1)[-1]))

    for rel, ref_id, name in entries:
        sub = Path(rel).relative_to(root).parent.as_posix()
        d = "" if sub == "." else sub
        ensure_dir(d)
        children[d].append((1, ref_id, name))

    def render(items: list[tuple[int, str, str]]) -> str:
        # Groups first, then files; each alphabetically.
        return "\n".join(
            f"\t\t\t\t{i} /* {n} */," for _, i, n in sorted(items, key=lambda x: (x[0], x[2].lower()))
        )

    defs = []
    for d in sorted(k for k in children if k):
        gid = make_id(f"GROUP:{root}/{d}")
        name = d.rsplit("/", 1)[-1]
        defs.append(
            f'\t\t{gid} /* {name} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{render(children[d])}\n'
            f'\t\t\t);\n\t\t\tname = "{name}";\n\t\t\tsourceTree = "<group>";\n\t\t}};'
        )
    return render(children[""]), defs


def main() -> None:
    app_sources = collect_swift_files(ROOT / "BilingualReader")
    test_sources = collect_swift_files(ROOT / "BilingualReaderTests")

    # Core fixed IDs
    project_id = make_id("PROJECT")
    main_group_id = make_id("GROUP_MAIN")
    products_group_id = make_id("GROUP_PRODUCTS")
    app_group_id = make_id("GROUP_APP")
    tests_group_id = make_id("GROUP_TESTS")

    app_target_id = make_id("TARGET_APP")
    tests_target_id = make_id("TARGET_TESTS")
    app_product_id = make_id("PRODUCT_APP")
    tests_product_id = make_id("PRODUCT_TESTS")

    app_sources_phase_id = make_id("PHASE_APP_SOURCES")
    app_frameworks_phase_id = make_id("PHASE_APP_FRAMEWORKS")
    app_resources_phase_id = make_id("PHASE_APP_RESOURCES")

    tests_sources_phase_id = make_id("PHASE_TESTS_SOURCES")
    tests_frameworks_phase_id = make_id("PHASE_TESTS_FRAMEWORKS")
    tests_resources_phase_id = make_id("PHASE_TESTS_RESOURCES")

    proj_cfg_list_id = make_id("CFGLIST_PROJ")
    proj_debug_id = make_id("CFG_PROJ_DEBUG")
    proj_release_id = make_id("CFG_PROJ_RELEASE")

    app_cfg_list_id = make_id("CFGLIST_APP")
    app_debug_id = make_id("CFG_APP_DEBUG")
    app_release_id = make_id("CFG_APP_RELEASE")

    tests_cfg_list_id = make_id("CFGLIST_TESTS")
    tests_debug_id = make_id("CFG_TESTS_DEBUG")
    tests_release_id = make_id("CFG_TESTS_RELEASE")

    target_dep_id = make_id("DEP_TESTS_ON_APP")
    container_proxy_id = make_id("PROXY_APP")

    assets_ref_id = make_id("FILEREF_ASSETS")
    assets_build_id = make_id("BUILDFILE_ASSETS")
    samples_ref_id = make_id("FILEREF_SAMPLEBOOKS")
    samples_build_id = make_id("BUILDFILE_SAMPLEBOOKS")
    info_plist_ref_id = make_id("FILEREF_INFOPLIST")
    base_xcconfig_ref_id = make_id("FILEREF_BASE_XCCONFIG")
    config_group_id = make_id("GROUP_CONFIG")

    build_files = []
    file_refs = []
    app_source_build_ids = []
    test_source_build_ids = []
    app_file_ref_ids = []
    test_file_ref_ids = []

    for rel in app_sources:
        ref_id = make_id(f"FILEREF:{rel}")
        bf_id = make_id(f"BUILDFILE:{rel}")
        name = Path(rel).name
        file_refs.append(
            f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{name}"; path = "{rel}"; sourceTree = SOURCE_ROOT; }};'
        )
        build_files.append(
            f'\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};'
        )
        app_file_ref_ids.append((ref_id, name))
        app_source_build_ids.append((bf_id, name))

    for rel in test_sources:
        ref_id = make_id(f"FILEREF:{rel}")
        bf_id = make_id(f"BUILDFILE:{rel}")
        name = Path(rel).name
        file_refs.append(
            f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{name}"; path = "{rel}"; sourceTree = SOURCE_ROOT; }};'
        )
        build_files.append(
            f'\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};'
        )
        test_file_ref_ids.append((ref_id, name))
        test_source_build_ids.append((bf_id, name))

    # Resource file references
    file_refs.append(
        f'\t\t{assets_ref_id} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; name = Assets.xcassets; path = "BilingualReader/Resources/Assets.xcassets"; sourceTree = SOURCE_ROOT; }};'
    )
    file_refs.append(
        f'\t\t{samples_ref_id} /* SampleBooks */ = {{isa = PBXFileReference; lastKnownFileType = folder; name = SampleBooks; path = "BilingualReader/Resources/SampleBooks"; sourceTree = SOURCE_ROOT; }};'
    )
    file_refs.append(
        f'\t\t{info_plist_ref_id} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = "BilingualReader/Info.plist"; sourceTree = SOURCE_ROOT; }};'
    )
    file_refs.append(
        f'\t\t{base_xcconfig_ref_id} /* Base.xcconfig */ = {{isa = PBXFileReference; lastKnownFileType = text.xcconfig; name = Base.xcconfig; path = "Config/Base.xcconfig"; sourceTree = SOURCE_ROOT; }};'
    )
    file_refs.append(
        f'\t\t{app_product_id} /* BilingualReader.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = BilingualReader.app; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_refs.append(
        f'\t\t{tests_product_id} /* BilingualReaderTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = BilingualReaderTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )

    build_files.append(
        f'\t\t{assets_build_id} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {assets_ref_id} /* Assets.xcassets */; }};'
    )
    build_files.append(
        f'\t\t{samples_build_id} /* SampleBooks in Resources */ = {{isa = PBXBuildFile; fileRef = {samples_ref_id} /* SampleBooks */; }};'
    )

    app_entries = [
        (rel, ref_id, name) for rel, (ref_id, name) in zip(app_sources, app_file_ref_ids)
    ] + [
        ("BilingualReader/Resources/Assets.xcassets", assets_ref_id, "Assets.xcassets"),
        ("BilingualReader/Resources/SampleBooks", samples_ref_id, "SampleBooks"),
        ("BilingualReader/Info.plist", info_plist_ref_id, "Info.plist"),
    ]
    test_entries = [
        (rel, ref_id, name) for rel, (ref_id, name) in zip(test_sources, test_file_ref_ids)
    ]
    app_group_children, app_subgroups = build_group_tree("BilingualReader", app_entries)
    tests_group_children, test_subgroups = build_group_tree("BilingualReaderTests", test_entries)
    subgroup_defs = "\n".join(app_subgroups + test_subgroups)
    app_sources_list = "\n".join(
        [f'\t\t\t\t{bf_id} /* {name} in Sources */,' for bf_id, name in app_source_build_ids]
    )
    tests_sources_list = "\n".join(
        [f'\t\t\t\t{bf_id} /* {name} in Sources */,' for bf_id, name in test_source_build_ids]
    )

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{container_proxy_id} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {app_target_id};
\t\t\tremoteInfo = BilingualReader;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{app_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{tests_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_group_id} /* BilingualReader */,
\t\t\t\t{tests_group_id} /* BilingualReaderTests */,
\t\t\t\t{config_group_id} /* Config */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{config_group_id} /* Config */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{base_xcconfig_ref_id} /* Base.xcconfig */,
\t\t\t);
\t\t\tname = Config;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_product_id} /* BilingualReader.app */,
\t\t\t\t{tests_product_id} /* BilingualReaderTests.xctest */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{app_group_id} /* BilingualReader */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{app_group_children}
\t\t\t);
\t\t\tname = BilingualReader;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{tests_group_id} /* BilingualReaderTests */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{tests_group_children}
\t\t\t);
\t\t\tname = BilingualReaderTests;
\t\t\tsourceTree = "<group>";
\t\t}};
{subgroup_defs}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{app_target_id} /* BilingualReader */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget "BilingualReader" */;
\t\t\tbuildPhases = (
\t\t\t\t{app_sources_phase_id} /* Sources */,
\t\t\t\t{app_frameworks_phase_id} /* Frameworks */,
\t\t\t\t{app_resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = BilingualReader;
\t\t\tproductName = BilingualReader;
\t\t\tproductReference = {app_product_id} /* BilingualReader.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{tests_target_id} /* BilingualReaderTests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {tests_cfg_list_id} /* Build configuration list for PBXNativeTarget "BilingualReaderTests" */;
\t\t\tbuildPhases = (
\t\t\t\t{tests_sources_phase_id} /* Sources */,
\t\t\t\t{tests_frameworks_phase_id} /* Frameworks */,
\t\t\t\t{tests_resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{target_dep_id} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = BilingualReaderTests;
\t\t\tproductName = BilingualReaderTests;
\t\t\tproductReference = {tests_product_id} /* BilingualReaderTests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.unit-test";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{app_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{tests_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t\tTestTargetID = {app_target_id};
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "BilingualReader" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = "zh-Hans";
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\t"zh-Hans",
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{app_target_id} /* BilingualReader */,
\t\t\t\t{tests_target_id} /* BilingualReaderTests */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{app_resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{assets_build_id} /* Assets.xcassets in Resources */,
\t\t\t\t{samples_build_id} /* SampleBooks in Resources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{tests_resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{app_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{app_sources_list}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{tests_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{tests_sources_list}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{target_dep_id} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {app_target_id} /* BilingualReader */;
\t\t\ttargetProxy = {container_proxy_id} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
\t\t{proj_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{app_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = BilingualReader/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(APP_BUNDLE_IDENTIFIER)";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{app_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = BilingualReader/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(APP_BUNDLE_IDENTIFIER)";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{tests_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tBUNDLE_LOADER = "$(TEST_HOST)";
\t\t\t\tGENERATE_INFOPLIST_FILE = YES;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t\t"@loader_path/Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(TESTS_BUNDLE_IDENTIFIER)";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t\tTEST_HOST = "$(BUILT_PRODUCTS_DIR)/BilingualReader.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/BilingualReader";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{tests_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {base_xcconfig_ref_id} /* Base.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tBUNDLE_LOADER = "$(TEST_HOST)";
\t\t\t\tGENERATE_INFOPLIST_FILE = YES;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t\t"@loader_path/Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(TESTS_BUNDLE_IDENTIFIER)";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t\tTEST_HOST = "$(BUILT_PRODUCTS_DIR)/BilingualReader.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/BilingualReader";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "BilingualReader" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_debug_id} /* Debug */,
\t\t\t\t{proj_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{app_cfg_list_id} /* Build configuration list for PBXNativeTarget "BilingualReader" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{app_debug_id} /* Debug */,
\t\t\t\t{app_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{tests_cfg_list_id} /* Build configuration list for PBXNativeTarget "BilingualReaderTests" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{tests_debug_id} /* Debug */,
\t\t\t\t{tests_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project_id} /* Project object */;
}}
"""

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "BilingualReader.app"
               BlueprintName = "BilingualReader"
               ReferencedContainer = "container:BilingualReader.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{tests_target_id}"
               BuildableName = "BilingualReaderTests.xctest"
               BlueprintName = "BilingualReaderTests"
               ReferencedContainer = "container:BilingualReader.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "BilingualReader.app"
            BlueprintName = "BilingualReader"
            ReferencedContainer = "container:BilingualReader.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""

    PROJ_DIR.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)
    (PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
    (SCHEMES_DIR / "BilingualReader.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"Generated {PROJ_DIR} with {len(app_sources)} app sources and {len(test_sources)} test sources.")


if __name__ == "__main__":
    main()
