@echo off
setlocal enabledelayedexpansion

rem =====================================================================
rem  build-zink.cmd  -  zink-only variant build (clang-cl vs msvc A/B)
rem
rem  usage :  build-zink.cmd [x86^|x64^|arm64]
rem
rem  env   :  ZINK_TOOLCHAIN=clang-cl^|msvc   default clang-cl
rem           ZINK_LTO=1                    thinLTO, clang-cl only
rem           ZINK_CLEAN=1                  wipe source tree and build dir first
rem           ZINK_DRY=1                    print resolved config, build nothing
rem
rem  put this file in the build-mesa repo root, next to build.cmd and patches\
rem  output: mesa-zink-<toolchain>-<arch>\bin\*.dll and \lib\*.lib
rem =====================================================================

pushd "%~dp0" || exit /b 1

rem no parentheses in this variable: it gets expanded inside if-blocks
set PF86=%ProgramFiles(x86)%

set MESA_VERSION=26.3.1
set MESA_SHA256=4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961

if not defined ZINK_TOOLCHAIN set ZINK_TOOLCHAIN=clang-cl

rem tolerate a trailing space, as in "set ZINK_TOOLCHAIN=msvc " in a CI step
call :trim ZINK_TOOLCHAIN

rem *** host / target architecture ***

if "%PROCESSOR_ARCHITECTURE%" equ "x86" (
  set HOST_ARCH=x86
) else if "%PROCESSOR_ARCHITECTURE%" equ "AMD64" (
  set HOST_ARCH=x64
) else if "%PROCESSOR_ARCHITECTURE%" equ "ARM64" (
  set HOST_ARCH=arm64
) else (
  echo Unknown host architecture "%PROCESSOR_ARCHITECTURE%"
  goto :fail
)

if "%~1" neq "" (
  set MESA_ARCH=%~1
) else (
  set MESA_ARCH=%HOST_ARCH%
)

if "%MESA_ARCH%" equ "x86" (
  set TARGET_ARCH_NAME=i686
) else if "%MESA_ARCH%" equ "x64" (
  set TARGET_ARCH_NAME=x86_64
) else if "%MESA_ARCH%" equ "arm64" (
  set TARGET_ARCH_NAME=aarch64
) else (
  echo Unknown build architecture "%MESA_ARCH%"
  goto :fail
)

rem *** toolchain ***

if /i "%ZINK_TOOLCHAIN%" equ "msvc" (
  set CROSS=meson\meson-%MESA_ARCH%.txt
  set CC_ARGS=-Dc_args="-wd4189 -wd4319" -Dcpp_args="-wd4189 -wd4319"
) else if /i "%ZINK_TOOLCHAIN%" equ "clang-cl" (
  set CROSS=meson\meson-clangcl-%MESA_ARCH%.txt
  set CC_ARGS=-Dc_args="-Gy" -Dcpp_args="-Gy"
) else (
  echo Unknown ZINK_TOOLCHAIN "%ZINK_TOOLCHAIN%", use clang-cl or msvc
  goto :fail
)

set LTO_ARGS=
if defined ZINK_LTO if not "%ZINK_LTO%"=="0" (
  if /i "%ZINK_TOOLCHAIN%" equ "clang-cl" (
    set LTO_ARGS=-Db_lto=thin -Db_lto_mode=thin
  ) else (
    echo WARNING: ZINK_LTO ignored for the msvc toolchain
  )
)

rem *** paths ***

set SRC=mesa-src-%MESA_VERSION%
set BUILD_DIR=mesa-build-zink-%ZINK_TOOLCHAIN%-%MESA_ARCH%
set PREFIX=%CD%\mesa-zink-%ZINK_TOOLCHAIN%-%MESA_ARCH%

if defined ZINK_DRY (
  echo [dry] host          %HOST_ARCH%
  echo [dry] target        %MESA_ARCH% / %TARGET_ARCH_NAME%
  echo [dry] toolchain     %ZINK_TOOLCHAIN%
  echo [dry] cross file    %CROSS%
  echo [dry] extra args    %CC_ARGS% %LTO_ARGS%
  echo [dry] source        %SRC%
  echo [dry] build dir     %BUILD_DIR%
  echo [dry] prefix        %PREFIX%
  goto :done
)

rem *** visual studio ***

set VSCMD_SKIP_SENDTELEMETRY=1
if not defined VS (
  for /f "tokens=*" %%i in ('"%PF86%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.VisualStudio.Workload.NativeDesktop -property installationPath') do set VS=%%i
)
if not defined VS (
  echo ERROR: Visual Studio with the NativeDesktop workload not found
  goto :fail
)

call "%VS%\Common7\Tools\VsDevCmd.bat" -arch=%MESA_ARCH% -host_arch=%HOST_ARCH% -startdir=none -no_logo || goto :fail

rem *** clang-cl / lld-link discovery (VS "C++ Clang tools for Windows") ***

if /i "%ZINK_TOOLCHAIN%" equ "clang-cl" (
  where /q clang-cl.exe
  if errorlevel 1 (
    set CLANG_DIR=
    for /d %%d in ("%VS%\VC\Tools\Llvm\*") do if not defined CLANG_DIR if exist "%%d\bin\clang-cl.exe" set "CLANG_DIR=%%d\bin"
    if not defined CLANG_DIR (
      echo ERROR: clang-cl.exe not found, install the "C++ Clang tools for Windows" component
      goto :fail
    )
    set "PATH=!CLANG_DIR!;!PATH!"
    echo Using clang-cl from !CLANG_DIR!
  )
  where /q lld-link.exe
  if errorlevel 1 echo WARNING: lld-link.exe not found, link.exe is likely used instead
)

rem *** dependencies ***

where /q git.exe    || echo ERROR: "git.exe" not found    && exit /b 1
where /q curl.exe   || echo ERROR: "curl.exe" not found   && exit /b 1
where /q tar.exe    || echo ERROR: "tar.exe" not found    && exit /b 1
where /q cmake.exe  || echo ERROR: "cmake.exe" not found  && exit /b 1
where /q python.exe || echo ERROR: "python.exe" not found && exit /b 1
where /q pip.exe    || echo ERROR: "pip.exe" not found    && exit /b 1

where /q meson.exe || pip install meson || exit /b 1

python.exe -c "import packaging" 2>nul || pip.exe install packaging || exit /b 1
python.exe -c "import mako"      2>nul || pip.exe install mako      || exit /b 1
python.exe -c "import yaml"      2>nul || pip.exe install pyyaml    || exit /b 1

if not defined VULKAN_SDK if exist "%CD%\vulkan\NUL" set "VULKAN_SDK=%CD%\vulkan"
if defined VULKAN_SDK set "PATH=%VULKAN_SDK%\bin;%PATH%"
if not defined VULKAN_SDK echo WARNING: VULKAN_SDK not set, zink configure may not find the vulkan loader

if "%GITHUB_WORKFLOW%" neq "" (
  if exist "%ProgramFiles%\7-Zip\7z.exe" (
    set SZIP="%ProgramFiles%\7-Zip\7z.exe"
  ) else (
    where /q 7za.exe || (
      echo ERROR: 7-Zip installation or "7za.exe" not found^^!
      exit /b 1
    )
    set SZIP=7za.exe
  )
)

where /q ninja.exe || (
  if "%HOST_ARCH%" equ "x86" (
    echo Sorry, ninja binary is not available on 32-bit windows anymore^^!
    exit /b 1
  ) else if "%HOST_ARCH%" equ "x64" (
    curl.exe -sfLO https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-win.zip || exit /b 1
  ) else if "%HOST_ARCH%" equ "arm64" (
    curl.exe -sfLo ninja-win.zip https://github.com/ninja-build/ninja/releases/download/v1.13.1/ninja-winarm64.zip || exit /b 1
  )
  tar.exe -xf ninja-win.zip || exit /b 1
  del ninja-win.zip 1>nul 2>nul
)

if not exist winflexbison (
  echo Downloading win_flex_bison
  mkdir winflexbison
  pushd winflexbison
  rem 2.5.25 is buggy when running parallel make, see: https://github.com/lexxmark/winflexbison/issues/86
  curl.exe -sfL -o win_flex_bison.zip https://github.com/lexxmark/winflexbison/releases/download/v2.5.24/win_flex_bison-2.5.24.zip || exit /b 1
  tar.exe -xf win_flex_bison.zip || exit /b 1
  del win_flex_bison.zip 1>nul 2>nul
  popd
)


rem *** mesa source ***

if defined ZINK_CLEAN (
  rd /s /q "%SRC%" 1>nul 2>nul
  rd /s /q "%BUILD_DIR%" 1>nul 2>nul
)

if not exist "%SRC%\NUL" (
  call :fetch_mesa || goto :fail
) else (
  echo Using existing source tree "%SRC%"
)

rem *** patches needed by the zink target only ***
rem  gallium-static-build : libgallium_wgl static + link_whole into opengl32/libEGL
rem  zink-static-build    : drop vk_dispatch_table from libvulkan_util
rem  zink-swapchain-fix   : skip swapchain for GLFW helper/dummy windows

call :apply patches\gallium-static-build.patch || goto :fail
call :apply patches\zink-static-build.patch    || goto :fail
call :apply patches\zink-swapchain-fix.patch   || goto :fail

rem *** build ***

rd /s /q "%BUILD_DIR%" 1>nul 2>nul

meson.exe setup ^
  "%BUILD_DIR%" ^
  "%SRC%" ^
  --cross-file "%CROSS%" ^
  --prefix="%PREFIX%" ^
  --default-library=static ^
  --buildtype=release ^
  -Doptimization=3 ^
  -Db_ndebug=true ^
  -Db_vscrt=md ^
  -Dwerror=false ^
  -Dllvm=disabled ^
  -Dplatforms=windows ^
  -Dvideo-codecs= ^
  -Dgallium-drivers=zink ^
  -Dvulkan-drivers= ^
  -Degl=enabled ^
  -Dgles1=enabled ^
  -Dgles2=enabled ^
  %CC_ARGS% ^
  %LTO_ARGS% || goto :fail

ninja.exe -C "%BUILD_DIR%" install || goto :fail

echo.
echo Done: "%PREFIX%"
if exist "%PREFIX%\bin\opengl32.dll" for %%f in ("%PREFIX%\bin\opengl32.dll") do echo   opengl32.dll = %%~zf bytes
if exist "%PREFIX%\bin\libEGL.dll"   for %%f in ("%PREFIX%\bin\libEGL.dll")   do echo   libEGL.dll   = %%~zf bytes
echo Verify the toolchain actually used:
echo   ninja -C "%BUILD_DIR%" -t commands src/gallium/targets/libgl-gdi/opengl32.dll ^| findstr /i "clang-cl link"
echo   findstr /s /i "O2" "%BUILD_DIR%\*.rsp"
goto :done


rem =====================================================================
rem  helpers
rem =====================================================================

:done
popd
endlocal
exit /b 0

:fail
popd
endlocal
exit /b 1

rem ---------------------------------------------------------------
rem  :trim <varname> - strip trailing spaces from a variable
rem ---------------------------------------------------------------
:trim
set "_v=!%~1!"
:trim_loop
if not defined %~1 exit /b 0
if not "!_v:~-1!"==" " exit /b 0
set "_v=!_v:~0,-1!"
set "%~1=!_v!"
goto :trim_loop

rem ---------------------------------------------------------------
rem  :fetch_mesa - download, verify and unpack the mesa tarball
rem ---------------------------------------------------------------
:fetch_mesa
set TARBALL=mesa-%MESA_VERSION%.tar.xz
if not exist "%TARBALL%" (
  echo Downloading %TARBALL%
  curl.exe -sfLo "%TARBALL%" "https://archive.mesa3d.org/%TARBALL%" || exit /b 1
)
echo Checking %TARBALL% sha256
set HASH=
for /f "tokens=*" %%s in ('certutil.exe -hashfile "%TARBALL%" sha256 ^| findstr /r "^[0-9a-f][0-9a-f]*$"') do set HASH=%%s
if /i not "%HASH%"=="%MESA_SHA256%" (
  echo ERROR: sha256 mismatch for %TARBALL%
  echo   expected %MESA_SHA256%
  echo   actual   %HASH%
  exit /b 1
)
echo Unpacking %TARBALL%
rd /s /q _mesa-unpack 1>nul 2>nul
mkdir _mesa-unpack || exit /b 1
tar.exe -xf "%TARBALL%" -C _mesa-unpack || exit /b 1
if not exist "_mesa-unpack\mesa-%MESA_VERSION%\NUL" (
  echo ERROR: unexpected tarball layout
  exit /b 1
)
move "_mesa-unpack\mesa-%MESA_VERSION%" "%SRC%" >nul || exit /b 1
rd /s /q _mesa-unpack 1>nul 2>nul
exit /b 0

rem ---------------------------------------------------------------
rem  :apply <patch> - idempotent fetch-less patch application
rem ---------------------------------------------------------------
:apply
set PATCH=%~1
git.exe apply --check --directory="%SRC%" "%PATCH%" 2>nul
if not errorlevel 1 (
  git.exe apply --directory="%SRC%" "%PATCH%" || exit /b 1
  echo   applied %PATCH%
  exit /b 0
)
git.exe apply --reverse --check --directory="%SRC%" "%PATCH%" 2>nul
if not errorlevel 1 (
  echo   already applied %PATCH%
  exit /b 0
)
echo ERROR: patch does not apply: %PATCH%
exit /b 1
