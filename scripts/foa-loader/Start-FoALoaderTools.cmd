@echo off
setlocal
pushd "%~dp0"
"%ProgramFiles%\dotnet\dotnet.exe" "%~dp0FoALoader.Tools.dll" %*
set "FOA_TOOLS_EXIT=%ERRORLEVEL%"
popd
exit /b %FOA_TOOLS_EXIT%
