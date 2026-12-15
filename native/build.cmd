@echo off
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul
if errorlevel 1 exit /b 1
if not exist "%~dp0obj" mkdir "%~dp0obj"
if not exist "%~dp0..\dist\F4SE\Plugins" mkdir "%~dp0..\dist\F4SE\Plugins"
cd /d "%~dp0obj"
set "S=E:\Fallout 4_v1.10.163.0_\src"
set "F=%S%\f4se\f4se"
cl /nologo /MP /std:c++17 /EHsc /MT /O2 /Gy /Gw /DNOMINMAX /D_CRT_SECURE_NO_WARNINGS /DRUNTIME /DRUNTIME_VERSION=0x010A0A30 /DNDEBUG /I"%S%" /I"%S%\common" /I"%S%\f4se" /I"%S%\f4se\f4se_common" /FIcommon/IPrefix.h /LD ..\Batch.cpp "%S%\f4se\f4se_common\Relocation.cpp" "%F%\GameAPI.cpp" "%F%\GameHandle.cpp" "%F%\GameForms.cpp" "%F%\GameReferences.cpp" "%F%\GameFormComponents.cpp" "%F%\PapyrusArgs.cpp" "%F%\PapyrusVM.cpp" "%F%\PapyrusValue.cpp" "%F%\PapyrusInterfaces.cpp" "%F%\GameTypes.cpp" "%F%\GameUtilities.cpp" "%F%\GameExtraData.cpp" /link /OPT:REF /OPT:ICF /OUT:..\..\dist\F4SE\Plugins\ALE_Batch.dll /IMPLIB:ALE_Batch.lib
exit /b %errorlevel%



