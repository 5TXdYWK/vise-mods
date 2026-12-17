@echo off
rem Builds plugins\vi-katana.asi with MSVC x64 (VS 2022 Community or Build Tools).
setlocal
set "ROOT=%~dp0.."
set "VC="
if exist "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" set "VC=C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
if not defined VC if exist "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" set "VC=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if not defined VC (
  echo Could not find vcvars64.bat for VS 2022 Community or Build Tools.
  exit /b 1
)
call "%VC%" >nul
cd /d "%~dp0"
cl /nologo /std:c++20 /EHa /O2 /W4 /WX /permissive- /utf-8 /MT /LD /I"%ROOT%\third_party\vise\sdk\include" /Fe"%ROOT%\plugins\vi-katana.asi" "%ROOT%\src\plugin.cpp" /link /NOLOGO user32.lib xaudio2.lib ole32.lib
if errorlevel 1 exit /b 1
cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /D_CRT_SECURE_NO_WARNINGS /Fe"%ROOT%\tests\test_v3.exe" "%ROOT%\tests\test_v3.cpp"
exit /b %errorlevel%
