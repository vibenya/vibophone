#!/usr/bin/env python3
"""Dependency-free, reproducible Xcode project generation."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[1]
objects = {}
def uid(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def q(value): return json.dumps(str(value))
def add(name, body):
    key = uid(name)
    objects[key] = body
    return key
def arr(values): return '(' + ', '.join(values) + ',)'
def settings(values): return '{' + ''.join(f'{k} = {q(v)};' for k, v in values.items()) + '}'

app_sources = sorted(list((ROOT / 'App').glob('*.swift')) + list((ROOT / 'Sources/MusicCore').glob('*.swift')))
test_sources = sorted((ROOT / 'Tests/BlueHourUITests').glob('*.swift'))
groups = []
targets = []
products = []
for name, files, test in [('BlueHour', app_sources, False), ('BlueHourUITests', test_sources, True)]:
    refs, builds = [], []
    for file in files:
        relative = str(file.relative_to(ROOT))
        ref = add('file:' + relative, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(relative)}; sourceTree = SOURCE_ROOT;')
        refs.append(ref)
        builds.append(add('build:' + relative, f'isa = PBXBuildFile; fileRef = {ref};'))
    groups.append(add('group:' + name, f'isa = PBXGroup; children = {arr(refs)}; name = {q(name)}; sourceTree = "<group>";'))
    product = add('product:' + name, f'isa = PBXFileReference; explicitFileType = {"wrapper.cfbundle" if test else "wrapper.application"}; path = {name}{".xctest" if test else ".app"}; sourceTree = BUILT_PRODUCTS_DIR;')
    products.append(product)
    sources = add('sources:' + name, f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(builds)}; runOnlyForDeploymentPostprocessing = 0;')
    resource_builds = []
    if not test:
        asset_ref = add('assets', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = SOURCE_ROOT;')
        resource_builds.append(add('assetbuild', f'isa = PBXBuildFile; fileRef = {asset_ref};'))
        # Privacy manifest: must be copied into the app bundle root for App Store submission.
        privacy_ref = add('privacy', 'isa = PBXFileReference; lastKnownFileType = text.xml; path = App/PrivacyInfo.xcprivacy; sourceTree = SOURCE_ROOT;')
        resource_builds.append(add('privacybuild', f'isa = PBXBuildFile; fileRef = {privacy_ref};'))
        settings_ref = add('settingsbundle', 'isa = PBXFileReference; lastKnownFileType = wrapper.plug-in; path = App/Settings.bundle; sourceTree = SOURCE_ROOT;')
        resource_builds.append(add('settingsbuild', f'isa = PBXBuildFile; fileRef = {settings_ref};'))
        groups.append(add('assetgroup', f'isa = PBXGroup; children = {arr([asset_ref, privacy_ref, settings_ref])}; name = Resources; sourceTree = "<group>";'))
    resources = add('resources:' + name, f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {arr(resource_builds) if resource_builds else "()"}; runOnlyForDeploymentPostprocessing = 0;')
    frameworks = add('frameworks:' + name, 'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
    configs = []
    for config in ['Debug', 'Release']:
        values = dict(PRODUCT_NAME=name, PRODUCT_BUNDLE_IDENTIFIER='org.example.vibophone.' + name,
            GENERATE_INFOPLIST_FILE='YES', SWIFT_VERSION='5.0', IPHONEOS_DEPLOYMENT_TARGET='18.0',
            TARGETED_DEVICE_FAMILY='1', SDKROOT='iphoneos', SUPPORTED_PLATFORMS='iphoneos iphonesimulator',
            CODE_SIGN_STYLE='Automatic', DEVELOPMENT_TEAM='', CURRENT_PROJECT_VERSION='64', MARKETING_VERSION='4.1.0',
            SWIFT_OPTIMIZATION_LEVEL='-Onone' if config == 'Debug' else '-O',
            SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG' if config == 'Debug' else '',
            ENABLE_TESTABILITY='YES' if config == 'Debug' else 'NO')
        if test:
            values.update(TEST_TARGET_NAME='BlueHour')
        else:
            values.update(INFOPLIST_KEY_CFBundleDisplayName='Vibophone', INFOPLIST_FILE='App/Info.plist', ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',
                INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',
                INFOPLIST_KEY_UISupportedInterfaceOrientations='UIInterfaceOrientationPortrait',
                INFOPLIST_KEY_UIStatusBarStyle='UIStatusBarStyleLightContent',
                INFOPLIST_KEY_ITSAppUsesNonExemptEncryption='NO')
        configs.append(add(name + config, f'isa = XCBuildConfiguration; buildSettings = {settings(values)}; name = {config};'))
    cfglist = add('configs:' + name, f'isa = XCConfigurationList; buildConfigurations = {arr(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    dependency = ''
    if test:
        proxy = add('proxy', f'isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {uid("target:BlueHour")}; remoteInfo = BlueHour;')
        dependency = add('dependency', f'isa = PBXTargetDependency; target = {uid("target:BlueHour")}; targetProxy = {proxy};')
    target = add('target:' + name, f'isa = PBXNativeTarget; buildConfigurationList = {cfglist}; buildPhases = {arr([sources, frameworks, resources])}; buildRules = (); dependencies = {arr([dependency]) if dependency else "()"}; name = {name}; productName = {name}; productReference = {product}; productType = "com.apple.product-type.{"bundle.ui-testing" if test else "application"}";')
    targets.append(target)

groups.append(add('products', f'isa = PBXGroup; children = {arr(products)}; name = Products; sourceTree = "<group>";'))
main = add('main', f'isa = PBXGroup; children = {arr(groups)}; sourceTree = "<group>";')
configs = [add('project' + c, f'isa = XCBuildConfiguration; buildSettings = {{ CLANG_ENABLE_MODULES = YES; SWIFT_STRICT_CONCURRENCY = targeted; }}; name = {c};') for c in ['Debug', 'Release']]
cfglist = add('projectconfigs', f'isa = XCConfigurationList; buildConfigurations = {arr(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
project = add('project', f'isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2610; }}; buildConfigurationList = {cfglist}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, ru, Base); mainGroup = {main}; productRefGroup = {uid("products")}; projectDirPath = ""; projectRoot = ""; targets = {arr(targets)};')
out = ROOT / 'BlueHour.xcodeproj'
out.mkdir(exist_ok=True)
(out / 'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n' + '\n'.join(f'{k} = {{ {v} }};' for k,v in objects.items()) + f'\n}}; rootObject = {project}; }}\n')
scheme = out / 'xcshareddata/xcschemes'
scheme.mkdir(parents=True, exist_ok=True)
def buildref(name): return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target:" + name)}" BuildableName="{name}{".app" if name == "BlueHour" else ".xctest"}" BlueprintName="{name}" ReferencedContainer="container:BlueHour.xcodeproj"/>'
(scheme / 'BlueHour.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2610" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildref('BlueHour')}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{buildref('BlueHourUITests')}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildref('BlueHour')}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO"><BuildableProductRunnable runnableDebuggingMode="0">{buildref('BlueHour')}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
print(out)
