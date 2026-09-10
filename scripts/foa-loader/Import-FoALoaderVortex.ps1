# Shared deployment inspection for Windows PowerShell and the desktop tool.
if (-not ('FoALoader.Integration.VortexDeployment' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'FoALoader.Vortex.cs') -ReferencedAssemblies @('System.Runtime.Serialization', 'System.Xml', 'System.Core')
}
