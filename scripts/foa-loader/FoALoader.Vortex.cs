// Shared by the desktop tool and Windows PowerShell 5.1 helpers.
// Keep this file compatible with the framework C# compiler used by Add-Type.
// Nullable annotations cannot be used by that compiler; optional report fields
// intentionally remain null when Windows/Vortex provides no corresponding value.
#if NET8_0_OR_GREATER
#pragma warning disable 8618, 8600, 8602, 8604
#endif
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace FoALoader.Integration
{
    public sealed class FileLink
    {
        public string Path { get; set; }
        public string Kind { get; set; }
        public string Target { get; set; }
        public string FileId { get; set; }
        public uint LinkCount { get; set; }
        public bool Exists { get; set; }
        public bool IsDirectory { get; set; }
        public string Error { get; set; }
    }

    public static class WindowsLinks
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInformation
        {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation info);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFileAttributesW(string name);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder buffer, uint size, uint flags);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(SafeFileHandle handle, uint code, IntPtr input, uint inputSize, byte[] output, uint outputSize, out uint returned, IntPtr overlapped);

        public static FileLink Inspect(string path)
        {
            var result = new FileLink { Path = System.IO.Path.GetFullPath(path), Kind = "Missing" };
            var attributes = GetFileAttributesW(result.Path);
            if (attributes == UInt32.MaxValue)
            {
                int error = Marshal.GetLastWin32Error();
                if (error != 2 && error != 3) { result.Kind = "Unknown"; result.Error = new Win32Exception(error).Message; }
                return result;
            }
            result.Exists = true;
            result.IsDirectory = (attributes & 16) != 0;
            bool reparse = (attributes & 1024) != 0;
            result.Kind = reparse ? "ReparsePoint" : result.IsDirectory ? "Directory" : "File";
            using (var handle = CreateFileW(result.Path, 0, 7, IntPtr.Zero, 3, 0x02000000 | 0x00200000, IntPtr.Zero))
            {
                if (handle.IsInvalid) { result.Error = new Win32Exception(Marshal.GetLastWin32Error()).Message; return result; }
                FileInformation info;
                if (!GetFileInformationByHandle(handle, out info)) { result.Error = new Win32Exception(Marshal.GetLastWin32Error()).Message; return result; }
                result.LinkCount = info.Links;
                result.FileId = info.Volume.ToString("x8") + ":" + info.IndexHigh.ToString("x8") + info.IndexLow.ToString("x8");
                if (!reparse && !result.IsDirectory && info.Links > 1) result.Kind = "Hardlink";
                if (reparse)
                {
                    var buffer = new byte[16384]; uint returned;
                    if (DeviceIoControl(handle, 0x000900A8, IntPtr.Zero, 0, buffer, (uint)buffer.Length, out returned, IntPtr.Zero) && returned >= 8)
                    {
                        uint tag = BitConverter.ToUInt32(buffer, 0);
                        result.Kind = tag == 0xa000000c ? "SymbolicLink" : tag == 0xa0000003 ? "Junction" : "ReparsePoint";
                    }
                }
            }
            if (reparse)
            {
                using (var target = CreateFileW(result.Path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero))
                {
                    if (target.IsInvalid) { result.Error = "Unresolved link: " + new Win32Exception(Marshal.GetLastWin32Error()).Message; return result; }
                    var text = new StringBuilder(32768);
                    uint count = GetFinalPathNameByHandleW(target, text, (uint)text.Capacity, 0);
                    if (count == 0 || count >= text.Capacity) result.Error = "Cannot resolve link target.";
                    else result.Target = text.ToString();
                }
            }
            return result;
        }

        public static void AssertPrivatePath(string path)
        {
            string cursor = System.IO.Path.GetFullPath(path);
            bool leaf = true;
            while (!String.IsNullOrEmpty(cursor))
            {
                var info = Inspect(cursor);
                if (info.Error != null) throw new IOException("LINK-001: Cannot verify " + cursor + ": " + info.Error);
                if (info.Kind == "SymbolicLink" || info.Kind == "Junction" || info.Kind == "ReparsePoint")
                    throw new IOException("LINK-002: Refusing to write through " + info.Kind + ": " + cursor + ". Select a physical folder or resolve the deployment in Vortex first.");
                if (leaf && info.Kind == "Hardlink")
                    throw new IOException("LINK-003: Shared hardlink data is preserved: " + cursor + ". Resolve ownership or purge the deployment in Vortex first.");
                leaf = false;
                cursor = System.IO.Path.GetDirectoryName(cursor);
            }
        }

        // File inventory must never descend into a junction, symlink or unknown
        // reparse directory. Callers still check each leaf before changing it.
        public static IEnumerable<string> EnumeratePhysicalFiles(string root)
        {
            AssertPrivatePath(root);
            var queue = new Queue<string>(); queue.Enqueue(root);
            while (queue.Count > 0)
            {
                string directory = queue.Dequeue();
                AssertPrivatePath(directory);
                foreach (string path in Directory.EnumerateFileSystemEntries(directory))
                {
                    var info = Inspect(path);
                    if (info.Kind == "Directory" && info.Error == null) queue.Enqueue(path);
                    else if (!info.IsDirectory) yield return path;
                }
            }
        }
    }

    [DataContract]
    internal sealed class VortexManifest
    {
        [DataMember(Name = "version", IsRequired = true)] public int Version { get; set; }
        [DataMember(Name = "instance", IsRequired = true)] public string Instance { get; set; }
        [DataMember(Name = "deploymentMethod")] public string Method { get; set; }
        [DataMember(Name = "stagingPath")] public string Staging { get; set; }
        [DataMember(Name = "targetPath")] public string Target { get; set; }
        [DataMember(Name = "gameId")] public string Game { get; set; }
        [DataMember(Name = "files", IsRequired = true)] public VortexFile[] Files { get; set; }
    }
    [DataContract]
    internal sealed class VortexFile
    {
        [DataMember(Name = "relPath", IsRequired = true)] public string Path { get; set; }
        [DataMember(Name = "source", IsRequired = true)] public string Source { get; set; }
        [DataMember(Name = "target")] public string Target { get; set; }
        [DataMember(Name = "time", IsRequired = true)] public double Time { get; set; }
    }
    public sealed class ManagedFile
    {
        public string Path { get; set; }
        public string Mod { get; set; }
        public string SourcePath { get; set; }
        public string Manifest { get; set; }
        public string Method { get; set; }
        public string LinkKind { get; set; }
        public string Evidence { get; set; }
    }
    public sealed class DeploymentManifest
    {
        public string Path { get; set; }
        public string Sha256 { get; set; }
        public string Instance { get; set; }
        public string Game { get; set; }
        public string Method { get; set; }
        public string StagingPath { get; set; }
        public int FileCount { get; set; }
    }
    public sealed class DeploymentState
    {
        public string SchemaVersion { get { return "foa-vortex-state-v1"; } }
        public string Root { get; set; }
        public string State { get; set; }
        public string Summary { get; set; }
        public List<DeploymentManifest> Manifests { get; private set; }
        public List<ManagedFile> ManagedFiles { get; private set; }
        public List<FileLink> Links { get; private set; }
        public List<string> Findings { get; private set; }
        internal List<string> Directories = new List<string>();
        internal List<string> UncertainScopes = new List<string>();
        public DeploymentState()
        {
            Manifests = new List<DeploymentManifest>(); ManagedFiles = new List<ManagedFile>();
            Links = new List<FileLink>(); Findings = new List<string>();
        }
    }

    public static class VortexDeployment
    {
        internal static bool Contains(string root, string path)
        {
            root = System.IO.Path.GetFullPath(root).TrimEnd('\\', '/');
            path = System.IO.Path.GetFullPath(path).TrimEnd('\\', '/');
            return String.Equals(root, path, StringComparison.OrdinalIgnoreCase) || path.StartsWith(root + System.IO.Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
        }
        public static string ResolveRelative(string root, string relative)
        {
            if (String.IsNullOrWhiteSpace(relative) || System.IO.Path.IsPathRooted(relative) || relative.IndexOfAny(new[] { ':', '\0' }) >= 0)
                throw new InvalidDataException("Invalid relative deployment path: " + relative);
            var parts = relative.Replace('/', '\\').Split('\\');
            if (parts.Any(p => p.Length == 0 || p == "." || p == ".." || p.TrimEnd(' ', '.') != p || p.IndexOfAny(System.IO.Path.GetInvalidFileNameChars()) >= 0 || Regex.IsMatch(p, @"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)", RegexOptions.IgnoreCase)))
                throw new InvalidDataException("Invalid relative deployment path: " + relative);
            string full = System.IO.Path.GetFullPath(System.IO.Path.Combine(root, relative));
            if (!Contains(root, full)) throw new InvalidDataException("Deployment path escapes its root.");
            return full;
        }
        internal static string Hash(string path)
        {
            using (var sha = SHA256.Create()) using (var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
        }
        internal static bool IsManifest(string path)
        {
            string name = System.IO.Path.GetFileName(path);
            return name.StartsWith("vortex.deployment.", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".json", StringComparison.OrdinalIgnoreCase);
        }
        private static void Unknown(DeploymentState state, string scope, string message)
        {
            state.UncertainScopes.Add(scope); state.Findings.Add(message);
        }
        public static bool HasOnlyVortexPlugins(DeploymentState state)
        {
            string bepinex = System.IO.Path.Combine(state.Root, "BepInEx");
            string plugins = System.IO.Path.Combine(bepinex, "plugins");
            if (state.UncertainScopes.Count != 0 || state.ManagedFiles.Count == 0 || WindowsLinks.Inspect(bepinex).Kind != "Directory") return false;
            if (state.ManagedFiles.Any(file => !Contains(plugins, file.Path))) return false;
            return Directory.EnumerateFileSystemEntries(bepinex).All(path =>
                String.Equals(path, plugins, StringComparison.OrdinalIgnoreCase) || IsManifest(path));
        }
        public static DeploymentState Inspect(string root)
        {
            var state = new DeploymentState { Root = System.IO.Path.GetFullPath(root) };
            var queue = new Queue<string>(); queue.Enqueue(state.Root);
            int count = 0;
            while (queue.Count > 0)
            {
                string directory = queue.Dequeue();
                var directoryInfo = WindowsLinks.Inspect(directory);
                if (directoryInfo.Kind != "Directory" || directoryInfo.Error != null)
                {
                    state.Links.Add(directoryInfo);
                    Unknown(state, directory, "Directory was not traversed: " + directory + " (" + directoryInfo.Kind + ").");
                    continue;
                }
                state.Directories.Add(directory);
                try
                {
                    foreach (string path in Directory.EnumerateFileSystemEntries(directory))
                    {
                        if (++count > 100000) { Unknown(state, state.Root, "Deployment scan exceeded 100000 entries."); queue.Clear(); break; }
                        var info = WindowsLinks.Inspect(path);
                        if (info.Error != null || info.Kind == "Hardlink" || info.Kind == "SymbolicLink" || info.Kind == "Junction" || info.Kind == "ReparsePoint") state.Links.Add(info);
                        if (IsManifest(path)) { ReadManifest(state, path); continue; }
                        if (!info.IsDirectory) continue;
                        string relative = path.Substring(state.Root.TrimEnd('\\', '/').Length + 1).Replace('\\', '/');
                        if (directory == state.Root && !new[] { "BepInEx", "FoALoader", "dotnet" }.Contains(relative, StringComparer.OrdinalIgnoreCase)) continue;
                        if (String.Equals(relative, "FoALoader/backends", StringComparison.OrdinalIgnoreCase) || String.Equals(relative, "FoALoader/backups", StringComparison.OrdinalIgnoreCase)) continue;
                        if (info.Kind == "Directory" && info.Error == null) queue.Enqueue(path);
                    }
                }
                catch (Exception error) { Unknown(state, directory, "Cannot inspect deployment directory " + directory + ": " + error.Message); }
            }
            state.State = state.UncertainScopes.Count > 0 ? "REVIEW_REQUIRED" : state.Manifests.Count > 0 ? "VORTEX_DEPLOYMENT_DETECTED" : "NO_DEPLOYMENT_RECORD";
            state.Summary = state.Manifests.Count > 0
                ? "Vortex: " + state.ManagedFiles.Count + " recorded files; " + String.Join(", ", state.Manifests.Select(m => m.Method ?? "unspecified method").Distinct().ToArray()) + "."
                : "No Vortex deployment record found. This does not prove files are unmanaged.";
            if (state.Links.Count > 0) state.Summary += " " + state.Links.Count + " linked or unreadable paths detected.";
            if (state.UncertainScopes.Count > 0) state.Summary += " Deployment evidence needs review.";
            return state;
        }
        private static void ReadManifest(DeploymentState state, string path)
        {
            string directory = System.IO.Path.GetDirectoryName(path);
            try
            {
                WindowsLinks.AssertPrivatePath(path);
                if (new FileInfo(path).Length > 16 * 1024 * 1024) throw new InvalidDataException("Manifest exceeds 16 MiB.");
                VortexManifest manifest;
                byte[] bytes = File.ReadAllBytes(path);
                int offset = bytes.Length >= 3 && bytes[0] == 239 && bytes[1] == 187 && bytes[2] == 191 ? 3 : 0;
                using (var stream = new MemoryStream(bytes, offset, bytes.Length - offset)) manifest = (VortexManifest)new DataContractJsonSerializer(typeof(VortexManifest)).ReadObject(stream);
                if (manifest == null || manifest.Version != 1 || manifest.Files == null || manifest.Instance == null) throw new InvalidDataException("Unsupported deployment manifest.");
                if (!String.IsNullOrEmpty(manifest.Target) && !String.Equals(System.IO.Path.GetFullPath(manifest.Target).TrimEnd('\\', '/'), directory.TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Manifest targetPath does not match its location.");
                string hash;
                using (var sha = SHA256.Create()) hash = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
                state.Manifests.Add(new DeploymentManifest { Path = path, Sha256 = hash, Instance = manifest.Instance, Game = manifest.Game, Method = manifest.Method, StagingPath = manifest.Staging, FileCount = manifest.Files.Length });
                var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var file in manifest.Files)
                {
                    if (file == null || String.IsNullOrWhiteSpace(file.Source)) throw new InvalidDataException("Missing deployed file/source.");
                    string targetRoot = String.IsNullOrEmpty(file.Target) ? directory : ResolveRelative(directory, file.Target);
                    string target = ResolveRelative(targetRoot, file.Path);
                    if (!seen.Add(target)) throw new InvalidDataException("Duplicate deployed path: " + target);
                    var item = new ManagedFile { Path = target, Mod = file.Source, Manifest = path, Method = manifest.Method, Evidence = "ManifestClaim" };
                    var observed = WindowsLinks.Inspect(target); item.LinkKind = observed.Kind;
                    if (!observed.Exists) item.Evidence = "RecordedButMissing";
                    if (!String.IsNullOrEmpty(manifest.Staging))
                    {
                        if (!System.IO.Path.IsPathRooted(manifest.Staging)) throw new InvalidDataException("stagingPath must be absolute.");
                        item.SourcePath = ResolveRelative(ResolveRelative(manifest.Staging, file.Source), file.Path);
                        var source = WindowsLinks.Inspect(item.SourcePath);
                        if (observed.FileId != null && observed.FileId == source.FileId && observed.Kind == "Hardlink") item.Evidence = "HardlinkIdentityMatched";
                        else if (observed.Kind == "SymbolicLink" && observed.Target != null && source.Exists)
                        {
                            string actualTarget = observed.Target.StartsWith("\\\\?\\UNC\\", StringComparison.OrdinalIgnoreCase) ? "\\\\" + observed.Target.Substring(8) : observed.Target.StartsWith("\\\\?\\", StringComparison.Ordinal) ? observed.Target.Substring(4) : observed.Target;
                            if (String.Equals(actualTarget, item.SourcePath, StringComparison.OrdinalIgnoreCase)) item.Evidence = "SymbolicLinkTargetMatched";
                        }
                        else if (observed.Exists && observed.Kind != "SymbolicLink" && manifest.Method == "hardlink_activator") item.Evidence = "LinkIdentityMismatch";
                    }
                    state.ManagedFiles.Add(item);
                }
            }
            catch (Exception error) { Unknown(state, directory, "VTX-001: Cannot trust " + path + ": " + error.Message); }
        }
        public static string Report(DeploymentState state)
        {
            var text = new StringBuilder();
            text.AppendLine("Vortex deployment and Windows links"); text.AppendLine(state.Summary); text.AppendLine("Game root: " + state.Root);
            text.AppendLine("Manage Vortex-owned loader files in Vortex before repair, migration or uninstall.");
            text.AppendLine("Keep Vortex deployment, purge and profile switching idle during these operations.");
            foreach (var manifest in state.Manifests)
            {
                text.AppendLine(); text.AppendLine("Manifest: " + RelativeDisplay(state.Root, manifest.Path));
                text.AppendLine("  Method: " + manifest.Method + " | instance: " + manifest.Instance);
                text.AppendLine("  Staging: " + manifest.StagingPath);
            }
            foreach (var file in state.ManagedFiles)
            {
                text.AppendLine(); text.AppendLine("Vortex file: " + RelativeDisplay(state.Root, file.Path));
                text.AppendLine("  Mod: " + file.Mod + " | type: " + file.LinkKind);
                text.AppendLine("  Evidence: " + file.Evidence);
            }
            foreach (var link in state.Links)
            {
                text.AppendLine(); text.AppendLine("Link: " + RelativeDisplay(state.Root, link.Path));
                text.AppendLine("  Type: " + link.Kind + " | link count: " + link.LinkCount);
                if (link.Target != null) text.AppendLine("  Target: " + link.Target);
                if (link.Error != null) text.AppendLine("  Error: " + link.Error);
            }
            foreach (var finding in state.Findings) text.AppendLine(finding);
            return text.ToString();
        }
        private static string RelativeDisplay(string root, string path)
        {
            string prefix = System.IO.Path.GetFullPath(root).TrimEnd('\\', '/') + System.IO.Path.DirectorySeparatorChar;
            return path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ? path.Substring(prefix.Length) : path;
        }
    }

    public sealed class DeploymentGuard
    {
        private readonly DeploymentState state;
        private readonly Dictionary<string, string> manifests;
        public DeploymentState State { get { return state; } }
        public DeploymentGuard(string root)
        {
            WindowsLinks.AssertPrivatePath(root);
            state = VortexDeployment.Inspect(root);
            manifests = state.Manifests.ToDictionary(m => m.Path, m => m.Sha256, StringComparer.OrdinalIgnoreCase);
        }
        public void AssertPath(string path)
        {
            path = System.IO.Path.GetFullPath(path);
            if (!VortexDeployment.Contains(state.Root, path)) throw new IOException("LINK-004: Mutation escapes the selected game root: " + path);
            WindowsLinks.AssertPrivatePath(path);
            foreach (string scope in state.UncertainScopes)
                if (VortexDeployment.Contains(scope, path) || VortexDeployment.Contains(path, scope)) throw new IOException("VTX-001: Deployment ownership is unresolved under " + scope + ". Review Vortex deployment records before changing these files.");
            foreach (var file in state.ManagedFiles)
                if (VortexDeployment.Contains(path, file.Path) || String.Equals(path, file.Path, StringComparison.OrdinalIgnoreCase))
                    throw new IOException("VTX-002: Vortex owns or records " + file.Path + " (mod " + file.Mod + "). Disable/purge the affected deployment in Vortex and refresh before this operation.");
            // A deployment record can only name descendants of its directory.
            // Recheck the destination ancestors, not every unrelated plugin folder.
            var directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (Directory.Exists(path)) directories.Add(path);
            for (string parent = System.IO.Path.GetDirectoryName(path); parent != null && VortexDeployment.Contains(state.Root, parent); parent = System.IO.Path.GetDirectoryName(parent)) directories.Add(parent);
            foreach (string directory in directories)
            {
                if (!Directory.Exists(directory)) continue;
                var directoryInfo = WindowsLinks.Inspect(directory);
                if (directoryInfo.Kind != "Directory" || directoryInfo.Error != null) throw new IOException("VTX-003: Deployment directory changed or became unreadable: " + directory);
                foreach (string manifest in Directory.EnumerateFiles(directory).Where(VortexDeployment.IsManifest))
                {
                    WindowsLinks.AssertPrivatePath(manifest);
                    string expected;
                    if (!manifests.TryGetValue(manifest, out expected) || VortexDeployment.Hash(manifest) != expected)
                        throw new IOException("VTX-003: Vortex deployment changed during this operation. Refresh and retry after Vortex finishes.");
                }
            }
            foreach (var manifest in manifests)
                if (directories.Contains(System.IO.Path.GetDirectoryName(manifest.Key)) && !File.Exists(manifest.Key)) throw new IOException("VTX-003: Vortex deployment was purged during this operation. Refresh before retrying.");
        }
        public void AssertPaths(string[] paths) { foreach (string path in paths) AssertPath(path); }
        public void AssertTree(string root)
        {
            AssertPath(root);
            if (!Directory.Exists(root)) return;
            foreach (string path in Directory.EnumerateFileSystemEntries(root))
            {
                AssertPath(path);
                if (Directory.Exists(path)) AssertTree(path);
            }
        }
    }
}
