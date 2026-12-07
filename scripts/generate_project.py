"""Generate the single iPhone target and its shared scheme without running Xcode."""
from pathlib import Path
from hashlib import sha256
from xml.etree import ElementTree as ET
from uuid import UUID, uuid5
from decimal import Decimal
import json
import plistlib

root = Path(__file__).resolve().parents[1]
project = root / "Kili.xcodeproj"
project.mkdir(exist_ok=True)
config = root / "Configuration"
config.mkdir(exist_ok=True)
info = {
    "CFBundleDevelopmentRegion": "en", "CFBundleDisplayName": "Kili",
    "CFBundleExecutable": "$(EXECUTABLE_NAME)", "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
    "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "$(PRODUCT_NAME)", "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": "$(MARKETING_VERSION)", "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
    "SKIncludeConsumableInAppPurchaseHistory": True,
    "LSRequiresIPhoneOS": True, "UILaunchStoryboardName": "LaunchScreen", "UIRequiredDeviceCapabilities": ["arm64"],
    "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
    "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    "NSCameraUsageDescription": "Use your camera for private video calls with friends.",
    "NSMicrophoneUsageDescription": "Let friends hear you during video calls.",
    "NSPhotoLibraryAddUsageDescription": "Save a video to your library when its creator allows downloads.",
}
(config / "Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))

# The local StoreKit catalog follows the same USD tiers as the app.
catalog_path = root / "Kili" / "Resources" / "CoinPacks.json"
packs = json.loads(catalog_path.read_text(), parse_float=Decimal)
# Keep the catalog and product UUIDs stable across app identifier changes.
catalog_id = UUID("22e36421-514f-5671-ade8-bf246d288fb9")
products = []
for pack in packs:
    name = f"{pack['coins']:,} Coins"
    products.append({
        "displayPrice": format(pack["price"], ".2f"),
        "familyShareable": False,
        "internalID": str(uuid5(catalog_id, pack["productID"])).upper(),
        "localizations": [{
            "description": f"Add {pack['coins']:,} coins to your Kili wallet.",
            "displayName": name,
            "locale": "en_US",
        }],
        "productID": pack["productID"],
        "referenceName": name,
        "type": "Consumable",
    })
fixture = {
    "identifier": str(catalog_id).upper(),
    "nonRenewingSubscriptions": [],
    "products": products,
    "settings": {"_locale": "en_US", "_storefront": "USA"},
    "subscriptionGroups": [],
    "version": {"major": 3, "minor": 0},
}
(config / "KiliCoins.storekit").write_text(json.dumps(fixture, indent=2) + "\n")

def obj(name):
    return sha256(("Kili/" + name).encode()).hexdigest()[:24].upper()

objects = {}
def add(key, value):
    objects[obj(key)] = value
    return obj(key)
def refs(*names):
    return "(" + ", ".join(obj(x) for x in names) + ")"
def configurations(prefix, base):
    for configuration in ("Debug","Release"):
        values = dict(base)
        if prefix == "project":
            values.update(SWIFT_OPTIMIZATION_LEVEL="-Onone" if configuration=="Debug" else "-O",
                          DEBUG_INFORMATION_FORMAT="dwarf" if configuration=="Debug" else "dwarf-with-dsym")
            if configuration == "Debug":
                values["ENABLE_TESTABILITY"] = "YES"
                values["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
        settings = " ".join(key+" = "+json.dumps(value)+";" for key,value in values.items())
        add(prefix+configuration, "{isa = XCBuildConfiguration; buildSettings = {"+settings+"}; name = "+configuration+";}")
    return add(prefix+"Configs","{isa = XCConfigurationList; buildConfigurations = "+refs(prefix+"Debug",prefix+"Release")+"; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}")
projconfigs = configurations("project",dict(SDKROOT="iphoneos",IPHONEOS_DEPLOYMENT_TARGET="17.0",SWIFT_VERSION="5.0",CLANG_ENABLE_MODULES="YES",CLANG_ENABLE_OBJC_ARC="YES"))
targetconfigs = configurations("target",dict(PRODUCT_NAME="Kili",PRODUCT_BUNDLE_IDENTIFIER="app.kili.social",CODE_SIGN_STYLE="Automatic",
    TARGETED_DEVICE_FAMILY="1",SUPPORTED_PLATFORMS="iphoneos iphonesimulator",SUPPORTS_MACCATALYST="NO",
    SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD="NO",SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD="NO",INFOPLIST_FILE="Configuration/Info.plist",
    GENERATE_INFOPLIST_FILE="NO",ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",MARKETING_VERSION="1.0",CURRENT_PROJECT_VERSION="1",
    LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks",ENABLE_USER_SCRIPT_SANDBOXING="YES"))
add("app","{isa = PBXFileReference; explicitFileType = wrapper.application; path = Kili.app; sourceTree = BUILT_PRODUCTS_DIR;}")
add("sources","{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;}")
add("resources","{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;}")
add("package",'{isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/stasel/WebRTC.git"; requirement = {kind = exactVersion; version = 137.0.0;};}')
add("dependency","{isa = XCSwiftPackageProductDependency; package = "+obj("package")+"; productName = WebRTC;}")
add("framework","{isa = PBXBuildFile; productRef = "+obj("dependency")+";}")
add("frameworks","{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = "+refs("framework")+"; runOnlyForDeploymentPostprocessing = 0;}")
add("code",'{isa = PBXFileSystemSynchronizedRootGroup; path = Kili; sourceTree = "<group>";}')
add("plist",'{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Configuration/Info.plist; sourceTree = "<group>";}')
add("storekit",'{isa = PBXFileReference; lastKnownFileType = text; path = Configuration/KiliCoins.storekit; sourceTree = "<group>";}')
add("products",'{isa = PBXGroup; children = '+refs("app")+'; name = Products; sourceTree = "<group>";}')
add("group",'{isa = PBXGroup; children = '+refs("code","plist","storekit","products")+'; sourceTree = "<group>";}')
add("target","{isa = PBXNativeTarget; buildConfigurationList = "+targetconfigs+"; buildPhases = "+refs("sources","frameworks","resources")+
    "; buildRules = (); dependencies = (); fileSystemSynchronizedGroups = "+refs("code")+"; name = Kili; packageProductDependencies = "+refs("dependency")+
    '; productName = Kili; productReference = '+obj("app")+'; productType = "com.apple.product-type.application";}')
add("project","{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 1620; TargetAttributes = {"+obj("target")+
    ' = {CreatedOnToolsVersion = 16.2; SystemCapabilities = {com.apple.InAppPurchase = {enabled = 1;};};};};}; buildConfigurationList = '+projconfigs+
    '; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base); mainGroup = '+obj("group")+"; packageReferences = "+refs("package")+
    '; preferredProjectObjectVersion = 77; productRefGroup = '+obj("products")+'; projectDirPath = ""; projectRoot = ""; targets = '+refs("target")+";}")
(project/"project.pbxproj").write_text("// !$*UTF8*$!\n{\n archiveVersion = 1;\n classes = {};\n objectVersion = 77;\n objects = {\n"+
    "\n".join("  "+key+" = "+value+";" for key,value in objects.items())+"\n };\n rootObject = "+obj("project")+";\n}\n")
scheme = ET.Element("Scheme",LastUpgradeVersion="1620",version="1.7")
build = ET.SubElement(scheme,"BuildAction",parallelizeBuildables="YES",buildImplicitDependencies="YES")
entry = ET.SubElement(ET.SubElement(build,"BuildActionEntries"),"BuildActionEntry",**{"buildFor"+x:"YES" for x in ["Testing","Running","Profiling","Archiving","Analyzing"]})
def reference(parent):
    ET.SubElement(parent,"BuildableReference",BuildableIdentifier="primary",BlueprintIdentifier=obj("target"),BuildableName="Kili.app",BlueprintName="Kili",ReferencedContainer="container:Kili.xcodeproj")
reference(entry)
ET.SubElement(scheme,"TestAction",buildConfiguration="Debug",shouldUseLaunchSchemeArgsEnv="YES")
for tag,configuration in [("LaunchAction","Debug"),("ProfileAction","Release")]:
    act = ET.SubElement(scheme,tag,buildConfiguration=configuration,useCustomWorkingDirectory="NO")
    if tag=="LaunchAction":
        act.set("selectedDebuggerIdentifier","Xcode.DebuggerFoundation.Debugger.LLDB")
        act.set("selectedLauncherIdentifier","Xcode.DebuggerFoundation.Launcher.LLDB")
    reference(ET.SubElement(act,"BuildableProductRunnable",runnableDebuggingMode="0"))
    if tag == "LaunchAction":
        ET.SubElement(act, "StoreKitConfigurationFileReference", identifier="../../Configuration/KiliCoins.storekit")
        variables = ET.SubElement(act, "EnvironmentVariables")
        ET.SubElement(variables, "EnvironmentVariable", key="KILI_XCODE_STORE", value="1", isEnabled="YES")
ET.SubElement(scheme,"AnalyzeAction",buildConfiguration="Debug")
ET.SubElement(scheme,"ArchiveAction",buildConfiguration="Release",revealArchiveInOrganizer="YES")
scheme_dir=project/"xcshareddata/xcschemes"
scheme_dir.mkdir(parents=True,exist_ok=True)
ET.indent(scheme)
ET.ElementTree(scheme).write(scheme_dir/"Kili.xcscheme",encoding="UTF-8",xml_declaration=True)
workspace=project/"project.xcworkspace"
swiftpm=workspace/"xcshareddata/swiftpm"
swiftpm.mkdir(parents=True,exist_ok=True)
(workspace/"contents.xcworkspacedata").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<Workspace version="1.0"><FileRef location="self:"/></Workspace>\n')
lock={"pins":[{"identity":"webrtc","kind":"remoteSourceControl","location":"https://github.com/stasel/WebRTC.git","state":{"revision":"b85669f32ffb3f48ce3a8f18ad828c6f559a8a0c","version":"137.0.0"}}],"version":2}
(swiftpm/"Package.resolved").write_text(json.dumps(lock,indent=2)+"\n")

