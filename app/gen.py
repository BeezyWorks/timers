#!/usr/bin/env python3
"""Writes Timers.xcodeproj. Folders are synchronized, so new Swift files need no change here."""
import hashlib, pathlib
def u(s): return hashlib.md5(s.encode()).hexdigest()[:24].upper()
T=[("Timers","Timers","com.apple.product-type.application","app","com.beezyworks.timers","Config/Info.plist"),
   ("TimerActivity","TimerActivity","com.apple.product-type.app-extension","appex","com.beezyworks.timers.activity","Config/Activity-Info.plist"),
   ("PushService","PushService","com.apple.product-type.app-extension","appex","com.beezyworks.timers.push","Config/Push-Info.plist"),
   ("Watch","Watch","com.apple.product-type.application","app","com.beezyworks.timers.watchkitapp","Config/Watch-Info.plist"),
   ("WatchWidget","WatchWidget","com.apple.product-type.app-extension","appex","com.beezyworks.timers.watchkitapp.widget","Config/Activity-Info.plist"),
   ("Clip","Clip","com.apple.product-type.application.on-demand-install-capable","app","com.beezyworks.timers.Clip","Config/Clip-Info.plist")]
# What each app carries inside it, and the shared folders each target compiles.
INSIDE={"Timers":["TimerActivity","PushService","Watch","Clip"],"Watch":["WatchWidget"]}
FOLDERS={"Timers":["Shared","WatchShared","Guest"],"Clip":["Guest"],"Watch":["WatchShared"],"WatchWidget":["WatchShared"]}
o=[]
def add(i,body): o.append(f"\t\t{u(i)} = {{{body}}};")
def lst(xs): return "("+"".join(f"{u(x)}, " for x in xs)+")"
for f in ("Timers","Shared","TimerActivity","PushService","WatchShared","Watch","WatchWidget","Guest","Clip"):
    add("g"+f,f'isa = PBXFileSystemSynchronizedRootGroup; path = {f}; sourceTree = "<group>";')
for n,d,pt,ext,b,pl in T:
    kind="wrapper.application" if ext=="app" else '"wrapper.app-extension"'
    add("p"+n,f'isa = PBXFileReference; explicitFileType = {kind}; includeInIndex = 0; path = {n}.{ext}; sourceTree = BUILT_PRODUCTS_DIR;')
    for ph in ("Sources","Frameworks","Resources"):
        add(ph+n,f'isa = PBX{ph}BuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
    app=ext=="app"; watch=n.startswith("Watch")
    if n!="Timers":
        add("bf"+n,f'isa = PBXBuildFile; fileRef = {u("p"+n)}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }};')
        add("cp"+n,f'isa = PBXContainerItemProxy; containerPortal = {u("proj")}; proxyType = 1; remoteGlobalIDString = {u("t"+n)}; remoteInfo = {n};')
        add("dep"+n,f'isa = PBXTargetDependency; target = {u("t"+n)}; targetProxy = {u("cp"+n)};')
    inside=INSIDE.get(n,[]); exts=[e for e in inside if e not in ("Watch","Clip")]
    phases=[x+n for x in("Sources","Frameworks","Resources")]
    if exts:
        phases.append("embed"+n)
        add("embed"+n,f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = {lst(["bf"+e for e in exts])}; name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0;')
    if "Watch" in inside:
        phases.append("embedWatch"+n)
        add("embedWatch"+n,f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = "$(CONTENTS_FOLDER_PATH)/Watch"; dstSubfolderSpec = 16; files = {lst(["bfWatch"])}; name = "Embed Watch Content"; runOnlyForDeploymentPostprocessing = 0;')
    if "Clip" in inside:
        phases.append("embedClip"+n)
        add("embedClip"+n,f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = "$(CONTENTS_FOLDER_PATH)/AppClips"; dstSubfolderSpec = 16; files = {lst(["bfClip"])}; name = "Embed App Clips"; runOnlyForDeploymentPostprocessing = 0;')
    add("t"+n,f'isa = PBXNativeTarget; buildConfigurationList = {u("cl"+n)}; buildPhases = {lst(phases)}; buildRules = (); dependencies = {lst(["dep"+e for e in inside])}; fileSystemSynchronizedGroups = {lst(["g"+d]+["g"+f for f in FOLDERS.get(n,["Shared"])])}; name = {n}; productName = {n}; productReference = {u("p"+n)}; productType = "{pt}";')
    s={"PRODUCT_BUNDLE_IDENTIFIER":b,"PRODUCT_NAME":n,"INFOPLIST_FILE":pl,"GENERATE_INFOPLIST_FILE":"YES","INFOPLIST_KEY_CFBundleDisplayName":"All the Timers"}
    # The App Store refuses the bundle name "Timers" (taken), so only the files keep it.
    if app: s|={"PRODUCT_NAME":"All the Timers","PRODUCT_MODULE_NAME":n,"WRAPPER_NAME":n+".app","EXECUTABLE_NAME":n}
    if watch: s|={"SDKROOT":"watchos","SUPPORTED_PLATFORMS":"watchos watchsimulator","WATCHOS_DEPLOYMENT_TARGET":"26.0","TARGETED_DEVICE_FAMILY":"4","SKIP_INSTALL":"YES","CODE_SIGN_ENTITLEMENTS":"Config/Extension.entitlements" if app else "Config/WatchWidget.entitlements","LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"}|({"ASSETCATALOG_COMPILER_APPICON_NAME":"AppIcon","PRODUCT_MODULE_NAME":"TimersWatch"} if app else {})
    elif app: s|={"CODE_SIGN_ENTITLEMENTS":"Config/Clip.entitlements" if n=="Clip" else "Config/Timers.entitlements","SWIFT_ACTIVE_COMPILATION_CONDITIONS":"$(inherited) CLIP" if n=="Clip" else "$(inherited) APP","ASSETCATALOG_COMPILER_APPICON_NAME":"AppIcon","INFOPLIST_KEY_UILaunchScreen_Generation":"YES","INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone":"UIInterfaceOrientationPortrait","INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight","LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/Frameworks"}
    if n=="Clip": s|={"SKIP_INSTALL":"YES"}
    if not app and not watch: s|={"SKIP_INSTALL":"YES","CODE_SIGN_ENTITLEMENTS":"Config/Extension.entitlements","LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"}
    for c in("Debug","Release"):
        add(c+n,f'isa = XCBuildConfiguration; buildSettings = {{{"".join(f"{k} = {chr(34)}{v}{chr(34)}; " for k,v in s.items())}}}; name = {c};')
    add("cl"+n,f'isa = XCConfigurationList; buildConfigurations = {lst(["Debug"+n,"Release"+n])}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
base={"SDKROOT":"iphoneos","IPHONEOS_DEPLOYMENT_TARGET":"26.1","SWIFT_VERSION":"6.0","TARGETED_DEVICE_FAMILY":"1,2","DEVELOPMENT_TEAM":"AB366ZP245","CODE_SIGN_STYLE":"Automatic","MARKETING_VERSION":"0.1","CURRENT_PROJECT_VERSION":"1","CLANG_ENABLE_MODULES":"YES","ENABLE_USER_SCRIPT_SANDBOXING":"YES"}
for c in("Debug","Release"):
    s=base|({"ONLY_ACTIVE_ARCH":"YES","SWIFT_OPTIMIZATION_LEVEL":"-Onone","ENABLE_TESTABILITY":"YES","SWIFT_ACTIVE_COMPILATION_CONDITIONS":"DEBUG","DEBUG_INFORMATION_FORMAT":"dwarf"} if c=="Debug" else {"SWIFT_COMPILATION_MODE":"wholemodule","DEBUG_INFORMATION_FORMAT":"dwarf-with-dsym"})
    add("P"+c,f'isa = XCBuildConfiguration; buildSettings = {{{"".join(f"{k} = {chr(34)}{v}{chr(34)}; " for k,v in s.items())}}}; name = {c};')
add("Pcl",f'isa = XCConfigurationList; buildConfigurations = {lst(["PDebug","PRelease"])}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
add("prods",f'isa = PBXGroup; children = {lst(["p"+t[0] for t in T])}; name = Products; sourceTree = "<group>";')
add("main",f'isa = PBXGroup; children = {lst(["gTimers","gShared","gTimerActivity","gPushService","gWatchShared","gWatch","gWatchWidget","gGuest","gClip","prods"])}; sourceTree = "<group>";')
add("proj",f'isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2700; }}; buildConfigurationList = {u("Pcl")}; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = {u("main")}; preferredProjectObjectVersion = 77; productRefGroup = {u("prods")}; projectDirPath = ""; projectRoot = ""; targets = {lst(["t"+t[0] for t in T])};')
p=pathlib.Path(__file__).parent/"Timers.xcodeproj/project.pbxproj"
p.write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 77;\n\tobjects = {\n"+"\n".join(o)+f"\n\t}};\n\trootObject = {u('proj')};\n}}\n")
