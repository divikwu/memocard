#!/usr/bin/env python3
"""Generate the MemoCard Xcode project and shared schemes."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
objects = {}
project_build_settings = {
    'ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS': 'YES',
    'CLANG_ANALYZER_LOCALIZABILITY_NONLOCALIZED': 'YES',
    'CLANG_ENABLE_OBJC_WEAK': 'YES',
    'CLANG_WARN__DUPLICATE_METHOD_MATCH': 'YES',
    'CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING': 'YES',
    'CLANG_WARN_BOOL_CONVERSION': 'YES',
    'CLANG_WARN_COMMA': 'YES',
    'CLANG_WARN_CONSTANT_CONVERSION': 'YES',
    'CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS': 'YES',
    'CLANG_WARN_EMPTY_BODY': 'YES',
    'CLANG_WARN_ENUM_CONVERSION': 'YES',
    'CLANG_WARN_INFINITE_RECURSION': 'YES',
    'CLANG_WARN_INT_CONVERSION': 'YES',
    'CLANG_WARN_NON_LITERAL_NULL_CONVERSION': 'YES',
    'CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF': 'YES',
    'CLANG_WARN_OBJC_LITERAL_CONVERSION': 'YES',
    'CLANG_WARN_OBJC_ROOT_CLASS': 'YES_ERROR',
    'CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER': 'YES',
    'CLANG_WARN_RANGE_LOOP_ANALYSIS': 'YES',
    'CLANG_WARN_STRICT_PROTOTYPES': 'YES',
    'CLANG_WARN_SUSPICIOUS_MOVE': 'YES',
    'CLANG_WARN_UNGUARDED_AVAILABILITY': 'YES_AGGRESSIVE',
    'CLANG_WARN_UNREACHABLE_CODE': 'YES',
    'DEAD_CODE_STRIPPING': 'YES',
    'ENABLE_STRICT_OBJC_MSGSEND': 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING': 'YES',
    'GCC_NO_COMMON_BLOCKS': 'YES',
    'GCC_WARN_64_TO_32_BIT_CONVERSION': 'YES',
    'GCC_WARN_ABOUT_RETURN_TYPE': 'YES_ERROR',
    'GCC_WARN_UNDECLARED_SELECTOR': 'YES',
    'GCC_WARN_UNINITIALIZED_AUTOS': 'YES_AGGRESSIVE',
    'GCC_WARN_UNUSED_FUNCTION': 'YES',
    'GCC_WARN_UNUSED_VARIABLE': 'YES',
    'STRING_CATALOG_GENERATE_SYMBOLS': 'YES',
}
def ident(name): return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def add(key_name, isa, **values):
    key=ident(key_name); objects[key]={'isa':isa, **values}; return key

def configs(name, target=None):
    configs=[]
    for mode in ['Debug','Release']:
        settings={'SWIFT_VERSION':'5.0','CLANG_ENABLE_MODULES':'YES','SWIFT_STRICT_CONCURRENCY':'minimal','MACOSX_DEPLOYMENT_TARGET':'14.0','IPHONEOS_DEPLOYMENT_TARGET':'17.0'}
        if mode=='Debug': settings.update({'SWIFT_OPTIMIZATION_LEVEL':'-Onone','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG','ONLY_ACTIVE_ARCH':'YES'})
        else: settings.update({'SWIFT_COMPILATION_MODE':'wholemodule','SWIFT_OPTIMIZATION_LEVEL':'-O'})
        if name=='project':
            settings.update(project_build_settings)
            if mode=='Debug': settings['ENABLE_TESTABILITY']='YES'
        if target:
            service=target=='Service'
            settings.update({'PRODUCT_NAME':'MemoCardService' if service else 'MemoCard','PRODUCT_BUNDLE_IDENTIFIER':'dev.divikwu.memocard.service' if service else 'dev.divikwu.memocard','GENERATE_INFOPLIST_FILE':'YES','INFOPLIST_FILE':'Config/ServiceInfo.plist' if service else 'Config/Info.plist','CODE_SIGN_STYLE':'Automatic','MARKETING_VERSION':'0.1.0','CURRENT_PROJECT_VERSION':'1','SDKROOT':'macosx' if service else 'iphoneos','SUPPORTED_PLATFORMS':'macosx' if service else 'iphoneos iphonesimulator','ENABLE_HARDENED_RUNTIME':'YES' if service else 'NO','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/../Frameworks' if service else '@executable_path/Frameworks'],'SWIFT_EMIT_LOC_STRINGS':'YES','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIconMac' if service else 'AppIcon'})
            if service: settings.update({'CODE_SIGN_ENTITLEMENTS':'Config/Service.entitlements','COMBINE_HIDPI_IMAGES':'YES'})
            else:
                settings['ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES'] = ['Devin', 'Mia', 'Coco', 'Max', 'Kiki', 'Kai', 'Momo']
                settings.update({'TARGETED_DEVICE_FAMILY':'1,2','SUPPORTS_MACCATALYST':'NO','INFOPLIST_KEY_UIApplicationSceneManifest_Generation':'YES','INFOPLIST_KEY_UILaunchScreen_Generation':'YES'})
        configs.append(add(name+mode,'XCBuildConfiguration',name=mode,buildSettings=settings))
    return add(name+'configlist','XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible='0',defaultConfigurationName='Release')

ios_names=['MemoCardApp.swift','VaultPresenter.swift','NativeChrome.swift','NativeSettingsPage.swift','IOSAppIcon.swift','IOSPortraitMascot.swift','NativeCollectionFilters.swift','NativeSurfaceState.swift','NativeSidebar.swift','NativeDesignedPanel.swift','NativeSurfacePreview.swift','DesignTokens.generated.swift','SidebarPreviewPalette.generated.swift',
    'IOSNoteBlocks.swift','IOSNoteQuote.swift','IOSNoteTable.swift','IOSDetailTable.swift','IOSInlineFormatting.swift','IOSFormatToolbar.swift','IOSBodyCommands.swift','IOSBlockEditor.swift','IOSBlockText.swift','IOSMarkdown.swift','IOSLivePhoto.swift','IOSVault.swift','IOSWorkspace.swift','IOSPanels.swift','IOSCaptureTagInput.swift','IOSLibraryViews.swift','IOSPhotoInfo.swift','IOSPhotoRecovery.swift','IOSPhotoRecoveryViews.swift','IOSPhotoOrderEditor.swift','IOSLibraryCollection.swift','IOSEditor.swift','IOSProperties.swift','IOSPropertyOptions.swift','IOSTags.swift','IOSPropertyIconCatalog.generated.swift','IOSEmojiCatalog.swift','IOSAppearance.swift']
service_shared_names=['LocalReadServer.swift','MCPAuthorization.swift']
source_refs={n:add('src'+n,'PBXFileReference',lastKnownFileType='sourcecode.swift',path=n,sourceTree='<group>') for n in ios_names+service_shared_names}
sources=add('Sources','PBXGroup',path='Sources',sourceTree='<group>',children=list(source_refs.values()))
service_names=['ServiceApp.swift','ServiceHost.swift','ServiceMCPServer.swift','ServiceMCPVaults.swift']
service_refs=[add('service'+n,'PBXFileReference',lastKnownFileType='sourcecode.swift',path=n,sourceTree='<group>') for n in service_names]
service_sources=add('ServiceSources','PBXGroup',path='Service',sourceTree='<group>',children=service_refs)
service_name_refs=[add('ServiceName'+language,'PBXFileReference',lastKnownFileType='text.plist.strings',name=language,path='Service/Resources/'+language+'.lproj/InfoPlist.strings',sourceTree='<group>') for language in ['zh-Hans','en']]
service_names_resource=add('ServiceNames','PBXVariantGroup',name='InfoPlist.strings',sourceTree='<group>',children=service_name_refs)
web=add('Web','PBXFileReference',lastKnownFileType='folder',path='Resources/Web',sourceTree='<group>')
note_fonts=add('NoteFonts','PBXFileReference',lastKnownFileType='folder',path='Resources/NoteFonts',sourceTree='<group>')
emoji_catalog=add('EmojiCatalog','PBXFileReference',lastKnownFileType='text.json',path='../ui/src/lib/emoji-zh.json',sourceTree='<group>')
emoji_license=add('EmojiLicense','PBXFileReference',lastKnownFileType='text',path='../../docs/ui-reference/emoji-data-LICENSE',sourceTree='<group>')
# Use the same 3×3 sheets as the interactive portrait preview.
portrait_names = ['mia', 'coco', 'atuo', 'xiaojing', 'qingye', 'xiaoman']
portrait_files = [f'memocard-{name}-portrait-{sheet}.webp' for name in portrait_names for sheet in ['directions', 'reactions']]
portrait_files += [f'memocard-{name}-portrait-{sheet}.webp' for name in ['mia', 'coco'] for sheet in ['hands', 'emotions']]
portrait_files += [f'memocard-devin-v3-{sheet}.webp' for sheet in [
    'directions', 'gaze', 'half', 'closed', 'camera', 'coffee', 'glasses', 'mood', 'signs', 'lift', 'social', 'nap']]
portrait_files += ['memocard-coco-portrait-breeze.webp', 'memocard-zhixing-marks.webp', 'memocard-devin-studio-accents.webp', 'LICENSE.txt']
portrait_refs = [add(file, 'PBXFileReference', lastKnownFileType='text' if file.endswith('.txt') else 'image.webp',
                     path=file, sourceTree='<group>') for file in portrait_files]
portraits = add('Portraits', 'PBXGroup', path='../ui/mascot-fixtures', sourceTree='<group>', children=portrait_refs)
portrait_builds = [add('iOS'+file, 'PBXBuildFile', fileRef=ref) for file, ref in zip(portrait_files, portrait_refs)]
assets=add('Assets','PBXFileReference',lastKnownFileType='folder.assetcatalog',path='Resources/Assets.xcassets',sourceTree='<group>')
package=add('core-package','XCLocalSwiftPackageReference',relativePath='../../packages/native-core')
local_service_package=add('local-service-package','XCLocalSwiftPackageReference',relativePath='../../packages/local-service')
editor_packages = {name: add(name+'-package', 'XCRemoteSwiftPackageReference', repositoryURL=url,
    requirement={'kind':'exactVersion','version':version}) for name,url,version in [
    ('Markdown','https://github.com/swiftlang/swift-markdown.git','0.7.3'),
    ('SwiftMath','https://github.com/mgriebling/SwiftMath.git','1.7.3')]}
ios_product=add('iOSproduct','PBXFileReference',explicitFileType='wrapper.application',path='MemoCard.app',sourceTree='BUILT_PRODUCTS_DIR')
ios_builds=[add('iOS'+n,'PBXBuildFile',fileRef=source_refs[n]) for n in ios_names]
ios_core=add('iOScore','XCSwiftPackageProductDependency',package=package,productName='MemoCardCore')
ios_dependencies=[ios_core]; ios_links=[add('iOSlink','PBXBuildFile',productRef=ios_core)]
for name,reference in editor_packages.items():
    product_dependency=add(name+'-product','XCSwiftPackageProductDependency',package=reference,productName=name)
    ios_dependencies.append(product_dependency)
    ios_links.append(add(name+'-link','PBXBuildFile',productRef=product_dependency))
ios_phases=[add('iOSsources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=ios_builds,runOnlyForDeploymentPostprocessing='0'),add('iOSframeworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=ios_links,runOnlyForDeploymentPostprocessing='0'),add('iOSresources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=[add('iOSFontsBuild','PBXBuildFile',fileRef=note_fonts),add('iOSassetsbuild','PBXBuildFile',fileRef=assets),add('iOSEmojiCatalog','PBXBuildFile',fileRef=emoji_catalog),add('iOSEmojiLicense','PBXBuildFile',fileRef=emoji_license),*portrait_builds],runOnlyForDeploymentPostprocessing='0')]
ios_target=add('targetiOS','PBXNativeTarget',name='MemoCardiOS',productName='MemoCard',productType='com.apple.product-type.application',productReference=ios_product,buildConfigurationList=configs('iOS','iOS'),buildPhases=ios_phases,buildRules=[],dependencies=[],packageProductDependencies=ios_dependencies)
product_refs=[ios_product]; targets=[ios_target]
service_product=add('Serviceproduct','PBXFileReference',explicitFileType='wrapper.application',path='MemoCardService.app',sourceTree='BUILT_PRODUCTS_DIR'); product_refs.append(service_product)
service_builds=[add('Service'+n,'PBXBuildFile',fileRef=r) for n,r in zip(service_names,service_refs)]
service_builds += [add('ServiceShared'+n,'PBXBuildFile',fileRef=source_refs[n]) for n in service_shared_names]
service_core=add('Servicecore','XCSwiftPackageProductDependency',package=package,productName='MemoCardCore')
service_web=add('Servicelocalweb','XCSwiftPackageProductDependency',package=local_service_package,productName='MemoCardLocalWeb')
service_links=[add('Servicecorelink','PBXBuildFile',productRef=service_core),add('Serviceweblink','PBXBuildFile',productRef=service_web)]
service_phases=[add('Servicesources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=service_builds,runOnlyForDeploymentPostprocessing='0'),add('Serviceframeworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=service_links,runOnlyForDeploymentPostprocessing='0'),add('Serviceresources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=[add('Servicewebbuild','PBXBuildFile',fileRef=web),add('Serviceassetsbuild','PBXBuildFile',fileRef=assets),add('Servicenamesbuild','PBXBuildFile',fileRef=service_names_resource)],runOnlyForDeploymentPostprocessing='0')]
service_target=add('targetService','PBXNativeTarget',name='MemoCardService',productName='MemoCardService',productType='com.apple.product-type.application',productReference=service_product,buildConfigurationList=configs('Service','Service'),buildPhases=service_phases,buildRules=[],dependencies=[],packageProductDependencies=[service_core,service_web]); targets.append(service_target)
test_source=add('iOSUITestSource','PBXFileReference',lastKnownFileType='sourcecode.swift',path='SidebarPerformanceTests.swift',sourceTree='<group>')
test_group=add('iOSUITests','PBXGroup',path='UITests',sourceTree='<group>',children=[test_source])
test_product=add('iOSUITestProduct','PBXFileReference',explicitFileType='wrapper.cfbundle',path='MemoCardiOSUITests.xctest',sourceTree='BUILT_PRODUCTS_DIR'); product_refs.append(test_product)
test_configs=configs('iOSUITests')
for config in objects[test_configs]['buildConfigurations']:
    objects[config]['buildSettings'].update({'PRODUCT_NAME':'$(TARGET_NAME)','PRODUCT_BUNDLE_IDENTIFIER':'dev.divikwu.memocard.uitests','GENERATE_INFOPLIST_FILE':'YES','CODE_SIGN_STYLE':'Automatic','SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','TARGETED_DEVICE_FAMILY':'1,2','TEST_TARGET_NAME':'MemoCardiOS'})
test_proxy=add('iOSUITestProxy','PBXContainerItemProxy',containerPortal=ident('project'),proxyType='1',remoteGlobalIDString=ios_target,remoteInfo='MemoCardiOS')
test_dependency=add('iOSUITestDependency','PBXTargetDependency',target=ios_target,targetProxy=test_proxy)
test_phases=[add('iOSUITestSources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=[add('iOSUITestBuild','PBXBuildFile',fileRef=test_source)],runOnlyForDeploymentPostprocessing='0'),add('iOSUITestFrameworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=[],runOnlyForDeploymentPostprocessing='0')]
test_target=add('targetiOSUITests','PBXNativeTarget',name='MemoCardiOSUITests',productName='MemoCardiOSUITests',productType='com.apple.product-type.bundle.ui-testing',productReference=test_product,buildConfigurationList=test_configs,buildPhases=test_phases,buildRules=[],dependencies=[test_dependency]); targets.append(test_target)
products=add('Products','PBXGroup',name='Products',sourceTree='<group>',children=product_refs)
main=add('Main','PBXGroup',sourceTree='<group>',children=[sources,service_sources,service_names_resource,test_group,web,assets,note_fonts,emoji_catalog,emoji_license,portraits,products])
project=add('project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastUpgradeCheck':'2710'},buildConfigurationList=configs('project'),compatibilityVersion='Xcode 14.0',developmentRegion='zh-Hans',hasScannedForEncodings='0',knownRegions=['zh-Hans','en','Base'],mainGroup=main,productRefGroup=products,projectDirPath='',projectRoot='',targets=targets,packageReferences=[package,local_service_package,*editor_packages.values()])
def serialize(v,level=0):
    pad='\t'*level
    if isinstance(v,dict): return '{\n'+''.join(pad+'\t'+json.dumps(k)+' = '+serialize(x,level+1)+';\n' for k,x in v.items())+pad+'}'
    if isinstance(v,list): return '(\n'+''.join(pad+'\t'+serialize(x,level+1)+',\n' for x in v)+pad+')'
    return json.dumps(v)
project_dir = root / 'apps/apple/MemoCard.xcodeproj'
project_file = project_dir / 'project.pbxproj'
outputs = {project_file: '// !$*UTF8*$!\n'+serialize({'archiveVersion':'1','classes':{},'objectVersion':'60','objects':objects,'rootObject':project})+'\n'}
scheme_dir = project_dir / 'xcshareddata/xcschemes'
for platform,target in [('iOS',ios_target),('Service',service_target)]:
    name='MemoCard'+platform
    product_name='MemoCardService.app' if platform == 'Service' else 'MemoCard.app'
    ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product_name}" BlueprintName="{name}" ReferencedContainer="container:MemoCard.xcodeproj"/>'
    test_ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_target}" BuildableName="MemoCardiOSUITests.xctest" BlueprintName="MemoCardiOSUITests" ReferencedContainer="container:MemoCard.xcodeproj"/>'
    scheme_version = '1.3' if platform == 'iOS' else '1.7'
    test_config = 'Release' if platform == 'iOS' else 'Debug'
    test_plan = '' if platform == 'iOS' else ' shouldAutocreateTestPlan="YES"'
    testables = f'<Testables><TestableReference skipped="NO">{test_ref}</TestableReference></Testables>' if platform == 'iOS' else ''
    test_action = f'<TestAction buildConfiguration="{test_config}" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"{test_plan}>{testables}</TestAction>'
    outputs[scheme_dir / (name + '.xcscheme')] = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2710" version="{scheme_version}"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction>{test_action}<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>
'''

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--check', action='store_true', help='verify generated files without modifying them')
args = parser.parse_args()
retired_scheme = scheme_dir / 'MemoCardMac.xcscheme'

if args.check:
    stale = [path for path, contents in outputs.items()
             if not path.is_file() or path.read_bytes() != contents.encode('utf-8')]
    if retired_scheme.exists():
        stale.append(retired_scheme)
    if stale:
        for path in stale:
            print(f'Stale Xcode file: {path.relative_to(root)}', file=sys.stderr)
        sys.exit('Run python3 scripts/generate-project.py to refresh the generated files.')
    print('Verified Xcode project and shared schemes.')
else:
    for path, contents in outputs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding='utf-8')
    retired_scheme.unlink(missing_ok=True)
    print('Generated MemoCardiOS and MemoCardService targets.')
