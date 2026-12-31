#!/usr/bin/env python3
"""Deterministic stdlib-only project generator, format v1. Run from any directory.
The checked-in project is ready to use; only rerun after adding/removing source files.
"""
from pathlib import Path
import hashlib, json, sys
ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'Asakai.xcodeproj'
objects = {}
def ident(key): return hashlib.sha256(('asakai-pbx-v1:'+key).encode()).hexdigest()[:24].upper()
def ref(key): return ident(key)
def add(key, **fields):
    oid = ident(key)
    assert oid not in objects, key
    objects[oid] = fields
    return oid

def fmt(value, depth=0):
    pad = '\t' * depth
    if isinstance(value, dict):
        return '{\n' + ''.join(pad+'\t'+fmt(k)+' = '+fmt(v,depth+1)+';\n' for k,v in value.items())+pad+'}'
    if isinstance(value, list):
        return '(\n'+''.join(pad+'\t'+fmt(v,depth+1)+',\n' for v in value)+pad+')'
    return json.dumps(str(value),ensure_ascii=False) if not (isinstance(value,str) and value.isalnum() and value.isascii()) else value

def file(key,path,kind,tree='<group>'):
    return add(key, isa='PBXFileReference', lastKnownFileType=kind, path=path, sourceTree=tree)

def build(key,f): return add(key,isa='PBXBuildFile',fileRef=f)
def group(key,path,children): return add(key,isa='PBXGroup',children=children,path=path,sourceTree='<group>')
def phase(key,kind,files): return add(key,isa=kind,buildActionMask='2147483647',files=files,runOnlyForDeploymentPostprocessing='0')
app_files=[]; test_files=[]; groups=[]
for folder in ('Core','App','Tests'):
    refs=[]
    # WindowsPath sorts case-insensitively, unlike PosixPath on the macOS runner.
    for p in sorted((ROOT/folder).glob('*.swift'), key=lambda path: path.name):
        k=f'{folder}/{p.name}'; f=file(k,p.name,'sourcecode.swift'); refs.append(f)
        (test_files if folder=='Tests' else app_files).append(build('build:'+k,f))
    groups.append(group('group:'+folder,folder,refs))
config=file('base','Base.xcconfig','text.xcconfig'); info=file('info','Info.plist','text.plist.xml')
groups.append(group('group:Config','Config',[config,info]))
app_product=add('app-product',isa='PBXFileReference',explicitFileType='wrapper.application',includeInIndex='0',path='Asakai.app',sourceTree='BUILT_PRODUCTS_DIR')
test_product=add('test-product',isa='PBXFileReference',explicitFileType='wrapper.cfbundle',includeInIndex='0',path='AsakaiTests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
products=add('products',isa='PBXGroup',children=[app_product,test_product],name='Products',sourceTree='<group>')
main=add('main',isa='PBXGroup',children=groups+[products],sourceTree='<group>')

def configs(key,settings,base=None):
    ids=[]
    for name in ('Debug','Release'):
        data=dict(isa='XCBuildConfiguration',buildSettings=settings(name),name=name)
        if base: data['baseConfigurationReference']=base
        ids.append(add(f'{key}:{name}',**data))
    return add(key,isa='XCConfigurationList',buildConfigurations=ids,defaultConfigurationIsVisible='0',defaultConfigurationName='Release')
project_config=configs('project-config',lambda name: {
    'CLANG_ENABLE_MODULES':'YES', 'CLANG_ENABLE_OBJC_ARC':'YES',
    'ENABLE_TESTABILITY':'YES' if name=='Debug' else 'NO',
    'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if name=='Debug' else '-O',
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG' if name=='Debug' else '$(inherited)',
    'DEBUG_INFORMATION_FORMAT':'dwarf' if name=='Debug' else 'dwarf-with-dsym',
    'ONLY_ACTIVE_ARCH':'YES' if name=='Debug' else 'NO',
    'GCC_C_LANGUAGE_STANDARD':'gnu17', 'COPY_PHASE_STRIP':'NO',
},config)
app_config=configs('app-config',lambda name: {
    'PRODUCT_NAME':'Asakai','PRODUCT_BUNDLE_IDENTIFIER':'$(ASAKAI_BUNDLE_ID)',
    'INFOPLIST_FILE':'Config/Info.plist','GENERATE_INFOPLIST_FILE':'NO',
    'LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks'],
    'SKIP_INSTALL':'NO','ENABLE_PREVIEWS':'YES',
})
test_config=configs('test-config',lambda name:{
    'PRODUCT_NAME':'AsakaiTests','PRODUCT_BUNDLE_IDENTIFIER':'$(ASAKAI_BUNDLE_ID).tests',
    'GENERATE_INFOPLIST_FILE':'YES','TEST_HOST':'$(BUILT_PRODUCTS_DIR)/Asakai.app/Asakai',
    'BUNDLE_LOADER':'$(TEST_HOST)','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks','@loader_path/Frameworks'],
    'SKIP_INSTALL':'YES',
})
app_phases=[phase('app-sources','PBXSourcesBuildPhase',app_files),phase('app-frameworks','PBXFrameworksBuildPhase',[]),phase('app-resources','PBXResourcesBuildPhase',[])]
test_phases=[phase('test-sources','PBXSourcesBuildPhase',test_files),phase('test-frameworks','PBXFrameworksBuildPhase',[]),phase('test-resources','PBXResourcesBuildPhase',[])]
app=add('app-target',isa='PBXNativeTarget',buildConfigurationList=app_config,buildPhases=app_phases,buildRules=[],dependencies=[],name='Asakai',productName='Asakai',productReference=app_product,productType='com.apple.product-type.application')
proxy=add('proxy',isa='PBXContainerItemProxy',containerPortal=ref('project'),proxyType='1',remoteGlobalIDString=app,remoteInfo='Asakai')
dep=add('dependency',isa='PBXTargetDependency',target=app,targetProxy=proxy)
test=add('test-target',isa='PBXNativeTarget',buildConfigurationList=test_config,buildPhases=test_phases,buildRules=[],dependencies=[dep],name='AsakaiTests',productName='AsakaiTests',productReference=test_product,productType='com.apple.product-type.bundle.unit-test')
project=add('project',isa='PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastSwiftUpdateCheck':'2600','LastUpgradeCheck':'2600','TargetAttributes':{app:{'CreatedOnToolsVersion':'26.0'},test:{'CreatedOnToolsVersion':'26.0','TestTargetID':app}}},buildConfigurationList=project_config,compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings='0',knownRegions=['en','Base','zh-Hans'],mainGroup=main,productRefGroup=products,projectDirPath='',projectRoot='',targets=[app,test])
text='// !$*UTF8*$!\n'+fmt(dict(archiveVersion='1',classes={},objectVersion='56',objects=objects,rootObject=project))+'\n'

def buildref(target,name,product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:Asakai.xcodeproj"/>'
appref=buildref(app,'Asakai','Asakai.app'); testref=buildref(test,'AsakaiTests','AsakaiTests.xctest')
scheme=f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{appref}</BuildActionEntry>
    <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">{testref}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{testref}</TestableReference></Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="NO"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
files={PROJECT/'project.pbxproj':text,PROJECT/'xcshareddata/xcschemes/Asakai.xcscheme':scheme}
for path,content in files.items():
    if '--check' in sys.argv:
        if not path.exists() or path.read_text(encoding='utf-8')!=content: raise SystemExit(f'Out of date: {path.relative_to(ROOT)}')
    else:
        path.parent.mkdir(parents=True,exist_ok=True); path.write_text(content,encoding='utf-8',newline='\n')
print('Project and shared scheme '+('verified' if '--check' in sys.argv else 'generated'))
