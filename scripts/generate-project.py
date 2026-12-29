#!/usr/bin/env python3
"""Generate the dependency-free Xcode project for both Direct Download (Mica) and Mac App Store (FreePasteMAS)."""
from pathlib import Path
import hashlib

root = Path(__file__).resolve().parent.parent
project = root / 'Mica.xcodeproj'
project.mkdir(exist_ok=True)
def uid(s): return hashlib.sha1(s.encode()).hexdigest()[:24].upper()
objects = []
def obj(name, text):
    objects.append(f'{uid(name)} = {{ {text} }};')
    return uid(name)

source_refs = []
source_builds_direct, source_builds_mas = [], []
for p in sorted((root / 'Sources/Mica').rglob('*.swift')):
    rel = str(p.relative_to(root))
    ref = obj(rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{rel}"; sourceTree = "<group>";')
    source_refs.append(ref)
    source_builds_direct.append(obj(rel + 'build', f'isa = PBXBuildFile; fileRef = {ref};'))
    source_builds_mas.append(obj(rel + 'masbuild', f'isa = PBXBuildFile; fileRef = {ref};'))

asset = obj('asset', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Resources/Assets.xcassets; sourceTree = "<group>";')
assetbuild_direct = obj('assetbuild', f'isa = PBXBuildFile; fileRef = {asset};')
assetbuild_mas = obj('assetbuildmas', f'isa = PBXBuildFile; fileRef = {asset};')

app_direct = obj('app', 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Mica.app; sourceTree = BUILT_PRODUCTS_DIR;')
app_mas = obj('appmas', 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = FreePaste.app; sourceTree = BUILT_PRODUCTS_DIR;')

core_direct = obj('coreproduct', f'isa = XCSwiftPackageProductDependency; package = {uid("localpackage")}; productName = MicaCore;')
corebuild_direct = obj('corebuild', f'isa = PBXBuildFile; productRef = {core_direct};')
core_mas = obj('coreproductmas', f'isa = XCSwiftPackageProductDependency; package = {uid("localpackage")}; productName = MicaCore;')
corebuild_mas = obj('corebuildmas', f'isa = PBXBuildFile; productRef = {core_mas};')

obj('localpackage', 'isa = XCLocalSwiftPackageReference; relativePath = .;')

obj('sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(source_builds_direct)}); runOnlyForDeploymentPostprocessing = 0;')
obj('resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({assetbuild_direct}); runOnlyForDeploymentPostprocessing = 0;')
obj('frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({corebuild_direct}); runOnlyForDeploymentPostprocessing = 0;')

obj('sourcesmas', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(source_builds_mas)}); runOnlyForDeploymentPostprocessing = 0;')
obj('resourcesmas', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({assetbuild_mas}); runOnlyForDeploymentPostprocessing = 0;')
obj('frameworksmas', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({corebuild_mas}); runOnlyForDeploymentPostprocessing = 0;')

obj('products', f'isa = PBXGroup; children = ({app_direct},{app_mas}); name = Products; sourceTree = "<group>";')
obj('main', f'isa = PBXGroup; children = ({",".join(source_refs + [asset, uid("products")])}); sourceTree = "<group>";')

for config in ['Debug', 'Release']:
    optimization = '-Onone' if config == 'Debug' else '-O'
    obj('project' + config, f'isa = XCBuildConfiguration; buildSettings = {{ MACOSX_DEPLOYMENT_TARGET = 14.0; SDKROOT = macosx; SWIFT_VERSION = 6.0; CLANG_ENABLE_MODULES = YES; SWIFT_OPTIMIZATION_LEVEL = "{optimization}"; }}; name = {config};')
    obj('target' + config, f'''isa = XCBuildConfiguration; buildSettings = {{
        PRODUCT_NAME = Mica; PRODUCT_BUNDLE_IDENTIFIER = local.joey.mica;
        INFOPLIST_FILE = Resources/Info.plist; GENERATE_INFOPLIST_FILE = NO;
        ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
        CODE_SIGN_STYLE = Manual; CODE_SIGN_IDENTITY = "Apple Development: zhuyu wang (AST6B57TM6)"; DEVELOPMENT_TEAM = T9X33L844T;
        ENABLE_APP_SANDBOX = NO; ENABLE_HARDENED_RUNTIME = YES;
        COMBINE_HIDPI_IMAGES = YES; SWIFT_VERSION = 6.0;
        MACOSX_DEPLOYMENT_TARGET = 14.0; SDKROOT = macosx;
        LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../Frameworks";
        SWIFT_OPTIMIZATION_LEVEL = "{optimization}";
    }}; name = {config};''')
    obj('targetmas' + config, f'''isa = XCBuildConfiguration; buildSettings = {{
        PRODUCT_NAME = FreePaste; PRODUCT_BUNDLE_IDENTIFIER = com.joey.freepaste;
        PRODUCT_MODULE_NAME = FreePasteMAS;
        INFOPLIST_FILE = Resources/Info-AppStore.plist; GENERATE_INFOPLIST_FILE = NO;
        CODE_SIGN_ENTITLEMENTS = "Resources/FreePaste-AppStore.entitlements";
        ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
        CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = T9X33L844T;
        ENABLE_APP_SANDBOX = YES; ENABLE_HARDENED_RUNTIME = YES;
        SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) APP_STORE";
        COMBINE_HIDPI_IMAGES = YES; SWIFT_VERSION = 6.0;
        ARCHS = "arm64 x86_64"; ONLY_ACTIVE_ARCH = NO;
        MACOSX_DEPLOYMENT_TARGET = 14.0; SDKROOT = macosx;
        LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../Frameworks";
        SWIFT_OPTIMIZATION_LEVEL = "{optimization}";
    }}; name = {config};''')

for level in ['project', 'target', 'targetmas']:
    obj(level + 'configs', f'isa = XCConfigurationList; buildConfigurations = ({uid(level + "Debug")},{uid(level + "Release")}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

obj('target', f'''isa = PBXNativeTarget; buildConfigurationList = {uid("targetconfigs")};
    buildPhases = ({uid("sources")},{uid("frameworks")},{uid("resources")}); buildRules = (); dependencies = ();
    name = Mica; packageProductDependencies = ({core_direct}); productName = Mica; productReference = {app_direct}; productType = "com.apple.product-type.application";''')

obj('targetmas', f'''isa = PBXNativeTarget; buildConfigurationList = {uid("targetmasconfigs")};
    buildPhases = ({uid("sourcesmas")},{uid("frameworksmas")},{uid("resourcesmas")}); buildRules = (); dependencies = ();
    name = FreePasteMAS; packageProductDependencies = ({core_mas}); productName = FreePaste; productReference = {app_mas}; productType = "com.apple.product-type.application";''')

obj('project', f'''isa = PBXProject; attributes = {{ LastSwiftUpdateCheck = 2620; LastUpgradeCheck = 2620; TargetAttributes = {{ {uid("targetmas")} = {{ DevelopmentTeam = T9X33L844T; ProvisioningStyle = Automatic; }}; }}; }};
    buildConfigurationList = {uid("projectconfigs")}; compatibilityVersion = "Xcode 14.0";
    developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, "zh-Hans", Base);
    mainGroup = {uid("main")}; productRefGroup = {uid("products")}; projectDirPath = ""; projectRoot = "";
    packageReferences = ({uid("localpackage")}); targets = ({uid("target")},{uid("targetmas")});''')

(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n' + '\n'.join(objects) + f'\n}}; rootObject = {uid("project")}; }}\n')

schemes = project / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
def write_scheme(scheme_name, target_key, buildable_name, blueprint_name):
    ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid(target_key)}" BuildableName="{buildable_name}" BlueprintName="{blueprint_name}" ReferencedContainer="container:Mica.xcodeproj"/>'
    (schemes / f'{scheme_name}.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2620" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB"/>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')

write_scheme('Mica', 'target', 'Mica.app', 'Mica')
write_scheme('FreePasteMAS', 'targetmas', 'FreePaste.app', 'FreePasteMAS')
print(project)
