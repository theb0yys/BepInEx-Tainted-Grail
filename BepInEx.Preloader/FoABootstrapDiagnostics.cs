using System;
using System.IO;
using System.Text;

namespace BepInEx.Preloader
{
	internal static class FoABootstrapDiagnostics
	{
		private const string LogFileName = "FoALoader.bootstrap.log";

		public static void Mark(string code, string stage, string message, string context = null)
		{
			Write("INFO", code, stage, message, context, null);
		}

		public static void Warn(string code, string stage, string message, string context = null)
		{
			Write("WARN", code, stage, message, context, null);
		}

		public static void Exception(string code, string stage, string message, Exception exception, string context = null)
		{
			Write("ERROR", code, stage, message, context, exception);
		}

		public static void VerifyCoreLayout(string core)
		{
			string[] requiredCoreFiles =
			{
				"BepInEx.dll",
				"BepInEx.Preloader.dll",
				"0Harmony.dll",
				"Mono.Cecil.dll",
				"MonoMod.RuntimeDetour.dll",
				"MonoMod.Utils.dll"
			};

			foreach (string requiredCoreFile in requiredCoreFiles)
			{
				string path = Path.Combine(core, requiredCoreFile);
				if (!File.Exists(path))
					Warn("BEP-001", "preloader-core-layout", "Required BepInEx core file is missing.", path);
			}

			string v6Preloader = Path.Combine(core, "BepInEx.Unity.Mono.Preloader.dll");
			if (File.Exists(v6Preloader))
				Warn("PKG-002", "preloader-core-layout", "BepInEx 6 Mono preloader marker exists in a v5 FoA loader layout.", v6Preloader);
		}

		public static string DoorstopContext()
		{
			return "process=" + Clean(EnvVars.DOORSTOP_PROCESS_PATH) +
			       "; invoke=" + Clean(EnvVars.DOORSTOP_INVOKE_DLL_PATH) +
			       "; managed=" + Clean(EnvVars.DOORSTOP_MANAGED_FOLDER_DIR) +
			       "; dllSearch=" + Clean(string.Join(Path.PathSeparator.ToString(), EnvVars.DOORSTOP_DLL_SEARCH_DIRS ?? new string[0]));
		}

		public static string RuntimeContext(string gameRoot, string bepinRoot, string core, string plugins, string patchers)
		{
			return "gameRoot=" + Clean(gameRoot) +
			       "; bepinRoot=" + Clean(bepinRoot) +
			       "; core=" + Clean(core) +
			       "; plugins=" + Clean(plugins) +
			       "; patchers=" + Clean(patchers);
		}

		private static void Write(string severity, string code, string stage, string message, string context, Exception exception)
		{
			try
			{
				string gameRoot = ResolveGameRoot();
				string path = Path.Combine(gameRoot, LogFileName);
				var builder = new StringBuilder();
				builder.Append(DateTime.UtcNow.ToString("o"));
				builder.Append(" severity=");
				builder.Append(Clean(severity));
				builder.Append(" code=");
				builder.Append(Clean(code));
				builder.Append(" stage=");
				builder.Append(Clean(stage));
				builder.Append(" message=");
				builder.Append(Clean(message));

				if (!string.IsNullOrEmpty(context))
				{
					builder.Append(" context=");
					builder.Append(Clean(context));
				}

				if (exception != null)
				{
					builder.AppendLine();
					builder.Append(exception);
				}

				builder.AppendLine();
				File.AppendAllText(path, builder.ToString(), Encoding.UTF8);
			}
			catch
			{
				// This logger must never become a new bootstrap failure source.
			}
		}

		private static string ResolveGameRoot()
		{
			if (!string.IsNullOrEmpty(EnvVars.DOORSTOP_PROCESS_PATH))
			{
				string processDirectory = Path.GetDirectoryName(EnvVars.DOORSTOP_PROCESS_PATH);
				if (!string.IsNullOrEmpty(processDirectory))
					return processDirectory;
			}

			return Directory.GetCurrentDirectory();
		}

		private static string Clean(string value)
		{
			if (string.IsNullOrEmpty(value))
				return "<unset>";

			return value.Replace("\r", " ").Replace("\n", " ");
		}
	}
}
