#addin nuget:?package=Cake.FileHelpers&version=5.0.0
#addin nuget:?package=SharpZipLib&version=1.4.2
#addin nuget:?package=Cake.Compression&version=0.3.0
#addin nuget:?package=Cake.Json&version=7.0.1
#addin nuget:?package=Newtonsoft.Json&version=13.0.3

const string DOORSTOP_VER = "4.5.0";
const string DOORSTOP_WIN_FLAVOR = "verbose";
const string FOA_LOADER_PACKAGE = "FoA Mono Loader";
const string FOA_UNIVERSAL_LOADER_PACKAGE = "FoA Universal Loader";
const string FOA_LOADER_VERSION = "1.13.1";
const string FOA_UNIVERSAL_LOADER_DISTRIBUTION = "win_x64_universal";
const string BEPINEX6_IL2CPP_VERSION = "6.0.0-be.785+6abdba4";
const string BEPINEX6_IL2CPP_TAG = "bepinex_be/785";
const string BEPINEX6_IL2CPP_COMMIT = "6abdba4";
const string BEPINEX6_IL2CPP_ASSET_NAME = "BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.785+6abdba4.zip";
const string BEPINEX6_IL2CPP_SHA256 = "2a7cbf74d26abe4765c3e662db1721b923bac39849ebfef2ca5dc7de7e2d9b7f";
const string BEPINEX6_IL2CPP_URL = "https://builds.bepinex.dev/projects/bepinex_be/785/BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.785%2B6abdba4.zip";

var target = Argument("target", "Build");
var isBleedingEdge = Argument("bleeding_edge", false);
var buildId = Argument("build_id", 0);
var lastBuildCommit = Argument("last_build_commit", "");

var buildVersion = "";
var currentCommit = RunGit("rev-parse HEAD");
var currentCommitShort = RunGit("log -n 1 --pretty=\"format:%h\"").Trim();
var currentBranch = RunGit("rev-parse --abbrev-ref HEAD");
var latestTag = RunGit("describe --tags --abbrev=0");

string RunGit(string command, string separator = "") 
{
    using(var process = StartAndReturnProcess("git", new ProcessSettings { Arguments = command, RedirectStandardOutput = true })) 
    {
        process.WaitForExit();
        return string.Join(separator, process.GetStandardOutput());
    }
}

string Sha256File(string fullPath)
{
    using(var stream = System.IO.File.OpenRead(fullPath))
    using(var sha = System.Security.Cryptography.SHA256.Create())
    {
        return "sha256:" + BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }
}

string RelativeManifestPath(string root, string fullPath)
{
    return fullPath.Substring(root.Length).TrimStart(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar).Replace('\\', '/');
}

Dictionary<string, object>[] GetManifestFileRows(string root, string manifestPath)
{
    return System.IO.Directory.GetFiles(root, "*", System.IO.SearchOption.AllDirectories)
        .Where(path => !string.Equals(path, manifestPath, StringComparison.OrdinalIgnoreCase))
        .OrderBy(path => RelativeManifestPath(root, path), StringComparer.OrdinalIgnoreCase)
        .Select(path => new Dictionary<string, object>
        {
            ["path"] = RelativeManifestPath(root, path),
            ["sha256"] = Sha256File(path)
        })
        .ToArray();
}

Dictionary<string, object>[] GetManifestDirectoryRows(string root)
{
    return System.IO.Directory.GetDirectories(root, "*", System.IO.SearchOption.AllDirectories)
        .OrderBy(path => RelativeManifestPath(root, path), StringComparer.OrdinalIgnoreCase)
        .Select(path => new Dictionary<string, object>
        {
            ["path"] = RelativeManifestPath(root, path)
        })
        .ToArray();
}

void CopyDirectoryContents(string sourceRoot, string destinationRoot)
{
    if(!System.IO.Directory.Exists(sourceRoot))
        throw new Exception($"Source directory does not exist: {sourceRoot}");

    sourceRoot = sourceRoot.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar);
    destinationRoot = destinationRoot.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar);
    System.IO.Directory.CreateDirectory(destinationRoot);

    foreach(var directory in System.IO.Directory.GetDirectories(sourceRoot, "*", System.IO.SearchOption.AllDirectories))
    {
        var relativePath = RelativeManifestPath(sourceRoot, directory).Replace('/', System.IO.Path.DirectorySeparatorChar);
        System.IO.Directory.CreateDirectory(System.IO.Path.Combine(destinationRoot, relativePath));
    }

    foreach(var file in System.IO.Directory.GetFiles(sourceRoot, "*", System.IO.SearchOption.AllDirectories))
    {
        var relativePath = RelativeManifestPath(sourceRoot, file).Replace('/', System.IO.Path.DirectorySeparatorChar);
        var destinationPath = System.IO.Path.Combine(destinationRoot, relativePath);
        var destinationDirectory = System.IO.Path.GetDirectoryName(destinationPath);
        if(!string.IsNullOrEmpty(destinationDirectory))
            System.IO.Directory.CreateDirectory(destinationDirectory);

        System.IO.File.Copy(file, destinationPath, true);
        RemoveZoneIdentifier(destinationPath);
    }
}

void RemoveZoneIdentifier(string fullPath)
{
    if(!IsRunningOnWindows())
        return;

    var zonePath = fullPath + ":Zone.Identifier";
    try
    {
        if(System.IO.File.Exists(zonePath))
            System.IO.File.Delete(zonePath);
    }
    catch(Exception ex)
    {
        Warning($"Could not remove Zone.Identifier from {fullPath}: {ex.Message}");
    }
}

void WriteFoaLoaderManifest(DirectoryPath distArchDir, string os, string arch)
{
    var root = MakeAbsolute(distArchDir).FullPath.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar);
    var manifestPath = System.IO.Path.Combine(root, "FoALoader.manifest.json");
    var files = GetManifestFileRows(root, manifestPath);
    var directories = GetManifestDirectoryRows(root);

    System.IO.File.WriteAllText(manifestPath,
        SerializeJsonPretty(new Dictionary<string, object>
        {
            ["schemaVersion"] = "foa-loader-manifest-v1",
            ["package"] = FOA_LOADER_PACKAGE,
            ["version"] = FOA_LOADER_VERSION,
            ["targetGame"] = "Tainted Grail: The Fall of Avalon",
            ["targetRuntime"] = "Windows x64 Unity Mono",
            ["distribution"] = $"{os}_{arch}",
            ["sourceCommit"] = currentCommit,
            ["components"] = new Dictionary<string, object>
            {
                ["BepInEx"] = buildVersion,
                ["UnityDoorstop"] = DOORSTOP_VER,
                ["UnityDoorstopWindowsFlavor"] = DOORSTOP_WIN_FLAVOR,
                ["redirectOutputLog"] = true,
                ["ignoreDisableSwitch"] = true,
                ["monoDllSearchPathOverride"] = "BepInEx\\core",
                ["organizedLogRoot"] = "FoALoader\\logs",
                ["installerLog"] = "FoALoader\\logs\\installer\\FoALoader.installer.log",
                ["reportRoot"] = "FoALoader\\reports",
                ["pluginInventoryReportRoot"] = "FoALoader\\reports\\plugin-inventory",
                ["logDiagnosticsReportRoot"] = "FoALoader\\reports\\log-diagnostics",
                ["diagnosticsReportRoot"] = "FoALoader\\reports\\diagnostics",
                ["diagnosticsSummary"] = "FoALoaderDiagnostics_latest.txt",
                ["diagnosticsSummaryPath"] = "FoALoader\\reports\\diagnostics\\FoALoaderDiagnostics_latest.txt",
                ["supportBundleRoot"] = "FoALoader\\support-bundles",
                ["supportBundleReportCollection"] = true,
                ["desktopReportViewer"] = "health dashboard, full-size report pages, command output, diagnostics summary, plugin inventory, duplicate resolver, quarantine manager, log diagnostics, package health",
                ["desktopEmbeddedReportStrip"] = false,
                ["desktopReportPageLauncher"] = true,
                ["desktopReportPageNavigationRegressionGate"] = true,
                ["desktopLatestGateEvidenceShortcut"] = true,
                ["desktopHealthDashboard"] = "loader, package, plugins, logs",
                ["desktopCopySupportBundlePath"] = true,
                ["desktopScreenshotRegressionGate"] = true,
                ["desktopToolPackaging"] = "framework-dependent-multi-file",
                ["desktopToolRuntime"] = "Microsoft.WindowsDesktop.App 8",
                ["scannerFriendlyPackaging"] = true,
                ["scriptExecutionModel"] = "plain-text-files-verified-against-embedded-sha256-allowlist",
                ["selfExtractingDesktopBundle"] = false,
                ["desktopPaintCrashRegressionGate"] = true,
                ["desktopToolSigningState"] = "unsigned-dev-build",
                ["signingReadiness"] = "FoALoader\\scripts\\Test-FoALoaderSigningReadiness.ps1",
                ["uploadChecklist"] = "FoALoader.upload-checklist.txt",
                ["desktopLaunchReadme"] = "README_FIRST_EXTRACT_ALL.txt",
                ["desktopCrashLog"] = "FoALoader\\logs\\tools\\FoALoader.Tools.crash.log",
                ["startupSelfRepair"] = true,
                ["reportQuarantineRoot"] = "FoALoader\\reports\\quarantine",
                ["runGameLoaderCheck"] = true,
                ["cleanDiagnosticState"] = "CleanDiagnostics",
                ["diagnosticArchiveRoot"] = "FoALoader\\archives\\diagnostics",
                ["pluginCompatibilitySummary"] = true,
                ["duplicateResolverReportRoot"] = "FoALoader\\reports\\duplicate-resolver",
                ["pluginDuplicateResolver"] = "FoALoader\\scripts\\Resolve-FoAMonoLoaderDuplicatePlugins.ps1",
                ["pluginQuarantineManager"] = "FoALoader\\scripts\\Manage-FoAMonoLoaderPluginQuarantine.ps1",
                ["pluginQuarantineManagerReportRoot"] = "FoALoader\\reports\\quarantine-manager",
                ["pluginQuarantineRoot"] = "FoALoader\\quarantine\\plugins",
                ["duplicateResolutionEvidenceExport"] = true,
                ["signingReadinessTab"] = true,
                ["toolScriptRoot"] = "FoALoader\\scripts",
                ["pluginInventory"] = "FoALoader\\scripts\\Test-FoAMonoLoaderPlugins.ps1",
                ["logDiagnostics"] = "FoALoader\\scripts\\Test-FoAMonoLoaderLogDiagnostics.ps1",
                ["logDiagnosticRules"] = true,
                ["supportBundle"] = "FoALoader\\scripts\\New-FoAMonoLoaderSupportBundle.ps1",
                ["diagnostics"] = "FoALoader\\scripts\\Invoke-FoAMonoLoaderDiagnostics.ps1",
                ["nativeDiagnostics"] = "UnityDoorstop Windows verbose proxy writes doorstop_<tick>.log",
                ["preloader"] = "BepInEx.Preloader.dll",
                ["transactionalInstaller"] = true,
                ["installedState"] = "FoALoader\\state\\FoALoader.installed-state.json",
                ["lastTransaction"] = "FoALoader\\state\\FoALoader.last-transaction.json",
                ["safeUninstall"] = true
            },
            ["failureModel"] = new [] { "FOA-001", "PKG-001", "PKG-002", "NAT-001", "NAT-002", "NAT-003", "MON-001", "MON-002", "BEP-001", "BEP-002", "BEP-003", "PLG-001", "PLG-002", "PLG-003", "FOA-LDR-01", "FOA-PLG-01", "FOA-PLG-02", "FOA-PLG-04", "FOA-PLG-05", "FOA-LOG-01", "FOA-ENV-02", "FOA-CFG-01", "UPD-001", "UPD-002" },
            ["generatedAtUtc"] = DateTime.UtcNow.ToString("o"),
            ["directories"] = directories,
            ["files"] = files
        }), System.Text.Encoding.UTF8);
}

void WriteFoaIl2CppBackendManifest(DirectoryPath backendDir)
{
    var root = MakeAbsolute(backendDir).FullPath.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar);
    var manifestPath = System.IO.Path.Combine(root, "FoALoader.manifest.json");
    var files = GetManifestFileRows(root, manifestPath);
    var directories = GetManifestDirectoryRows(root);

    System.IO.File.WriteAllText(manifestPath,
        SerializeJsonPretty(new Dictionary<string, object>
        {
            ["schemaVersion"] = "foa-loader-manifest-v1",
            ["package"] = "FoA Loader IL2CPP Backend",
            ["version"] = FOA_LOADER_VERSION,
            ["backend"] = "IL2CPP",
            ["targetGame"] = "Tainted Grail: The Fall of Avalon",
            ["targetRuntime"] = "Windows x64 Unity IL2CPP",
            ["distribution"] = "win_x64",
            ["sourceCommit"] = currentCommit,
            ["components"] = new Dictionary<string, object>
            {
                ["BepInEx"] = BEPINEX6_IL2CPP_VERSION,
                ["BepInExTag"] = BEPINEX6_IL2CPP_TAG,
                ["BepInExCommit"] = BEPINEX6_IL2CPP_COMMIT,
                ["BepInExAsset"] = BEPINEX6_IL2CPP_ASSET_NAME,
                ["BepInExAssetSha256"] = "sha256:" + BEPINEX6_IL2CPP_SHA256,
                ["BepInExAssetUrl"] = BEPINEX6_IL2CPP_URL,
                ["releaseState"] = "BLEEDING_EDGE_PINNED",
                ["pluginApi"] = "BepInEx 6 IL2CPP; BepInEx 5 Mono plugins are not compatible",
                ["preloader"] = "BepInEx.Unity.IL2CPP.dll",
                ["doorstopTarget"] = "BepInEx\\core\\BepInEx.Unity.IL2CPP.dll",
                ["coreClrPath"] = "dotnet\\coreclr.dll",
                ["corlibDir"] = "dotnet",
                ["interopGeneration"] = "BepInEx first-run IL2CPP generation from GameAssembly.dll and global-metadata.dat",
                ["runtimeDetector"] = "FoALoader\\scripts\\Invoke-FoALoaderRuntimeDetector.ps1",
                ["universalInstaller"] = "FoALoader\\scripts\\Invoke-FoAUniversalLoaderInstaller.ps1",
                ["installedState"] = "FoALoader\\state\\FoALoader.installed-state.json",
                ["lastTransaction"] = "FoALoader\\state\\FoALoader.last-transaction.json",
                ["migrationGuard"] = "Refuse Mono-to-IL2CPP or IL2CPP-to-Mono mutation until rollback evidence exists"
            },
            ["failureModel"] = new [] { "RT-001", "RT-002", "RT-003", "LDR-001", "LDR-002", "LDR-003", "LDR-004", "LDR-005", "LDR-006", "UNI-001", "UNI-002", "UNI-003", "UNI-004", "UPD-001", "UPD-002" },
            ["generatedAtUtc"] = DateTime.UtcNow.ToString("o"),
            ["directories"] = directories,
            ["files"] = files
        }), System.Text.Encoding.UTF8);
}

void WriteFoaUniversalLoaderManifest(DirectoryPath universalDir)
{
    var root = MakeAbsolute(universalDir).FullPath.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar);
    var manifestPath = System.IO.Path.Combine(root, "FoALoader.universal.manifest.json");
    var files = GetManifestFileRows(root, manifestPath);
    var directories = GetManifestDirectoryRows(root);

    System.IO.File.WriteAllText(manifestPath,
        SerializeJsonPretty(new Dictionary<string, object>
        {
            ["schemaVersion"] = "foa-universal-loader-manifest-v1",
            ["package"] = FOA_UNIVERSAL_LOADER_PACKAGE,
            ["version"] = FOA_LOADER_VERSION,
            ["targetGame"] = "Tainted Grail: The Fall of Avalon",
            ["targetRuntimes"] = new [] { "Windows x64 Unity Mono", "Windows x64 Unity IL2CPP" },
            ["distribution"] = FOA_UNIVERSAL_LOADER_DISTRIBUTION,
            ["sourceCommit"] = currentCommit,
            ["activationModel"] = "EXACTLY_ONE_BACKEND_ACTIVE",
            ["activeRootPolicy"] = "Archive root intentionally contains no winhttp.dll, no doorstop_config.ini, and no root BepInEx directory.",
            ["runtimeDetector"] = "FoALoader\\scripts\\Invoke-FoALoaderRuntimeDetector.ps1",
            ["installer"] = "FoALoader\\scripts\\Invoke-FoAUniversalLoaderInstaller.ps1",
            ["layoutValidator"] = "FoALoader\\scripts\\Test-FoAUniversalLoaderPackageLayout.ps1",
            ["components"] = new Dictionary<string, object>
            {
                ["MonoBepInEx"] = buildVersion,
                ["MonoUnityDoorstop"] = DOORSTOP_VER,
                ["MonoUnityDoorstopWindowsFlavor"] = DOORSTOP_WIN_FLAVOR,
                ["Il2CppBepInEx"] = BEPINEX6_IL2CPP_VERSION,
                ["Il2CppBepInExTag"] = BEPINEX6_IL2CPP_TAG,
                ["Il2CppBepInExCommit"] = BEPINEX6_IL2CPP_COMMIT,
                ["Il2CppBepInExAsset"] = BEPINEX6_IL2CPP_ASSET_NAME,
                ["Il2CppBepInExAssetSha256"] = "sha256:" + BEPINEX6_IL2CPP_SHA256,
                ["Il2CppBepInExAssetUrl"] = BEPINEX6_IL2CPP_URL,
                ["scriptExecutionModel"] = "plain-text-files-verified-against-embedded-sha256-allowlist",
                ["selfExtractingDesktopBundle"] = false
            },
            ["backends"] = new Dictionary<string, object>[]
            {
                new Dictionary<string, object>
                {
                    ["id"] = "mono-bepinex5",
                    ["backend"] = "Mono",
                    ["runtime"] = "Windows x64 Unity Mono",
                    ["root"] = "FoALoader\\backends\\mono-bepinex5",
                    ["manifest"] = "FoALoader\\backends\\mono-bepinex5\\FoALoader.manifest.json",
                    ["doorstopTarget"] = "BepInEx\\core\\BepInEx.Preloader.dll",
                    ["status"] = "STABLE_EXISTING_LANE"
                },
                new Dictionary<string, object>
                {
                    ["id"] = "il2cpp-bepinex6",
                    ["backend"] = "IL2CPP",
                    ["runtime"] = "Windows x64 Unity IL2CPP",
                    ["root"] = "FoALoader\\backends\\il2cpp-bepinex6",
                    ["manifest"] = "FoALoader\\backends\\il2cpp-bepinex6\\FoALoader.manifest.json",
                    ["doorstopTarget"] = "BepInEx\\core\\BepInEx.Unity.IL2CPP.dll",
                    ["status"] = "STATIC_PAYLOAD_LANE_NOT_RUNTIME_RELEASE_READY"
                }
            },
            ["stateMachine"] = new Dictionary<string, object>
            {
                ["safeCleanStates"] = new [] { "NO_LOADER" },
                ["alreadyActiveStates"] = new [] { "FOA_LOADER_MONO", "FOA_LOADER_IL2CPP" },
                ["refusedStates"] = new [] { "CUSTOM_BEPINEX", "PARTIAL_OR_CORRUPT", "MIXED_BACKENDS", "UNKNOWN_LOADER" },
                ["migrationGuard"] = "Deploy never switches backends. Use Backup, ValidateBackup and confirmed Migrate; Rollback restores the persisted backup."
            },
            ["ownershipModel"] = new [] { "COMMON_OWNED", "MONO_OWNED", "IL2CPP_OWNED", "GENERATED_OWNED", "ADOPTED_LEGACY_OWNED", "PRESERVED_USER_PATH", "FOREIGN_OBSERVED", "UNKNOWN_OBSERVED", "MIXED_CONFIGURABLE_PATH" },
            ["evidence"] = new Dictionary<string, object>
            {
                ["foaIl2CppRuntimeFingerprint"] = "FoALoader\\docs\\evidence\\foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json",
                ["bepInEx6PayloadLayout"] = "FoALoader\\docs\\evidence\\bepinex6-il2cpp-be785-payload-layout-and-runtime-2026-08-30.json",
                ["dualBackendPlan"] = "FoALoader\\docs\\FOA_DUAL_BACKEND_LOADER_PLAN.md",
                ["il2CppSelection"] = "FoALoader\\docs\\FOA_IL2CPP_RUNTIME_AND_BEPINEX6_SELECTION.md"
            },
            ["limits"] = new [] {
                "This package lays out both backend payloads but activates none from the archive root.",
                "Mono/BepInEx5 remains the stable v5 plugin API lane.",
                "IL2CPP/BepInEx6 is packaged from the inspected upstream payload; FoA launch, plugin load, and interop generation still require runtime validation.",
                "Backend migration requires a verified backup and explicit confirmation; runtime and plugin compatibility require separate validation."
            },
            ["generatedAtUtc"] = DateTime.UtcNow.ToString("o"),
            ["directories"] = directories,
            ["files"] = files
        }), System.Text.Encoding.UTF8);
}

void WritePackageHashAttestation(FilePath artifactPath)
{
    var artifactFullPath = MakeAbsolute(artifactPath).FullPath;
    var artifactName = System.IO.Path.GetFileName(artifactFullPath);
    var hash = Sha256File(artifactFullPath);

    System.IO.File.WriteAllText(artifactFullPath + ".sha256",
        $"{hash}  {artifactName}\r\n",
        System.Text.Encoding.UTF8);

    System.IO.File.WriteAllText(artifactFullPath + ".attestation.json",
        SerializeJsonPretty(new Dictionary<string, object>
        {
            ["schemaVersion"] = "foa-loader-package-attestation-v1",
            ["package"] = FOA_LOADER_PACKAGE,
            ["version"] = FOA_LOADER_VERSION,
            ["artifact"] = artifactName,
            ["sha256"] = hash,
            ["targetGame"] = "Tainted Grail: The Fall of Avalon",
            ["targetRuntime"] = "Windows x64 Unity Mono",
            ["sourceCommit"] = currentCommit,
            ["components"] = new Dictionary<string, object>
            {
                ["BepInEx"] = buildVersion,
                ["UnityDoorstop"] = DOORSTOP_VER,
                ["UnityDoorstopWindowsFlavor"] = DOORSTOP_WIN_FLAVOR
            },
            ["generatedAtUtc"] = DateTime.UtcNow.ToString("o")
        }),
        System.Text.Encoding.UTF8);
}

void WriteFoaUniversalPackageHashAttestation(FilePath artifactPath)
{
    var artifactFullPath = MakeAbsolute(artifactPath).FullPath;
    var artifactName = System.IO.Path.GetFileName(artifactFullPath);
    var hash = Sha256File(artifactFullPath);

    System.IO.File.WriteAllText(artifactFullPath + ".sha256",
        $"{hash}  {artifactName}\r\n",
        System.Text.Encoding.UTF8);

    System.IO.File.WriteAllText(artifactFullPath + ".attestation.json",
        SerializeJsonPretty(new Dictionary<string, object>
        {
            ["schemaVersion"] = "foa-loader-package-attestation-v1",
            ["package"] = FOA_UNIVERSAL_LOADER_PACKAGE,
            ["version"] = FOA_LOADER_VERSION,
            ["artifact"] = artifactName,
            ["sha256"] = hash,
            ["targetGame"] = "Tainted Grail: The Fall of Avalon",
            ["targetRuntime"] = "Windows x64 Unity Mono and Windows x64 Unity IL2CPP",
            ["distribution"] = FOA_UNIVERSAL_LOADER_DISTRIBUTION,
            ["sourceCommit"] = currentCommit,
            ["activationModel"] = "EXACTLY_ONE_BACKEND_ACTIVE",
            ["components"] = new Dictionary<string, object>
            {
                ["MonoBepInEx"] = buildVersion,
                ["MonoUnityDoorstop"] = DOORSTOP_VER,
                ["MonoUnityDoorstopWindowsFlavor"] = DOORSTOP_WIN_FLAVOR,
                ["Il2CppBepInEx"] = BEPINEX6_IL2CPP_VERSION,
                ["Il2CppBepInExTag"] = BEPINEX6_IL2CPP_TAG,
                ["Il2CppBepInExCommit"] = BEPINEX6_IL2CPP_COMMIT,
                ["Il2CppBepInExAsset"] = BEPINEX6_IL2CPP_ASSET_NAME,
                ["Il2CppBepInExAssetSha256"] = "sha256:" + BEPINEX6_IL2CPP_SHA256
            },
            ["generatedAtUtc"] = DateTime.UtcNow.ToString("o")
        }),
        System.Text.Encoding.UTF8);
}

Task("Cleanup")
    .Does(() =>
{
    Information("Removing old binaries");
    CreateDirectory("./bin");
    CleanDirectory("./bin");

    Information("Cleaning up old build objects");
    CleanDirectories(GetDirectories("./**/bin/"));
    CleanDirectories(GetDirectories("./**/obj/"));
});

Task("PullDependencies")
    .Does(() =>
{
    Information("Updating git submodules");
    StartProcess("git", "submodule update --init --recursive");

    Information("Restoring NuGet packages");
    DotNetRestore("./BepInEx.sln");
});

Task("Build")
    .IsDependentOn("Cleanup")
    .IsDependentOn("PullDependencies")
    .Does(() =>
{
    var bepinExProperties = Directory("./BepInEx/Properties");

    buildVersion = FindRegexMatchGroupInFile(File("Directory.Build.props"), "<BepInExVersionPrefix>(.+?)<\\/BepInExVersionPrefix>", 1, System.Text.RegularExpressions.RegexOptions.None).Value;

    var settings = new DotNetPublishSettings
    {
        Configuration = "Release",
    };

    if(isBleedingEdge)
    {
        settings.MSBuildSettings = new DotNetMSBuildSettings().WithProperty("BepInExVersionSuffix", "be." + buildId);

        buildVersion = buildVersion + "-be." + buildId;

        CopyFile(bepinExProperties + File("AssemblyInfo.cs"), bepinExProperties + File("AssemblyInfo.cs.bak"));

        FileAppendText(bepinExProperties + File("AssemblyInfo.cs"), 
            TransformText("\n[assembly: BepInEx.BuildInfo(\"BLEEDING EDGE Build #<%buildNumber%> from <%shortCommit%> at <%branchName%>\")]\n")
                .WithToken("buildNumber", buildId)
                .WithToken("shortCommit", currentCommit)
                .WithToken("branchName", currentBranch)
                .ToString());
    }


    settings.OutputDirectory = "./bin/";
    DotNetPublish("./BepInEx.Preloader/BepInEx.Preloader.csproj", settings);

    settings.OutputDirectory = "./bin/patcher/";
    DotNetPublish("./BepInEx.Patcher/BepInEx.Patcher.csproj", settings);

    var toolSettings = new DotNetPublishSettings
    {
        Configuration = "Release",
        OutputDirectory = "./bin/foa-tools/",
        MSBuildSettings = new DotNetMSBuildSettings()
            .WithProperty("PublishSingleFile", "false")
            .WithProperty("SelfContained", "false")
            .WithProperty("RuntimeIdentifier", "win-x64")
            .WithProperty("DebugType", "none")
    };
    DotNetPublish("./FoALoader.Tools/FoALoader.Tools.csproj", toolSettings);
})
.Finally(() => 
{
    var bepinExProperties = Directory("./BepInEx/Properties");
    if(isBleedingEdge)
    {
        DeleteFile(bepinExProperties + File("AssemblyInfo.cs"));
        MoveFile(bepinExProperties + File("AssemblyInfo.cs.bak"), bepinExProperties + File("AssemblyInfo.cs"));
    }
});

Task("DownloadDoorstop")
    .Does(() =>
{
    Information("Downloading Doorstop");

    var doorstopPath = Directory("./bin/doorstop");
    var doorstopWinPath = doorstopPath + File("doorstop_win.zip");
    var doorstopLinuxPath = doorstopPath + File("doorstop_linux.zip");
    var doorstopMacPath = doorstopPath + File("doorstop_macos.zip");
    CreateDirectory(doorstopPath);

    DownloadFile($"https://github.com/NeighTools/UnityDoorstop/releases/download/v{DOORSTOP_VER}/doorstop_win_{DOORSTOP_WIN_FLAVOR}_{DOORSTOP_VER}.zip", doorstopWinPath);
    DownloadFile($"https://github.com/NeighTools/UnityDoorstop/releases/download/v{DOORSTOP_VER}/doorstop_linux_release_{DOORSTOP_VER}.zip", doorstopLinuxPath);
    DownloadFile($"https://github.com/NeighTools/UnityDoorstop/releases/download/v{DOORSTOP_VER}/doorstop_macos_release_{DOORSTOP_VER}.zip", doorstopMacPath);

    Information("Extracting Doorstop");
    ZipUncompress(doorstopWinPath, doorstopPath + Directory("win"));
    ZipUncompress(doorstopLinuxPath, doorstopPath + Directory("linux"));
    ZipUncompress(doorstopMacPath, doorstopPath + Directory("macos"));
});

Task("DownloadBepInEx6Il2Cpp")
    .Does(() =>
{
    Information("Downloading BepInEx 6 IL2CPP");

    var upstreamRoot = Directory("./bin/upstream") + Directory($"bepinex6-il2cpp-v{BEPINEX6_IL2CPP_VERSION}");
    var assetPath = upstreamRoot + File(BEPINEX6_IL2CPP_ASSET_NAME);
    var extractedPath = upstreamRoot + Directory("extracted");
    CreateDirectory(upstreamRoot);

    DownloadFile(BEPINEX6_IL2CPP_URL, assetPath);

    var assetFullPath = MakeAbsolute(assetPath).FullPath;
    var actualHash = Sha256File(assetFullPath);
    var expectedHash = "sha256:" + BEPINEX6_IL2CPP_SHA256;
    if(!string.Equals(actualHash, expectedHash, StringComparison.OrdinalIgnoreCase))
        throw new Exception($"BepInEx 6 IL2CPP asset hash mismatch. Expected {expectedHash}, got {actualHash}.");

    var extractedFullPath = MakeAbsolute(extractedPath).FullPath;
    if(System.IO.Directory.Exists(extractedFullPath))
        System.IO.Directory.Delete(extractedFullPath, true);
    CreateDirectory(extractedPath);

    ZipUncompress(assetPath, extractedPath);
});

void CopyUniversalScript(FilePath source, DirectoryPath rootScripts, DirectoryPath il2cppScripts)
{
    CopyFileToDirectory(source, rootScripts);
    CopyFileToDirectory(source, il2cppScripts);
}

void CreateFoaUniversalPackage(DirectoryPath distDir, string changelog)
{
    var universalDir = distDir + Directory(FOA_UNIVERSAL_LOADER_DISTRIBUTION);
    var universalFullPath = MakeAbsolute(universalDir).FullPath;
    if(System.IO.Directory.Exists(universalFullPath))
        System.IO.Directory.Delete(universalFullPath, true);
    CreateDirectory(universalDir);

    var monoSourceDir = distDir + Directory("win_x64");
    var monoSourceFullPath = MakeAbsolute(monoSourceDir).FullPath;
    if(!System.IO.Directory.Exists(monoSourceFullPath))
        throw new Exception("The Mono win_x64 package must be built before creating the universal FoA Loader package.");

    var il2cppSourceDir = Directory("./bin/upstream") + Directory($"bepinex6-il2cpp-v{BEPINEX6_IL2CPP_VERSION}") + Directory("extracted");
    var il2cppSourceFullPath = MakeAbsolute(il2cppSourceDir).FullPath;
    if(!System.IO.Directory.Exists(il2cppSourceFullPath))
        throw new Exception($"BepInEx 6 IL2CPP payload is missing. Run the DownloadBepInEx6Il2Cpp task for {BEPINEX6_IL2CPP_ASSET_NAME}.");

    var universalFoaDir = universalDir + Directory("FoALoader");
    var universalScriptDir = universalFoaDir + Directory("scripts");
    var universalDocsDir = universalFoaDir + Directory("docs");
    var universalEvidenceDir = universalDocsDir + Directory("evidence");
    var backendRootDir = universalFoaDir + Directory("backends");
    var monoBackendDir = backendRootDir + Directory("mono-bepinex5");
    var il2cppBackendDir = backendRootDir + Directory("il2cpp-bepinex6");
    var il2cppScriptDir = il2cppBackendDir + Directory("FoALoader") + Directory("scripts");

    CreateDirectory(universalScriptDir);
    CreateDirectory(universalDocsDir);
    CreateDirectory(universalEvidenceDir);
    CreateDirectory(backendRootDir);

    CopyDirectoryContents(monoSourceFullPath, MakeAbsolute(monoBackendDir).FullPath);
    CopyDirectoryContents(il2cppSourceFullPath, MakeAbsolute(il2cppBackendDir).FullPath);

    CreateDirectory(il2cppBackendDir + Directory("BepInEx") + Directory("plugins"));
    CreateDirectory(il2cppBackendDir + Directory("BepInEx") + Directory("config"));
    CreateDirectory(il2cppBackendDir + Directory("BepInEx") + Directory("interop"));
    CreateDirectory(il2cppScriptDir);
    FileWriteText(il2cppBackendDir + Directory("BepInEx") + Directory("plugins") + File(".foa-loader-keep"), "FoA Universal Loader keeps this directory present for IL2CPP plugin deployment.\r\n");
    FileWriteText(il2cppBackendDir + Directory("BepInEx") + Directory("config") + File(".foa-loader-keep"), "FoA Universal Loader keeps this directory present for IL2CPP configuration.\r\n");
    FileWriteText(il2cppBackendDir + Directory("BepInEx") + Directory("interop") + File(".foa-loader-keep"), "FoA Universal Loader keeps this directory present for BepInEx IL2CPP generated interop output.\r\n");

    CopyUniversalScript(File("./scripts/foa-loader/Invoke-FoALoaderRuntimeDetector.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Invoke-FoAUniversalLoaderInstaller.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Invoke-FoALoaderMigration.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/FoALoader.Vortex.cs"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Import-FoALoaderVortex.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Get-FoALoaderVortexState.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Test-FoAUniversalLoaderPackageLayout.ps1"), universalScriptDir, il2cppScriptDir);
    CopyUniversalScript(File("./scripts/foa-loader/Test-FoALoaderRuntimeDetectorFixtures.ps1"), universalScriptDir, il2cppScriptDir);

    CopyFileToDirectory(File("./docs/FOA_DUAL_BACKEND_LOADER_PLAN.md"), universalDocsDir);
    CopyFileToDirectory(File("./docs/FOA_IL2CPP_RUNTIME_AND_BEPINEX6_SELECTION.md"), universalDocsDir);
    CopyFileToDirectory(File("./docs/evidence/foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json"), universalEvidenceDir);
    CopyFileToDirectory(File("./docs/evidence/bepinex6-il2cpp-be785-payload-layout-and-runtime-2026-08-30.json"), universalEvidenceDir);

    CopyFileToDirectory(File("./bin/foa-tools/FoALoader.Tools.exe"), universalDir);
    CopyFileToDirectory(File("./scripts/foa-loader/Start-FoALoaderTools.cmd"), universalDir);
    CopyFiles("./bin/foa-tools/*.json", universalDir);
    CopyFiles("./bin/foa-tools/*.dll", universalDir);

    FileWriteText(universalDir + File("README_UNIVERSAL_LOADER.txt"),
        "FoA Universal Loader launch note\r\n\r\n" +
        "This archive contains inactive backend payload lanes for Tainted Grail: The Fall of Avalon.\r\n\r\n" +
        "Do not copy the backend folders by hand into a game root. Use FoALoader\\scripts\\Invoke-FoAUniversalLoaderInstaller.ps1 so the runtime detector can select exactly one backend and write ownership receipts.\r\n\r\n" +
        "Backend lanes:\r\n" +
        "- FoALoader\\backends\\mono-bepinex5 keeps the existing BepInEx 5 Mono loader lane.\r\n" +
        "- FoALoader\\backends\\il2cpp-bepinex6 contains the selected BepInEx 6 IL2CPP payload.\r\n\r\n" +
        "The archive root intentionally has no winhttp.dll, no doorstop_config.ini, and no root BepInEx directory. A deployment must activate only one backend in the game root.\r\n");
    FileWriteText(universalDir + File("FoALoader.universal-security-notes.txt"),
        "FoA Universal Loader security notes\r\n\r\n" +
        "The root archive is intentionally inactive. Native Doorstop files live only inside backend payload folders until a detector-backed deployment selects one backend.\r\n" +
        "The Mono backend preserves BepInEx 5.4.23.5 and UnityDoorstop 4.5.0 verbose Windows x64 behavior.\r\n" +
        "The IL2CPP backend is sourced from pinned BepInEx bleeding-edge build 785 Unity.IL2CPP win-x64, asset SHA-256 sha256:" + BEPINEX6_IL2CPP_SHA256 + ".\r\n" +
        "FoALoader.Tools uses framework-dependent multi-file packaging and does not self-extract binaries or scripts at launch.\r\n" +
        "PowerShell helpers remain readable files; before launch the desktop tool rejects unexpected or modified scripts using an SHA-256 allowlist embedded in FoALoader.Tools.dll.\r\n" +
        "The helper scripts contain no encoded-command payload, dynamic Invoke-Expression, network download, or Microsoft Defender exclusion behavior.\r\n" +
        "BepInEx 5 Mono plugins are not compatible with the BepInEx 6 IL2CPP lane.\r\n" +
        "To switch an existing FoA loader: Back Up Loader, Validate Backup, then Migrate Backend. Roll Back Loader restores the previous loader from the local backup without requiring the package.\r\n");
    FileWriteText(universalDir + File("FoALoader.universal-upload-checklist.txt"),
        "FoA Universal Loader upload checklist\r\n\r\n" +
        "1. Upload the universal zip, .sha256 sidecar, and .attestation.json together.\r\n" +
        "2. Include FoALoader.universal-security-notes.txt in the upload description or moderator note.\r\n" +
        "3. Explain that the archive root is inactive and backend native proxy files are nested under FoALoader\\backends.\r\n" +
        "4. Verify the package with FoALoader\\scripts\\Test-FoAUniversalLoaderPackageLayout.ps1.\r\n" +
        "5. Sign and timestamp FoALoader.Tools.exe and FoALoader.Tools.dll with the same trusted publisher identity before a public release when a certificate is available.\r\n" +
        "6. Scan both the zip and extracted package with current Microsoft Defender definitions.\r\n" +
        "7. Preserve the build 24246014 runtime receipt proving metadata 31.1 interop generation and FoA plugin loading; validate again after any FoA or BepInEx update.\r\n");
    FileWriteText(universalDir + File("changelog.txt"), changelog);

    WriteFoaIl2CppBackendManifest(il2cppBackendDir);
    WriteFoaUniversalLoaderManifest(universalDir);
}

Task("MakeDist")
    .IsDependentOn("Build")
    .IsDependentOn("DownloadDoorstop")
    .IsDependentOn("DownloadBepInEx6Il2Cpp")
    .Does(() =>
{
    var distDir = Directory("./bin/dist");
    var distPatcherDir = distDir + Directory("patcher");
    var doorstopPath = Directory("./bin/doorstop");

    CreateDirectory(distDir);
    CreateDirectory(distPatcherDir);

    var changelog = TransformText("<%commit_count%> commits since <%last_tag%>\r\n\r\nChangelog (excluding merges):\r\n<%commit_log%>")
                        .WithToken("commit_count", RunGit($"rev-list --count {latestTag}..HEAD"))
                        .WithToken("last_tag", latestTag)
                        .WithToken("commit_log", RunGit($"--no-pager log --no-merges --pretty=\"format:* (%h) [%an] %s\" {latestTag}..HEAD", "\r\n"))
                        .ToString();

    void PackageBepin(string os, string arch, string copyPattern, string doorstopConfigPattern, bool ensureLf = false) 
    {
        var distArchDir = distDir + Directory($"{os}_{arch}");
        var bepinDir = distArchDir + Directory("BepInEx");
        var doorstopTargetDir = distArchDir;
        var doorstopOsArchDir = doorstopPath + Directory(os) + Directory(arch);

        var doorstopFiles = doorstopOsArchDir + File(copyPattern);
        var doorstopVersionFiles = doorstopOsArchDir + File(".doorstop_version");

        CreateDirectory(distArchDir);
        CreateDirectory(doorstopTargetDir);
        CreateDirectory(bepinDir + Directory("core"));
        CreateDirectory(bepinDir + Directory("plugins"));
        CreateDirectory(bepinDir + Directory("patchers"));

        CopyFiles($"./doorstop/{doorstopConfigPattern}", distArchDir);
        if(ensureLf)
            ReplaceTextInFiles($"{distArchDir}/{doorstopConfigPattern}", "\r\n", "\n");
        CopyFiles("./bin/*.*", bepinDir + Directory("core"));
        CopyFiles(doorstopFiles.ToString(), doorstopTargetDir);
        CopyFiles(doorstopVersionFiles.ToString(), doorstopTargetDir);
        if(os == "win" && arch == "x64")
        {
            var foaScriptDir = distArchDir + Directory("FoALoader") + Directory("scripts");
            FileWriteText(bepinDir + Directory("plugins") + File(".foa-loader-keep"), "FoA Mono Loader keeps this directory present for installer validation.\r\n");
            FileWriteText(bepinDir + Directory("patchers") + File(".foa-loader-keep"), "FoA Mono Loader keeps this directory present for installer validation.\r\n");
            CopyFileToDirectory(File("./scripts/foa-loader/FoALoader.vortex.contract.json"), distArchDir);
            CreateDirectory(foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Invoke-FoAMonoLoaderDiagnostics.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Invoke-FoAMonoLoaderInstaller.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Manage-FoAMonoLoaderPluginQuarantine.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/New-FoAMonoLoaderSupportBundle.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Resolve-FoAMonoLoaderDuplicatePlugins.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Test-FoAMonoLoaderDeployment.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Test-FoAMonoLoaderLogDiagnostics.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Test-FoAMonoLoaderPlugins.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Invoke-FoALoaderRuntimeDetector.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Invoke-FoAUniversalLoaderInstaller.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Invoke-FoALoaderMigration.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/FoALoader.Vortex.cs"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Import-FoALoaderVortex.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Get-FoALoaderVortexState.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Test-FoALoaderSigningReadiness.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./scripts/foa-loader/Verify-FoAMonoLoaderPackage.ps1"), foaScriptDir);
            CopyFileToDirectory(File("./bin/foa-tools/FoALoader.Tools.exe"), distArchDir);
            CopyFiles("./bin/foa-tools/*.json", distArchDir);
            CopyFiles("./bin/foa-tools/*.dll", distArchDir);
            FileWriteText(distArchDir + File("FoALoader.upload-checklist.txt"),
                "FoA Mono Loader upload checklist\r\n\r\n" +
                "1. Upload the zip, .sha256 sidecar, and .attestation.json together.\r\n" +
                "2. Include FoALoader.security-notes.txt in the upload description or moderator note.\r\n" +
                "3. Explain that root winhttp.dll is the UnityDoorstop proxy used by BepInEx, not a network payload.\r\n" +
                "4. Explain that FoALoader\\scripts contains plain-text validation/repair/support/quarantine-manager scripts.\r\n" +
                "5. Verify the package before upload with FoALoader\\scripts\\Verify-FoAMonoLoaderPackage.ps1.\r\n" +
                "6. For a public signed release, run FoALoader\\scripts\\Test-FoALoaderSigningReadiness.ps1 -ExpectedState SignedRelease.\r\n" +
                "7. Extract the whole zip before launching FoALoader.Tools.exe; do not run only the exe from inside the compressed folder.\r\n" +
                "8. If a host flags the archive, submit the manifest, SHA-256 sidecar, attestation, security notes, and signing-readiness output.\r\n");
            FileWriteText(distArchDir + File("README_FIRST_EXTRACT_ALL.txt"),
                "FoA Mono Loader launch note\r\n\r\n" +
                "Extract the whole zip before running FoALoader.Tools.exe.\r\n\r\n" +
                "Do not run FoALoader.Tools.exe directly from the compressed-folder preview, and do not copy only the exe by itself.\r\n" +
                "The desktop tool is a framework-dependent Windows app and needs these adjacent files to stay beside it:\r\n\r\n" +
                "- FoALoader.Tools.dll\r\n" +
                "- FoALoader.Tools.deps.json\r\n" +
                "- FoALoader.Tools.runtimeconfig.json\r\n" +
                "- FoALoader\\scripts\\...\r\n\r\n" +
                "If the window opens incorrectly or does not start, extract this archive into one folder first, then run FoALoader.Tools.exe from that extracted folder.\r\n");
            FileWriteText(distArchDir + File("FoALoader.security-notes.txt"),
                "FoA Mono Loader security notes\r\n\r\n" +
                "This archive contains BepInEx 5 for Tainted Grail: The Fall of Avalon on Windows x64 Unity Mono.\r\n" +
                "The root winhttp.dll is the UnityDoorstop proxy DLL used by BepInEx to bootstrap Unity Mono games.\r\n" +
                "FoALoader.Tools.exe is an unsigned framework-dependent .NET Windows Forms launcher/validator targeting Microsoft.WindowsDesktop.App 8.\r\n" +
                "FoALoader.Tools.dll contains the embedded UI/logo resources; no loose UI asset directory is shipped.\r\n" +
                "The desktop application is not a single-file or self-extracting bundle.\r\n" +
                "README_FIRST_EXTRACT_ALL.txt explains the required multi-file desktop launch layout.\r\n" +
                "FoALoader.Tools writes crash details to FoALoader\\logs\\tools\\FoALoader.Tools.crash.log, falls back to the user temp FoALoader\\logs\\tools folder if Windows blocks the adjacent log path, and quarantines malformed report JSON under FoALoader\\reports\\quarantine.\r\n" +
                "FoALoader\\scripts contains plain-text PowerShell validation, repair, duplicate-plugin resolver, quarantine-manager, support-bundle, deterministic log-diagnostics, and log-organization tools.\r\n" +
                "Before launching PowerShell, FoALoader.Tools rejects unexpected or modified helper scripts using an SHA-256 allowlist embedded in FoALoader.Tools.dll; command and encoded-command launch modes are refused.\r\n" +
                "The packaged helper scripts contain no encoded-command payload, dynamic Invoke-Expression, network download, or Microsoft Defender exclusion behavior.\r\n" +
                "FoALoader\\scripts\\Manage-FoAMonoLoaderPluginQuarantine.ps1 lists duplicate-plugin quarantine files, restores a selected DLL only back under BepInEx\\plugins, refuses overwrites, and exports before/after duplicate-resolution evidence to FoALoader\\reports\\quarantine-manager.\r\n" +
                "FoALoader\\scripts\\Test-FoALoaderSigningReadiness.ps1 records current unsigned-dev or signed-release state for FoALoader.Tools.*.\r\n" +
                "File hashes are recorded in FoALoader.manifest.json and the release zip has .sha256 and .attestation.json sidecars.\r\n");
        }
        FileWriteText(distArchDir + File("changelog.txt"), changelog);
        if(os == "win" && arch == "x64")
            WriteFoaLoaderManifest(distArchDir, os, arch);
    }

    PackageBepin("win", "x64", "winhttp.dll", "doorstop_config.ini");
    PackageBepin("win", "x86", "winhttp.dll", "doorstop_config.ini");
    PackageBepin("linux", "x64", "libdoorstop.so", "run_bepinex.sh", true);
    PackageBepin("linux", "x86", "libdoorstop.so", "run_bepinex.sh", true);
    PackageBepin("macos", "x64", "libdoorstop.dylib", "run_bepinex.sh", true);
    CreateFoaUniversalPackage(distDir, changelog);
    CopyFileToDirectory(File("./bin/patcher/BepInEx.Patcher.exe"), distPatcherDir);
});

Task("Pack")
    .IsDependentOn("MakeDist")
    .Does(() =>
{
    var distDir = Directory("./bin/dist");
    var commitPrefix = isBleedingEdge ? $"_{currentCommitShort}_" : "_";

    Information("Packing BepInEx");
    ZipCompress(distDir + Directory("win_x86"), distDir + File($"BepInEx_win_x86{commitPrefix}{buildVersion}.zip"));
    ZipCompress(distDir + Directory("win_x64"), distDir + File($"BepInEx_win_x64{commitPrefix}{buildVersion}.zip"));
    var foaWinX64Package = distDir + File($"FoA_Mono_Loader_win_x64_v{FOA_LOADER_VERSION}_BepInEx_{buildVersion}.zip");
    ZipCompress(distDir + Directory("win_x64"), foaWinX64Package);
    WritePackageHashAttestation(foaWinX64Package);
    var foaUniversalWinX64Package = distDir + File($"FoA_Universal_Loader_win_x64_v{FOA_LOADER_VERSION}_BepInEx5_{buildVersion}_BepInEx6_v{BEPINEX6_IL2CPP_VERSION}.zip");
    ZipCompress(distDir + Directory(FOA_UNIVERSAL_LOADER_DISTRIBUTION), foaUniversalWinX64Package);
    WriteFoaUniversalPackageHashAttestation(foaUniversalWinX64Package);
    ZipCompress(distDir + Directory("linux_x86"), distDir + File($"BepInEx_linux_x86{commitPrefix}{buildVersion}.zip"));
    ZipCompress(distDir + Directory("linux_x64"), distDir + File($"BepInEx_linux_x64{commitPrefix}{buildVersion}.zip"));
    ZipCompress(distDir + Directory("macos_x64"), distDir + File($"BepInEx_macos_x64{commitPrefix}{buildVersion}.zip"));

    Information("Packing BepInEx.Patcher");
    ZipCompress(distDir + Directory("patcher"), distDir + File($"BepInEx_Patcher{commitPrefix}{buildVersion}.zip"));

    if(isBleedingEdge) 
    {
        var changelog = "";

        if(!string.IsNullOrEmpty(lastBuildCommit)) {
            changelog = TransformText("<ul><%changelog%></ul>")
                        .WithToken("changelog", RunGit($"--no-pager log --no-merges --pretty=\"format:<li>(<code>%h</code>) [%an] %s</li>\" {lastBuildCommit}..HEAD"))
                        .ToString();
        }

        FileWriteText(distDir + File("info.json"), 
            SerializeJsonPretty(new Dictionary<string, object>{
                ["id"] = buildId.ToString(),
                ["date"] = DateTime.Now.ToString("o"),
                ["changelog"] = changelog,
                ["hash"] = currentCommit,
                ["artifacts"] = new Dictionary<string, object>[] {
                    new Dictionary<string, object> {
                        ["file"] = $"BepInEx_x64{commitPrefix}{buildVersion}.zip",
                        ["description"] = "BepInEx for x64 machines"
                    },
                    new Dictionary<string, object> {
                        ["file"] = $"BepInEx_x86{commitPrefix}{buildVersion}.zip",
                        ["description"] = "BepInEx for x86 machines"
                    },
                    new Dictionary<string, object> {
                        ["file"] = $"BepInEx_unix{commitPrefix}{buildVersion}.zip",
                        ["description"] = "BepInEx for Unix with GCC (Linux, MacOS)"
                    },
                    new Dictionary<string, object> {
                        ["file"] = $"BepInEx_Patcher{commitPrefix}{buildVersion}.zip",
                        ["description"] = "Hardpatcher for BepInEx. IMPORTANT: USE ONLY IF DOORSTOP DOES NOT WORK FOR SOME REASON!"
                    }
                }
            }));
    }
});

RunTarget(target);
