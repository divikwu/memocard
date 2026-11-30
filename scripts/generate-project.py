#!/usr/bin/env python3
"""Generate the small two-target Xcode project using only Python's standard library."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
objects = {}
project_build_settings = {
    'CLANG_ANALYZER_LOCALIZABILITY_NONLOCALIZED': 'YES',
    'CLANG_ENABLE_OBJC_WEAK': 'YES',
    'CLANG_WARN__DUPLICATE_METHOD_MATCH': 'YES',
    'CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING': 'YES',
    'CLANG_WARN_BOOL_CONVERSION': 'YES',
    'CLANG_WARN_CONSTANT_CONVERSION': 'YES',
    'CLANG_WARN_EMPTY_BODY': 'YES',
    'CLANG_WARN_ENUM_CONVERSION': 'YES',
    'CLANG_WARN_INFINITE_RECURSION': 'YES',
    'CLANG_WARN_INT_CONVERSION': 'YES',
    'CLANG_WARN_NON_LITERAL_NULL_CONVERSION': 'YES',
    'CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF': 'YES',
    'CLANG_WARN_OBJC_LITERAL_CONVERSION': 'YES',
    'CLANG_WARN_OBJC_ROOT_CLASS': 'YES_ERROR',
    'CLANG_WARN_STRICT_PROTOTYPES': 'YES',
    'CLANG_WARN_SUSPICIOUS_MOVE': 'YES',
    'CLANG_WARN_UNGUARDED_AVAILABILITY': 'YES_AGGRESSIVE',
    'CLANG_WARN_UNREACHABLE_CODE': 'YES',
    'DEAD_CODE_STRIPPING': 'YES',
    'ENABLE_STRICT_OBJC_MSGSEND': 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING': 'YES',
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
            mac=target in ['Mac','Service']
            service=target=='Service'
            settings.update({'PRODUCT_NAME':'MemoCardService' if service else 'MemoCard','PRODUCT_BUNDLE_IDENTIFIER':'dev.divikwu.memocard.service' if service else 'dev.divikwu.memocard','GENERATE_INFOPLIST_FILE':'YES','INFOPLIST_FILE':'Config/ServiceInfo.plist' if service else 'Config/Info.plist','CODE_SIGN_STYLE':'Automatic','MARKETING_VERSION':'0.1.0','CURRENT_PROJECT_VERSION':'1','SDKROOT':'macosx' if mac else 'iphoneos','SUPPORTED_PLATFORMS':'macosx' if mac else 'iphoneos iphonesimulator','ENABLE_HARDENED_RUNTIME':'YES' if mac else 'NO','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/../Frameworks' if mac else '@executable_path/Frameworks'],'SWIFT_EMIT_LOC_STRINGS':'YES','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIconMac' if mac else 'AppIcon'})
            if mac: settings.update({'CODE_SIGN_ENTITLEMENTS':'Config/Service.entitlements' if service else 'Config/Mac.entitlements','COMBINE_HIDPI_IMAGES':'YES'})
            else: settings.update({'TARGETED_DEVICE_FAMILY':'1,2','SUPPORTS_MACCATALYST':'NO','INFOPLIST_KEY_UIApplicationSceneManifest_Generation':'YES','INFOPLIST_KEY_UILaunchScreen_Generation':'YES'})
        configs.append(add(name+mode,'XCBuildConfiguration',name=mode,buildSettings=settings))
    return add(name+'configlist','XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible='0',defaultConfigurationName='Release')

source_names=['MemoCardApp.swift','VaultPresenter.swift','NativeHost.swift','MCPAuthorization.swift','LocalReadServer.swift','WebView.swift','NativeChrome.swift','NativeSettingsPage.swift','NativeCollectionFilters.swift','NativeSurfaceState.swift','NativeSidebar.swift','NativeDesignedPanel.swift','NativeSurfacePreview.swift','DesignTokens.generated.swift','SidebarPreviewPalette.generated.swift']
ios_names=['IOSNoteBlocks.swift','IOSBlockEditor.swift','IOSBlockText.swift','IOSMarkdown.swift','IOSVault.swift','IOSWorkspace.swift','IOSPanels.swift','IOSCaptureTagInput.swift','IOSLibraryViews.swift','IOSEditor.swift','IOSProperties.swift','IOSPropertyOptions.swift','IOSTags.swift','IOSAppearance.swift']
mac_only={'NativeHost.swift','MCPAuthorization.swift','LocalReadServer.swift','WebView.swift'}
source_names += ios_names
source_refs=[add('src'+n,'PBXFileReference',lastKnownFileType='sourcecode.swift',path=n,sourceTree='<group>') for n in source_names]
sources=add('Sources','PBXGroup',path='Sources',sourceTree='<group>',children=source_refs)
service_names=['ServiceApp.swift','ServiceHost.swift','ServiceMCPServer.swift']
service_refs=[add('service'+n,'PBXFileReference',lastKnownFileType='sourcecode.swift',path=n,sourceTree='<group>') for n in service_names]
service_sources=add('ServiceSources','PBXGroup',path='Service',sourceTree='<group>',children=service_refs)
service_name_refs=[add('ServiceName'+language,'PBXFileReference',lastKnownFileType='text.plist.strings',name=language,path='Service/Resources/'+language+'.lproj/InfoPlist.strings',sourceTree='<group>') for language in ['zh-Hans','en']]
service_names_resource=add('ServiceNames','PBXVariantGroup',name='InfoPlist.strings',sourceTree='<group>',children=service_name_refs)
web=add('Web','PBXFileReference',lastKnownFileType='folder',path='Resources/Web',sourceTree='<group>')
note_fonts=add('NoteFonts','PBXFileReference',lastKnownFileType='folder',path='Resources/NoteFonts',sourceTree='<group>')
assets=add('Assets','PBXFileReference',lastKnownFileType='folder.assetcatalog',path='Resources/Assets.xcassets',sourceTree='<group>')
package=add('core-package','XCLocalSwiftPackageReference',relativePath='../../packages/native-core')
local_service_package=add('local-service-package','XCLocalSwiftPackageReference',relativePath='../../packages/local-service')
editor_packages = {name: add(name+'-package', 'XCRemoteSwiftPackageReference', repositoryURL=url,
    requirement={'kind':'exactVersion','version':version}) for name,url,version in [
    ('Markdown','https://github.com/swiftlang/swift-markdown.git','0.7.3'),
    ('SwiftMath','https://github.com/mgriebling/SwiftMath.git','1.7.3')]}
product_refs=[]; targets=[]
for platform in ['Mac','iOS']:
    product=add(platform+'product','PBXFileReference',explicitFileType='wrapper.application',path='MemoCard.app',sourceTree='BUILT_PRODUCTS_DIR'); product_refs.append(product)
    source_builds=[add(platform+n,'PBXBuildFile',fileRef=r) for n,r in zip(source_names,source_refs) if (n not in mac_only if platform == 'iOS' else n not in ios_names)]
    dependency=add(platform+'core','XCSwiftPackageProductDependency',package=package,productName='MemoCardCore')
    dependencies=[dependency]; links=[add(platform+'link','PBXBuildFile',productRef=dependency)]
    if platform == 'iOS':
        for name,reference in editor_packages.items():
            product_dependency=add(name+'-product','XCSwiftPackageProductDependency',package=reference,productName=name)
            dependencies.append(product_dependency)
            links.append(add(name+'-link','PBXBuildFile',productRef=product_dependency))
    phases=[add(platform+'sources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=source_builds,runOnlyForDeploymentPostprocessing='0'),add(platform+'frameworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=links,runOnlyForDeploymentPostprocessing='0'),add(platform+'resources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=([add(platform+'webbuild','PBXBuildFile',fileRef=web)] if platform == 'Mac' else [add('iOSFontsBuild','PBXBuildFile',fileRef=note_fonts)])+[add(platform+'assetsbuild','PBXBuildFile',fileRef=assets)],runOnlyForDeploymentPostprocessing='0')]
    target=add('target'+platform,'PBXNativeTarget',name='MemoCard'+platform,productName='MemoCard',productType='com.apple.product-type.application',productReference=product,buildConfigurationList=configs(platform,platform),buildPhases=phases,buildRules=[],dependencies=[],packageProductDependencies=dependencies); targets.append(target)
service_product=add('Serviceproduct','PBXFileReference',explicitFileType='wrapper.application',path='MemoCardService.app',sourceTree='BUILT_PRODUCTS_DIR'); product_refs.append(service_product)
service_builds=[add('Service'+n,'PBXBuildFile',fileRef=r) for n,r in zip(service_names,service_refs)]
service_builds += [add('ServiceShared'+n,'PBXBuildFile',fileRef=source_refs[source_names.index(n)]) for n in ['LocalReadServer.swift','MCPAuthorization.swift']]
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
test_proxy=add('iOSUITestProxy','PBXContainerItemProxy',containerPortal=ident('project'),proxyType='1',remoteGlobalIDString=targets[1],remoteInfo='MemoCardiOS')
test_dependency=add('iOSUITestDependency','PBXTargetDependency',target=targets[1],targetProxy=test_proxy)
test_phases=[add('iOSUITestSources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=[add('iOSUITestBuild','PBXBuildFile',fileRef=test_source)],runOnlyForDeploymentPostprocessing='0'),add('iOSUITestFrameworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=[],runOnlyForDeploymentPostprocessing='0')]
test_target=add('targetiOSUITests','PBXNativeTarget',name='MemoCardiOSUITests',productName='MemoCardiOSUITests',productType='com.apple.product-type.bundle.ui-testing',productReference=test_product,buildConfigurationList=test_configs,buildPhases=test_phases,buildRules=[],dependencies=[test_dependency]); targets.append(test_target)
products=add('Products','PBXGroup',name='Products',sourceTree='<group>',children=product_refs)
main=add('Main','PBXGroup',sourceTree='<group>',children=[sources,service_sources,service_names_resource,test_group,web,assets,note_fonts,products])
project=add('project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastUpgradeCheck':'2710'},buildConfigurationList=configs('project'),compatibilityVersion='Xcode 14.0',developmentRegion='zh-Hans',hasScannedForEncodings='0',knownRegions=['zh-Hans','en','Base'],mainGroup=main,productRefGroup=products,projectDirPath='',projectRoot='',targets=targets,packageReferences=[package,local_service_package,*editor_packages.values()])
def serialize(v,level=0):
    pad='\t'*level
    if isinstance(v,dict): return '{\n'+''.join(pad+'\t'+json.dumps(k)+' = '+serialize(x,level+1)+';\n' for k,x in v.items())+pad+'}'
    if isinstance(v,list): return '(\n'+''.join(pad+'\t'+serialize(x,level+1)+',\n' for x in v)+pad+')'
    return json.dumps(v)
project_dir=root/'apps/apple/MemoCard.xcodeproj'; project_dir.mkdir(parents=True,exist_ok=True)
(project_dir/'project.pbxproj').write_text('// !$*UTF8*$!\n'+serialize({'archiveVersion':'1','classes':{},'objectVersion':'56','objects':objects,'rootObject':project})+'\n')
scheme_dir=project_dir/'xcshareddata/xcschemes'; scheme_dir.mkdir(parents=True,exist_ok=True)
for platform,target in zip(['Mac','iOS','Service'],targets):
    name='MemoCard'+platform
    product_name='MemoCardService.app' if platform == 'Service' else 'MemoCard.app'
    ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product_name}" BlueprintName="{name}" ReferencedContainer="container:MemoCard.xcodeproj"/>'
    test_ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_target}" BuildableName="MemoCardiOSUITests.xctest" BlueprintName="MemoCardiOSUITests" ReferencedContainer="container:MemoCard.xcodeproj"/>'
    test_action=f'<TestAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{test_ref}</TestableReference></Testables></TestAction>' if platform == 'iOS' else ''
    (scheme_dir/(name+'.xcscheme')).write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction>{test_action}<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>
''')
print('Generated MemoCardMac, MemoCardiOS and MemoCardService targets.')
